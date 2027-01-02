/*
 * crt_m65.c: the z486MEGA65 core's CRT emulation in C ("MEGA65" and "MEGA65 + mask" in the
 * CRT menu), with a model of the scaler in front of it, for pictures on the computer.
 *
 * The CRT part is crt_post.vhd (M2M/vhdl/av_pipeline) line for line: the same integer steps,
 * so for the same scaled picture and line positions it gives the same pixels as the core
 * (checked against an nvc simulation of crt_post.vhd). It is the MEGA65 core's look
 * (mega65-core by the MEGA65 team: the VIC-IV's horizontal filter and pal_simulation.vhdl),
 * reimplemented for a scaled picture:
 *
 *   1. the horizontal filter ("blur", -b): the average of a pixel and the one before it, or
 *      the three before it in the VGA's doubled modes (320x200, 320x240);
 *   2. scanlines: the lower half of each PC line at half brightness, placed by the scaler's
 *      line position, smooth at any scale (-e: the MEGA65's own rule, whole HDMI lines);
 *      in the doubled modes a scanline per pair of VGA lines (200 scanlines);
 *      none where an HDMI line is more than half a PC line high;
 *   3. with the scanlines every second column at 240/255, with the mask (-m mask) 224/255;
 *   4. with the scanlines the menu's Brightness (-g): x1.25 or x1.5, at most 255.
 *
 * The scaler is a model of ascal (the M2M scaler) with 6 fraction bits: Sharp (the core's
 * default), Smooth (bilinear) or Pixels (nearest), centred. ascal's own phase can sit a
 * fraction of a line away from this one, so a picture can differ from the core's by where a
 * scanline falls, not by how it looks.
 *
 * Build:  cc -O2 -o crt_m65 crt_m65.c
 * Use:    ./crt_m65 [options] IN OUT        IN: .png or .ppm (P6); OUT: .png or .ppm
 *   -s WxH     the scaled picture (default 1280x960; the core: 720p 960x720, 1024x768,
 *              1280x960, 1280x1024, 576p 720x576, 640x480)
 *   -f F       the scaler: sharp (default), smooth, pixels
 *   -m M       off (just the scaler), m65 (default), mask
 *   -b 0|1     the horizontal filter: 1 (default, as in the core) or 0 (no blur)
 *   -g G       the Brightness: 0 (default, Normal), 25 or 50 (per cent)
 *   -e         the MEGA65's exact scanline rule instead of the smooth one
 *   -d 0|1     the VGA's doubled mode (2x2 pixels, 200 scanlines, 4-pixel filter); default:
 *              on for pictures up to 400x300 (320x200, 320x240), which are then doubled
 *   -v         the MEGA65's own picture instead of the z486 core's: V200, each line of the
 *              picture on two output lines (bright, then dark), no scaler, the 4-pixel
 *              filter; pictures up to 400 wide (H320) get double-wide pixels too; -s, -f
 *              and -d are not used
 *   -y N       draw only every Nth row and show each N times (1-4, default 1): a game that
 *              renders fewer lines, as with the VIC-IV's CHRYSCL ($D05B = 2N - 1 in V200)
 *   -x N       the same for columns (1-4): as with CHRXSCL ($D05A = 120 / N)
 *   -z N       enlarge the result N times, whole pixels (1-8, default 1), for looking at it
 * Examples:
 *   ./crt_m65 game320x200.png out.png             MEGA65, as the core shows it
 *   ./crt_m65 -b 0 dos720x400.png out.png         MEGA65 without the blur
 *   ./crt_m65 -m mask -s 1024x768 win.png out.png
 *   ./crt_m65 -v -y 2 -z 2 game.png out.png       on a MEGA65: 320x100 drawn, rows twice
 *   ./crt_m65 -v -y 2 -x 2 -z 2 game.png out.png  on a MEGA65: 160x100 drawn
 * -y and -x take the first row/column of each group (a renderer samples, it does not
 * average), before -v's or the VGA's doubling.
 * PNG: 8 and 16 bits, grey, RGB, palette, with or without alpha (dropped), not interlaced.
 * Other formats: on a Mac, sips -s format png in.jpg --out in.png
 *
 * done by the z486MEGA65 project in 2026 and licensed under GPL v3
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

/* ---------------------------------------------------------------------------------------- */
/* crt_post.vhd                                                                             */
/* ---------------------------------------------------------------------------------------- */

typedef struct {
    int sl;     /* scanlines: 0 off, 1 smooth (the core's), 2 the MEGA65's rule (sl_i 10) */
    int mask;   /* mask_i /= 00: odd columns at 224, else 240 */
    int soft;   /* soft_i: the horizontal filter */
    int tv;     /* tv_i: a scanline per pair of VGA lines, the 4-pixel filter */
    int gain;   /* gain_i: 0 x1, 1 x1.25, 2 x1.5 */
} crt_cfg;

