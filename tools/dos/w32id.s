/*
 * z486 for MEGA65: W32ID.COM, what the Tseng ET4000/W32i answers (CORE/sv/w32, the menu's
 * "ET4000/W32i"; plan 2026-12-11, phase 1).
 *
 * The identification as XFree86's tseng driver and SciTech's detector do it: the KEY (3BFh = 03h,
 * 3D8h = A0h), 3CDh read/write (a Tseng), CRTC 33h's low nibble read/write (an ET4000), 3CBh
 * read/write (a W32), then 217Ah = ECh and 217Bh's high nibble: 0 W32, 1 W32i rev A, 3 W32i rev B,
 * Bh W32i rev C, 2/5/7/6 W32p. Then the registers the W32i BIOS and drivers read: CRTC 30h (the
 * linear window's base), 32h, 36h, 37h (the memory size: 2 MB reads bits 0 and 3 as 0), sequencer
 * 7 (bit 2 reads 1), the IMA's EEh (the depth) and EFh (bus type and revision), the ICS5301
 * GENDAC's read sequence on 3C6h (the pel mask, three 00h, the command register) and its PLL
 * registers 0 and 1 through RS2 (CRTC 31h bit 6: 6128h and 623Dh).
 *
 * One line per item on standard output (W32ID > W32.TXT works). The ET4000AX (the menu's
 * "ET4000/W32i" off) stops after "3CB": no W32. Build: tools/dos/build.sh. Licensed under GPL v3.
 */
        .code16
        .intel_syntax noprefix

        .globl  _start
_start:
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax

        mov     dx, offset s_title
        call    puts

        /* the CRTC at 3D4h or 3B4h (misc output bit 0) */
        mov     dx, 0x3CC
        in      al, dx
        mov     word ptr [crtc], 0x3B4
        mov     word ptr [dmc], 0x3B8
        test    al, 1
        jz      1f
        mov     word ptr [crtc], 0x3D4
        mov     word ptr [dmc], 0x3D8
1:
        /* the KEY */
        mov     dx, 0x3BF
        mov     al, 0x03
        out     dx, al
        mov     dx, [dmc]
        mov     al, 0xA0
        out     dx, al

        /* 3CDh read/write */
        mov     dx, 0x3CD
        in      al, dx
        mov     [save], al
        mov     al, 0x55
        out     dx, al
        in      al, dx
        mov     ah, al
        mov     al, 0xAA
        out     dx, al
        in      al, dx
        mov     bl, al
        mov     al, [save]
        out     dx, al
        mov     dx, offset s_3cd
        call    puts
        cmp     ah, 0x55
        jne     no_tseng
        cmp     bl, 0xAA
        jne     no_tseng
        mov     dx, offset s_ok
        call    puts

        /* CRTC 33h's low nibble */
        mov     al, 0x33
        call    crtc_rd
        mov     [save], al
        mov     ah, 0x05
        mov     al, 0x33
        call    crtc_wr
        mov     al, 0x33
        call    crtc_rd
        and     al, 0x0F
        mov     bl, al
        mov     ah, [save]
        mov     al, 0x33
        call    crtc_wr
        mov     dx, offset s_cr33
        call    puts
        cmp     bl, 0x05
        jne     not_ok
        mov     dx, offset s_ok
        call    puts

        /* 3CBh read/write (33h) */
        mov     dx, 0x3CB
        in      al, dx
        mov     [save], al
        mov     al, 0x33
        out     dx, al
        in      al, dx
        mov     bl, al
        mov     al, [save]
        out     dx, al
        mov     dx, offset s_3cb
        call    puts
        mov     al, bl
        call    puthex
        call    crlf
        cmp     bl, 0x33
        jne     no_w32

        /* the IMA's ECh: the revision */
        mov     al, 0xEC
        call    ima_rd
        mov     bl, al
        mov     dx, offset s_ec
        call    puts
        mov     al, bl
        call    puthex
        mov     dx, offset s_rev0
        mov     cl, bl
        shr     cl, 4
        cmp     cl, 0
        je      2f
        mov     dx, offset s_rev1
        cmp     cl, 1
        je      2f
        mov     dx, offset s_rev3
        cmp     cl, 3
        je      2f
        mov     dx, offset s_revb
        cmp     cl, 0x0B
        je      2f
        mov     dx, offset s_revp
2:      call    puts

        /* the IMA's EEh, EFh, F7h */
        mov     dx, offset s_ee
        call    puts
        mov     al, 0xEE
        call    ima_rd
        call    puthex
        mov     dx, offset s_ef
        call    puts
        mov     al, 0xEF
        call    ima_rd
        call    puthex
        mov     dx, offset s_f7
        call    puts
        mov     al, 0xF7
        call    ima_rd
        call    puthex
        call    crlf

        /* CRTC 30h-37h, sequencer 7 */
        mov     dx, offset s_crtc
        call    puts
        mov     bl, 0x30
