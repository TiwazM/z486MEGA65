/*
 * z486 for MEGA65: W32ACL.COM, the Tseng ET4000/W32i's MMU region and accelerator (ACL) at work
 * (CORE/sv/w32/w32_acl.sv; plan 2026-12-11, phase 3).
 *
 * W32ACL [/T]     /T: the four tests only, no speed measurement (the system simulation)
 *
 * Sets VESA mode 101h (640x480, 256 colours) through the BIOS, finds the MMU region the mode
 * left (CRTC 36h bit 3 or 5 without bit 4; GDC 6's memory map 01: B8000h, 10/11: A8000h; its
 * register page at +6000h), and runs, reading every result back through the banked window
 * (3CDh/3CBh) and comparing it with what it must be:
 *   fill    an XY block of 200x100 at (0,0) from a 4-byte pattern at video memory 1F0000h
 *           (ROP F0h, pattern wrap 4 bytes x 1 row), started by the write to A3h; then the
 *           internal registers read back (80h, 8Ch, 98h, 9Ch, A0h)
 *   copy    that block to (300,150): ROP CCh, the source in video memory, no wraps
 *   mix     a 32x16 block at (0,200) over bytes of 5Ah, the mix from the CPU (control routing
 *           2, a dword a row through aperture 0 with MMU control bit 0): foreground ROP F0h
 *           (the pattern), background AAh (the destination stays)
 *   source  a 16x8 block at (100,220), the source from the CPU (control routing 1, dwords
 *           through aperture 0), ROP CCh
 * and then (without /T) measures for 2 seconds each: the ACL filling the screen (640x480), the
 * ACL copying its top half to the bottom half, the CPU filling the screen through the banked
 * window (rep stosd), the CPU copying 128 KB from banks 0/1 to 2/3 (rep movsd, read and write
 * banks apart). Text mode back, the results printed. Build: tools/dos/build.sh. GPL-3.0.
 */
        .code16
        .intel_syntax noprefix

        .globl  _start
_start:
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax

        mov     si, 0x81                        /* /T anywhere */
1:      lodsb
        cmp     al, 13
        je      2f
        cmp     al, '/'
        jne     1b
        mov     al, [si]
        and     al, 0xDF
        cmp     al, 'T'
        jne     1b
        mov     byte ptr [quick], 1
2:
        mov     ax, 0x4F02
        mov     bx, 0x0101
        int     0x10
        cmp     ax, 0x004F
        je      3f
        mov     dx, offset s_nomode
        call    puts
        mov     ax, 0x4C01
        int     0x21
3:
        /* where the mode left the MMU region */
        mov     dx, 0x3D4
        mov     al, 0x36
        out     dx, al
        inc     dx
        in      al, dx
        mov     [cr36], al
        mov     dx, 0x3CE
        mov     al, 6
        out     dx, al
        inc     dx
        in      al, dx
        shr     al, 2
        and     al, 3
        mov     [map], al
        mov     word ptr [mmuseg], 0
        test    byte ptr [cr36], 0x10
        jnz     4f
        test    byte ptr [cr36], 0x28
        jz      4f
        mov     ax, 0xB800
        cmp     byte ptr [map], 1
        je      5f
        mov     ax, 0xA800
        cmp     byte ptr [map], 2
        jae     5f
4:      jmp     the_end                         /* no MMU region: report */
5:      mov     [mmuseg], ax
        add     ax, 0x600
        mov     [regseg], ax

        /* the screen cleared (banks 0..4), the pattern at 1F0000h */
        mov     ax, 0xA000
        mov     es, ax
        xor     bl, bl
