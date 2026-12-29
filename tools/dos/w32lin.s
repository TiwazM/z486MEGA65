/*
 * z486 for MEGA65: W32LIN.COM, the ET4000/W32i's CRTC 30h linear window at 64 MB, directly above
 * the R6's 64 MB of RAM, where UniVBE puts it (The 11th Hour's game player: CR30 = 10h); plan
 * 2026-12-11.
 *
 * W32LIN [base]   base = CR30 in hex, 4 MB units (default 10: 64 MB)
 * W32LIN /V       the BIOS's VESA 2.0 linear framebuffer instead (the firmware's W32_PATCH):
 *                 4F00h with "VBE2" (version), 4F01h for 101h (attributes bit 7, PhysBasePtr
 *                 = the base), 4F02h with BX = 4101h; the BIOS must set CR30 and CR36 bit 4
 *                 itself, W32LIN only reads them
 *
 * Sets VESA mode 101h, moves the window to the base (CR30, CR36 bit 4) and, through the BIOS's
 * block move (INT 15h AH=87h, protected mode without paging):
 *   1. writes 4 KB at 64 MB + 64 KB through the window and reads it back,
 *   2. compares it with video memory bank 1 through the banked window at A0000h (3CDh/3CBh),
 *   3. writes other bytes there through the banked window and reads them through the linear
 *      window: the CPU must not cache the window (z486_pkg.sv is_device_page with
 *      Z486_DEVICE_FROM_64MB), or it reads the old bytes.
 * Puts CR30, CR36 and text mode back and prints the three results and the first 8 bytes each read
 * got. Build: tools/dos/build.sh.
 * Licensed under GPL v3.
 */
        .code16
        .intel_syntax noprefix

        .globl  _start
_start:
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     dx, 16
        mul     dx                              /* DX:AX = the program's physical address */
        mov     [segphys], ax
        mov     [segphys + 2], dx
        call    parse_arg
        cmp     byte ptr [vflag], 0
        je      0f
        call    vbe2                            /* the BIOS's own linear mode */
        jnc     5f
        jmp     9f
0:      mov     al, [base]                      /* the window: base * 4 MB + 64 KB */
        xor     ah, ah
        shl     ax, 6
        inc     ax
        mov     [linhi], ax

        mov     ax, 0x4F02
        mov     bx, 0x101
        int     0x10
        cmp     ax, 0x004F
        je      1f
        mov     dx, offset s_nomode
        call    puts
        jmp     9f
1:
        mov     al, 0x30
        call    crtc_rd
        mov     [cr30_old], al
        mov     al, 0x36
        call    crtc_rd
        mov     [cr36_old], al
        mov     al, 0x30
        mov     ah, [base]
        call    crtc_wr
        mov     al, 0x36
        mov     ah, [cr36_old]
        or      ah, 0x10                        /* the linear window on */
        call    crtc_wr

5:      mov     di, offset bufa
        mov     bl, 0
        call    pattern
        mov     di, offset bufb
        mov     bl, 0xFF
        call    pattern

        /* 1. bufa -> the window, the window -> bufc */
        mov     si, offset bufa
        call    physof
        mov     [srcp], ax
        mov     [srcp + 2], dx
        mov     word ptr [dstp], 0x0000
        mov     ax, [linhi]                     /* the window + 64 KB */
        mov     [dstp + 2], ax
        call    move87
        jc      8f
        call    rd_lin
        jc      8f
        mov     si, offset bufc
        mov     di, offset got1
        movsw
        movsw
        movsw
        movsw
        mov     si, offset bufa
        call    cmp_c
        mov     [r_lin], al

        /* 2. bank 1 through A0000h */
        mov     al, 1
        call    setbank
        push    es
        mov     ax, 0xA000
        mov     es, ax
        mov     si, offset bufa
        xor     di, di
        mov     cx, 4096
        repe    cmpsb
        pop     es
        mov     al, 1
        je      2f
        mov     al, 0
2:      mov     [r_bank], al

        /* 3. bufb through A0000h, the window -> bufc */
        push    es
        mov     ax, 0xA000
        mov     es, ax
        mov     si, offset bufb
        xor     di, di
        mov     cx, 4096
        rep     movsb
        pop     es
        call    rd_lin
        jc      8f
        mov     si, offset bufc
        mov     di, offset got2
        movsw
        movsw
        movsw
        movsw
        mov     si, offset bufb
        call    cmp_c
        mov     [r_fresh], al
        mov     byte ptr [ok87], 1

8:      mov     al, 0
        call    setbank
        mov     al, 0x36
        mov     ah, [cr36_old]
        call    crtc_wr
        mov     al, 0x30
        mov     ah, [cr30_old]
        call    crtc_wr
        mov     ax, 0x0003
        int     0x10

        mov     dx, offset s_head
        call    puts
        mov     al, [base]
        call    puthex
        mov     dx, offset s_head2
        call    puts
        cmp     byte ptr [vflag], 0
        je      4f
        call    vbe2_show
4:      cmp     byte ptr [ok87], 0
        jne     3f
        mov     dx, offset s_no87
        call    puts
        jmp     9f
