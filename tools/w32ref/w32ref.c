/*
 * z486 for MEGA65: a reference model of the Tseng ET4000/W32i's (rev B) memory-mapped registers,
 * MMU apertures and accelerator (ACL), and a random test generator for CORE/sv/w32/w32_acl.sv
 * (CORE/sim/run_w32_acl.sh).
 *
 * The model is 86Box's, src/video/vid_et4000w32.c (et4000w32p_mmu_write / _mmu_read,
 * et4000w32p_accel_write_fifo, et4000w32p_accel_write_mmu, et4000w32_blit_start, et4000w32_blit,
 * et4000w32_incx/decx/incy/decy), the paths a W32i (rev < ET4000W32P_REVB) takes, transcribed
 * with its structure and names kept. Authors of that file: Sarah Walker, Miran Grca and the
 * 86Box team; it is GPL-2.0-or-later, and so is this file (z486MEGA65 is GPL-3.0-or-later, which
 * this file is compatible with). Changes: no svga_t (a 2 MB video memory array), only the W32i
 * paths, ROPMIX replaced by the ROP3 formula it equals (bit = rop[P*4 + S*2 + D], checked for all
 * 256 codes against 86Box's table), and the test generator below.
 *
 *   w32ref SEED N OPS.txt EXPECT.hex     N random tests; OPS.txt drives the bench, EXPECT.hex
 *                                        holds the bytes the tests changed (@address value)
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define VRAM_SIZE 0x200000u
#define VRAM_MASK 0x1fffffu

#define ACL_WRST 1
#define ACL_RDST 2
#define ACL_XYST 4
#define ACL_SSO  8

static uint8_t vram[VRAM_SIZE];

typedef struct {
    struct {
        struct {
            uint8_t vbus, pixel_depth, xy_dir, pattern_wrap,
                source_wrap, ctrl_routing, ctrl_reload, rop_fg,
                rop_bg;

            uint16_t pattern_off, source_off, dest_off, mix_off,
                count_x, count_y, pos_x, pos_y,
                error, dmin, dmaj;

            uint32_t pattern_addr, source_addr, dest_addr, mix_addr;
        } queued, internal;

        uint8_t  suspend_terminate, osr;
        uint8_t  status;
        uint16_t x_count, y_count;
        uint16_t cpu_x_cnt, cpu_x_cnt_back, cpu_y_cnt;

        int pattern_x, source_x, pattern_x_back, source_x_back,
            pattern_y, source_y, cpu_dat_pos, pix_pos,
            cpu_input_num, fifo_queue;
        int mmu_start;

        uint32_t pattern_addr, source_addr, dest_addr, mix_addr,
            pattern_back, source_back, dest_back, mix_back,
            cpu_input;

        uint64_t cpu_dat;
    } acl;

    struct {
        uint32_t base[3];
        uint8_t  ctrl;
    } mmu;

    int bank;
} et4000w32p_t;

static int et4000w32_vbus[4] = { 1, 2, 4, 4 };

static int et4000w32_max_x[8]  = { 0, 0, 4, 8, 0x10, 0x20, 0x40, 0x70000000 };
static int et4000w32_wrap_x[8] = { 0, 0, 3, 7, 0x0f, 0x1f, 0x3f, ~0 };
static int et4000w32_wrap_y[8] = { 1, 2, 4, 8, ~0, ~0, ~0, ~0 };

static void et4000w32_blit_start(et4000w32p_t *et4000);
static void et4000w32_blit(int count, int cpu_input, uint32_t src_dat, uint32_t mix_dat, et4000w32p_t *et4000);

static uint8_t
rop3(uint8_t rop, uint8_t d, uint8_t p, uint8_t s)
{
    uint8_t out = 0;
    for (int b = 0; b < 8; b++) {
        int i = (((p >> b) & 1) << 2) | (((s >> b) & 1) << 1) | ((d >> b) & 1);
        out |= ((rop >> i) & 1) << b;
    }
    return out;
}

static void
et4000w32p_accel_write_fifo(et4000w32p_t *et4000, uint32_t addr, uint8_t val)
{
    et4000->acl.fifo_queue++;
    switch (addr & 0xff) {
        case 0x80: et4000->acl.queued.pattern_addr = (et4000->acl.queued.pattern_addr & 0xffffff00) | val; break;
        case 0x81: et4000->acl.queued.pattern_addr = (et4000->acl.queued.pattern_addr & 0xffff00ff) | (val << 8); break;
        case 0x82: et4000->acl.queued.pattern_addr = (et4000->acl.queued.pattern_addr & 0xff00ffff) | (val << 16); break;
        case 0x83: et4000->acl.queued.pattern_addr = (et4000->acl.queued.pattern_addr & 0x00ffffff) | ((uint32_t) val << 24); break;
        case 0x84: et4000->acl.queued.source_addr = (et4000->acl.queued.source_addr & 0xffffff00) | val; break;
        case 0x85: et4000->acl.queued.source_addr = (et4000->acl.queued.source_addr & 0xffff00ff) | (val << 8); break;
        case 0x86: et4000->acl.queued.source_addr = (et4000->acl.queued.source_addr & 0xff00ffff) | (val << 16); break;
        case 0x87: et4000->acl.queued.source_addr = (et4000->acl.queued.source_addr & 0x00ffffff) | ((uint32_t) val << 24); break;
        case 0x88: et4000->acl.queued.pattern_off = (et4000->acl.queued.pattern_off & 0xff00) | val; break;
        case 0x89: et4000->acl.queued.pattern_off = (et4000->acl.queued.pattern_off & 0x00ff) | (val << 8); break;
        case 0x8a: et4000->acl.queued.source_off = (et4000->acl.queued.source_off & 0xff00) | val; break;
        case 0x8b: et4000->acl.queued.source_off = (et4000->acl.queued.source_off & 0x00ff) | (val << 8); break;
        case 0x8c: et4000->acl.queued.dest_off = (et4000->acl.queued.dest_off & 0xff00) | val; break;
        case 0x8d: et4000->acl.queued.dest_off = (et4000->acl.queued.dest_off & 0x00ff) | (val << 8); break;
        case 0x8e: et4000->acl.queued.vbus = val & 0x03; break;      /* W32i */
        case 0x8f: et4000->acl.queued.xy_dir = val & 0x03; break;    /* W32i */
        case 0x90: et4000->acl.queued.pattern_wrap = val & 0x77; break;
        case 0x92: et4000->acl.queued.source_wrap = val & 0x77; break;
        case 0x98: et4000->acl.queued.count_x = (et4000->acl.queued.count_x & 0xff00) | val; break;
        case 0x99: et4000->acl.queued.count_x = (et4000->acl.queued.count_x & 0x00ff) | (val << 8); break;
        case 0x9a: et4000->acl.queued.count_y = (et4000->acl.queued.count_y & 0xff00) | val; break;
        case 0x9b: et4000->acl.queued.count_y = (et4000->acl.queued.count_y & 0x00ff) | (val << 8); break;
        case 0x9c: et4000->acl.queued.ctrl_routing = val & 0xb7; break;  /* W32i */
        case 0x9d: et4000->acl.queued.ctrl_reload = val & 0x03; break;
        case 0x9e: et4000->acl.queued.rop_bg = val; break;
        case 0x9f: et4000->acl.queued.rop_fg = val; break;
        case 0xa0: et4000->acl.queued.dest_addr = (et4000->acl.queued.dest_addr & 0xffffff00) | val; break;
        case 0xa1: et4000->acl.queued.dest_addr = (et4000->acl.queued.dest_addr & 0xffff00ff) | (val << 8); break;
        case 0xa2: et4000->acl.queued.dest_addr = (et4000->acl.queued.dest_addr & 0xff00ffff) | (val << 16); break;
        case 0xa3:
            et4000->acl.queued.dest_addr = (et4000->acl.queued.dest_addr & 0x00ffffff) | ((uint32_t) val << 24);
            et4000->acl.internal = et4000->acl.queued;
            et4000w32_blit_start(et4000);
            et4000->acl.cpu_input_num = 0;
            if (!(et4000->acl.queued.ctrl_routing & 0x37)) {
                et4000->acl.mmu_start = 1;
                et4000w32_blit(-1, 0, 0, 0xffffffff, et4000);
            } else
                et4000->acl.mmu_start = 0;
            break;
        case 0xa4: et4000->acl.queued.mix_addr = (et4000->acl.queued.mix_addr & 0xFFFFFF00) | val; break;
        case 0xa5: et4000->acl.queued.mix_addr = (et4000->acl.queued.mix_addr & 0xFFFF00FF) | (val << 8); break;
        case 0xa6: et4000->acl.queued.mix_addr = (et4000->acl.queued.mix_addr & 0xFF00FFFF) | (val << 16); break;
        case 0xa7: et4000->acl.queued.mix_addr = (et4000->acl.queued.mix_addr & 0x00FFFFFF) | ((uint32_t) val << 24); break;
        case 0xa8: et4000->acl.queued.mix_off = (et4000->acl.queued.mix_off & 0xFF00) | val; break;
        case 0xa9: et4000->acl.queued.mix_off = (et4000->acl.queued.mix_off & 0x00FF) | (val << 8); break;
        case 0xaa: et4000->acl.queued.error = (et4000->acl.queued.error & 0xFF00) | val; break;
        case 0xab: et4000->acl.queued.error = (et4000->acl.queued.error & 0x00FF) | (val << 8); break;
        case 0xac: et4000->acl.queued.dmin = (et4000->acl.queued.dmin & 0xFF00) | val; break;
        case 0xad: et4000->acl.queued.dmin = (et4000->acl.queued.dmin & 0x00FF) | (val << 8); break;
        case 0xae: et4000->acl.queued.dmaj = (et4000->acl.queued.dmaj & 0xFF00) | val; break;
        case 0xaf: et4000->acl.queued.dmaj = (et4000->acl.queued.dmaj & 0x00FF) | (val << 8); break;
        default: break;
    }
}

