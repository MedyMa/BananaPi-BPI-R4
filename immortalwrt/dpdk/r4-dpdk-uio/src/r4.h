/* SPDX-License-Identifier: BSD-3-Clause OR GPL-2.0-only */
#ifndef R4_LAB_H
#define R4_LAB_H
#include <linux/types.h>
#define R4_MAGIC 0x52345501U
#define SLOTS 128U
#define FRAME 1522U
struct r4_slot {
    __u16 len;
    __u8 data[FRAME];
};
struct r4_queue {
    __u32 head __attribute__((aligned(64)));
    __u32 tail __attribute__((aligned(64)));
    struct r4_slot slot[SLOTS];
};
struct r4_map {
    __u32 magic, port, online, drops;
    __u8 mac[6];
    struct r4_queue rx, tx;
};
#endif
