// SPDX-License-Identifier: BSD-3-Clause
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdbool.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include "lab.h"
/* Mirror the fixed-width subset of npu-dpdk/{ioctl,mac-filter}.h. */
struct mac { uint8_t addr[6]; uint16_t flags; } __attribute__((aligned(4)));
struct entry { struct mac mac; uint32_t index; };
struct cmd {
    uint32_t type;
    union {
        struct entry entry;
        struct { uint32_t kind; uint8_t id, enable; } config;
        struct { uint32_t kind; union { struct entry entry; bool available; }; } query;
    };
};
_Static_assert(sizeof(struct cmd)==20, "NPU ABI");
#define INSERT _IOW('N',0,struct cmd)
#define DELETE _IOW('N',1,struct cmd)
#define CONFIG _IOW('N',2,struct cmd)
#define QUERY _IOWR('N',4,struct cmd)

static int parse_mac(const char *s, struct mac *m)
{
    if (strlen(s)!=17) return -1;
    for (unsigned i=0;i<6;i++) {
        const char *p = s+3*i;
        if (strspn(p,"0123456789abcdefABCDEF")!=2 || (i<5 && p[2]!=':')) return -1;
        m->addr[i] = strtoul(p,NULL,16);
    }
    return !memcmp(m->addr,"\0\0\0\0\0\0",6) ? -1 : 0;
}
static int handle(int fd,int argc,char **argv)
{
    struct cmd c={0};
    struct mac m={0};
    if (argc==1 && !strcmp(argv[0],"available")) {
        c.query.kind=1;
        if (ioctl(fd,QUERY,&c)) return -1;
        puts(c.query.available?"available":"full");
        return 0;
    }
    if (argc==2 && !strcmp(argv[0],"lookup")) {
        if (parse_mac(argv[1],&c.query.entry.mac)) return 2;
        if (ioctl(fd,QUERY,&c)) return -1;
        printf("index=%u mask=0x%04x\n",c.query.entry.index,c.query.entry.mac.flags);
        return 0;
    }
    if (argc!=3 || !argv[2][0] || strlen(argv[2])>2 ||
        strspn(argv[2],"0123456789")!=strlen(argv[2])) return 2;
    unsigned port=strtoul(argv[2],NULL,10);
    if (port>10) return 2;
    if (!strcmp(argv[0],"port")) {
        if (strcmp(argv[1],"on") && strcmp(argv[1],"off")) return 2;
        c.config.id=port;
        c.config.enable=!strcmp(argv[1],"on");
        return ioctl(fd,CONFIG,&c);
    }
    bool add=!strcmp(argv[0],"add");
    if ((!add && strcmp(argv[0],"del")) || parse_mac(argv[1],&m)) return 2;
    m.flags=1u<<port;
    c.entry.mac=m;
    if (ioctl(fd,add?INSERT:DELETE,&c)) return -1;
    memset(&c,0,sizeof(c));
    memcpy(c.query.entry.mac.addr,m.addr,6);
    if (ioctl(fd,QUERY,&c)) return (!add && errno==ENOENT)?0:-1;
    if (!!(c.query.entry.mac.flags&m.flags)!=add) { errno=EIO; return -1; }
    return 0;
}
int filter_cmd(int argc,char **argv)
{
    int fd=open("/dev/npu-dpdk",O_RDWR|O_CLOEXEC|O_NOFOLLOW);
    if (fd<0) { perror("NPU DPDK"); return 1; }
    int rc=handle(fd,argc,argv);
    if (rc<0) perror("NPU MAC filter");
    if (rc==2) fprintf(stderr,"npu available | lookup MAC | add/del MAC PORT | port on/off PORT\n");
    close(fd);
    return rc<0?1:rc;
}