static void
et4000w32p_accel_write_mmu(et4000w32p_t *et4000, uint32_t addr, uint8_t val, uint8_t bank)
{
    /* the W32 / W32i path (rev < ET4000W32P_REVB) */
    if (!(et4000->acl.status & ACL_XYST)) {
        et4000->acl.fifo_queue++;
        et4000->acl.queued.dest_addr = ((addr & 0x1fff) + et4000->mmu.base[bank]);
        et4000->acl.internal         = et4000->acl.queued;
        et4000w32_blit_start(et4000);
        et4000->acl.cpu_input_num = 0;
        if (!(et4000->acl.queued.ctrl_routing & 0x37)) {
            et4000->acl.mmu_start = 1;
            et4000w32_blit(-1, 0, 0, 0xffffffff, et4000);
        } else
            et4000->acl.mmu_start = 0;
    }

    if (et4000->acl.internal.ctrl_routing & 7) {
        et4000->acl.fifo_queue++;
        et4000->acl.cpu_input = (et4000->acl.cpu_input & ~(0xff << (et4000->acl.cpu_input_num << 3))) | (val << (et4000->acl.cpu_input_num << 3));
        et4000->acl.cpu_input_num++;

        if (et4000->acl.cpu_input_num == et4000w32_vbus[et4000->acl.internal.vbus]) {
            if ((et4000->acl.internal.ctrl_routing & 7) == 2) /*CPU data is Mix data*/
                et4000w32_blit(et4000->acl.cpu_input_num << 3, 2, 0, et4000->acl.cpu_input, et4000);
            else if ((et4000->acl.internal.ctrl_routing & 7) == 1) /*CPU data is Source data*/
                et4000w32_blit(et4000->acl.cpu_input_num, 1, et4000->acl.cpu_input, 0xffffffff, et4000);

            et4000->acl.cpu_input_num = 0;
        }

        if (et4000w32_vbus[et4000->acl.internal.vbus] == 1) {
            if ((et4000->acl.internal.ctrl_routing & 7) == 4) { /*CPU data is X Count*/
                et4000->acl.cpu_x_cnt = val + 1;
                et4000->acl.cpu_x_cnt |= ((et4000->acl.queued.count_x >> 8) << 8);
                et4000w32_blit(et4000->acl.cpu_x_cnt, 3, 0, 0xffffffff, et4000);
            } else if ((et4000->acl.internal.ctrl_routing & 7) == 5) { /*CPU data is Y Count*/
                et4000->acl.cpu_y_cnt = val + 1;
                et4000->acl.cpu_y_cnt |= ((et4000->acl.queued.count_y >> 8) << 8);
                et4000w32_blit(et4000->acl.cpu_y_cnt, 4, 0, 0xffffffff, et4000);
            }
        }
    }
}