6:      mov     al, bl
        call    setbank
        xor     di, di
        xor     eax, eax
        mov     cx, 16384
        rep     stosd
        inc     bl
        cmp     bl, 5
        jb      6b
        mov     al, 31
        call    setbank
        mov     dword ptr es:[0], 0x11223344
        mov     byte ptr [curbank], 0xFF

        mov     bx, 0x13                        /* every aperture to video memory */
        xor     al, al
        call    acl_wr8

        /* ---- fill */
        mov     bx, 0x80
        mov     eax, 0x001F0000
        call    acl_wr32
        mov     bx, 0x84
        xor     eax, eax
        call    acl_wr32
        mov     bx, 0x88
        xor     eax, eax
        call    acl_wr32
        mov     bx, 0x8C
        mov     eax, 0x0002027F                 /* destination offset 639, vbus 4 bytes */
        call    acl_wr32
        mov     bx, 0x90
        mov     eax, 0x00770002                 /* pattern 4 bytes x 1 row, source no wrap */
        call    acl_wr32
        mov     bx, 0x98
        mov     eax, (99 << 16) | 199
        call    acl_wr32
        mov     bx, 0x9C
        mov     eax, 0xF0F00000                 /* routing 0, ROPs F0h */
        call    acl_wr32
        mov     bx, 0xA0
        xor     eax, eax                        /* (0,0): the start */
        call    acl_wr32
        call    acl_wait
        mov     si, offset r_fill
        jc      t_timeout1
        mov     word ptr [vx0], 0
        mov     word ptr [vy0], 0
        mov     word ptr [vw], 200
        mov     word ptr [vh], 100
        mov     byte ptr [vkind], 1
        call    verify
        jmp     t_regs
t_timeout1:
        mov     byte ptr [si], 2
t_regs:
        /* the internal registers */
        mov     si, offset regchk
7:      mov     bx, [si]
        or      bx, bx
        jz      8f
        call    acl_rd32
        cmp     eax, [si + 2]
        jne     9f
        add     si, 6
        jmp     7b
9:      mov     byte ptr [r_regs], 1
        mov     [regbad], bx
        mov     [reggot], eax
8:
        /* ---- copy */
        mov     bx, 0x84
        xor     eax, eax
        call    acl_wr32
        mov     bx, 0x88
        mov     eax, 639 << 16                  /* source offset 639 */
        call    acl_wr32
        mov     bx, 0x90
        mov     eax, 0x00770077
        call    acl_wr32
        mov     bx, 0x9C
        mov     eax, 0xCCCC0000
        call    acl_wr32
        mov     bx, 0xA0
        mov     eax, 150 * 640 + 300
        call    acl_wr32
        call    acl_wait
        mov     si, offset r_copy
        jc      10f
        mov     word ptr [vx0], 300
        mov     word ptr [vy0], 150
        mov     byte ptr [vkind], 1             /* the fill's bytes */
        call    verify
        jmp     11f
10:     mov     byte ptr [si], 2
11:
        /* ---- mix from the CPU */
        xor     cx, cx                          /* the block's area: 5Ah */
12:     xor     bx, bx
13:     mov     ax, cx
        add     ax, 200
        mov     dx, 640
        mul     dx
        add     ax, bx
        adc     dx, 0
        push    bx
        mov     bl, 0x5A
        call    wrlin
        pop     bx
        inc     bx
        cmp     bx, 32
        jb      13b
        inc     cx
        cmp     cx, 16
        jb      12b

        mov     bx, 0x80
        mov     eax, 0x001F0000
        call    acl_wr32
        mov     bx, 0x88
        xor     eax, eax
        call    acl_wr32
        mov     bx, 0x90
        mov     eax, 0x00770002
        call    acl_wr32
        mov     bx, 0x98
        mov     eax, (15 << 16) | 31
        call    acl_wr32
        mov     bx, 0x9C
        mov     eax, 0xF0AA0002                 /* routing 2: mix; background AAh */
        call    acl_wr32
        mov     bx, 0xA0
        mov     eax, 200 * 640
        call    acl_wr32
        mov     bx, 0x13
        mov     al, 1
        call    acl_wr8
        mov     es, [mmuseg]
        xor     cx, cx
14:     call    mixval
        mov     es:[0], eax
        inc     cx
        cmp     cx, 16
        jb      14b
        mov     bx, 0x13
        xor     al, al
        call    acl_wr8
        call    acl_wait
        mov     si, offset r_mix
        jc      15f
        mov     word ptr [vx0], 0
        mov     word ptr [vy0], 200
        mov     word ptr [vw], 32
        mov     word ptr [vh], 16
        mov     byte ptr [vkind], 3
        call    verify
        jmp     16f