3:      mov     dx, offset s_lin
        call    puts
        mov     al, [r_lin]
        call    okbad
        mov     si, offset got1
        mov     di, offset bufa
        call    show8
        mov     dx, offset s_bank
        call    puts
        mov     al, [r_bank]
        call    okbad
        mov     dx, offset s_fresh
        call    puts
        mov     al, [r_fresh]
        call    okbad
        mov     si, offset got2
        mov     di, offset bufb
        call    show8
9:      mov     ax, 0x4C00
        int     0x21

/* W32LIN /V: 4F00h ("VBE2" in, "VESA" and the version out), 4F01h for 101h (its attributes and
 * PhysBasePtr: the base and linhi), CR30/CR36 as they were, 4F02h with BX = 4101h, CR30/CR36 as
 * the BIOS left them. bufc holds the two blocks. CF (and a message) when something fails. */
vbe2:
        mov     word ptr [bufc], 0x4256         /* "VBE2" */
        mov     word ptr [bufc + 2], 0x3245
        mov     di, offset bufc
        mov     ax, 0x4F00
        int     0x10
        cmp     ax, 0x004F
        jne     8f
        cmp     word ptr [bufc], 0x4556         /* "VESA" */
        jne     8f
        mov     ax, [bufc + 4]
        mov     [vver], ax
        mov     di, offset bufc + 512
        mov     cx, 0x101
        mov     ax, 0x4F01
        int     0x10
        cmp     ax, 0x004F
        jne     8f
        mov     al, [bufc + 512]
        mov     [mattr], al
        mov     ax, [bufc + 512 + 0x28]
        mov     [physb], ax
        mov     ax, [bufc + 512 + 0x2A]
        mov     [physb + 2], ax
        test    byte ptr [mattr], 0x80
        jz      7f
        or      ax, ax
        jz      7f
        mov     [linhi], ax                     /* PhysBasePtr + 64 KB */
        inc     word ptr [linhi]
        shr     ax, 6                           /* bits 31..22: CR30 */
        mov     [base], al
        mov     al, 0x30
        call    crtc_rd
        mov     [cr30_old], al
        mov     al, 0x36
        call    crtc_rd
        mov     [cr36_old], al
        mov     ax, 0x4F02
        mov     bx, 0x4101
        int     0x10
        cmp     ax, 0x004F
        jne     6f
        mov     al, 0x30
        call    crtc_rd
        mov     [cr30_new], al
        mov     al, 0x36
        call    crtc_rd
        mov     [cr36_new], al
        clc
        ret
6:      mov     dx, offset s_noset
        jmp     5f
7:      mov     dx, offset s_nolfb
        jmp     5f
8:      mov     dx, offset s_novbe
5:      call    puts
        call    vbe2_show
        stc
        ret

/* "W32LIN: VESA vvvv, mode 0101 attributes aa, PhysBasePtr pppppppp, after 4F02h 4101h CR30 xx
 * CR36 yy" */
vbe2_show:
        mov     dx, offset s_vver
        call    puts
        mov     al, [vver + 1]
        call    puthex
        mov     al, [vver]
        call    puthex
        mov     dx, offset s_vattr
        call    puts
        mov     al, [mattr]
        call    puthex
        mov     dx, offset s_vphys
        call    puts
        mov     al, [physb + 3]
        call    puthex
        mov     al, [physb + 2]
        call    puthex
        mov     al, [physb + 1]
        call    puthex
        mov     al, [physb]
        call    puthex
        mov     dx, offset s_vcrtc
        call    puts
        mov     al, [cr30_new]
        call    puthex
        mov     dx, offset s_vcr36
        call    puts
        mov     al, [cr36_new]
        call    puthex
        mov     dx, offset s_close
        call    puts
        ret

/* the window + 64 KB -> bufc; CF on an INT 15h error */
rd_lin:
        mov     word ptr [srcp], 0x0000
        mov     ax, [linhi]
        mov     [srcp + 2], ax
        mov     si, offset bufc
        call    physof
        mov     [dstp], ax
        mov     [dstp + 2], dx
        jmp     move87

/* AL = 1 when bufc equals the 4 KB at SI */
cmp_c:
        mov     di, offset bufc
        mov     cx, 4096
        repe    cmpsb
        mov     al, 1
        je      1f
        mov     al, 0
1:      ret

/* 4 KB from [srcp] to [dstp] (physical addresses) with INT 15h AH=87h; CF on an error */
move87:
        mov     ax, [srcp]
        mov     [gdt + 0x12], ax
        mov     al, [srcp + 2]
        mov     [gdt + 0x14], al
        mov     al, [srcp + 3]
        mov     [gdt + 0x17], al
        mov     ax, [dstp]
        mov     [gdt + 0x1A], ax
        mov     al, [dstp + 2]
        mov     [gdt + 0x1C], al
        mov     al, [dstp + 3]
        mov     [gdt + 0x1F], al
        mov     si, offset gdt
        mov     cx, 2048                        /* words */
        mov     ah, 0x87
        int     0x15
        ret