static void
et4000w32p_mmu_write(et4000w32p_t *et4000, uint32_t addr, uint8_t val)
{
    switch (addr & 0x6000) {
        case 0x0000: /* MMU 0 */
        case 0x2000: /* MMU 1 */
        case 0x4000: /* MMU 2 */
            et4000->bank = (addr >> 13) & 3;
            if (et4000->mmu.ctrl & (1 << et4000->bank))
                et4000w32p_accel_write_mmu(et4000, addr & 0x7fff, val, et4000->bank);
            else {
                if (((addr & 0x1fff) + et4000->mmu.base[et4000->bank]) < VRAM_SIZE)
                    vram[((addr & 0x1fff) + et4000->mmu.base[et4000->bank]) & VRAM_MASK] = val;
            }
            break;
        case 0x6000:
            if ((addr & 0xff) >= 0x80)
                et4000w32p_accel_write_fifo(et4000, addr & 0x7fff, val);
            else {
                switch (addr & 0xff) {
                    case 0x00: et4000->mmu.base[0] = (et4000->mmu.base[0] & 0xffffff00) | val; break;
                    case 0x01: et4000->mmu.base[0] = (et4000->mmu.base[0] & 0xffff00ff) | (val << 8); break;
                    case 0x02: et4000->mmu.base[0] = (et4000->mmu.base[0] & 0xff00ffff) | (val << 16); break;
                    case 0x03: et4000->mmu.base[0] = (et4000->mmu.base[0] & 0x00ffffff) | ((uint32_t) val << 24); break;
                    case 0x04: et4000->mmu.base[1] = (et4000->mmu.base[1] & 0xffffff00) | val; break;
                    case 0x05: et4000->mmu.base[1] = (et4000->mmu.base[1] & 0xffff00ff) | (val << 8); break;
                    case 0x06: et4000->mmu.base[1] = (et4000->mmu.base[1] & 0xff00ffff) | (val << 16); break;
                    case 0x07: et4000->mmu.base[1] = (et4000->mmu.base[1] & 0x00ffffff) | ((uint32_t) val << 24); break;
                    case 0x08: et4000->mmu.base[2] = (et4000->mmu.base[2] & 0xffffff00) | val; break;
                    case 0x09: et4000->mmu.base[2] = (et4000->mmu.base[2] & 0xffff00ff) | (val << 8); break;
                    case 0x0a: et4000->mmu.base[2] = (et4000->mmu.base[2] & 0xff00ffff) | (val << 16); break;
                    case 0x0b: et4000->mmu.base[2] = (et4000->mmu.base[2] & 0x00ffffff) | ((uint32_t) val << 24); break;
                    case 0x13: et4000->mmu.ctrl = val; break;
                    case 0x30: et4000->acl.suspend_terminate = val; break;
                    case 0x31: et4000->acl.osr = val; break;
                    default: break;
                }
            }
            break;
        default: break;
    }
}

