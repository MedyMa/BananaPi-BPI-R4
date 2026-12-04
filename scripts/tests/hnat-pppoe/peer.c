/* SPDX-License-Identifier: GPL-2.0-only */
/* Hold a Linux PPPoE session with deterministic addressing, or observe frames
 * on the shared test trunk. No discovery server, credentials or WAN is needed.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <linux/if_ether.h>
#include <linux/if_packet.h>
#include <linux/if_pppox.h>
#include <linux/ppp-ioctl.h>
#include <linux/ppp_defs.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static void die(const char *what) { perror(what); exit(EXIT_FAILURE); }
static void checked_ioctl(int fd, unsigned long cmd, void *p)
{
	if (ioctl(fd, cmd, p) < 0) die("PPP ioctl");
}
static unsigned number(const char *s, unsigned max)
{
	char *end;
	unsigned long x = strtoul(s, &end, 10);
	if (!*s || *end || x > max) { fprintf(stderr, "invalid number %s\n", s); exit(2); }
	return x;
}
static void mark_ready(const char *path)
{
	int fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0600);
	if (fd < 0 || close(fd) < 0) die(path);
}
static void hold(char **args)
{
	union { struct sockaddr addr; struct sockaddr_pppox pppoe; } peer = {
		.pppoe = { .sa_family = AF_PPPOX, .sa_protocol = PX_PROTO_OE },
	};
	const char *name = args[0], *node = args[5];
	int unit = number(args[1], 32), sid = number(args[2], 65534), channel;
	struct npioctl mode = { .protocol = PPP_IP, .mode = NPMODE_PASS };
	int session, chan, ppp, flags;
	sigset_t set;
	if (!sid || strlen(name) >= sizeof(peer.pppoe.sa_addr.pppoe.dev)) exit(2);
	strcpy(peer.pppoe.sa_addr.pppoe.dev, name);
	peer.pppoe.sa_addr.pppoe.sid = htons(sid);
	if (sscanf(args[3], "%hhx:%hhx:%hhx:%hhx:%hhx:%hhx",
		   &peer.pppoe.sa_addr.pppoe.remote[0], &peer.pppoe.sa_addr.pppoe.remote[1],
		   &peer.pppoe.sa_addr.pppoe.remote[2], &peer.pppoe.sa_addr.pppoe.remote[3],
		   &peer.pppoe.sa_addr.pppoe.remote[4], &peer.pppoe.sa_addr.pppoe.remote[5]) != ETH_ALEN) exit(2);
	session = socket(AF_PPPOX, SOCK_STREAM, PX_PROTO_OE);
	if (session < 0 || connect(session, &peer.addr, sizeof(peer.pppoe)) < 0) die(name);
	checked_ioctl(session, PPPIOCGCHAN, &channel);
	chan = open(node, O_RDWR); ppp = open(node, O_RDWR);
	if (chan < 0 || ppp < 0) die(node);
	checked_ioctl(chan, PPPIOCATTCHAN, &channel);
	checked_ioctl(ppp, PPPIOCNEWUNIT, &unit);
	checked_ioctl(chan, PPPIOCCONNECT, &unit);
	checked_ioctl(ppp, PPPIOCGFLAGS, &flags);
	flags |= SC_ENABLE_IP;
	checked_ioctl(ppp, PPPIOCSFLAGS, &flags);
	checked_ioctl(ppp, PPPIOCSNPMODE, &mode);
	mode.protocol = PPP_IPV6;
	checked_ioctl(ppp, PPPIOCSNPMODE, &mode);
	sigemptyset(&set); sigaddset(&set, SIGUSR1); sigaddset(&set, SIGUSR2);
	if (sigprocmask(SIG_BLOCK, &set, NULL) < 0) die("sigprocmask");
	mark_ready(args[4]);
	/* USR1 detaches and USR2 reconnects the channel to the same live PPP
	 * unit, retaining lower device, wire SID, peer MAC and interface index.
	 */
	for (;;) {
		int sig;

		if (sigwait(&set, &sig)) die("sigwait");
		if (sig == SIGUSR1)
			checked_ioctl(chan, PPPIOCDISCONN, NULL);
		else
			checked_ioctl(chan, PPPIOCCONNECT, &unit);
		char complete[256];
		if (snprintf(complete, sizeof(complete), "%s.%s", args[4],
			     sig == SIGUSR1 ? "detached" : "reconnected") >= (int)sizeof(complete)) exit(2);
		mark_ready(complete);
	}
}

static unsigned be16(const unsigned char *p) { return ((unsigned)p[0] << 8) | p[1]; }

static unsigned endpoint(const unsigned char *address, unsigned family)
{
	if (family == 0)
		return address[0] == 198 && address[1] == 18 && address[3] == 2 ? address[2] : 0;
	if (address[0] != 0xfd || address[15] != 2 ||
	    memcmp(address + 2, (const unsigned char[13]){0}, 13))
		return 0;
	return address[1];
}