3:      mov     al, bl
        call    crtc_rd
        call    puthex
        mov     dl, ' '
        mov     ah, 0x02
        int     0x21
        inc     bl
        cmp     bl, 0x38
        jb      3b
        mov     dx, offset s_seq7
        call    puts
        mov     dx, 0x3C4
        mov     al, 7
        out     dx, al
        inc     dx
        in      al, dx
        call    puthex
        call    crlf

        /* the GENDAC: 3C8h read (starts the sequence over), then five reads of 3C6h */
        mov     dx, offset s_dac
        call    puts
        mov     dx, 0x3C8
        in      al, dx
        mov     dx, 0x3C6
        mov     cx, 5
4:      in      al, dx
        push    dx
        call    puthex
        mov     dl, ' '
        mov     ah, 0x02
        int     0x21
        pop     dx
        loop    4b
        mov     dx, 0x3C8
        in      al, dx
        call    crlf

        /* the GENDAC's PLL registers 0 and 1 through RS2 (CRTC 31h bit 6) */
        mov     al, 0x31
        call    crtc_rd
        mov     [save], al
        mov     ah, al
        or      ah, 0x40
        mov     al, 0x31
        call    crtc_wr
        mov     dx, 0x3C7                       /* with RS2: the read index */
        mov     al, 0
        out     dx, al
        mov     dx, 0x3C9                       /* the indexed register, low byte first */
        in      al, dx
        mov     bl, al
        in      al, dx
        mov     bh, al
        in      al, dx
        mov     cl, al
        in      al, dx
        mov     ch, al
        mov     ah, [save]
        mov     al, 0x31
        call    crtc_wr
        mov     dx, offset s_pll
        call    puts
        mov     al, bh
        call    puthex
        mov     al, bl
        call    puthex
        mov     dx, offset s_pll1
        call    puts
        mov     al, ch
        call    puthex
        mov     al, cl
        call    puthex
        call    crlf
        jmp     done

no_tseng:
        mov     dx, offset s_notseng
        call    puts
        jmp     done
not_ok:
        mov     dx, offset s_bad
        call    puts
        jmp     done
no_w32:
        mov     dx, offset s_now32
        call    puts
done:
        mov     ax, 0x4C00
        int     0x21

/* CRTC index AL -> AL; write AH to CRTC index AL */
crtc_rd:
        push    dx
        mov     dx, [crtc]
        out     dx, al
        inc     dx
        in      al, dx
        pop     dx
        ret
crtc_wr:
        push    dx
        mov     dx, [crtc]
        out     dx, al
        inc     dx
        mov     al, ah
        out     dx, al
        pop     dx
        ret
/* IMA index AL -> AL (217Ah/217Bh) */
ima_rd:
        push    dx
        mov     dx, 0x217A
        out     dx, al
        inc     dx
        in      al, dx
        pop     dx
        ret

/* DS:DX, '$'-terminated */
puts:
        push    ax
        mov     ah, 0x09
        int     0x21
        pop     ax
        ret
crlf:
        push    dx
        mov     dx, offset s_crlf
        call    puts
        pop     dx
        ret
/* AL as two hex digits */
puthex:
        push    ax
        push    dx
        push    ax
        shr     al, 4
        call    hexdig
        pop     ax
        and     al, 0x0F
        call    hexdig
        pop     dx
        pop     ax
        ret
hexdig:
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      mov     dl, al
        mov     ah, 0x02
        int     0x21
        ret

crtc:   .word   0x3D4
dmc:    .word   0x3D8
save:   .byte   0

s_title:  .ascii "W32ID: the Tseng ET4000/W32 identification\r\n$"
s_3cd:    .ascii "3CD read/write: $"
s_cr33:   .ascii "CRTC 33h nibble: $"
s_ok:     .ascii "ok\r\n$"
s_bad:    .ascii "no (not an ET4000)\r\n$"
s_notseng:.ascii "no (not a Tseng)\r\n$"
s_3cb:    .ascii "3CB after 33h: $"
s_now32:  .ascii "no W32 (an ET4000AX)\r\n$"
s_ec:     .ascii "IMA ECh: $"
s_rev0:   .ascii " = ET4000/W32\r\n$"
s_rev1:   .ascii " = ET4000/W32i rev A\r\n$"
s_rev3:   .ascii " = ET4000/W32i rev B\r\n$"
s_revb:   .ascii " = ET4000/W32i rev C\r\n$"
s_revp:   .ascii " = ET4000/W32p\r\n$"
s_ee:     .ascii "IMA EEh $"
s_ef:     .ascii "  EFh $"
s_f7:     .ascii "  F7h $"
s_crtc:   .ascii "CRTC 30h-37h: $"
s_seq7:   .ascii " SEQ 7: $"
s_dac:    .ascii "3C6h x5: $"
s_pll:    .ascii "GENDAC PLL 0: $"
s_pll1:   .ascii "  1: $"
s_crlf:   .ascii "\r\n$"
