/* SPDX-License-Identifier: GPL-2.0-only */
/* Only MMIO, kernel containers and device lookups are modeled here. */
#include <arpa/inet.h>
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint64_t u64;
typedef uint32_t u32;
typedef uint16_t u16, __be16;
typedef uint8_t u8;
#define ETH_P_8021Q 0x8100
#define ETH_P_8021AD 0x88a8
#define VLAN_VID_MASK 0xfff
#define ARPHRD_PPP 512
#define HNAT_PPPOE_DETACHED UINT64_MAX
#define READ_ONCE(x) (x)
#define ARRAY_SIZE(x) (sizeof(x) / sizeof((x)[0]))
#define BIT(n) (1U << (n))
#define CONFIG_NF_HNAT_PACKET_ACCOUNTING 1
#define SC_MULTILINK 1
#define atomic64_set(p, value) (*(p) = (value))
#define atomic64_read(p) (*(p))
#define atomic64_inc_return(p) (++*(p))
#define ETH_ALEN 6
enum { BIND = 2, INVALID = 0, NETREG_REGISTERED = 1, DEV_PATH_ETHERNET = 0 };
enum { BR_FDB_LOCAL = 0, BR_STATE_FORWARDING = 3, BRIDGE_VLAN_INFO_UNTAGGED = 4 };
static u64 pppoe_generation;

struct flow_offload_vlan_stack {
	struct { __be16 proto; u16 tci; } tag[2];
	u8 count;
};
struct net_device;
struct flow_offload_hw_path {
	struct net_device *dev, *bridge_port;
	struct flow_offload_vlan_stack vlans;
	int flags;
	u8 eth_dest[ETH_ALEN];
};
struct rtnl_link_stats64 { u64 rx_bytes, rx_packets, tx_bytes, tx_packets; };
struct net_device_ops {
	int (*ndo_flow_offload_check)(struct flow_offload_hw_path *);
	void (*ndo_flow_offload_stats64_add)(struct net_device *, const struct rtnl_link_stats64 *);
};
struct net_device {
	struct net_device *master;
	const struct net_device_ops *netdev_ops;
	struct rtnl_link_stats64 stats;
	u64 hnat_pppoe_cookie;
	int type, reg_state;
	bool running;
	void *priv;
};
struct channel { struct channel *next; u16 pppoe_sid; };
struct ppp { struct net_device *dev; struct channel *channels; int flags, n_channels; };
#define list_for_each_entry(pos, head, member) for (pos = *(head); pos; pos = pos->next)

struct sk_buff { struct net_device *dev; int skb_iif; };
#define netif_running(dev) ((dev)->running)
#define dev_net(dev) (dev)
#define rcu_read_lock() ((void)0)
#define rcu_read_unlock() ((void)0)
static struct net_device *incoming;
static struct net_device *dev_get_by_index_rcu(struct net_device *dev, int index)
{
	assert(dev && index > 0);
	return incoming;
}
struct net_bridge_port { struct net_device *dev; int state; };
struct net_bridge_fdb_entry { struct net_bridge_port *dst; unsigned long flags; };
struct net_bridge { struct net_bridge_fdb_entry fdb[2]; u16 tpid, vids[2]; };
struct bridge_vlan_info { int flags; };
#define netdev_priv(dev) ((dev)->priv)
#define br_vlan_enabled(dev) (netdev_priv(dev) != NULL)
#define netif_is_bridge_master(dev) br_vlan_enabled(dev)
#define netdev_master_upper_dev_get_rcu(dev) ((dev)->master)
#define ether_addr_copy(dst, src) memcpy(dst, src, ETH_ALEN)
#define test_bit(n, v) (*(v) & BIT(n))
static int br_vlan_get_proto(struct net_device *dev, u16 *proto)
{
	*proto = ((struct net_bridge *)dev->priv)->tpid;
	return 0;
}
static struct net_bridge_fdb_entry *br_fdb_find_rcu(struct net_bridge *br, u8 *dest, u16 vid)
{
	if (dest[0] != 2)
		return NULL;
	for (unsigned i = 0; i < ARRAY_SIZE(br->vids); i++)
		if (vid == br->vids[i])
			return &br->fdb[i];
	return NULL;
}
static int br_vlan_get_info_rcu(struct net_device *dev, u16 vid, struct bridge_vlan_info *info)
{
	struct net_bridge *br = dev->master->priv;
	for (unsigned i = 0; i < ARRAY_SIZE(br->vids); i++)
		if (br->vids[i] == vid && br->fdb[i].dst->dev == dev) {
			info->flags = 0;
			return 0;
		}
	return -ENOENT;
}