15:     mov     byte ptr [si], 2
16:
        /* ---- source from the CPU */
        mov     bx, 0x88
        xor     eax, eax
        call    acl_wr32
        mov     bx, 0x90
        mov     eax, 0x00770077
        call    acl_wr32
        mov     bx, 0x98
        mov     eax, (7 << 16) | 15
        call    acl_wr32
        mov     bx, 0x9C
        mov     eax, 0xCCCC0001                 /* routing 1: source */
        call    acl_wr32
        mov     bx, 0xA0
        mov     eax, 220 * 640 + 100
        call    acl_wr32
        mov     bx, 0x13
        mov     al, 1
        call    acl_wr8
        mov     es, [mmuseg]
        xor     cx, cx                          /* bytes (row * 16 + column) ^ A5h */
17:     mov     al, cl
        mov     ah, al
        inc     ah
        shl     eax, 16
        mov     al, cl
        add     al, 2
        mov     ah, al
        inc     ah
        rol     eax, 16
        xor     eax, 0xA5A5A5A5
        mov     es:[0], eax
        add     cx, 4
        cmp     cx, 128
        jb      17b
        mov     bx, 0x13
        xor     al, al
        call    acl_wr8
        call    acl_wait
        mov     si, offset r_src
        jc      18f
        mov     word ptr [vx0], 100
        mov     word ptr [vy0], 220
        mov     word ptr [vw], 16
        mov     word ptr [vh], 8
        mov     byte ptr [vkind], 4
        call    verify
        jmp     19f
18:     mov     byte ptr [si], 2
19:
        cmp     byte ptr [quick], 0
        jne     the_end

        /* ---- speeds: the ACL filling the screen */
        mov     bx, 0x80
        mov     eax, 0x001F0000
        call    acl_wr32
        mov     bx, 0x88
        mov     eax, 639 << 16
        call    acl_wr32
        mov     bx, 0x90
        mov     eax, 0x00770002
        call    acl_wr32
        mov     bx, 0x98
        mov     eax, (479 << 16) | 639
        call    acl_wr32
        mov     bx, 0x9C
        mov     eax, 0xF0F00000
        call    acl_wr32
        call    tick_start
20:     mov     bx, 0xA0
        xor     eax, eax
        call    acl_wr32
        call    acl_wait
        inc     word ptr [iters]
        call    tick_over
        jnc     20b
        mov     ax, [iters]
        mov     [n_aclfill], ax

        /* the ACL copying the top half to the bottom half */
        mov     bx, 0x84
        xor     eax, eax
        call    acl_wr32
        mov     bx, 0x90
        mov     eax, 0x00770077
        call    acl_wr32
        mov     bx, 0x98
        mov     eax, (239 << 16) | 639
        call    acl_wr32
        mov     bx, 0x9C
        mov     eax, 0xCCCC0000
        call    acl_wr32
        call    tick_start
21:     mov     bx, 0xA0
        mov     eax, 240 * 640
        call    acl_wr32
        call    acl_wait
        inc     word ptr [iters]
        call    tick_over
        jnc     21b
        mov     ax, [iters]
        mov     [n_aclcopy], ax

        /* the CPU filling the screen */
        mov     ax, 0xA000
        mov     es, ax
        call    tick_start
22:     xor     bl, bl
23:     mov     al, bl
        call    setbank
        xor     di, di
        mov     eax, 0x3C3C3C3C
        mov     cx, 16384
        cmp     bl, 4
        jb      24f
        mov     cx, (307200 - 4 * 65536) / 4
24:     rep     stosd
        inc     bl
        cmp     bl, 5
        jb      23b
        inc     word ptr [iters]
        call    tick_over
        jnc     22b
        mov     ax, [iters]
        mov     [n_cpufill], ax

        /* the CPU copying banks 0/1 to 2/3 */
        call    tick_start
25:     xor     bl, bl
26:     mov     al, bl                          /* read bank bl, write bank bl + 2 */
        shl     al, 4
        or      al, bl
        add     al, 2
        mov     dx, 0x3CD
        out     dx, al
        xor     al, al
        mov     dx, 0x3CB
        out     dx, al
        push    ds
        mov     ax, 0xA000
        mov     ds, ax
        mov     es, ax
        xor     si, si
        xor     di, di
        mov     cx, 16384
        rep     movsd
        pop     ds
        inc     bl
        cmp     bl, 2
        jb      26b
        inc     word ptr [iters]
        call    tick_over
        jnc     25b
        mov     ax, [iters]
        mov     [n_cpucopy], ax