typedef struct {
    unsigned vfrac_last;   /* 12 bits */
    unsigned step;         /* 13 bits: an HDMI line's height, 4096 = a PC line */
    int first_line;
} crt_state;

static void crt_init(crt_state *s)
{
    s->vfrac_last = 0;
    s->step = 4096;
    s->first_line = 1;
}

static void crt_vsync(crt_state *s)
{
    s->first_line = 1;
}

/* p_line: an HDMI line's place in its PC line and its dark share, at the line's start */
static void crt_line_dark(crt_state *s, const crt_cfg *c, unsigned vfrac, int vodd,
                          int *on, unsigned *dark)
{
    unsigned st = s->step, lq, ls;

    if (!s->first_line) {               /* the first line of a frame keeps the last one's */
        st = (vfrac - s->vfrac_last) & 4095;
        if (st == 0)
            st = 4096;                  /* the same place: one HDMI line a PC line */
        s->step = st;
    }
    s->first_line = 0;
    s->vfrac_last = vfrac;
    if (c->tv) {                        /* the unit: a pair of the VGA's lines */
        unsigned q14 = ((vodd ? 4096u : 0u) + vfrac + 2048) & 16383;
        lq = (q14 >> 1) & 4095;
        ls = st >> 1;
    } else {
        lq = (vfrac + 2048) & 4095;
        ls = st;
    }

    if (c->sl == 0 || ls > 2048) {
        *on = 0;
        *dark = 0;
    } else if (c->sl == 2) {
        *on = 1;
        *dark = (lq & 2048) ? 255 : 0;
    } else {
        /* the part of [q - s/2, q + s/2) in a lower half ([-2048, 0) or [2048, 4096)) */
        int lo = (int)lq - (int)(ls >> 1);
        int hi = (int)lq + (int)(ls - (ls >> 1));
        unsigned ov1 = lo < 0 ? (unsigned)(-lo) & 8191 : 0;
        int mlo = lo > 2048 ? lo : 2048;
        int mhi = hi > 4096 ? 4096 : hi;
        unsigned ov2 = mhi - mlo > 0 ? (unsigned)(mhi - mlo) & 8191 : 0;
        unsigned dk = (ov1 + ov2) & 8191;

        *on = 1;
        if (dk >= ls) {
            *dark = 255;
        } else {                        /* dk / ls in 8 steps */
            unsigned rem = dk, quo = 0;
            for (int i = 0; i < 8; i++) {
                unsigned r2 = rem << 1;
                if (r2 >= ls) {
                    rem = (r2 - ls) & 8191;
                    quo = ((quo << 1) | 1) & 255;
                } else {
                    rem = r2 & 8191;
                    quo = (quo << 1) & 255;
                }
            }
            *dark = quo;
        }
    }
}

/* p_px: one HDMI line, w pixels of RGB in, w out (in and out may not overlap); the pixels
 * before the line (the blanking) are black */
static void crt_line(crt_state *s, const crt_cfg *c, unsigned vfrac, int vodd,
                     const uint8_t *in, uint8_t *out, int w)
{
    int on;
    unsigned dark;
    unsigned t1[3] = {0, 0, 0}, t2[3] = {0, 0, 0}, t3[3] = {0, 0, 0};

    crt_line_dark(s, c, vfrac, vodd, &on, &dark);
    for (int x = 0; x < w; x++) {
        unsigned bright = !(x & 1) ? 255 : c->mask ? 224 : 240;
        unsigned lum = bright - (dark >> 1);
        for (int i = 0; i < 3; i++) {
            unsigned p = in[3 * x + i], v = p;
            if (c->soft)
                v = c->tv ? (p + t1[i] + t2[i] + t3[i]) >> 2 : (p + t1[i]) >> 1;
            if (on) {
                unsigned prod = v * lum;            /* the DSP's 16 bits */
                unsigned lit = prod + (c->gain == 1 ? prod >> 2 : c->gain >= 2 ? prod >> 1 : 0);
                v = lit > 65535 ? 255 : lit >> 8;
            }
            out[3 * x + i] = (uint8_t)v;
            t3[i] = t2[i];
            t2[i] = t1[i];
            t1[i] = p;
        }
    }
}

/* ---------------------------------------------------------------------------------------- */
/* a model of ascal (FRAC 6)                                                                */
/* ---------------------------------------------------------------------------------------- */

enum { F_SHARP, F_SMOOTH, F_PIXELS };