struct foe_entry {
	struct { u8 state, time_stamp, vlan_layer, vpm, psn; } bfib1;
	struct { u32 act_dp; } ipv4_hnapt, ipv6_5t_route;
	u16 v1, v2, etype;
	bool ipv4;
};
#define IS_IPV4_GRP(e) ((e)->ipv4)
#define UDF_PINGPONG_IFIDX 0xff
#define dma_wmb() ((void)0)
#define readl(p) (*(u32 *)(p))
static bool eth_type_vlan(__be16 type) { return type == htons(ETH_P_8021Q) || type == htons(ETH_P_8021AD); }
static bool hnat_vlan_fields(struct foe_entry *e, u16 **a, u16 **b, u16 **proto)
{
	*a = &e->v1; *b = &e->v2; *proto = &e->etype;
	return true;
}
struct hnat_owner {
	bool prefill;
	struct net_device *rx_dev, *tx_dev;
	u64 rx_cookie, tx_cookie;
	struct foe_entry identity;
};
struct hnat_slot { struct hnat_owner *owner; u64 generation; bool prepared; };
struct hnat_accounting { u64 bytes, packets; };
struct hnat_account_ppe { int lock; struct hnat_slot slots[4]; u64 pppoe_retired, pppoe_unknown, unknown_loss; };
struct hnat_flow_entry;
struct hlist_node { struct hnat_flow_entry *item; };
struct hlist_head { struct hlist_node *first; };
struct hnat_flow_entry { struct hlist_node list, *next; struct hlist_head *head; u32 hash; };
struct mtk_hnat {
	struct { struct hnat_account_ppe ppe[1]; } *account;
	struct foe_entry foe_table_cpu[1][4];
	struct hlist_head *foe_flow[1];
	int entry_lock, flow_entry_lock;
	char *fe_base;
};
#define spin_lock_bh(p) assert(++*(p) == 1)
#define spin_unlock_bh(p) assert(--*(p) == 0)
#define lockdep_assert_held(p) assert(*(p) == 1)
#define hlist_for_each_entry_safe(pos, tmp, head, member) \
	for (struct hlist_node *node = (head)->first; node && ((pos = node->item), (tmp = pos->next), 1); node = tmp)
static void hnat_flow_entry_delete(struct hnat_flow_entry *flow)
{
	struct hlist_node **at = &flow->head->first;
	while (*at != &flow->list) { assert(*at); at = &(*at)->item->next; }
	*at = flow->next;
}
static unsigned final_read[4];
static void drain_final_locked(struct mtk_hnat *h, u32 ppe, u32 slot)
{
	assert(h->account->ppe[ppe].lock);
	if (h->account->ppe[ppe].slots[slot].owner && h->foe_table_cpu[ppe][slot].bfib1.state == BIND)
		final_read[slot]++;
}
static void retire_locked(struct hnat_account_ppe *p, struct hnat_slot *s)
{
	assert(p->lock);
	s->prepared = false;
	s->owner = NULL;
}

#include "production.h"