the_end:
        mov     ax, 0x0003
        int     0x10
        push    cs
        pop     es
        cmp     word ptr [mmuseg], 0
        jne     30f
        mov     dx, offset s_nommu
        call    puts
        mov     al, [cr36]
        call    puthex
        mov     dx, offset s_map
        call    puts
        mov     al, [map]
        call    puthex
        mov     dx, offset s_crlf
        call    puts
        mov     ax, 0x4C01
        int     0x21
30:
        mov     dx, offset s_head
        call    puts
        mov     ax, [mmuseg]
        call    puthex16
        mov     dx, offset s_cr36
        call    puts
        mov     al, [cr36]
        call    puthex
        mov     dx, offset s_map
        call    puts
        mov     al, [map]
        call    puthex
        mov     dx, offset s_crlf
        call    puts

        mov     dx, offset s_fill
        mov     si, offset r_fill
        call    report
        mov     dx, offset s_regs
        call    puts
        cmp     byte ptr [r_regs], 0
        jne     31f
        mov     dx, offset s_ok
        call    puts
        jmp     32f
31:     mov     dx, offset s_regbad
        call    puts
        mov     ax, [regbad]
        call    puthex
        mov     dl, ' '
        call    putc
        mov     eax, [reggot]
        push    ax
        shr     eax, 16
        call    puthex16
        pop     ax
        call    puthex16
        mov     dx, offset s_crlf
        call    puts
32:     mov     dx, offset s_copy
        mov     si, offset r_copy
        call    report
        mov     dx, offset s_mix
        mov     si, offset r_mix
        call    report
        mov     dx, offset s_src
        mov     si, offset r_src
        call    report

        cmp     byte ptr [quick], 0
        jne     33f
        mov     dx, offset s_sp1
        mov     ax, [n_aclfill]
        mov     bx, 15536
        call    speed
        mov     dx, offset s_sp2
        mov     ax, [n_aclcopy]
        mov     bx, 7768
        call    speed
        mov     dx, offset s_sp3
        mov     ax, [n_cpufill]
        mov     bx, 15536
        call    speed
        mov     dx, offset s_sp4
        mov     ax, [n_cpucopy]
        mov     bx, 6629
        call    speed
33:
        mov     al, [r_fill]
        or      al, [r_regs]
        or      al, [r_copy]
        or      al, [r_mix]
        or      al, [r_src]
        mov     ah, 0x4C
        int     0x21

/* ------------------------------------------------------------------------------------------- */

/* the result line: DX the name, SI its result byte (0 ok, 1 wrong: x, y, got, expected; 2 the
   ACL stayed busy) */
report:
        call    puts
        cmp     byte ptr [si], 0
        jne     1f
        mov     dx, offset s_ok
        jmp     puts
1:      cmp     byte ptr [si], 2
        jne     2f
        mov     dx, offset s_busy
        jmp     puts
2:      mov     dx, offset s_wrong
        call    puts
        mov     ax, [si + 1]
        call    putdec
        mov     dl, ','
        call    putc
        mov     ax, [si + 3]
        call    putdec
        mov     dx, offset s_got
        call    puts
        mov     al, [si + 5]
        call    puthex
        mov     dx, offset s_exp
        call    puts
        mov     al, [si + 6]
        call    puthex
        mov     dx, offset s_crlf
        jmp     puts

/* "name N.N MB/s": DX the name, AX iterations in 36 ticks, BX = MB/s x 10000 an iteration */
speed:
        call    puts
        mul     bx
        mov     bx, 10000
        div     bx                              /* tenths of MB/s */
        xor     dx, dx
        mov     bx, 10
        div     bx
        push    dx
        call    putdec
        mov     dl, '.'
        call    putc
        pop     dx
        add     dl, '0'
        call    putc
        mov     dx, offset s_mbs
        jmp     puts

/* the block (vx0, vy0, vw x vh) against what it must be (vkind 1: the pattern byte for x mod 4;
   3: mix bit x of row y ? pattern : 5Ah; 4: (y * 16 + x) ^ A5h); SI the result byte */