/* SI = an offset in the program -> DX:AX its physical address */
physof:
        mov     ax, [segphys]
        mov     dx, [segphys + 2]
        add     ax, si
        adc     dx, 0
        ret

/* 4 KB at DI: byte i = (low(i) * 13 + high(i) + 21h) ^ BL */
pattern:
        xor     si, si
1:      mov     ax, si
        mov     cl, ah
        mov     dl, 13
        mul     dl
        add     al, cl
        add     al, 0x21
        xor     al, bl
        stosb
        inc     si
        cmp     si, 4096
        jb      1b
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

/* AL = CRTC register AL */
crtc_rd:
        push    dx
        mov     dx, 0x3D4
        out     dx, al
        inc     dx
        in      al, dx
        pop     dx
        ret

/* CRTC register AL = AH */
crtc_wr:
        push    dx
        mov     dx, 0x3D4
        out     dx, al
        inc     dx
        mov     al, ah
        out     dx, al
        pop     dx
        ret

/* "  read xx xx .. (expected yy yy ..)": 8 bytes at SI, 8 at DI */
show8:
        mov     dx, offset s_read
        call    puts
        call    hex8
        mov     dx, offset s_exp
        call    puts
        mov     si, di
        call    hex8
        mov     dx, offset s_close
        jmp     puts
hex8:
        mov     cx, 8
1:      lodsb
        call    puthex
        mov     dl, ' '
        mov     ah, 0x02
        int     0x21
        loop    1b
        ret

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
        push    ax
        push    dx
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      mov     dl, al
        mov     ah, 0x02
        int     0x21
        pop     dx
        pop     ax
        ret

/* the command line: an optional base in hex, or /V */
parse_arg:
        mov     si, 0x81
1:      lodsb
        cmp     al, ' '
        je      1b
        cmp     al, 0x0D
        je      3f
        cmp     al, '/'
        jne     5f
        lodsb
        and     al, 0xDF
        cmp     al, 'V'
        jne     3f
        mov     byte ptr [vflag], 1
        jmp     1b
5:
        xor     bl, bl
2:      cmp     al, '0'
        jb      3f
        cmp     al, '9'
        jbe     4f
        and     al, 0xDF
        cmp     al, 'A'
        jb      3f
        cmp     al, 'F'
        ja      3f
        sub     al, 7
4:      sub     al, '0'
        shl     bl, 4
        or      bl, al
        mov     [base], bl
        lodsb
        jmp     2b
3:      ret

okbad:
        mov     dx, offset s_ok
        or      al, al
        jnz     1f
        mov     dx, offset s_bad
1:      jmp     puts

puts:
        push    ax
        mov     ah, 0x09
        int     0x21
        pop     ax
        ret

s_nomode: .ascii "W32LIN: the BIOS does not set VESA mode 0101\r\n$"
s_head:   .ascii "W32LIN: linear window at CR30 $"
s_head2:  .ascii "h\r\n$"
s_read:   .ascii "  read $"
s_exp:    .ascii "(expected $"
s_close:  .ascii ")\r\n$"
s_no87:   .ascii "W32LIN: INT 15h AH=87h failed\r\n$"
s_lin:    .ascii "W32LIN: write and read through the window: $"
s_bank:   .ascii "W32LIN: the same bytes in bank 1 at A0000h: $"
s_fresh:  .ascii "W32LIN: a banked write read through the window: $"
s_ok:     .ascii "OK\r\n$"
s_bad:    .ascii "BAD\r\n$"
s_novbe:  .ascii "W32LIN: no VESA BIOS (4F00h/4F01h)\r\n$"
s_nolfb:  .ascii "W32LIN: the BIOS offers no linear framebuffer for 0101\r\n$"
s_noset:  .ascii "W32LIN: the BIOS does not set VESA mode 4101\r\n$"
s_vver:   .ascii "W32LIN: VESA $"
s_vattr:  .ascii ", 0101 attributes $"
s_vphys:  .ascii ", PhysBasePtr $"
s_vcrtc:  .ascii " (after 4F02h 4101h: CR30 $"
s_vcr36:  .ascii ", CR36 $"

base:     .byte  0x10
vflag:    .byte  0
mattr:    .byte  0
cr30_new: .byte  0
cr36_new: .byte  0
vver:     .word  0
physb:    .long  0
linhi:    .word  0
got1:     .space 8
got2:     .space 8
cr30_old: .byte  0
cr36_old: .byte  0
ok87:     .byte  0
r_lin:    .byte  0
r_bank:   .byte  0
r_fresh:  .byte  0
segphys:  .long  0
srcp:     .long  0
dstp:     .long  0

/* INT 15h AH=87h's descriptor table: dummy, GDT (the BIOS's), source, destination, BIOS CS, SS */
        .balign 8
gdt:      .word  0, 0, 0, 0
          .word  0, 0, 0, 0
          .word  0xFFFF, 0, 0x9300, 0
          .word  0xFFFF, 0, 0x9300, 0
          .word  0, 0, 0, 0
          .word  0, 0, 0, 0

        .balign 16
bufa:     .space 4096
bufb:     .space 4096
bufc:     .space 4096