/* the weight of the lower/right pixel, 0..64, from a 12-bit fraction (bil_calc, sbil_frac) */
static unsigned scale_weight(int filt, unsigned f12)
{
    unsigned f = f12 >> 6;                                     /* 6 bits */
    if (filt == F_PIXELS)
        return (f12 & 2048) ? 64 : 0;
    if (filt == F_SHARP) {
        unsigned u = (f12 & 2048) ? (~f & 63) : f;
        unsigned s = ((u * u) >> 5) & 63;
        unsigned v = ((u * s) >> 5) & 63;
        f = (f12 & 2048) ? (~v & 63) : v;
    }
    return f + ((f >> 5) & 1);                                 /* fp; fn = 64 - fp */
}

/* the place of output line/column i of n on m input ones: the upper/left one and the 12-bit
 * fraction, centred ((i + 0.5) m / n - 0.5) and held at the edges */
static void scale_place(int i, int n, int m, int *k, unsigned *f12)
{
    long num = ((long)(2 * i + 1) * m - n) * 4096;              /* / (2 n) */
    long p = num < 0 ? 0 : num / (2L * n);
    *k = (int)(p >> 12);
    *f12 = (unsigned)(p & 4095);
    if (*k >= m - 1) {
        *k = m - 1;
        *f12 = 0;
    }
}

/* in: iw x ih RGB; out: ow x oh RGB and per output line the line position (vfrac, vodd) */
static void scale(const uint8_t *in, int iw, int ih, int ow, int oh, int filt,
                  uint8_t *out, unsigned *vfrac, int *vodd)
{
    uint8_t *rows = malloc((size_t)ow * ih * 3);
    int *hk = malloc(sizeof(int) * ow);
    unsigned *hw = malloc(sizeof(unsigned) * ow);

    if (!rows || !hk || !hw) {
        fprintf(stderr, "out of memory\n");
        exit(1);
    }
    for (int x = 0; x < ow; x++) {
        unsigned f;
        scale_place(x, ow, iw, &hk[x], &f);
        hw[x] = scale_weight(filt, f);
    }
    for (int y = 0; y < ih; y++)                               /* across */
        for (int x = 0; x < ow; x++) {
            const uint8_t *a = in + 3 * ((size_t)y * iw + hk[x]);
            const uint8_t *b = hk[x] + 1 < iw ? a + 3 : a;
            for (int i = 0; i < 3; i++)
                rows[3 * ((size_t)y * ow + x) + i] =
                    (uint8_t)((b[i] * hw[x] + a[i] * (64 - hw[x])) >> 6);
        }
    for (int y = 0; y < oh; y++) {                             /* down */
        int k;
        unsigned f, wgt;
        scale_place(y, oh, ih, &k, &f);
        wgt = scale_weight(filt, f);
        vfrac[y] = f;
        vodd[y] = k & 1;
        const uint8_t *a = rows + 3 * (size_t)k * ow;
        const uint8_t *b = k + 1 < ih ? a + 3 * (size_t)ow : a;
        for (int x = 0; x < 3 * ow; x++)
            out[3 * (size_t)y * ow + x] = (uint8_t)((b[x] * wgt + a[x] * (64 - wgt)) >> 6);
    }
    free(rows);
    free(hk);
    free(hw);
}

/* the whole picture: twice through crt_post (the first line of a frame takes the last one's
 * height), the second time out */
static void crt_picture(const crt_cfg *c, const uint8_t *in, int w, int h,
                        const unsigned *vfrac, const int *vodd, uint8_t *out)
{
    crt_state s;
    crt_init(&s);
    for (int frame = 0; frame < 2; frame++) {
        crt_vsync(&s);
        for (int y = 0; y < h; y++)
            crt_line(&s, c, vfrac[y], vodd[y], in + 3 * (size_t)y * w, out + 3 * (size_t)y * w, w);
    }
}

#ifndef CRT_M65_NO_MAIN

/* ---------------------------------------------------------------------------------------- */
/* files: PNG (zlib inflate after Mark Adler's puff.c) and PPM                              */
/* ---------------------------------------------------------------------------------------- */

static void die(const char *m)
{
    fprintf(stderr, "crt_m65: %s\n", m);
    exit(1);
}

typedef struct {
    const uint8_t *in;
    size_t inlen, inpos;
    unsigned long bitbuf;
    int bitcnt;
    uint8_t *out;
    size_t outlen, outpos;
} inflate_t;

typedef struct {
    short count[16];
    short symbol[320];
} huff_t;

static int inf_bits(inflate_t *s, int need)
{
    unsigned long val = s->bitbuf;
    while (s->bitcnt < need) {
        if (s->inpos >= s->inlen)
            die("PNG: the compressed data ends early");
        val |= (unsigned long)s->in[s->inpos++] << s->bitcnt;
        s->bitcnt += 8;
    }
    s->bitbuf = val >> need;
    s->bitcnt -= need;
    return (int)(val & ((1UL << need) - 1));
}

