// SPDX-License-Identifier: GPL-2.0-only
/* MT7988 lab only. Two copied Ethernet queues, no MMIO or DMA ownership change. */
#include <linux/module.h>
#include <linux/etherdevice.h>
#include <linux/if_arp.h>
#include <linux/if_vlan.h>
#include <linux/nsproxy.h>
#include <linux/of.h>
#include <linux/rtnetlink.h>
#include <linux/uio_driver.h>
#include <linux/vmalloc.h>
#include <net/dsa.h>
#include <net/net_namespace.h>
#include "r4.h"

struct endpoint {
	struct uio_info info;
	struct r4_map *map;
	struct net_device *dev;
	struct net *net;
	spinlock_t lock;
	unsigned int head, tail;
	bool hooked, promisc;
};
static struct endpoint ep[2];
static const char * const names[] = { "r4lab0", "r4lab1" };
static struct device *parent;
static bool active, ready, retired;

static rx_handler_result_t lab_rx(struct sk_buff **pskb)
{
	struct sk_buff *skb = *pskb;
	struct endpoint *e = rcu_dereference(skb->dev->rx_handler_data);
	struct r4_queue *q = &e->map->rx;
	struct r4_slot *s;
	unsigned int len = skb->len + ETH_HLEN;
	unsigned int vlan = skb_vlan_tag_present(skb) ? VLAN_HLEN : 0;
	struct vlan_ethhdr *vh;

	if (!smp_load_acquire(&active))
		return RX_HANDLER_PASS;
	spin_lock_bh(&e->lock);
	if (e->head - smp_load_acquire(&q->tail) >= SLOTS ||
	    len + vlan > FRAME || len < ETH_HLEN || skb_is_gso(skb) ||
	    skb_headroom(skb) < ETH_HLEN || skb_mac_header(skb) != skb->data - ETH_HLEN)
		goto drop;
	s = &q->slot[e->head % SLOTS];
	if (skb_copy_bits(skb, -ETH_HLEN, s->data + vlan, len))
		goto drop;
	if (vlan) {
		memmove(s->data, s->data + vlan, 2 * ETH_ALEN);
		vh = (void *)s->data;
		vh->h_vlan_proto = skb->vlan_proto;
		vh->h_vlan_TCI = htons(skb_vlan_tag_get(skb));
	}
	s->len = len + vlan;
	e->head++;
	smp_store_release(&q->head, e->head);
	goto out;
drop:
	WRITE_ONCE(e->map->drops, READ_ONCE(e->map->drops) + 1);
out:
	spin_unlock_bh(&e->lock);
	consume_skb(skb);
	return RX_HANDLER_CONSUMED;
}

/* All changes to the pair are serialized by RTNL. No netdev reference
 * survives NETDEV_UNREGISTER. UIO holds the module until final file release. */
static void detach(void)
{
	int i;

	ASSERT_RTNL();
	if (active)
		retired = true;
	smp_store_release(&active, false);
	for (i = 0; i < 2; i++) {
		struct endpoint *e = &ep[i];

		if (!e->dev)
			continue;
		if (e->hooked)
			netdev_rx_handler_unregister(e->dev);
		if (e->promisc)
			dev_set_promiscuity(e->dev, -1);
		e->hooked = e->promisc = false;
		e->dev = NULL;
		smp_store_release(&e->map->online, 0);
	}
}

static int change(struct notifier_block *nb, unsigned long event, void *ptr)
{
	struct net_device *d = netdev_notifier_info_to_dev(ptr);

	if (!active || (ep[0].dev != d && ep[1].dev != d))
		return NOTIFY_DONE;
	if (event == NETDEV_UNREGISTER || event == NETDEV_GOING_DOWN ||
	    event == NETDEV_CHANGEUPPER || event == NETDEV_CHANGENAME ||
	    (event == NETDEV_FEAT_CHANGE && (d->features &
	     (NETIF_F_LRO | NETIF_F_GRO_HW | NETIF_F_GRO))) ||
	    event == NETDEV_CHANGEMTU || event == NETDEV_CHANGEADDR ||
	    (event == NETDEV_CHANGE && !netif_carrier_ok(d)))
		detach();
	return NOTIFY_DONE;
}
static struct notifier_block notifier = { .notifier_call = change };

static bool allowed(struct net_device *d)
{
	return d && d->dev.parent && d->dev.parent->driver &&
		!strcmp(d->dev.parent->driver->name, "mtk_soc_eth") &&
		of_device_is_compatible(d->dev.parent->of_node, "mediatek,mt7988-eth") &&
		d->type == ARPHRD_ETHER && d->mtu == 1500 &&
		netif_running(d) && netif_carrier_ok(d) &&
		!netdev_has_any_upper_dev(d) && !netdev_uses_dsa(d) &&
		!netdev_is_rx_handler_busy(d) &&
		!(d->features & (NETIF_F_LRO | NETIF_F_GRO_HW | NETIF_F_GRO));
}

static int activate(void)
{
	int i, rc = -EINVAL;

	if (active || retired || !ep[0].net || ep[0].net != ep[1].net)
		return -EBUSY;
	for (i = 0; i < 2; i++) {
		struct endpoint *e = &ep[i];
		struct net_device *d = __dev_get_by_name(e->net, names[i]);

		if (!allowed(d))
			goto fail;
		e->dev = d;
	}
	for (i = 0; i < 2; i++) {
		struct endpoint *e = &ep[i];

		rc = dev_set_promiscuity(e->dev, 1);
		if (rc)
			goto fail;
		e->promisc = true;
		rc = netdev_rx_handler_register(e->dev, lab_rx, e);
		if (rc)
			goto fail;
		e->hooked = true;
	}
	smp_store_release(&active, true);
	for (i = 0; i < 2; i++)
		smp_store_release(&ep[i].map->online, 1);
	return 0;
fail:
	detach();
	return rc;
}