static void add_stats(struct net_device *dev, const struct rtnl_link_stats64 *s)
{
	dev->stats.rx_bytes += s->rx_bytes; dev->stats.rx_packets += s->rx_packets;
	dev->stats.tx_bytes += s->tx_bytes; dev->stats.tx_packets += s->tx_packets;
}
static void attachments(void)
{
	struct channel eth = { .pppoe_sid = 31 }, other = {};
	struct net_device dev = { .type = ARPHRD_PPP };
	struct ppp ppp = { .dev = &dev, .channels = &other, .n_channels = 1 };
	u64 old;

	assert(!ppp_update_offload_session(&ppp) && !dev.hnat_pppoe_cookie);
	other.next = &eth;
	ppp.n_channels = 2;
	assert(!ppp_update_offload_session(&ppp) && dev.hnat_pppoe_cookie == HNAT_PPPOE_DETACHED);
	ppp.channels = &eth;
	ppp.n_channels = 1;
	assert(ppp_update_offload_session(&ppp) == HNAT_PPPOE_DETACHED);
	old = dev.hnat_pppoe_cookie;
	assert(hnat_pppoe_active(old) && (u16)old == 31);
	ppp.flags = SC_MULTILINK;
	assert(ppp_update_offload_session(&ppp) == old && dev.hnat_pppoe_cookie == HNAT_PPPOE_DETACHED);
	ppp.flags = 0;
	assert(ppp_update_offload_session(&ppp) == HNAT_PPPOE_DETACHED && dev.hnat_pppoe_cookie != old);
	old = dev.hnat_pppoe_cookie;
	ppp.n_channels = 0;
	ppp.channels = NULL;
	assert(ppp_update_offload_session(&ppp) == old && dev.hnat_pppoe_cookie == HNAT_PPPOE_DETACHED);
	puts("PASS mixed channels, multilink, detach and single-session eligibility");
}

static void sessions(void)
{
	const struct net_device_ops ops = { .ndo_flow_offload_stats64_add = add_stats };
	struct net_device a = { .type = ARPHRD_PPP, .running = true, .reg_state = NETREG_REGISTERED, .netdev_ops = &ops };
	struct net_device b = a, lan = { .running = true, .reg_state = NETREG_REGISTERED, .netdev_ops = &ops };
	u64 old = hnat_pppoe_new_cookie(31), other = hnat_pppoe_new_cookie(31), next = hnat_pppoe_new_cookie(31);
	struct hnat_owner down = { .rx_dev = &a, .rx_cookie = old }, up = { .tx_dev = &b, .tx_cookie = other };
	struct hnat_owner pending = { .prefill = true, .rx_dev = &a, .rx_cookie = old };
	struct sk_buff skb = { .dev = &lan, .skb_iif = 1 };
	struct hnat_accounting delta = { .bytes = 8192, .packets = 8 };
	struct hlist_head bucket = {};
	struct hnat_flow_entry shadow = { .hash = 2, .head = &bucket };
	struct mtk_hnat h = { .foe_flow = { &bucket } };
	typeof(*h.account) ctx = {};
	struct hnat_slot *slots = ctx.ppe[0].slots;

	assert((u16)old == (u16)other && old != other && old != next);
	a.hnat_pppoe_cookie = old; b.hnat_pppoe_cookie = other;
	incoming = &a;
	assert(pppoe_can_publish(&down, &skb, &lan, old, 0));
	assert(pppoe_can_publish(&up, &skb, &b, 0, other));
	assert(!pppoe_can_publish(&down, &skb, &lan, 0, 0));
	assert(!pppoe_can_publish(NULL, &skb, &lan, 0, 0));
	owner_update_vifs(&down, &delta); owner_update_vifs(&up, &delta);
	assert(a.stats.rx_bytes == 8192 && b.stats.tx_packets == 8 && !a.stats.tx_bytes && !b.stats.rx_bytes);
	a.hnat_pppoe_cookie = next;
	assert(!pppoe_owner_current(&down) && !pppoe_can_publish(&down, &skb, &lan, old, 0));
	owner_update_vifs(&down, &delta);
	assert(a.stats.rx_bytes == 8192);
	h.account = &ctx; slots[0].owner = &down; slots[1].owner = &up; slots[2].owner = &pending;
	h.foe_table_cpu[0][0].bfib1.state = h.foe_table_cpu[0][1].bfib1.state = BIND;
	slots[2].prepared = true; shadow.list.item = &shadow; bucket.first = &shadow.list;
	for (u32 i = 0; i < 3; i++) pppoe_retire_slot(&h, 0, i, old);
	assert(h.foe_table_cpu[0][0].bfib1.state == INVALID && final_read[0] == 1);
	assert(h.foe_table_cpu[0][1].bfib1.state == BIND && slots[1].owner == &up && !slots[1].generation);
	assert(!slots[2].prepared && !bucket.first && slots[2].generation == 1);
	down.rx_cookie = next; slots[0].owner = &down; h.foe_table_cpu[0][0].bfib1.state = BIND;
	assert(!pppoe_retire_slot(&h, 0, 0, old) && final_read[0] == 1);
	h.foe_table_cpu[0][3].bfib1.state = BIND;
	assert(pppoe_retire_slot(&h, 0, 3, old) && ctx.ppe[0].pppoe_unknown == 1);
	b.running = false; assert(!pppoe_owner_current(&up));
	assert(ctx.ppe[0].pppoe_retired == 3 && !h.entry_lock && !h.flow_entry_lock && !ctx.ppe[0].lock);
	puts("PASS independent sessions, delayed teardown, slot reuse, prefill, unowned fallback and RX/TX accounting");
}