static void inf_put(inflate_t *s, uint8_t b)
{
    if (s->outpos >= s->outlen)
        die("PNG: more data than the picture holds");
    s->out[s->outpos++] = b;
}

static void huff_build(huff_t *h, const short *len, int n)
{
    short offs[16];
    memset(h->count, 0, sizeof h->count);
    for (int i = 0; i < n; i++)
        h->count[len[i]]++;
    offs[1] = 0;
    for (int l = 1; l < 15; l++)
        offs[l + 1] = offs[l] + h->count[l];
    for (int i = 0; i < n; i++)
        if (len[i])
            h->symbol[offs[len[i]]++] = (short)i;
}

static int huff_decode(inflate_t *s, const huff_t *h)
{
    int code = 0, first = 0, index = 0;
    for (int l = 1; l < 16; l++) {
        code |= inf_bits(s, 1);
        int count = h->count[l];
        if (code - count < first)
            return h->symbol[index + (code - first)];
        index += count;
        first += count;
        first <<= 1;
        code <<= 1;
    }
    die("PNG: a bad Huffman code");
    return 0;
}

static void inf_codes(inflate_t *s, const huff_t *lc, const huff_t *dc)
{
    static const short lbase[29] = {3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                                    35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258};
    static const short lext[29] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                                   3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0};
    static const short dbase[30] = {1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                                    257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                                    8193, 12289, 16385, 24577};
    static const short dext[30] = {0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                                   7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13};
    for (;;) {
        int sym = huff_decode(s, lc);
        if (sym < 256) {
            inf_put(s, (uint8_t)sym);
        } else if (sym == 256) {
            return;
        } else {
            sym -= 257;
            if (sym >= 29)
                die("PNG: a bad length code");
            int len = lbase[sym] + inf_bits(s, lext[sym]);
            int ds = huff_decode(s, dc);
            if (ds >= 30)
                die("PNG: a bad distance code");
            size_t dist = (size_t)dbase[ds] + (size_t)inf_bits(s, dext[ds]);
            if (dist > s->outpos)
                die("PNG: a distance too far back");
            while (len--) {
                inf_put(s, s->out[s->outpos - dist]);
            }
        }
    }
}

static void inflate_zlib(const uint8_t *in, size_t inlen, uint8_t *out, size_t outlen)
{
    inflate_t s = {in, inlen, 2, 0, 0, out, outlen, 0};
    int last;

    if (inlen < 2 || (in[0] & 15) != 8 || ((in[0] << 8) | in[1]) % 31 || (in[1] & 32))
        die("PNG: not zlib data");
    do {
        last = inf_bits(&s, 1);
        int type = inf_bits(&s, 2);
        if (type == 0) {                                       /* stored */
            s.bitbuf = 0;
            s.bitcnt = 0;
            if (s.inpos + 4 > s.inlen)
                die("PNG: the compressed data ends early");
            unsigned len = s.in[s.inpos] | (s.in[s.inpos + 1] << 8);
            unsigned nlen = s.in[s.inpos + 2] | (s.in[s.inpos + 3] << 8);
            s.inpos += 4;
            if (len != (~nlen & 0xffff) || s.inpos + len > s.inlen)
                die("PNG: a bad stored block");
            while (len--)
                inf_put(&s, s.in[s.inpos++]);
        } else if (type == 1) {                                /* fixed codes */
            static huff_t lc, dc;
            static int built;
            if (!built) {
                short l[288];
                int i;
                for (i = 0; i < 144; i++) l[i] = 8;
                for (; i < 256; i++) l[i] = 9;
                for (; i < 280; i++) l[i] = 7;
                for (; i < 288; i++) l[i] = 8;
                huff_build(&lc, l, 288);
                for (i = 0; i < 30; i++) l[i] = 5;
                huff_build(&dc, l, 30);
                built = 1;
            }
            inf_codes(&s, &lc, &dc);
        } else if (type == 2) {                                /* dynamic codes */
            static const short order[19] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3,
                                            13, 2, 14, 1, 15};
            short l[320];
            huff_t lc, dc;
            int nlen = inf_bits(&s, 5) + 257, ndist = inf_bits(&s, 5) + 1;
            int ncode = inf_bits(&s, 4) + 4, i;
            if (nlen > 286 || ndist > 30)
                die("PNG: bad code counts");
            for (i = 0; i < 19; i++)
                l[order[i]] = i < ncode ? (short)inf_bits(&s, 3) : 0;
            huff_build(&lc, l, 19);
            for (i = 0; i < nlen + ndist;) {
                int sym = huff_decode(&s, &lc), rep;
                short v = 0;
                if (sym < 16) {
                    l[i++] = (short)sym;
                    continue;
                }
                if (sym == 16) {
                    if (i == 0)
                        die("PNG: a repeat with nothing before it");
                    v = l[i - 1];
                    rep = 3 + inf_bits(&s, 2);
                } else if (sym == 17) {
                    rep = 3 + inf_bits(&s, 3);
                } else {
                    rep = 11 + inf_bits(&s, 7);
                }
                if (i + rep > nlen + ndist)
                    die("PNG: too many code lengths");
                while (rep--)
                    l[i++] = v;
            }
            huff_build(&lc, l, nlen);
            huff_build(&dc, l + nlen, ndist);
            inf_codes(&s, &lc, &dc);
        } else {
            die("PNG: a bad block type");
        }
    } while (!last);
    if (s.outpos != outlen)
        die("PNG: less data than the picture holds");
}

