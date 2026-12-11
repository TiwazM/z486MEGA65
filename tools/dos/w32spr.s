/*
 * z486 for MEGA65: W32SPR.COM, the Tseng ET4000/W32i's sprite (hardware cursor) on the screen
 * (CORE/sv/w32/w32_sprite.sv and ascal's M2M-UPSTREAM w32-sprite; plan 2026-12-11, phase 2).
 *
 * W32SPR [mode] [/T]   mode = a VESA mode number in hex (default 101: 640x480, 256 colours;
 *                      also 103, 110, 111, 112, ...); /T ends by itself after 16 frames (the
 *                      system simulation)
 *
 * Sets the mode through the BIOS (VBE 4F02h), fills the screen with a pattern through the banked
 * window (3CDh, 3CBh), writes a 64x64 sprite image to video memory F0000h (off the screen in
 * every mode up to 640x480 at 24 bit) and turns the sprite on through the IMA port (217Ah/217Bh:
 * E8h-EAh the image's dword address, E0h/E1h x, E4h/E5h y, E2h/E6h the first column and row
 * shown, EFh bit 2 64x64, F7h bit 7 on). The image: an arrow (white, black outline) in the top
 * left, a block shown inverted (code 11) below it, a row of black/white checks below that, the
 * rest clear (code 10). The sprite counts video memory bytes across, so at 15/16 and 24 bit the
 * image is drawn 2 or 3 times as wide (the shapes look the same in every mode).
 *
 * The image is read back from video memory and compared (the result is printed at the end).
 * The cursor then bounces around the screen (also off the right and bottom edges). Keys: O
 * shows the image from column and row 8 (E2h/E6h, the left/top clipping), space pauses, Esc
 * ends (sprite off, text mode back). Build: tools/dos/build.sh. Licensed under GPL v3.
 */
        .code16
        .intel_syntax noprefix

        .globl  _start
_start:
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax

        call    parse_arg

        /* the mode's size and depth */
        mov     ax, 0x4F01
        mov     cx, [mode]
        mov     di, offset minfo
        int     0x10
        cmp     ax, 0x004F
        jne     bad_mode
        mov     ax, word ptr [minfo + 0x12]
        mov     [xres], ax
        mov     ax, word ptr [minfo + 0x14]
        mov     [yres], ax
        mov     ax, word ptr [minfo + 0x10]
        mov     [bpl], ax
        mov     al, byte ptr [minfo + 0x19]
        mov     [bpp], al
        add     al, 7
        shr     al, 3
        mov     [factor], al

        mov     ax, 0x4F02
        mov     bx, [mode]
        int     0x10
        cmp     ax, 0x004F
        jne     bad_mode

        call    fill
        call    make_image
        call    put_image
        call    check_image

        /* the sprite: image at F0000h (dword 3C000h), 64x64, from column and row 0 */
        mov     ax, 0x00E8
        call    ima_wr
        mov     ax, 0xC0E9
        call    ima_wr
        mov     ax, 0x03EA
        call    ima_wr
        mov     ax, 0x00E2
        call    ima_wr
        mov     ax, 0x00E6
        call    ima_wr
        mov     al, 0xEF
        call    ima_rd
        and     al, 0x8B
        mov     ah, al
        mov     al, 0xEF
        call    ima_wr
        mov     word ptr [x], 0
        mov     word ptr [y], 0
        call    spr_pos
        mov     ax, 0x80F7
        call    ima_wr

        mov     word ptr [ddx], 2
        mov     word ptr [ddy], 1
anim:
        call    vretrace
        call    spr_pos
        mov     ax, [x]
        add     ax, [ddx]
        js      1f
        cmp     ax, [xres]
        jb      2f
1:      neg     word ptr [ddx]
        mov     ax, [x]
        add     ax, [ddx]
2:      mov     [x], ax
        mov     ax, [y]
        add     ax, [ddy]
        js      3f
        cmp     ax, [yres]
        jb      4f
3:      neg     word ptr [ddy]
        mov     ax, [y]
        add     ax, [ddy]
4:      mov     [y], ax

        cmp     byte ptr [autoend], 0
        je      6f
        dec     byte ptr [autoend]
        jz      finish
