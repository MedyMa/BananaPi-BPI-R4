// SPDX-License-Identifier: BSD-3-Clause
#include <errno.h>
#include <fcntl.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <rte_eal.h>
#include <rte_cycles.h>
#include <rte_ethdev.h>
#include <rte_pause.h>
#include "r4.h"
#include "lab.h"
#include <net/if.h>
#include <sys/resource.h>
#include <stdlib.h>
#include <sched.h>

static volatile sig_atomic_t quit;
static void done(int sig) { (void)sig; quit = 1; }
static const char *names[] = {"net_r40","net_r41"};
static uint16_t ports[2];
static int transfer(unsigned dir)
{
    struct rte_mbuf *pkts[32];
    uint16_t n = rte_eth_rx_burst(ports[dir],0,pkts,RTE_DIM(pkts));
    if (!n) return 0;
    uint16_t sent = rte_eth_tx_burst(ports[1-dir],0,pkts,n);
    for (unsigned i=sent; i<n; i++) rte_pktmbuf_free(pkts[i]);
    if (n != sent) return -1;
    return sent;
}
/* One source per sample. No packet data leaves this process. */
static int monitor(const char *iface, unsigned index)
{
    struct rte_mbuf *pkts[32];
    uint64_t start=rte_get_timer_cycles(), hz=rte_get_timer_hz();
    uint64_t until=start+hz*2;
    unsigned long long count=0, bytes=0;
    unsigned long long ipv4=0, ipv6=0, arp=0, tagged=0;
    while (!quit && count<65536 && rte_get_timer_cycles()<until) {
        uint16_t n=rte_eth_rx_burst(ports[0],0,pkts,RTE_MIN(65536ULL-count,32ULL));
        for (unsigned i=0;i<n;i++) {
            count++;
            bytes+=rte_pktmbuf_pkt_len(pkts[i]);
            uint8_t tmp[22];
            unsigned len = RTE_MIN((unsigned)sizeof(tmp),rte_pktmbuf_pkt_len(pkts[i]));
            const uint8_t *h = rte_pktmbuf_read(pkts[i], 0, len, tmp);
            if (h && len >= 14) {
                unsigned at=12, type=(h[at]<<8)|h[at+1];
                if (type==0x8100 || type==0x88a8) tagged++;
                while ((type==0x8100 || type==0x88a8) && at+6<=len) {
                    at+=4;
                    type=(h[at]<<8)|h[at+1];
                }
                ipv4+=type==0x0800;
                ipv6+=type==0x86dd;
                arp+=type==0x0806;
            }
            rte_pktmbuf_free(pkts[i]);
        }
        if (!n) usleep(100);
    }
    if (quit || if_nametoindex(iface)!=index) return 1;
    printf("{\"duration_ms\":%llu,\"limited\":%s,\"frames\":%llu,\"bytes\":%llu,\"ipv4\":%llu,\"ipv6\":%llu,"
           "\"arp\":%llu,\"tagged\":%llu}\n",(unsigned long long)((rte_get_timer_cycles()-start)*1000/hz),
           count>=65536?"true":"false",count,bytes,ipv4,ipv6,arp,tagged);
    return 0;
}
static int conflict(void)
{
    const char *paths[] = { "/sys/module/mtkhnat", "/sys/module/mtk_hnat",
        "/sys/module/warp", "/sys/module/mtk_warp", "/sys/module/whnat",
        "/sys/module/npu", "/sys/module/mtk_npu", "/dev/npu-dpdk",
        "/sys/module/mt_wifi", "/sys/module/mt_wifi7" };
    if (access("/sys/module", R_OK | X_OK)) return 1;
    for (unsigned i=0; i<RTE_DIM(paths); i++)
        if (!access(paths[i],F_OK) || errno!=ENOENT) return 1;
    return 0;
}

static int forward(void)
{
    if (!lab_map(0) || !lab_map(1) || lab_activate()) return 1;
    uint64_t check=0;
    while (!quit) {
        for (unsigned i=0;i<2;i++)
            if (!__atomic_load_n(&lab_map(i)->online,__ATOMIC_ACQUIRE)) return 1;
        uint64_t now=rte_get_timer_cycles();
        if (now>=check) {
            if (conflict()) return 1;
            check=now+rte_get_timer_hz()/4;
        }
        int a=transfer(0), b=transfer(1);
        if (a<0 || b<0) return 1;
        if (!(a+b)) rte_pause();
    }
    return 0;
}

int main(int argc, char **argv)
{
    if (argc>=2 && !strcmp(argv[1],"npu")) return filter_cmd(argc-2,argv+2);
    int mirror=argc==3 && !strcmp(argv[1],"mirror");
    const char *iface=mirror ? argv[2] : NULL;
    unsigned index=0;
    char source[64];
    if (mirror) {
        const char allowed[]="abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-";
        if (!*iface || strlen(iface)>=IF_NAMESIZE || strspn(iface,allowed)!=strlen(iface) ||
            !strcmp(iface,"lo") || !(index=if_nametoindex(iface))) return 2;
        struct rlimit limit={0,0};
        if (setrlimit(RLIMIT_CORE,&limit) || prctl(PR_SET_PDEATHSIG,SIGTERM) || getppid()==1)
            return 1;
        if (setpriority(PRIO_PROCESS,0,10)) return 1;
        snprintf(source,sizeof(source),"--vdev=net_af_packet0,iface=%s",iface);
        names[0]="net_af_packet0";
    } else if (argc!=2 || strcmp(argv[1],"forward-lab") || conflict()) {
        return 2;
    }
    signal(SIGINT,done); signal(SIGTERM,done);
    int cpu=sched_getcpu();
    if (cpu<0 || cpu>=RTE_MAX_LCORE) return 1;
    char core[16];
    snprintf(core,sizeof(core),"%d",cpu);
    const char *opts[] = {"dpdk-r4","-l",core,"--no-pci","--no-huge","--no-shconf",
        "--no-telemetry","-m","32","--log-level=warning",
        mirror?source:"--vdev=net_r40",mirror?NULL:"--vdev=net_r41",NULL};
    char buf[RTE_DIM(opts)][64], *args[RTE_DIM(opts)]={0};
    for (unsigned i=0; opts[i]; i++) {
        snprintf(buf[i],sizeof(buf[i]),"%s",opts[i]);
        args[i]=buf[i];
    }
    if (rte_eal_init(RTE_DIM(args)-1-mirror,args)<0) return 1;
    int result=1;
    unsigned started=0;
    struct rte_mempool *pool=rte_pktmbuf_pool_create("r4pool",1023,0,0,RTE_MBUF_DEFAULT_BUF_SIZE,SOCKET_ID_ANY);
    if (!pool) goto out;
    for (unsigned i=0;i<(mirror?1u:2u);i++) {
        struct rte_eth_conf conf={0};
        if (rte_eth_dev_get_port_by_name(names[i],&ports[i]) ||
            rte_eth_dev_configure(ports[i],1,1,&conf) ||
            rte_eth_rx_queue_setup(ports[i],0,SLOTS,SOCKET_ID_ANY,NULL,pool) ||
            rte_eth_tx_queue_setup(ports[i],0,SLOTS,SOCKET_ID_ANY,NULL) ||
            rte_eth_dev_start(ports[i])) goto out;
        started++;
    }
    result=mirror ? monitor(iface,index) : forward();

out:
    while (started) rte_eth_dev_stop(ports[--started]);
    uint16_t id;
    RTE_ETH_FOREACH_DEV(id) rte_eth_dev_close(id);
    if (pool) rte_mempool_free(pool);
    if (rte_eal_cleanup()) return 1;
    return result;
}