static uint32_t be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

static uint8_t *read_file(const char *fn, size_t *len)
{
    FILE *f = fopen(fn, "rb");
    if (!f) {
        perror(fn);
        exit(1);
    }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *d = malloc(n > 0 ? (size_t)n : 1);
    if (!d || fread(d, 1, (size_t)n, f) != (size_t)n)
        die("cannot read the input");
    fclose(f);
    *len = (size_t)n;
    return d;
}

static uint8_t *read_png(const uint8_t *d, size_t len, int *w, int *h)
{
    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    uint8_t pal[256 * 3];
    int depth = 0, ctype = -1, npal = 0;
    uint8_t *z = NULL;
    size_t zlen = 0, pos = 8;

    if (len < 8 || memcmp(d, sig, 8))
        die("not a PNG file");
    memset(pal, 0, sizeof pal);
    while (pos + 12 <= len) {
        uint32_t n = be32(d + pos);
        const uint8_t *t = d + pos + 4, *c = d + pos + 8;
        if (pos + 12 + n > len)
            die("PNG: a chunk runs past the end");
        if (!memcmp(t, "IHDR", 4)) {
            *w = (int)be32(c);
            *h = (int)be32(c + 4);
            depth = c[8];
            ctype = c[9];
            if (c[12])
                die("PNG: interlaced pictures are not supported (save it again without)");
        } else if (!memcmp(t, "PLTE", 4)) {
            npal = (int)(n / 3);
            memcpy(pal, c, n > sizeof pal ? sizeof pal : n);
        } else if (!memcmp(t, "IDAT", 4)) {
            z = realloc(z, zlen + n + 1);
            if (!z)
                die("out of memory");
            memcpy(z + zlen, c, n);
            zlen += n;
        } else if (!memcmp(t, "IEND", 4)) {
            break;
        }
        pos += 12 + n;
    }
    if (ctype < 0 || !z || *w <= 0 || *h <= 0)
        die("PNG: no picture in it");
    int ch = ctype == 0 ? 1 : ctype == 2 ? 3 : ctype == 3 ? 1 : ctype == 4 ? 2 : ctype == 6 ? 4 : 0;
    if (!ch || (depth != 1 && depth != 2 && depth != 4 && depth != 8 && depth != 16) ||
        ((ctype == 2 || ctype == 4 || ctype == 6) && depth < 8) || (ctype == 3 && depth == 16))
        die("PNG: an unknown pixel format");
    if (ctype == 3 && npal == 0)
        die("PNG: a palette picture without a palette");
    size_t rowb = ((size_t)*w * ch * depth + 7) / 8, bpp = (ch * depth + 7) / 8;
    uint8_t *raw = malloc((rowb + 1) * *h);
    if (!raw)
        die("out of memory");
    inflate_zlib(z, zlen, raw, (rowb + 1) * *h);
    free(z);

    uint8_t *prev = calloc(rowb, 1), *rgb = malloc((size_t)*w * *h * 3);
    if (!prev || !rgb)
        die("out of memory");
    for (int y = 0; y < *h; y++) {
        uint8_t *r = raw + (rowb + 1) * y + 1;
        int ft = r[-1];
        for (size_t i = 0; i < rowb; i++) {
            unsigned a = i >= bpp ? r[i - bpp] : 0, b = prev[i], c = i >= bpp ? prev[i - bpp] : 0;
            unsigned v = r[i];
            if (ft == 1) v += a;
            else if (ft == 2) v += b;
            else if (ft == 3) v += (a + b) >> 1;
            else if (ft == 4) {
                int p = (int)a + (int)b - (int)c;
                int pa = abs(p - (int)a), pb = abs(p - (int)b), pc = abs(p - (int)c);
                v += (pa <= pb && pa <= pc) ? a : pb <= pc ? b : c;
            } else if (ft != 0)
                die("PNG: a bad row filter");
            r[i] = (uint8_t)v;
        }
        memcpy(prev, r, rowb);
        for (int x = 0; x < *w; x++) {
            uint8_t *o = rgb + 3 * ((size_t)y * *w + x);
            unsigned s[4];
            for (int k = 0; k < ch; k++) {
                if (depth == 16) {
                    s[k] = r[2 * (x * ch + k)];
                } else if (depth == 8) {
                    s[k] = r[x * ch + k];
                } else {
                    size_t bit = (size_t)x * depth;
                    s[k] = (r[bit / 8] >> (8 - depth - bit % 8)) & ((1u << depth) - 1);
                    if (ctype == 0)
                        s[k] = s[k] * 255 / ((1u << depth) - 1);
                }
            }
            if (ctype == 3) {
                if ((int)s[0] >= npal)
                    s[0] = 0;
                memcpy(o, pal + 3 * s[0], 3);
            } else if (ch >= 3) {
                o[0] = (uint8_t)s[0]; o[1] = (uint8_t)s[1]; o[2] = (uint8_t)s[2];
            } else {
                o[0] = o[1] = o[2] = (uint8_t)s[0];
            }
        }
    }
    free(prev);
    free(raw);
    return rgb;
}