6:      mov     ah, 0x01
        int     0x16
        jz      anim
        xor     ah, ah
        int     0x16
        cmp     al, 27
        je      finish
        cmp     al, ' '
        jne     5f
        xor     ah, ah                          /* paused: the next key goes on */
        int     0x16
        jmp     anim
5:      and     al, 0xDF
        cmp     al, 'O'
        jne     anim
        xor     byte ptr [clip], 8
        mov     ah, [clip]
        mov     al, 0xE2
        call    ima_wr
        mov     ah, [clip]
        mov     al, 0xE6
        call    ima_wr
        jmp     anim

finish:
        mov     ax, 0x00F7
        call    ima_wr
        mov     ax, 0x0003
        int     0x10
        mov     dx, offset s_done
        call    puts
        mov     ax, [mode]
        call    puthex16
        mov     dx, offset s_comma
        call    puts
        mov     ax, [xres]
        call    putdec
        mov     dl, 'x'
        call    putc
        mov     ax, [yres]
        call    putdec
        mov     dl, 'x'
        call    putc
        xor     ah, ah
        mov     al, [bpp]
        call    putdec
        mov     dx, offset s_tail
        call    puts
        mov     dx, offset s_imgok
        cmp     byte ptr [imgok], 0
        jne     7f
        mov     dx, offset s_imgbad
        call    puts
        mov     ax, [imgdiff]
        call    puthex16
        mov     dx, offset s_crlf
7:      call    puts
        mov     ax, 0x4C00
        int     0x21

bad_mode:
        mov     dx, offset s_bad
        call    puts
        mov     ax, [mode]
        call    puthex16
        mov     dx, offset s_crlf
        call    puts
        mov     ax, 0x4C01
        int     0x21

/* the command line's hex number, if any, into [mode] */
parse_arg:
        mov     si, 0x81
        xor     bx, bx
        xor     cx, cx
pa_loop:
        lodsb
        cmp     al, 13
        je      pa_end
        cmp     al, ' '
        jne     1f
        jcxz    pa_loop
        jmp     pa_end
1:      cmp     al, '0'
        jb      pa_end
        cmp     al, '9'
        jbe     2f
        and     al, 0xDF
        cmp     al, 'A'
        jb      pa_end
        cmp     al, 'F'
        ja      pa_end
        sub     al, 7
2:      sub     al, '0'
        shl     bx, 4
        or      bl, al
        inc     cx
        jmp     pa_loop
pa_end:
        jcxz    3f
        mov     [mode], bx
3:      mov     si, 0x81                        /* /T anywhere */
4:      lodsb
        cmp     al, 13
        je      5f
        cmp     al, '/'
        jne     4b
        mov     al, [si]
        and     al, 0xDF
        cmp     al, 'T'
        jne     4b
        mov     byte ptr [autoend], 16
5:      ret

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

/* the screen: bytes per line x lines, a pattern by address */
fill:
        mov     ax, [bpl]
        mul     word ptr [yres]
        add     ax, 0xFFFF
        adc     dx, 0
        mov     [nbanks], dl
        push    es
        mov     ax, 0xA000
        mov     es, ax
        xor     bx, bx
fill_bank:
        mov     al, bl
        call    setbank
        xor     di, di
        mov     cx, 0x8000
fill_w:
        mov     ax, di
        shr     ax, 3
        and     al, 0x3F
        mov     ah, bl
        shl     ah, 4
        xor     al, ah
        mov     ah, al
        xor     ah, 0x5A
        stosw
        loop    fill_w
        inc     bx
        cmp     bl, [nbanks]
        jb      fill_bank
        pop     es
        ret

/* the 64x64 image (2 bits a pixel, 4 a byte, the first in bits 1:0) in img */
make_image:
        mov     di, offset img
        mov     cx, 1024
        mov     al, 0xAA
        rep     stosb
        xor     bp, bp
mi_row:
        xor     si, si