static uint8_t
et4000w32p_mmu_read(et4000w32p_t *et4000, uint32_t addr)
{
    switch (addr & 0x6000) {
        case 0x0000: /* MMU 0 */
        case 0x2000: /* MMU 1 */
        case 0x4000: /* MMU 2 */
            et4000->bank = (addr >> 13) & 3;
            if (et4000->mmu.ctrl & (1 << et4000->bank))
                return 0xff;   /* W32i: cpu_dat_pos stays 0, ctrl_routing bit 6 masked off */
            if ((addr & 0x1fff) + et4000->mmu.base[et4000->bank] >= VRAM_SIZE)
                return 0xff;
            return vram[(addr & 0x1fff) + et4000->mmu.base[et4000->bank]];

        case 0x6000:
            switch (addr & 0xff) {
                case 0x00: return et4000->mmu.base[0] & 0xff;
                case 0x01: return et4000->mmu.base[0] >> 8;
                case 0x02: return et4000->mmu.base[0] >> 16;
                case 0x03: return et4000->mmu.base[0] >> 24;
                case 0x04: return et4000->mmu.base[1] & 0xff;
                case 0x05: return et4000->mmu.base[1] >> 8;
                case 0x06: return et4000->mmu.base[1] >> 16;
                case 0x07: return et4000->mmu.base[1] >> 24;
                case 0x08: return et4000->mmu.base[2] & 0xff;
                case 0x09: return et4000->mmu.base[2] >> 8;
                case 0x0a: return et4000->mmu.base[2] >> 16;
                case 0x0b: return et4000->mmu.base[2] >> 24;
                case 0x13: return et4000->mmu.ctrl;
                case 0x36:
                    if (et4000->acl.fifo_queue) {
                        et4000->acl.status |= ACL_RDST;
                        et4000->acl.fifo_queue = 0;
                    } else
                        et4000->acl.status &= ~ACL_RDST;
                    return et4000->acl.status;
                case 0x80: return et4000->acl.internal.pattern_addr & 0xff;
                case 0x81: return et4000->acl.internal.pattern_addr >> 8;
                case 0x82: return et4000->acl.internal.pattern_addr >> 16;
                case 0x83: return et4000->acl.internal.pattern_addr >> 24;
                case 0x84: return et4000->acl.internal.source_addr & 0xff;
                case 0x85: return et4000->acl.internal.source_addr >> 8;
                case 0x86: return et4000->acl.internal.source_addr >> 16;
                case 0x87: return et4000->acl.internal.source_addr >> 24;
                case 0x88: return et4000->acl.internal.pattern_off & 0xff;
                case 0x89: return et4000->acl.internal.pattern_off >> 8;
                case 0x8a: return et4000->acl.internal.source_off & 0xff;
                case 0x8b: return et4000->acl.internal.source_off >> 8;
                case 0x8c: return et4000->acl.internal.dest_off & 0xff;
                case 0x8d: return et4000->acl.internal.dest_off >> 8;
                case 0x8e: return et4000->acl.internal.vbus;
                case 0x8f: return et4000->acl.internal.xy_dir;
                case 0x90: return et4000->acl.internal.pattern_wrap;
                case 0x92: return et4000->acl.internal.source_wrap;
                case 0x98: return et4000->acl.internal.count_x & 0xff;
                case 0x99: return et4000->acl.internal.count_x >> 8;
                case 0x9a: return et4000->acl.internal.count_y & 0xff;
                case 0x9b: return et4000->acl.internal.count_y >> 8;
                case 0x9c: return et4000->acl.internal.ctrl_routing;
                case 0x9d: return et4000->acl.internal.ctrl_reload;
                case 0x9e: return et4000->acl.internal.rop_bg;
                case 0x9f: return et4000->acl.internal.rop_fg;
                case 0xa0: return et4000->acl.internal.dest_addr & 0xff;
                case 0xa1: return et4000->acl.internal.dest_addr >> 8;
                case 0xa2: return et4000->acl.internal.dest_addr >> 16;
                case 0xa3: return et4000->acl.internal.dest_addr >> 24;
                default: break;
            }
            return 0xff;

        default: break;
    }
    return 0xff;
}

static void
et4000w32_blit_start(et4000w32p_t *et4000)
{
    et4000->acl.x_count = et4000->acl.internal.count_x;
    et4000->acl.y_count = et4000->acl.internal.count_y;

    et4000->acl.pattern_addr = et4000->acl.internal.pattern_addr;
    et4000->acl.source_addr  = et4000->acl.internal.source_addr;
    et4000->acl.dest_addr    = et4000->acl.internal.dest_addr;
    et4000->acl.dest_back    = et4000->acl.dest_addr;
    et4000->acl.pattern_x = et4000->acl.source_x = et4000->acl.pattern_y = et4000->acl.source_y = 0;

    et4000->acl.status |= ACL_XYST;
    et4000->acl.status &= ~ACL_SSO;

    if (!(et4000->acl.internal.ctrl_routing & 7) || (et4000->acl.internal.ctrl_routing & 4))
        et4000->acl.status |= ACL_SSO;

    if (et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7]) {
        et4000->acl.pattern_x = et4000->acl.pattern_addr & et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7];
        et4000->acl.pattern_addr &= ~et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7];
    }
    et4000->acl.pattern_back = et4000->acl.pattern_addr;

    if (!(et4000->acl.internal.pattern_wrap & 0x40)) {
        if ((et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7] + 1) == 0x00) /*This is to avoid a division by zero crash*/
            et4000->acl.pattern_y = (et4000->acl.pattern_addr / (0x7f + 1)) & (et4000w32_wrap_y[(et4000->acl.internal.pattern_wrap >> 4) & 7] - 1);
        else
            et4000->acl.pattern_y = (et4000->acl.pattern_addr / (et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7] + 1)) & (et4000w32_wrap_y[(et4000->acl.internal.pattern_wrap >> 4) & 7] - 1);
        et4000->acl.pattern_back &= ~(((et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7] + 1) * et4000w32_wrap_y[(et4000->acl.internal.pattern_wrap >> 4) & 7]) - 1);
    }
    et4000->acl.pattern_x_back = et4000->acl.pattern_x;

    if (et4000w32_wrap_x[et4000->acl.internal.source_wrap & 7]) {
        et4000->acl.source_x = et4000->acl.source_addr & et4000w32_wrap_x[et4000->acl.internal.source_wrap & 7];
        et4000->acl.source_addr &= ~et4000w32_wrap_x[et4000->acl.internal.source_wrap & 7];
    }
    et4000->acl.source_back = et4000->acl.source_addr;

    if (!(et4000->acl.internal.source_wrap & 0x40)) {
        if ((et4000w32_wrap_x[et4000->acl.internal.source_wrap & 7] + 1) == 0x00) /*This is to avoid a division by zero crash*/
            et4000->acl.source_y = (et4000->acl.source_addr / (0x7f + 1)) & (et4000w32_wrap_y[(et4000->acl.internal.source_wrap >> 4) & 7] - 1);
        else
            et4000->acl.source_y = (et4000->acl.source_addr / (et4000w32_wrap_x[et4000->acl.internal.source_wrap & 7] + 1)) & (et4000w32_wrap_y[(et4000->acl.internal.source_wrap >> 4) & 7] - 1);
        et4000->acl.source_back &= ~(((et4000w32_wrap_x[et4000->acl.internal.source_wrap & 7] + 1) * et4000w32_wrap_y[(et4000->acl.internal.source_wrap >> 4) & 7]) - 1);
    }
    et4000->acl.source_x_back = et4000->acl.source_x;

    if ((et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7] == 7) && !(et4000->acl.internal.ctrl_routing & 0x37) && (et4000->acl.internal.rop_fg == 0x5a)) {
        if ((et4000->acl.internal.count_y > 0) && (et4000->acl.pattern_y > 0)) {
            if (et4000->acl.pattern_addr == et4000->acl.pattern_back)
                et4000->acl.pattern_y = 0;
            else {
                et4000->acl.pattern_y = (et4000->acl.pattern_addr - et4000->acl.pattern_back) & 0x70;
                et4000->acl.pattern_y >>= 4;
            }
        }
    } else if ((et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7] == 15) && !(et4000->acl.internal.ctrl_routing & 0x37) && (et4000->acl.internal.rop_fg == 0x5a)) {
        if ((et4000->acl.internal.count_y > 0) && (et4000->acl.pattern_y > 0)) {
            if (et4000->acl.pattern_addr == et4000->acl.pattern_back)
                et4000->acl.pattern_y = 0;
            else {
                et4000->acl.pattern_y = (et4000->acl.pattern_addr - et4000->acl.pattern_back) & 0xf0;
                et4000->acl.pattern_y >>= 5;
            }
        }
    }
}