static uint8_t *read_ppm(const uint8_t *d, size_t len, int *w, int *h)
{
    size_t pos = 2;
    int v[3];
    if (len < 2 || d[0] != 'P' || d[1] != '6')
        die("not a PNG or binary PPM (P6) file");
    for (int k = 0; k < 3; k++) {
        for (;;) {
            while (pos < len && (d[pos] == ' ' || d[pos] == '\t' || d[pos] == '\r' || d[pos] == '\n'))
                pos++;
            if (pos < len && d[pos] == '#') {
                while (pos < len && d[pos] != '\n')
                    pos++;
            } else {
                break;
            }
        }
        v[k] = 0;
        while (pos < len && d[pos] >= '0' && d[pos] <= '9')
            v[k] = v[k] * 10 + (d[pos++] - '0');
    }
    pos++;
    *w = v[0];
    *h = v[1];
    if (v[2] != 255 || *w <= 0 || *h <= 0 || pos + (size_t)*w * *h * 3 > len)
        die("PPM: only 8-bit pictures");
    uint8_t *rgb = malloc((size_t)*w * *h * 3);
    if (!rgb)
        die("out of memory");
    memcpy(rgb, d + pos, (size_t)*w * *h * 3);
    return rgb;
}

static uint32_t crc_tab[256];

static uint32_t crc32_upd(uint32_t c, const uint8_t *p, size_t n)
{
    if (!crc_tab[1])
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t r = i;
            for (int k = 0; k < 8; k++)
                r = (r & 1) ? 0xedb88320u ^ (r >> 1) : r >> 1;
            crc_tab[i] = r;
        }
    c = ~c;
    while (n--)
        c = crc_tab[(c ^ *p++) & 255] ^ (c >> 8);
    return ~c;
}

static void put_chunk(FILE *f, const char *type, const uint8_t *data, size_t n)
{
    uint8_t hd[8] = {(uint8_t)(n >> 24), (uint8_t)(n >> 16), (uint8_t)(n >> 8), (uint8_t)n,
                     (uint8_t)type[0], (uint8_t)type[1], (uint8_t)type[2], (uint8_t)type[3]};
    uint32_t c = crc32_upd(crc32_upd(0, hd + 4, 4), data, n);
    uint8_t ct[4] = {(uint8_t)(c >> 24), (uint8_t)(c >> 16), (uint8_t)(c >> 8), (uint8_t)c};
    fwrite(hd, 1, 8, f);
    fwrite(data, 1, n, f);
    fwrite(ct, 1, 4, f);
}