mi_col:
        mov     ax, si
        div     byte ptr [factor]
        xor     ah, ah
        mov     bx, ax
        call    code_at
        mov     dx, bp
        shl     dx, 4
        mov     bx, si
        shr     bx, 2
        add     bx, dx
        add     bx, offset img
        mov     cx, si
        and     cx, 3
        shl     cx, 1
        mov     ah, 3
        shl     ah, cl
        not     ah
        and     byte ptr [bx], ah
        shl     al, cl
        or      byte ptr [bx], al
        inc     si
        cmp     si, 64
        jb      mi_col
        inc     bp
        cmp     bp, 64
        jb      mi_row
        ret

/* the code at row BP, column BX (the shapes' own columns) -> AL */
code_at:
        cmp     bp, 16
        jae     ca_block
        cmp     bx, bp
        ja      ca_clear
        or      bx, bx
        jz      ca_black
        cmp     bx, bp
        je      ca_black
        cmp     bp, 15
        je      ca_black
        mov     al, 1
        ret
ca_black:
        mov     al, 0
        ret
ca_block:
        cmp     bp, 24
        jb      ca_clear
        cmp     bp, 40
        jae     ca_chk
        cmp     bx, 16
        jae     ca_clear
        mov     al, 3
        ret
ca_chk:
        cmp     bp, 44
        jb      ca_clear
        cmp     bp, 48
        jae     ca_clear
        cmp     bx, 16
        jae     ca_clear
        mov     al, bl
        and     al, 1
        ret
ca_clear:
        mov     al, 2
        ret

/* img to video memory F0000h (bank 15) */
put_image:
        mov     al, 15
        call    setbank
        push    es
        mov     ax, 0xA000
        mov     es, ax
        xor     di, di
        mov     si, offset img
        mov     cx, 512
        rep     movsw
        pop     es
        ret

/* the image as video memory has it (bank 15 read) against img: [imgok], [imgdiff] */
check_image:
        mov     al, 15
        call    setbank
        push    es
        mov     ax, 0xA000
        mov     es, ax
        xor     di, di
        mov     si, offset img
        mov     cx, 1024
        repe    cmpsb
        pop     es
        mov     byte ptr [imgok], 1
        je      1f
        mov     byte ptr [imgok], 0
        dec     di
        mov     [imgdiff], di
1:      ret

/* x (pixels, times the bytes a pixel) and y into E0h/E1h, E4h/E5h */
spr_pos:
        mov     ax, [x]
        mov     bl, [factor]
        xor     bh, bh
        mul     bx
        mov     cx, ax
        mov     al, 0xE0
        mov     ah, cl
        call    ima_wr
        mov     al, 0xE1
        mov     ah, ch
        call    ima_wr
        mov     cx, [y]
        mov     al, 0xE4
        mov     ah, cl
        call    ima_wr
        mov     al, 0xE5
        mov     ah, ch
        call    ima_wr
        ret

/* IMA register AL = AH; AL = IMA register AL */
ima_wr:
        push    dx
        mov     dx, 0x217A
        out     dx, al
        inc     dx
        mov     al, ah
        out     dx, al
        pop     dx
        ret
ima_rd:
        push    dx
        mov     dx, 0x217A
        out     dx, al
        inc     dx
        in      al, dx
        pop     dx
        ret

/* the start of the next vertical retrace */
vretrace:
        mov     dx, 0x3DA
1:      in      al, dx
        test    al, 8
        jnz     1b
2:      in      al, dx
        test    al, 8
        jz      2b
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
/* AX as four hex digits */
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

mode:   .word   0x0101
xres:   .word   0
yres:   .word   0
bpl:    .word   0
bpp:    .byte   0
factor: .byte   1
nbanks: .byte   0
clip:   .byte   0
autoend: .byte  0
imgok:  .byte   0
imgdiff: .word  0
x:      .word   0
y:      .word   0
ddx:    .word   0
ddy:    .word   0

s_done:  .ascii "W32SPR: mode $"
s_comma: .ascii ", $"
s_tail:  .ascii ", the sprite's image at video memory F0000h (64x64)\r\n$"
s_bad:   .ascii "W32SPR: the BIOS does not set VESA mode $"
s_imgok: .ascii "W32SPR: the image reads back right\r\n$"
s_imgbad: .ascii "W32SPR: the image reads back different at byte $"
s_crlf:  .ascii "\r\n$"

minfo:  .space  256
img:    .space  1024