static void vlan_paths(void)
{
	const struct net_device_ops bridge_ops = { .ndo_flow_offload_check = br_flow_offload_check }, port_ops = {};
	struct net_bridge br = { .vids = {10, 20}, .tpid = ETH_P_8021Q };
	struct net_device bridge = { .priv = &br, .netdev_ops = &bridge_ops };
	struct net_device lan = { .master = &bridge, .netdev_ops = &port_ops }, wan = lan;
	struct net_bridge_port left = { &lan, BR_STATE_FORWARDING }, right = { &wan, BR_STATE_FORWARDING };
	struct flow_offload_vlan_stack tags = {};
	const u8 peer[6] = {2,1,2,3,4,5};
	struct foe_entry entry = {};

	br.fdb[0].dst = &left; br.fdb[1].dst = &right;
	assert(hnat_append_vlan(&tags, htons(ETH_P_8021Q), 20));
	assert(hnat_bridge_egress(&wan, peer, &tags) && !hnat_bridge_egress(&lan, peer, &tags));
	tags.tag[0].tci = 10;
	assert(hnat_bridge_egress(&lan, peer, &tags) && !hnat_bridge_egress(&wan, peer, &tags));
	tags.count = 0; br.vids[1] = 100; br.tpid = ETH_P_8021AD;
	assert(hnat_append_vlan(&tags, htons(ETH_P_8021AD), 100));
	assert(hnat_append_vlan(&tags, htons(ETH_P_8021Q), 20));
	assert(hnat_bridge_egress(&wan, peer, &tags) && !hnat_bridge_egress(&lan, peer, &tags));
	for (unsigned family = 0; family < 2; family++) {
		entry.ipv4 = family == 0;
		assert(hnat_fill_vlans(&entry, &tags));
		assert(entry.etype == ETH_P_8021AD && entry.v1 == 100 && entry.v2 == 20 && entry.bfib1.vlan_layer == 2);
	}
	assert(!hnat_append_vlan(&tags, htons(ETH_P_8021Q), 30));
	tags.tag[1].proto = htons(ETH_P_8021AD);
	assert(!hnat_fill_vlans(&entry, &tags));
	tags.count = 0;
	assert(!hnat_append_vlan(&tags, htons(ETH_P_8021Q), 4095));
	right.state = 0;
	assert(hnat_append_vlan(&tags, htons(ETH_P_8021AD), 100));
	assert(!hnat_bridge_egress(&wan, peer, &tags));
	puts("PASS same-trunk VLAN/FDB selection, QinQ tag order and unsupported combinations");
}

int main(void)
{
	attachments();
	sessions();
	vlan_paths();
	return 0;
}