static void
et4000w32_incx(int c, et4000w32p_t *et4000)
{
    et4000->acl.dest_addr += c;
    et4000->acl.pattern_x += c;
    et4000->acl.source_x += c;
    et4000->acl.mix_addr += c;
    if (et4000->acl.pattern_x >= et4000w32_max_x[et4000->acl.internal.pattern_wrap & 7])
        et4000->acl.pattern_x -= et4000w32_max_x[et4000->acl.internal.pattern_wrap & 7];
    if (et4000->acl.source_x >= et4000w32_max_x[et4000->acl.internal.source_wrap & 7])
        et4000->acl.source_x -= et4000w32_max_x[et4000->acl.internal.source_wrap & 7];
}

static void
et4000w32_decx(int c, et4000w32p_t *et4000)
{
    et4000->acl.dest_addr -= c;
    et4000->acl.pattern_x -= c;
    et4000->acl.source_x -= c;
    et4000->acl.mix_addr -= c;
    if (et4000->acl.pattern_x < 0)
        et4000->acl.pattern_x += et4000w32_max_x[et4000->acl.internal.pattern_wrap & 7];
    if (et4000->acl.source_x < 0)
        et4000->acl.source_x += et4000w32_max_x[et4000->acl.internal.source_wrap & 7];
}

static void
et4000w32_incy(et4000w32p_t *et4000)
{
    et4000->acl.pattern_addr += et4000->acl.internal.pattern_off + 1;
    et4000->acl.source_addr += et4000->acl.internal.source_off + 1;
    et4000->acl.mix_addr += et4000->acl.internal.mix_off + 1;
    et4000->acl.dest_addr += et4000->acl.internal.dest_off + 1;
    et4000->acl.pattern_y++;
    if (et4000->acl.pattern_y == et4000w32_wrap_y[(et4000->acl.internal.pattern_wrap >> 4) & 7]) {
        et4000->acl.pattern_y    = 0;
        et4000->acl.pattern_addr = et4000->acl.pattern_back;
    }
    et4000->acl.source_y++;
    if (et4000->acl.source_y == et4000w32_wrap_y[(et4000->acl.internal.source_wrap >> 4) & 7]) {
        et4000->acl.source_y    = 0;
        et4000->acl.source_addr = et4000->acl.source_back;
    }
}

static void
et4000w32_decy(et4000w32p_t *et4000)
{
    et4000->acl.pattern_addr -= et4000->acl.internal.pattern_off + 1;
    et4000->acl.source_addr -= et4000->acl.internal.source_off + 1;
    et4000->acl.mix_addr -= et4000->acl.internal.mix_off + 1;
    et4000->acl.dest_addr -= et4000->acl.internal.dest_off + 1;
    et4000->acl.pattern_y--;
    if ((et4000->acl.pattern_y < 0) && !(et4000->acl.internal.pattern_wrap & 0x40)) {
        et4000->acl.pattern_y    = et4000w32_wrap_y[(et4000->acl.internal.pattern_wrap >> 4) & 7] - 1;
        et4000->acl.pattern_addr = et4000->acl.pattern_back + (et4000w32_wrap_x[et4000->acl.internal.pattern_wrap & 7] * (et4000w32_wrap_y[(et4000->acl.internal.pattern_wrap >> 4) & 7] - 1));
    }
    et4000->acl.source_y--;
    if ((et4000->acl.source_y < 0) && !(et4000->acl.internal.source_wrap & 0x40)) {
        et4000->acl.source_y    = et4000w32_wrap_y[(et4000->acl.internal.source_wrap >> 4) & 7] - 1;
        et4000->acl.source_addr = et4000->acl.source_back + (et4000w32_wrap_x[et4000->acl.internal.source_wrap & 7] * (et4000w32_wrap_y[(et4000->acl.internal.source_wrap >> 4) & 7] - 1));
    }
}

static long blit_bytes;   /* bytes the engine wrote, for the test statistics */

