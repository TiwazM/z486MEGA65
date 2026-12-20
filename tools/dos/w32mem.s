/*
 * z486 for MEGA65: W32MEM.COM, what the ET4000/W32i's BIOS reports about its video memory and
 * its VESA modes (CORE/sv/w32; plan 2026-12-11).
 *
 * Prints the VESA BIOS version and total memory (4F00h), CRTC 37h and 32h, and for VESA modes
 * 101h, 103h, 105h, 107h, 111h, 112h, 114h, 115h, 116h and 117h whether 4F01h knows the mode and
 * whether its attributes say the hardware supports it (bit 0), with the bytes per line and the
 * memory the mode needs. Text mode only, nothing is set. Build: tools/dos/build.sh. GPL-3.0.
 */
        .code16
        .intel_syntax noprefix

        .globl  _start
_start:
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax

        /* 4F00h */
        mov     ax, 0x4F00
        mov     di, offset vbeinfo
        int     0x10
        cmp     ax, 0x004F
        je      1f
        mov     dx, offset s_novbe
        call    puts
        jmp     3f
1:      mov     dx, offset s_vbe
        call    puts
        mov     ax, word ptr [vbeinfo + 4]
        call    puthex16
        mov     dx, offset s_mem
        call    puts
        mov     ax, word ptr [vbeinfo + 0x12]
        mov     cl, 6
        shl     ax, cl                          /* 64 KB units -> KB */
        call    putdec
        mov     dx, offset s_kb
        call    puts
3:
        /* CRTC 37h, 32h */
        mov     dx, offset s_cr
        call    puts
        mov     al, 0x37
        call    crtc_rd
        call    puthex
        mov     dx, offset s_cr32
        call    puts
        mov     al, 0x32
        call    crtc_rd
        call    puthex
        mov     dx, offset s_crlf
        call    puts

        /* the modes */
        mov     si, offset modes
4:      lodsw
        or      ax, ax
        jz      9f
        push    si
        mov     [mode], ax
        mov     dx, offset s_mode
        call    puts
        mov     ax, [mode]
        call    puthex16
        mov     dx, offset s_colon
        call    puts
        mov     di, offset minfo
        mov     cx, 128
        xor     ax, ax
        rep     stosw
        mov     ax, 0x4F01
        mov     cx, [mode]
        mov     di, offset minfo
        int     0x10
        cmp     ax, 0x004F
        je      5f
        mov     dx, offset s_unknown
        call    puts
        jmp     8f
5:      mov     ax, word ptr [minfo + 0x12]
        call    putdec
        mov     dl, 'x'
        call    putc
        mov     ax, word ptr [minfo + 0x14]
        call    putdec
        mov     dl, 'x'
        call    putc
        xor     ah, ah
        mov     al, byte ptr [minfo + 0x19]
        call    putdec
        mov     dx, offset s_bpl
        call    puts
        mov     ax, word ptr [minfo + 0x10]
        call    putdec
        mov     dx, offset s_needs
        call    puts
        mov     ax, word ptr [minfo + 0x10]
        mul     word ptr [minfo + 0x14]         /* DX:AX bytes */
        mov     cx, 1024
        div     cx
        call    putdec
        mov     dx, offset s_kbattr
        call    puts
        mov     ax, word ptr [minfo]
        call    puthex16
        mov     dx, offset s_yes
        test    byte ptr [minfo], 1
        jnz     6f
        mov     dx, offset s_no
6:      call    puts
8:      pop     si
        jmp     4b
9:      mov     ax, 0x4C00
        int     0x21

/* AL = CRTC register AL */
crtc_rd:
        push    dx
        mov     dx, 0x3D4
        out     dx, al
        inc     dx
        in      al, dx
        pop     dx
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

modes:  .word   0x101, 0x103, 0x105, 0x107, 0x111, 0x112, 0x114, 0x115, 0x116, 0x117, 0
mode:   .word   0

s_novbe:  .ascii "W32MEM: no VESA BIOS\r\n$"
s_vbe:    .ascii "W32MEM: VESA $"
s_mem:    .ascii ", total memory $"
s_kb:     .ascii " KB\r\n$"
s_cr:     .ascii "CRTC 37h $"
s_cr32:   .ascii "  CRTC 32h $"
s_crlf:   .ascii "\r\n$"
s_mode:   .ascii "mode $"
s_colon:  .ascii ": $"
s_unknown: .ascii "not known to the BIOS\r\n$"
s_bpl:    .ascii ", $"
s_needs:  .ascii " bytes a line, $"
s_kbattr: .ascii " KB, attributes $"
s_yes:    .ascii " supported\r\n$"
s_no:     .ascii " NOT supported\r\n$"

        .balign 16
vbeinfo: .space 512
minfo:   .space 256