static int kick(struct uio_info *info, s32 op)
{
	struct endpoint *e = info->priv;
	struct r4_queue *q = &e->map->tx;
	unsigned int head, len;
	int rc = -EPERM;

	if (!capable(CAP_NET_ADMIN) || !current->nsproxy)
		return rc;
	rtnl_lock();
	if (current->nsproxy->net_ns != e->net)
		goto out;
	if (op == 2) {
		rc = activate();
		goto out;
	}
	rc = -ENETDOWN;
	if (!active || op != 1)
		goto out;
	head = smp_load_acquire(&q->head);
	rc = -EINVAL;
	if (head - e->tail > SLOTS)
		goto fault;
	while (head != e->tail) {
		struct r4_slot *s = &q->slot[e->tail % SLOTS];
		struct sk_buff *skb;

		len = READ_ONCE(s->len);
		if (len < ETH_HLEN || len > FRAME)
			goto fault;
		skb = netdev_alloc_skb_ip_align(e->dev, len);
		if (!skb) {
			rc = -ENOMEM;
			goto fault;
		}
		skb_put_data(skb, s->data, len);
		skb_reset_mac_header(skb);
		skb->protocol = eth_hdr(skb)->h_proto;
		skb_set_network_header(skb, ETH_HLEN);
		rc = dev_queue_xmit(skb);
		if (net_xmit_eval(rc)) {
			rc = -EIO;
			goto fault;
		}
		e->tail++;
		smp_store_release(&q->tail, e->tail);
	}
	rc = 0;
	goto out;
fault:
	detach();
out:
	rtnl_unlock();
	return rc;
}

static int lab_open(struct uio_info *info, struct inode *inode)
{
	struct endpoint *e = info->priv;
	struct net *net = current->nsproxy->net_ns;
	int id = e - ep, rc = -EBUSY;
	struct net_device *d;

	if (!capable(CAP_NET_ADMIN) || net_eq(net, &init_net))
		return -EPERM;
	rtnl_lock();
	d = __dev_get_by_name(net, names[id]);
	if (!smp_load_acquire(&ready) || retired || e->net || !allowed(d))
		goto out;
	e->net = get_net(net);
	memset(e->map, 0, PAGE_ALIGN(sizeof(*e->map)));
	e->map->magic = R4_MAGIC;
	e->map->port = id;
	ether_addr_copy(e->map->mac, d->dev_addr);
	e->head = e->tail = 0;
	rc = 0;
out:
	rtnl_unlock();
	return rc;
}
static int lab_close(struct uio_info *info, struct inode *inode)
{
	struct endpoint *e = info->priv;

	rtnl_lock();
	detach();
	put_net(e->net);
	e->net = NULL;
	if (!ep[0].net && !ep[1].net)
		retired = false;
	rtnl_unlock();
	return 0;
}
static int lab_mmap(struct uio_info *info, struct vm_area_struct *vma)
{
	struct endpoint *e = info->priv;

	if (vma->vm_pgoff || !(vma->vm_flags & VM_SHARED) ||
	    vma->vm_end - vma->vm_start != PAGE_ALIGN(sizeof(*e->map)))
		return -EINVAL;
	return remap_vmalloc_range(vma, e->map, 0);
}

static void teardown(int count)
{
	while (count) {
		struct endpoint *e = &ep[--count];
		uio_unregister_device(&e->info);
		vfree(e->map);
	}
	unregister_netdevice_notifier(&notifier);
	root_device_unregister(parent);
}

static int __init lab_init(void)
{
	int i, rc;

	parent = root_device_register("r4_dpdk_lab");
	if (IS_ERR(parent))
		return PTR_ERR(parent);
	rc = register_netdevice_notifier(&notifier);
	if (rc) {
		root_device_unregister(parent);
		return rc;
	}
	for (i = 0; i < 2; i++) {
		struct endpoint *e = &ep[i];

		spin_lock_init(&e->lock);
		e->map = vmalloc_user(PAGE_ALIGN(sizeof(*e->map)));
		if (!e->map) {
			rc = -ENOMEM;
			goto fail;
		}
		e->info.name = i ? "r4-lab1" : "r4-lab0";
		e->info.version = "1";
		e->info.irq = UIO_IRQ_CUSTOM;
		e->info.mem[0].name = "packet-rings";
		e->info.mem[0].size = PAGE_ALIGN(sizeof(*e->map));
		e->info.mem[0].memtype = UIO_MEM_VIRTUAL;
		e->info.mmap = lab_mmap;
		e->info.priv = e;
		e->info.open = lab_open;
		e->info.release = lab_close;
		e->info.irqcontrol = kick;
		rc = uio_register_device(parent, &e->info);
		if (rc) {
			vfree(e->map);
			goto fail;
		}
	}
	smp_store_release(&ready, true);
	return 0;
fail:
	teardown(i);
	return rc;
}

static void __exit lab_exit(void) { teardown(2); }
module_init(lab_init);
module_exit(lab_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Isolated MT7988 Ethernet copy queues for DPDK");