static void
et4000w32_blit(int count, int cpu_input, uint32_t src_dat, uint32_t mix_dat, et4000w32p_t *et4000)
{
    uint8_t pattern;
    uint8_t source;
    uint8_t dest;
    uint8_t rop;
    uint8_t out = 0;
    int     mixmap;

    if (!(et4000->acl.status & ACL_XYST) && !et4000->acl.mmu_start)
        return;

    if (cpu_input == 3) {
        while (1) {
            pattern = vram[(et4000->acl.pattern_addr + et4000->acl.pattern_x) & VRAM_MASK];
            source  = vram[(et4000->acl.source_addr + et4000->acl.source_x) & VRAM_MASK];
            dest    = vram[et4000->acl.dest_addr & VRAM_MASK];
            mixmap  = mix_dat & 1;
            rop     = mixmap ? et4000->acl.internal.rop_fg : et4000->acl.internal.rop_bg;
            mix_dat >>= 1;
            mix_dat |= 0x80000000;
            out = rop3(rop, dest, pattern, source);
            vram[et4000->acl.dest_addr & VRAM_MASK] = out;
            blit_bytes++;

            if (et4000->acl.internal.xy_dir & 1)
                et4000w32_decx(1, et4000);
            else
                et4000w32_incx(1, et4000);

            count--;
            if (!count) {
                count = et4000->acl.cpu_x_cnt;

                if (et4000->acl.internal.xy_dir & 2) {
                    et4000w32_decy(et4000);
                    et4000->acl.dest_back = et4000->acl.dest_addr = et4000->acl.dest_back - (et4000->acl.internal.dest_off + 1);
                } else {
                    et4000w32_incy(et4000);
                    et4000->acl.dest_back = et4000->acl.dest_addr = et4000->acl.dest_back + et4000->acl.internal.dest_off + 1;
                }

                et4000->acl.pattern_x = et4000->acl.pattern_x_back;
                et4000->acl.source_x  = et4000->acl.source_x_back;

                et4000->acl.y_count--;
                if (et4000->acl.y_count == 0xffff) {
                    et4000->acl.status &= ~ACL_XYST;
                    if (!(et4000->acl.internal.ctrl_routing & 7) || (et4000->acl.internal.ctrl_routing & 4))
                        et4000->acl.status &= ~ACL_SSO;
                    return;
                }
            }
        }
    } else if (cpu_input == 4) {
        while (1) {
            pattern = vram[(et4000->acl.pattern_addr + et4000->acl.pattern_x) & VRAM_MASK];
            source  = vram[(et4000->acl.source_addr + et4000->acl.source_x) & VRAM_MASK];
            dest    = vram[et4000->acl.dest_addr & VRAM_MASK];
            mixmap  = mix_dat & 1;
            rop     = mixmap ? et4000->acl.internal.rop_fg : et4000->acl.internal.rop_bg;
            mix_dat >>= 1;
            mix_dat |= 0x80000000;
            out = rop3(rop, dest, pattern, source);
            vram[et4000->acl.dest_addr & VRAM_MASK] = out;
            blit_bytes++;

            if (et4000->acl.internal.xy_dir & 1)
                et4000w32_decx(1, et4000);
            else
                et4000w32_incx(1, et4000);

            et4000->acl.x_count--;
            if (et4000->acl.x_count == 0xffff) {
                et4000->acl.x_count = et4000->acl.internal.count_x;

                if (et4000->acl.internal.xy_dir & 2) {
                    et4000w32_decy(et4000);
                    et4000->acl.dest_back = et4000->acl.dest_addr = et4000->acl.dest_back - (et4000->acl.internal.dest_off + 1);
                } else {
                    et4000w32_incy(et4000);
                    et4000->acl.dest_back = et4000->acl.dest_addr = et4000->acl.dest_back + et4000->acl.internal.dest_off + 1;
                }

                et4000->acl.pattern_x = et4000->acl.pattern_x_back;
                et4000->acl.source_x  = et4000->acl.source_x_back;

                count--;
                if (!count) {
                    et4000->acl.status &= ~ACL_XYST;
                    if (!(et4000->acl.internal.ctrl_routing & 7) || (et4000->acl.internal.ctrl_routing & 4))
                        et4000->acl.status &= ~ACL_SSO;
                    return;
                }
            }
        }
    } else {
        while (count-- && (et4000->acl.y_count >= 0)) {
            pattern = vram[(et4000->acl.pattern_addr + et4000->acl.pattern_x) & VRAM_MASK];

            if (cpu_input == 1) {
                source = src_dat & 0xff;
                src_dat >>= 8;
            } else /*The source data is from the display memory if the Control Routing register is not set to 1*/
                source = vram[(et4000->acl.source_addr + et4000->acl.source_x) & VRAM_MASK];

            dest   = vram[et4000->acl.dest_addr & VRAM_MASK];
            mixmap = mix_dat & 1;

            /*Now determine the Raster Operation*/
            rop = mixmap ? et4000->acl.internal.rop_fg : et4000->acl.internal.rop_bg;
            mix_dat >>= 1;
            mix_dat |= 0x80000000;

            out = rop3(rop, dest, pattern, source);
            vram[et4000->acl.dest_addr & VRAM_MASK] = out;
            blit_bytes++;

            if (et4000->acl.internal.xy_dir & 1)
                et4000w32_decx(1, et4000);
            else
                et4000w32_incx(1, et4000);

            et4000->acl.x_count--;
            if (et4000->acl.x_count == 0xffff) {
                et4000->acl.x_count = et4000->acl.internal.count_x;

                if (et4000->acl.internal.xy_dir & 2) {
                    et4000w32_decy(et4000);
                    et4000->acl.dest_back = et4000->acl.dest_addr = et4000->acl.dest_back - (et4000->acl.internal.dest_off + 1);
                } else {
                    et4000w32_incy(et4000);
                    et4000->acl.dest_back = et4000->acl.dest_addr = et4000->acl.dest_back + et4000->acl.internal.dest_off + 1;
                }

                et4000->acl.pattern_x = et4000->acl.pattern_x_back;
                et4000->acl.source_x  = et4000->acl.source_x_back;

                et4000->acl.y_count--;
                if (et4000->acl.y_count == 0xffff) {
                    et4000->acl.status &= ~ACL_XYST;
                    if (!(et4000->acl.internal.ctrl_routing & 7) || (et4000->acl.internal.ctrl_routing & 4))
                        et4000->acl.status &= ~ACL_SSO;
                    et4000->acl.cpu_input_num = 0;
                    return;
                }

                if (cpu_input)
                    return;
            }
        }
    }
}