verify:
        mov     ax, 0xA000
        mov     es, ax
        mov     byte ptr [curbank], 0xFF
        xor     cx, cx                          /* y */
1:      xor     bx, bx                          /* x */
2:      /* expected in AH */
        cmp     byte ptr [vkind], 4
        jne     21f
        mov     ah, cl
        shl     ah, 4
        add     ah, bl
        xor     ah, 0xA5
        jmp     4f
21:     cmp     byte ptr [vkind], 3
        jne     22f
        push    cx
        call    mixval
        pop     cx
        push    cx
        mov     cl, bl
        shr     eax, cl
        pop     cx
        mov     ah, 0x5A
        test    al, 1
        jz      4f
22:     mov     al, bl
        and     al, 3
        push    bx
        mov     bx, offset pattern
        xlat
        pop     bx
        mov     ah, al
4:      /* the byte */
        push    ax
        mov     ax, cx
        add     ax, [vy0]
        mov     dx, 640
        mul     dx
        add     ax, bx
        adc     dx, 0
        add     ax, [vx0]
        adc     dx, 0
        call    rdlin
        mov     dl, al
        pop     ax
        cmp     dl, ah
        je      5f
        mov     byte ptr [si], 1
        mov     [si + 1], bx
        mov     [si + 3], cx
        mov     [si + 5], dl
        mov     [si + 6], ah
        ret
5:      inc     bx
        cmp     bx, [vw]
        jb      2b
        inc     cx
        cmp     cx, [vh]
        jb      1b
        mov     byte ptr [si], 0
        ret

/* EAX = row CX's mix dword, F0F0AA55h ^ (CX * 01010101h) */
mixval:
        movzx   eax, cl
        imul    eax, eax, 0x01010101
        xor     eax, 0xF0F0AA55
        ret

/* AL = the byte at video memory DX:AX (banked window; ES = A000h) */
rdlin:
        push    bx
        mov     bx, ax
        mov     al, dl
        cmp     al, [curbank]
        je      1f
        mov     [curbank], al
        call    setbank
1:      mov     al, es:[bx]
        pop     bx
        ret

/* the byte BL to video memory DX:AX */
wrlin:
        push    es
        push    di
        push    ax
        mov     di, 0xA000
        mov     es, di
        mov     di, ax
        mov     al, dl
        call    setbank
        mov     byte ptr [curbank], 0xFF
        mov     es:[di], bl
        pop     ax
        pop     di
        pop     es
        ret

/* video memory bank AL (0..63) for writes and reads: 3CDh low/high nibbles, 3CBh bits 1:0/5:4 */
setbank:
        push    ax
        push    dx
        mov     ah, al
        and     al, 0x0F
        mov     dl, al
        shl     dl, 4
        or      al, dl
        mov     dx, 0x3CD
        out     dx, al
        mov     al, ah
        shr     al, 4
        and     al, 3
        mov     dl, al
        shl     dl, 4
        or      al, dl
        mov     dx, 0x3CB
        out     dx, al
        pop     dx
        pop     ax
        ret

/* the register page: BX the register, EAX / AL the value */
acl_wr32:
        push    es
        mov     es, [regseg]
        mov     es:[bx], eax
        pop     es
        ret
acl_wr8:
        push    es
        mov     es, [regseg]
        mov     es:[bx], al
        pop     es
        ret
acl_rd32:
        push    es
        mov     es, [regseg]
        mov     eax, es:[bx]
        pop     es
        ret

/* until the ACL is idle (status 36h bit 1 clear); CF set after 2 seconds */
acl_wait:
        push    es
        push    ax
        push    dx
        mov     es, [regseg]
        mov     dx, 40
1:      test    byte ptr es:[0x36], 2
        jz      3f
        push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, es:[0x46C]
        pop     es
        cmp     ax, [w_tick]
        je      1b
        mov     [w_tick], ax
        dec     dx
        jnz     1b
        stc
        jmp     4f
3:      clc
4:      pop     dx
        pop     ax
        pop     es
        ret

