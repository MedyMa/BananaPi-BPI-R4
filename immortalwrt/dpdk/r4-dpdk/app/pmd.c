// SPDX-License-Identifier: BSD-3-Clause
/* net_r4 uses copied queues. */
#include <errno.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <rte_mbuf.h>
#include <ethdev_driver.h>
#include <bus_vdev_driver.h>
#include <ethdev_vdev.h>
#include "r4.h"
#include "lab.h"

struct r4_port {
    int fd;
    uint16_t port_id;
    struct r4_map *map;
    struct rte_mempool *pool;
    struct rte_ether_addr addr;
    struct rte_eth_stats stats;
};
static int map_port(struct r4_port *p, unsigned id)
{
    char path[96], name[32], want[32];
    unsigned idx;
    snprintf(want, sizeof(want), "r4-lab%u\n", id);
    for (idx = 0; idx < 256; idx++) {
        snprintf(path, sizeof(path), "/sys/class/uio/uio%u/name", idx);
        FILE *fp = fopen(path, "r");
        if (!fp) continue;
        int match = fgets(name, sizeof(name), fp) && !strcmp(name, want);
        fclose(fp);
        if (match) break;
    }
    if (idx == 256) return -ENODEV;
    snprintf(path, sizeof(path), "/dev/uio%u", idx);
    p->fd = open(path, O_RDWR|O_CLOEXEC|O_NOFOLLOW);
    if (p->fd < 0) return -errno;
    p->map = mmap(NULL, sizeof(*p->map), PROT_READ|PROT_WRITE, MAP_SHARED, p->fd, 0);
    if (p->map == MAP_FAILED) return -errno;
    if (p->map->magic != R4_MAGIC || p->map->port != id) return -EPROTO;
    memcpy(p->addr.addr_bytes, p->map->mac, 6);
    return 0;
}
static uint16_t receive(void *arg, struct rte_mbuf **pkts, uint16_t count)
{
    struct r4_port *p = arg;
    struct r4_queue *q = &p->map->rx;
    uint32_t tail = q->tail, head = __atomic_load_n(&q->head, __ATOMIC_ACQUIRE);
    uint16_t n = 0;
    if (head - tail > SLOTS) return 0;
    while (tail != head && n < count) {
        struct r4_slot *s = q->slot + tail % SLOTS;
        unsigned len = s->len;
        if (len < 14 || len > FRAME) { p->stats.ierrors++; tail++; continue; }
        struct rte_mbuf *m = rte_pktmbuf_alloc(p->pool);
        if (!m) { p->stats.rx_nombuf++; break; }
        void *dst = rte_pktmbuf_append(m, len);
        if (!dst) { rte_pktmbuf_free(m); p->stats.ierrors++; tail++; continue; }
        memcpy(dst, s->data, len);
        m->port = p->port_id;
        pkts[n++] = m;
        p->stats.ibytes += len;
        tail++;
    }
    __atomic_store_n(&q->tail, tail, __ATOMIC_RELEASE);
    p->stats.ipackets += n;
    return n;
}
static uint16_t transmit(void *arg, struct rte_mbuf **pkts, uint16_t count)
{
    struct r4_port *p = arg;
    struct r4_queue *q = &p->map->tx;
    uint32_t head = q->head, tail = __atomic_load_n(&q->tail, __ATOMIC_ACQUIRE);
    uint16_t n = 0;
    while (head - tail < SLOTS && n < count) {
        struct rte_mbuf *m = pkts[n];
        struct r4_slot *s = q->slot + head % SLOTS;
        uint32_t len = rte_pktmbuf_pkt_len(m);
        if (len < 14 || len > FRAME) break;
        const void *data = rte_pktmbuf_read(m, 0, len, s->data);
        if (!data) break;
        if (data != s->data) memcpy(s->data, data, len);
        s->len = len;
        p->stats.obytes += len;
        rte_pktmbuf_free(m);
        n++; head++;
    }
    __atomic_store_n(&q->head, head, __ATOMIC_RELEASE);
    p->stats.opackets += n;
    if (p->fd >= 0 && head != tail) {
        int32_t kick = 1;
        if (write(p->fd, &kick, sizeof(kick)) != sizeof(kick)) {
            p->stats.oerrors++;
            __atomic_store_n(&p->map->online, 0, __ATOMIC_RELEASE);
        }
    }
    return n;
}
static int info(struct rte_eth_dev *dev, struct rte_eth_dev_info *i)
{
    (void)dev;
    i->max_mac_addrs = i->max_rx_queues = i->max_tx_queues = 1;
    i->max_rx_pktlen = FRAME;
    i->max_mtu = 1500;
    i->min_rx_bufsize = FRAME;
    return 0;
}
static int setup_rx(struct rte_eth_dev *d, uint16_t i, uint16_t n, unsigned socket,
                    const struct rte_eth_rxconf *conf, struct rte_mempool *pool)
{
    struct r4_port *p = d->data->dev_private;
    (void)n; (void)socket; (void)conf;
    if (i || !pool) return -EINVAL;
    p->pool = pool;
    d->data->rx_queues[i] = p;
    return 0;
}
static int setup_tx(struct rte_eth_dev *d, uint16_t i, uint16_t n, unsigned socket,
                    const struct rte_eth_txconf *conf)
{
    (void)n; (void)socket; (void)conf;
    if (i) return -EINVAL;
    d->data->tx_queues[i] = d->data->dev_private;
    return 0;
}
static int update(struct rte_eth_dev *d, int wait)
{
    struct r4_port *p = d->data->dev_private;
    (void)wait;
    struct rte_eth_link link = { .link_speed = RTE_ETH_SPEED_NUM_UNKNOWN,
        .link_duplex = RTE_ETH_LINK_FULL_DUPLEX,
        .link_status = d->data->dev_started && __atomic_load_n(&p->map->online,__ATOMIC_ACQUIRE) };
    return rte_eth_linkstatus_set(d, &link);
}
static int config(struct rte_eth_dev *d)
{
    return d->data->nb_rx_queues == 1 && d->data->nb_tx_queues == 1 ? 0 : -EINVAL;
}
static int start(struct rte_eth_dev *d)
{
    d->data->rx_queue_state[0] = d->data->tx_queue_state[0] = RTE_ETH_QUEUE_STATE_STARTED;
    return 0;
}
static int stop(struct rte_eth_dev *d)
{
    d->data->rx_queue_state[0] = d->data->tx_queue_state[0] = RTE_ETH_QUEUE_STATE_STOPPED;
    d->data->dev_link.link_status = RTE_ETH_LINK_DOWN;
    return 0;
}
static int stats(struct rte_eth_dev *d, struct rte_eth_stats *s)
{
    struct r4_port *p = d->data->dev_private;
    *s = p->stats;
    s->imissed = __atomic_load_n(&p->map->drops, __ATOMIC_RELAXED);
    return 0;
}
static struct r4_map *maps[2];
static int activate_fd = -1;
static int release(struct rte_eth_dev *d)
{
    struct r4_port *p = d->data->dev_private;
    d->data->mac_addrs = NULL;
    for (unsigned i=0; i<2; i++)
        if (maps[i]==p->map) maps[i]=NULL;
    if (activate_fd==p->fd) activate_fd=-1;
    if (p->map && p->map != MAP_FAILED) munmap(p->map,sizeof(*p->map));
    if (p->fd >= 0) close(p->fd);
    p->map = NULL;
    p->fd = -1;
    return 0;
}
static const struct eth_dev_ops ops = {
    .dev_configure=config, .dev_infos_get=info, .dev_start=start, .dev_stop=stop,
    .dev_close=release, .link_update=update, .stats_get=stats,
    .rx_queue_setup=setup_rx, .tx_queue_setup=setup_tx
};
int lab_activate(void)
{
    int32_t op = 2;
    return write(activate_fd, &op, sizeof(op)) == sizeof(op) ? 0 : -1;
}
struct r4_map *lab_map(unsigned id) { return id < 2 ? maps[id] : NULL; }
static int probe(struct rte_vdev_device *v)
{
    const char *name = rte_vdev_device_name(v);
    int id = !strcmp(name,"net_r40") ? 0 : !strcmp(name,"net_r41") ? 1 : -1;
    if (id < 0 || rte_eal_process_type() != RTE_PROC_PRIMARY) return -EINVAL;
    struct rte_eth_dev *d = rte_eth_vdev_allocate(v,sizeof(struct r4_port));
    if (!d) return -ENOMEM;
    struct r4_port *p = d->data->dev_private;
    p->fd = -1;
    p->port_id = d->data->port_id;
    int rc = map_port(p,id);
    if (!rc) {
        maps[id] = p->map;
        if (id == 1) activate_fd = p->fd;
    }
    if (rc) { release(d); rte_eth_dev_release_port(d); return rc; }
    d->data->mac_addrs = &p->addr;
    d->dev_ops = &ops;
    d->rx_pkt_burst = receive;
    d->tx_pkt_burst = transmit;
    rte_eth_dev_probing_finish(d);
    return 0;
}
static int remove_port(struct rte_vdev_device *v)
{
    struct rte_eth_dev *d = rte_eth_dev_allocated(rte_vdev_device_name(v));
    if (!d) return 0;
    release(d);
    return rte_eth_dev_release_port(d);
}
static struct rte_vdev_driver driver = { .probe=probe, .remove=remove_port };
RTE_PMD_REGISTER_VDEV(net_r4, driver);