/* ------------------------------------------------------------------------------------------- */
/* The test generator. The video memory starts as init_byte(); OPS.txt lists, one a line:
 *   W aaaa be dddddddd        a CPU write into the 32 KB MMU region (offset aaaa, byte enables
 *                             be, the dword's data), applied a byte lane at a time, low first
 *   R aaaa be dddddddd mmmm   a read; the bench compares the bytes of mask mmmmmmmm
 *   S ss                      wait until the engine is idle (status bit 1 clear), then read the
 *                             status: bits 3:2 (SSO, XYST) must be ss
 *   C aaaaaa dd               the CPU writes byte dd at video memory aaaaaa through the
 *                             framebuffer port (the banked or linear window)
 *   T n                       test n starts (a comment for the logs)
 *   E                         the end: the bench compares the whole video memory with EXPECT
 * Every byte lane the bench applies goes through et4000w32p_mmu_write / _read here, in order. */

static uint32_t rng_state;
static uint32_t rnd(void)
{
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 17;
    rng_state ^= rng_state << 5;
    return rng_state;
}
static uint32_t rn(uint32_t n) { return n ? rnd() % n : 0; }

static uint8_t init_byte(uint32_t a)
{
    uint32_t h = a * 0x9E3779B1u;
    h ^= h >> 15;
    h *= 0x85EBCA77u;
    h ^= h >> 13;
    return (uint8_t) h;
}

static et4000w32p_t chip;
static FILE *ops;
static long n_ops;

static void op_write(uint32_t a, uint8_t be, uint32_t d)
{
    a &= 0x7ffc;
    be &= 0xf;
    if (!be) be = 1;
    for (int i = 0; i < 4; i++)
        if (be & (1 << i))
            et4000w32p_mmu_write(&chip, a + i, (d >> (8 * i)) & 0xff);
    fprintf(ops, "W %04X %X %08X\n", a, be, d);
    n_ops++;
}

static void op_read(uint32_t a, uint8_t be)
{
    uint32_t d = 0, m = 0;
    a &= 0x7ffc;
    be &= 0xf;
    if (!be) be = 1;
    for (int i = 0; i < 4; i++)
        if (be & (1 << i)) {
            uint32_t off = a + i;
            uint8_t v = et4000w32p_mmu_read(&chip, off);
            /* the status register: only through S (its RDST differs by design) */
            if ((off & 0x6000) == 0x6000 && (off & 0xff) == 0x36)
                continue;
            d |= (uint32_t) v << (8 * i);
            m |= 0xffu << (8 * i);
        }
    fprintf(ops, "R %04X %X %08X %08X\n", a, be, d, m);
    n_ops++;
}

static void op_status(void)
{
    fprintf(ops, "S %X\n", (chip.acl.status >> 2) & 3);
    n_ops++;
}

static void op_cpu_vram(uint32_t a, uint8_t v)
{
    a &= VRAM_MASK;
    vram[a] = v;
    fprintf(ops, "C %06X %02X\n", a, v);
    n_ops++;
}

/* a register write through the register page (aperture 3, mirrored every 256 bytes) */
static uint32_t regpage(void) { return 0x6000 + 0x100 * rn(32); }

static void wr_reg8(uint32_t r, uint8_t v)
{
    op_write(regpage() + (r & 0xfc), 1 << (r & 3), (uint32_t) v << (8 * (r & 3)));
}

static void wr_reg32(uint32_t r, uint32_t v)   /* r dword aligned */
{
    uint32_t page = regpage();
    switch (rn(4)) {
        case 0:   /* bytes */
            for (int i = 0; i < 4; i++)
                op_write(page + r, 1 << i, v);
            break;
        case 1:   /* words */
            op_write(page + r, 3, v);
            op_write(page + r, 12, v);
            break;
        default:
            op_write(page + r, 15, v);
            break;
    }
}

static const uint8_t common_rops[] = {
    0xF0, 0xCC, 0xAA, 0x5A, 0x66, 0x00, 0xFF, 0x55, 0x33, 0x0F, 0x88, 0xEE, 0xB8, 0xE2, 0x96, 0xC0
};

static uint8_t pick_rop(void)
{
    return (rn(3) == 0) ? (uint8_t) rnd() : common_rops[rn(sizeof common_rops)];
}

static uint32_t pick_addr(void)
{
    switch (rn(6)) {
        case 0: return VRAM_SIZE - 1 - rn(4096);           /* near the 2 MB wrap */
        case 1: return rn(8192);                            /* the start */
        case 2: return rnd();                                /* anything (32 bits) */
        default: return rn(VRAM_SIZE);
    }
}