static void observe(const char *name, const char *ready)
{
	struct sockaddr_ll addr = { .sll_family = AF_PACKET, .sll_protocol = htons(ETH_P_ALL) };
	unsigned seen = 0;
	int fd = socket(AF_PACKET, SOCK_RAW, htons(ETH_P_ALL)), on = 1;
	addr.sll_ifindex = if_nametoindex(name);
	if (fd < 0 || !addr.sll_ifindex || bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
	    setsockopt(fd, SOL_PACKET, PACKET_AUXDATA, &on, sizeof(on)) < 0) die("capture");
	mark_ready(ready);
	time_t end = time(NULL) + 60;
	while (seen != 0xff && time(NULL) < end) {
		struct pollfd pfd = { .fd = fd, .events = POLLIN };
		unsigned char bytes[2048];
		union { struct cmsghdr align; char data[CMSG_SPACE(sizeof(struct tpacket_auxdata))]; } ctrl;
		struct iovec iov = { .iov_base = bytes, .iov_len = sizeof(bytes) };
		struct msghdr msg = { .msg_iov = &iov, .msg_iovlen = 1,
				      .msg_control = ctrl.data, .msg_controllen = sizeof(ctrl.data) };
		unsigned proto, tpids[3], vids[3], tags = 0, line, family, dir;
		size_t off = ETH_HLEN;
		ssize_t len;
		if (poll(&pfd, 1, 1000) <= 0) continue;
		len = recvmsg(fd, &msg, 0);
		if (len < ETH_HLEN) continue;
		proto = be16(bytes + 12);
		for (struct cmsghdr *c = CMSG_FIRSTHDR(&msg); c; c = CMSG_NXTHDR(&msg, c)) {
			if (c->cmsg_level != SOL_PACKET || c->cmsg_type != PACKET_AUXDATA) continue;
			struct tpacket_auxdata *aux = (void *)CMSG_DATA(c);
			if (aux->tp_status & TP_STATUS_VLAN_VALID) {
				tpids[tags] = (aux->tp_status & TP_STATUS_VLAN_TPID_VALID) ? aux->tp_vlan_tpid : ETH_P_8021Q;
				vids[tags++] = aux->tp_vlan_tci & 0xfff;
			}
		}
		while ((proto == ETH_P_8021Q || proto == ETH_P_8021AD) && tags < 3 && off + 4 <= (size_t)len) {
			tpids[tags] = proto; vids[tags++] = be16(bytes + off) & 0xfff;
			proto = be16(bytes + off + 2); off += 4;
		}
		if (proto != ETH_P_PPP_SES || off + 8 > (size_t)len || bytes[off] != 0x11 ||
		    bytes[off+1] || be16(bytes+off+2) != 31) continue;
		unsigned ppp_proto = be16(bytes+off+6);
		off += 8;
		const unsigned char *ip = bytes + off;
		unsigned source, dest;

		if (ppp_proto == PPP_IP && off + 20 <= (size_t)len && ip[9] == IPPROTO_ICMP) {
			family = 0;
			source = endpoint(ip + 12, family);
			dest = endpoint(ip + 16, family);
		} else if (ppp_proto == PPP_IPV6 && off + 40 <= (size_t)len && ip[6] == IPPROTO_ICMPV6) {
			family = 1;
			source = endpoint(ip + 8, family);
			dest = endpoint(ip + 24, family);
		} else {
			continue;
		}
		if (source == 10 && (dest == 20 || dest == 21)) {
			line = dest;
			dir = 0;
		} else if (dest == 10 && (source == 20 || source == 21)) {
			line = source;
			dir = 1;
		} else {
			continue;
		}
		if ((line == 20 && !(tags == 1 && tpids[0] == ETH_P_8021Q && vids[0] == 20)) ||
		    (line == 21 && !(tags == 2 && tpids[0] == ETH_P_8021AD && vids[0] == 100 &&
				     tpids[1] == ETH_P_8021Q && vids[1] == 20))) {
			fprintf(stderr, "incorrect tag stack on PPP line %u\n", line); exit(1);
		}
		seen |= 1U << ((line - 20) * 4 + family * 2 + dir);
	}
	if (seen != 0xff) { fprintf(stderr, "incomplete PPPoE wire coverage: 0x%02x\n", seen); exit(1); }
	puts("PASS wire TPID/VID and SID for both directions of IPv4/IPv6 on both PPP sessions");
}

int main(int argc, char **argv)
{
	if (argc == 8 && strcmp(argv[1], "hold") == 0) hold(argv + 2);
	else if (argc == 4 && strcmp(argv[1], "observe") == 0) observe(argv[2], argv[3]);
	else return 2;
	return 0;
}