/* the measurement: from a tick's start, iters = 0; tick_over: CF once 36 ticks have passed */
tick_start:
        push    es
        push    ax
        xor     ax, ax
        mov     es, ax
        mov     ax, es:[0x46C]
1:      cmp     ax, es:[0x46C]
        je      1b
        mov     ax, es:[0x46C]
        mov     [t0], ax
        mov     word ptr [iters], 0
        pop     ax
        pop     es
        ret
tick_over:
        push    es
        push    ax
        xor     ax, ax
        mov     es, ax
        mov     ax, es:[0x46C]
        sub     ax, [t0]
        cmp     ax, 36
        cmc
        pop     ax
        pop     es
        ret

puts:
        push    ax
        mov     ah, 0x09
        int     0x21
        pop     ax
        ret
putc:
        push    ax
        mov     ah, 0x02
        int     0x21
        pop     ax
        ret
/* AX as four hex digits, AL as two */
puthex16:
        push    ax
        mov     al, ah
        call    puthex
        pop     ax
puthex:
        push    ax
        push    ax
        shr     al, 4
        call    hexdig
        pop     ax
        and     al, 0x0F
        call    hexdig
        pop     ax
        ret
hexdig:
        push    dx
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      mov     dl, al
        call    putc
        pop     dx
        ret
/* AX in decimal */
putdec:
        push    ax
        push    bx
        push    cx
        push    dx
        mov     bx, 10
        xor     cx, cx
1:      xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     1b
2:      pop     dx
        add     dl, '0'
        call    putc
        loop    2b
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

quick:  .byte   0
cr36:   .byte   0
map:    .byte   0
mmuseg: .word   0
regseg: .word   0
curbank: .byte  0xFF
vx0:    .word   0
vy0:    .word   0
vw:     .word   0
vh:     .word   0
vkind:  .byte   0
w_tick: .word   0
t0:     .word   0
iters:  .word   0
n_aclfill: .word 0
n_aclcopy: .word 0
n_cpufill: .word 0
n_cpucopy: .word 0
regbad: .word   0
reggot: .long   0
pattern: .byte  0x44, 0x33, 0x22, 0x11
/* each: 0 ok, 1 wrong (x, y words, got, expected), 2 busy */
r_fill: .byte   1, 0, 0, 0, 0, 0, 0
r_regs: .byte   0
r_copy: .byte   1, 0, 0, 0, 0, 0, 0
r_mix:  .byte   1, 0, 0, 0, 0, 0, 0
r_src:  .byte   1, 0, 0, 0, 0, 0, 0
/* the internal registers after the fill: register, value */
regchk: .word   0x80
        .long   0x001F0000
        .word   0x8C
        .long   0x0002027F
        .word   0x98
        .long   (99 << 16) | 199
        .word   0x9C
        .long   0xF0F00000
        .word   0xA0
        .long   0
        .word   0

s_nomode: .ascii "W32ACL: the BIOS does not set VESA mode 101h\r\n$"
s_nommu:  .ascii "W32ACL: mode 101h left no MMU region: CRTC 36h $"
s_head:   .ascii "W32ACL: mode 101h, the MMU region at segment $"
s_cr36:   .ascii "h (CRTC 36h $"
s_map:    .ascii ", memory map $"
s_crlf:   .ascii "\r\n$"
s_fill:   .ascii "  fill 200x100, pattern F0:   $"
s_regs:   .ascii "  internal registers:         $"
s_copy:   .ascii "  copy 200x100, ROP CC:       $"
s_mix:    .ascii "  mix from the CPU 32x16:     $"
s_src:    .ascii "  source from the CPU 16x8:   $"
s_ok:     .ascii "ok\r\n$"
s_busy:   .ascii "FAILED: the ACL stays busy\r\n$"
s_wrong:  .ascii "FAILED at x,y $"
s_got:    .ascii ": $"
s_exp:    .ascii "h, expected $"
s_regbad: .ascii "FAILED: register $"
s_sp1:    .ascii "  ACL fill 640x480:   $"
s_sp2:    .ascii "  ACL copy 640x240:   $"
s_sp3:    .ascii "  CPU fill 640x480:   $"
s_sp4:    .ascii "  CPU copy 128 KB:    $"
s_mbs:    .ascii " MB/s\r\n$"