static void program_block(void)
{
    uint32_t pa = pick_addr(), sa = pick_addr(), da = pick_addr();
    uint16_t cx, cy;
    uint16_t po = rn(4) ? rn(1024) : (uint16_t) rnd();
    uint16_t so = rn(4) ? rn(1024) : (uint16_t) rnd();
    uint16_t dof = rn(4) ? rn(1024) : (uint16_t) rnd();
    uint8_t pw = rnd() & 0x77, sw = rnd() & 0x77;
    uint8_t routing, xy = rn(4), vbus = rn(4), reload = rn(4);

    if (rn(4) == 0) { pw = 0x77; }                  /* no wrap */
    if (rn(4) == 0) { sw = 0x77; }
    cx = rn(8) ? rn(64) : rn(300);
    cy = rn(8) ? rn(12) : rn(40);
    if (rn(16) == 0) { cx = rn(2); cy = rn(2); }

    switch (rn(10)) {
        case 0: case 1: case 2: routing = 0; break;
        case 3: case 4: routing = 1; break;
        case 5: case 6: routing = 2; break;
        case 7: routing = 4; vbus = 0; break;
        case 8: routing = 5; vbus = 0; break;
        default: routing = rnd(); break;          /* anything, incl. bits 4, 5, 7 */
    }
    if (routing >= 4 && routing <= 5 && rn(2)) vbus = rn(4);

    wr_reg32(0x80, pa);
    wr_reg32(0x84, sa);
    wr_reg32(0x88, po | ((uint32_t) so << 16));
    if (rn(2)) wr_reg32(0x8c, dof | ((uint32_t) vbus << 16) | ((uint32_t) xy << 24));
    else { wr_reg8(0x8c, dof); wr_reg8(0x8d, dof >> 8); wr_reg8(0x8e, vbus | (rnd() & 0xfc)); wr_reg8(0x8f, xy | (rnd() & 0xfc)); }
    wr_reg32(0x90, pw | ((uint32_t) (rnd() & 0xff) << 8) | ((uint32_t) sw << 16) | ((uint32_t) (rnd() & 0xff) << 24));
    wr_reg32(0x98, cx | ((uint32_t) cy << 16));
    wr_reg32(0x9c, routing | ((uint32_t) reload << 8) | ((uint32_t) pick_rop() << 16) | ((uint32_t) pick_rop() << 24));
    if (rn(3) == 0) wr_reg32(0xa4, rnd());          /* mix registers: stored, not used on the W32i */
    /* the destination: A0-A2 now, A3 (the start) below or not at all (an aperture start) */
    wr_reg8(0xa0, da); wr_reg8(0xa1, da >> 8); wr_reg8(0xa2, da >> 16);
    (void) reload;
}

static void feed_cpu(int bank, int max_ops)
{
    uint32_t off = rn(0x2000) & ~3u;
    int r = chip.acl.internal.ctrl_routing & 7;
    if ((r == 4 || r == 5) && max_ops > 3)   /* each byte a whole block: keep the bench short */
        max_ops = 3;
    for (int i = 0; i < max_ops; i++) {
        uint8_t be = rn(4) ? 0xf : (rnd() & 0xf);
        op_write((bank << 13) + off, be, rnd());
        if (rn(4)) off = (off + 4) & 0x1ffc; else off = rn(0x2000) & ~3u;
        if (!(chip.acl.status & ACL_XYST) && rn(3) == 0)
            break;
    }
}

static void one_test(int t)
{
    fprintf(ops, "T %d\n", t);

    /* the apertures: bases (mostly inside the 2 MB, some beyond), which go to the ACL */
    if (t == 0 || rn(3) == 0) {
        for (int b = 0; b < 3; b++) {
            uint32_t base = rn(5) ? (rn(VRAM_SIZE) & (rn(2) ? ~0x1fffu : ~0u)) :
                            (rn(2) ? VRAM_SIZE - rn(0x2000) : rnd());
            wr_reg32(4 * b, base);
        }
        wr_reg8(0x13, rnd());
    }

    switch (rn(8)) {
        case 0: {   /* direct aperture traffic */
            for (int i = 0; i < (int) (1 + rn(12)); i++) {
                int bank = rn(3);
                uint32_t a = (bank << 13) + rn(0x2000);
                if (rn(2)) op_write(a, rnd(), rnd()); else op_read(a, rnd());
            }
            break;
        }
        case 1: {   /* register reads */
            for (int i = 0; i < (int) (1 + rn(10)); i++) {
                uint32_t r = rn(4) ? 0x80 + 4 * rn(10) : 4 * rn(64);
                op_read(regpage() + r, rnd());
            }
            break;
        }
        default: {  /* a block */
            program_block();
            if (rn(3)) {
                wr_reg8(0xa3, rnd());     /* the start */
            } else {
                /* an aperture start (with ACL routing), maybe with nothing else */
                int bank = rn(3);
                wr_reg8(0x13, chip.mmu.ctrl | (1 << bank));
                op_write((bank << 13) + (rn(0x2000) & ~3u), 1 << rn(4), rnd());
            }
            if (chip.acl.status & ACL_XYST) {
                int bank = rn(3);
                if (!(chip.mmu.ctrl & (1 << bank)))
                    wr_reg8(0x13, chip.mmu.ctrl | (1 << bank));
                feed_cpu(bank, 1 + rn(rn(4) ? 40 : 400));
            }
            if (rn(3) == 0) op_cpu_vram(pick_addr(), rnd());
            if (rn(2)) op_status();
            if (rn(3) == 0) op_read(regpage() + 0x80 + 4 * rn(10), 0xf);
            break;
        }
    }
}

int main(int argc, char **argv)
{
    if (argc != 5) {
        fprintf(stderr, "usage: w32ref SEED N OPS.txt EXPECT.hex\n");
        return 2;
    }
    rng_state = (uint32_t) strtoul(argv[1], NULL, 0) * 2654435761u + 1;
    int n = atoi(argv[2]);
    ops = fopen(argv[3], "w");
    FILE *ex = fopen(argv[4], "w");
    if (!ops || !ex) { perror("open"); return 2; }

    for (uint32_t a = 0; a < VRAM_SIZE; a++)
        vram[a] = init_byte(a);
    memset(&chip, 0, sizeof chip);

    for (int t = 0; t < n; t++)
        one_test(t);
    /* leave the engine idle: end any open block with a fresh immediate one */
    if (chip.acl.status & ACL_XYST) {
        wr_reg32(0x98, 0);
        wr_reg32(0x9c, 0x00AA0000u | 0xAA000000u);
        wr_reg8(0xa3, 0);
    }
    op_status();
    fprintf(ops, "E\n");

    long changed = 0;
    for (uint32_t a = 0; a < VRAM_SIZE; a++)
        if (vram[a] != init_byte(a)) {
            fprintf(ex, "@%06X %02X\n", a, vram[a]);
            changed++;
        }
    fclose(ops);
    fclose(ex);
    fprintf(stderr, "w32ref: %d tests, %ld operations, %ld bytes blitted, %ld bytes changed\n",
            n, n_ops, blit_bytes, changed);
    return 0;
}