/* a PNG with stored (uncompressed) deflate blocks: simple, a bit big */
static void write_png(const char *fn, const uint8_t *rgb, int w, int h)
{
    size_t rowb = (size_t)w * 3 + 1, raw = rowb * h, nblk = (raw + 65534) / 65535;
    uint8_t *z = malloc(raw + nblk * 5 + 6), *p = z;
    uint32_t a = 1, b = 0;
    FILE *f = fopen(fn, "wb");
    if (!f) {
        perror(fn);
        exit(1);
    }
    if (!z)
        die("out of memory");
    *p++ = 0x78;
    *p++ = 0x01;
    size_t left = raw, off = 0;
    while (left) {
        size_t n = left > 65535 ? 65535 : left;
        *p++ = left == n;
        *p++ = (uint8_t)n; *p++ = (uint8_t)(n >> 8);
        *p++ = (uint8_t)~n; *p++ = (uint8_t)(~n >> 8);
        for (size_t i = 0; i < n; i++, off++) {
            size_t y = off / rowb, x = off % rowb;
            uint8_t v = x == 0 ? 0 : rgb[y * (rowb - 1) + x - 1];
            *p++ = v;
            a = (a + v) % 65521;
            b = (b + a) % 65521;
        }
        left -= n;
    }
    uint32_t ad = (b << 16) | a;
    *p++ = (uint8_t)(ad >> 24); *p++ = (uint8_t)(ad >> 16); *p++ = (uint8_t)(ad >> 8); *p++ = (uint8_t)ad;
    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    uint8_t ihdr[13] = {(uint8_t)(w >> 24), (uint8_t)(w >> 16), (uint8_t)(w >> 8), (uint8_t)w,
                        (uint8_t)(h >> 24), (uint8_t)(h >> 16), (uint8_t)(h >> 8), (uint8_t)h,
                        8, 2, 0, 0, 0};
    fwrite(sig, 1, 8, f);
    put_chunk(f, "IHDR", ihdr, 13);
    put_chunk(f, "IDAT", z, (size_t)(p - z));
    put_chunk(f, "IEND", NULL, 0);
    fclose(f);
    free(z);
}

static int ends_with(const char *s, const char *e)
{
    size_t a = strlen(s), b = strlen(e);
    if (a < b)
        return 0;
    for (size_t i = 0; i < b; i++) {
        char c = s[a - b + i];
        if (c >= 'A' && c <= 'Z')
            c = (char)(c - 'A' + 'a');
        if (c != e[i])
            return 0;
    }
    return 1;
}

static void usage(void)
{
    fprintf(stderr,
        "usage: crt_m65 [-s WxH] [-f sharp|smooth|pixels] [-m off|m65|mask] [-b 0|1] [-e]\n"
        "               [-g 0|25|50] [-d 0|1] IN.png|IN.ppm OUT.png|OUT.ppm\n"
        "  -s  the scaled picture (default 1280x960)   -f  the scaler (default sharp)\n"
        "  -m  CRT off, MEGA65 (default) or MEGA65 + mask\n"
        "  -b  the horizontal filter, the blur: 1 (default, as in the core) or 0\n"
        "  -g  the Brightness in per cent: 0 (default, Normal), 25 or 50\n"
        "  -e  the MEGA65's exact scanline rule     -d  the VGA's doubled mode (default:\n"
        "      on for pictures up to 400x300, which are doubled)\n"
        "  -v  the MEGA65's own V200 picture (each line on two output lines, no scaler)\n"
        "  -y N / -x N  draw every Nth row / column only, each shown N times (1-4)\n"
        "  -z N  enlarge the result N times (1-8)\n");
    exit(2);
}

int main(int argc, char **argv)
{
    int ow = 1280, oh = 960, filt = F_SHARP, mode = 1, blur = 1, exact = 0, dbl = -1, a;
    int m65 = 0, ry = 1, rx = 1, zoom = 1, gain = 0;
    const char *fin = NULL, *fout = NULL;

    for (a = 1; a < argc; a++) {
        const char *o = argv[a];
        if (o[0] != '-' || !o[1]) {
            if (!fin) fin = o;
            else if (!fout) fout = o;
            else usage();
            continue;
        }
        if (!strcmp(o, "-e")) {
            exact = 1;
            continue;
        }
        if (!strcmp(o, "-v")) {
            m65 = 1;
            continue;
        }
        if (a + 1 >= argc)
            usage();
        const char *v = argv[++a];
        if (!strcmp(o, "-s")) {
            if (sscanf(v, "%dx%d", &ow, &oh) != 2 || ow < 16 || oh < 16 || ow > 8192 || oh > 8192)
                usage();
        } else if (!strcmp(o, "-f")) {
            filt = !strcmp(v, "sharp") ? F_SHARP : !strcmp(v, "smooth") ? F_SMOOTH :
                   !strcmp(v, "pixels") ? F_PIXELS : -1;
            if (filt < 0) usage();
        } else if (!strcmp(o, "-m")) {
            mode = !strcmp(v, "off") ? 0 : !strcmp(v, "m65") ? 1 : !strcmp(v, "mask") ? 2 : -1;
            if (mode < 0) usage();
        } else if (!strcmp(o, "-b")) {
            blur = atoi(v) != 0;
        } else if (!strcmp(o, "-g")) {
            gain = !strcmp(v, "0") ? 0 : !strcmp(v, "25") ? 1 : !strcmp(v, "50") ? 2 : -1;
            if (gain < 0) usage();
        } else if (!strcmp(o, "-d")) {
            dbl = atoi(v) != 0;
        } else if (!strcmp(o, "-y") || !strcmp(o, "-x")) {
            int n = atoi(v);
            if (n < 1 || n > 4)
                usage();
            *(o[1] == 'y' ? &ry : &rx) = n;
        } else if (!strcmp(o, "-z")) {
            zoom = atoi(v);
            if (zoom < 1 || zoom > 8)
                usage();
        } else {
            usage();
        }
    }
    if (!fin || !fout)
        usage();

    size_t len;
    int iw, ih;
    uint8_t *d = read_file(fin, &len);
    uint8_t *pic = len >= 8 && d[0] == 137 && d[1] == 'P' ? read_png(d, len, &iw, &ih)
                                                           : read_ppm(d, len, &iw, &ih);
    free(d);
    if (ry > 1 || rx > 1)                       /* only every Nth row/column drawn */
        for (int y = 0; y < ih; y++)
            for (int x = 0; x < iw; x++)
                memcpy(pic + 3 * ((size_t)y * iw + x),
                       pic + 3 * ((size_t)(y / ry * ry) * iw + x / rx * rx), 3);
    int dx = 1, dy = 1;
    if (m65) {                                  /* V200: every line twice, H320 pixels wide */
        dy = 2;
        dx = iw <= 400 ? 2 : 1;
        dbl = 1;
    } else {
        if (dbl < 0)
            dbl = iw <= 400 && ih <= 300;
        if (dbl)                                /* the VGA's 2x2 pixels */
            dx = dy = 2;
    }
    if ((dx > 1 || dy > 1) && iw <= 4096 && ih <= 4096) {
        uint8_t *p2 = malloc((size_t)iw * ih * 3 * dx * dy);
        if (!p2)
            die("out of memory");
        for (int y = 0; y < dy * ih; y++)
            for (int x = 0; x < dx * iw; x++)
                memcpy(p2 + 3 * ((size_t)y * dx * iw + x), pic + 3 * ((size_t)(y / dy) * iw + x / dx), 3);
        free(pic);
        pic = p2;
        iw *= dx;
        ih *= dy;
    }
    if (m65) {                                  /* 1:1, no scaler */
        ow = iw;
        oh = ih;
        filt = F_PIXELS;
    }

    uint8_t *hd = malloc((size_t)ow * oh * 3), *out = malloc((size_t)ow * oh * 3);
    unsigned *vfrac = malloc(sizeof(unsigned) * oh);
    int *vodd = malloc(sizeof(int) * oh);
    if (!hd || !out || !vfrac || !vodd)
        die("out of memory");
    scale(pic, iw, ih, ow, oh, filt, hd, vfrac, vodd);

    crt_cfg c = {mode == 0 ? 0 : exact ? 2 : 1, mode == 2, mode != 0 && blur, mode != 0 && dbl,
                 mode != 0 ? gain : 0};
    crt_picture(&c, hd, ow, oh, vfrac, vodd, out);
    if (zoom > 1) {                             /* whole pixels, for looking at it */
        uint8_t *z = malloc((size_t)ow * oh * 3 * zoom * zoom);
        if (!z)
            die("out of memory");
        for (int y = 0; y < oh * zoom; y++)
            for (int x = 0; x < ow * zoom; x++)
                memcpy(z + 3 * ((size_t)y * ow * zoom + x), out + 3 * ((size_t)(y / zoom) * ow + x / zoom), 3);
        free(out);
        out = z;
        ow *= zoom;
        oh *= zoom;
    }

    if (ends_with(fout, ".ppm")) {
        FILE *f = fopen(fout, "wb");
        if (!f) {
            perror(fout);
            exit(1);
        }
        fprintf(f, "P6\n%d %d\n255\n", ow, oh);
        fwrite(out, 1, (size_t)ow * oh * 3, f);
        fclose(f);
    } else {
        write_png(fout, out, ow, oh);
    }
    fprintf(stderr, "%s: %dx%d%s -> %dx%d, %s, CRT %s%s%s", fout, iw, ih,
            m65 ? " (V200)" : dbl ? " (doubled)" : "", ow, oh,
            m65 ? "no scaler" : filt == F_SHARP ? "sharp scaler" :
            filt == F_SMOOTH ? "smooth scaler" : "pixels scaler",
            mode == 0 ? "off" : mode == 1 ? "MEGA65" : "MEGA65 + mask",
            mode && !blur ? ", no blur" : "", mode && exact ? ", exact lines" : "");
    if (ry > 1)
        fprintf(stderr, ", 1 row in %d drawn", ry);
    if (rx > 1)
        fprintf(stderr, ", 1 column in %d drawn", rx);
    if (zoom > 1)
        fprintf(stderr, ", enlarged %dx", zoom);
    fprintf(stderr, "\n");
    free(pic);
    free(hd);
    free(out);
    free(vfrac);
    free(vodd);
    return 0;
}

#endif /* CRT_M65_NO_MAIN */
