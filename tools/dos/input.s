/*
 * z486 for MEGA65: INPUT.COM, a live view of the keyboard, the mouse and the joystick.
 *
 * Keyboard, left: the scan codes the BIOS gets from the 8042 (z486's ps2.v; the MEGA65's
 * keys through pc_keyboard.vhd), named, make in yellow and break in grey. They come from the
 * BIOS's keyboard intercept (INT 15h AH=4Fh, which its INT 9 handler calls with every byte):
 * reading port 60h here would take bytes from the BIOS, as a read empties ps2.v's FIFO.
 * Keyboard, right: the keys the BIOS hands to programs (INT 16h AH=10h), e.g. "5500
 * Shift+F2". Below: the BIOS's Shift, Ctrl, Alt and lock state, and the last 24 bytes.
 * Mouse: the driver's position, buttons and last movement (INT 33h; load CTMOUSE or another
 * driver first).
 * Joystick: port 201h measured as games do it: the reads until each axis bit drops (what
 * the game port's Count mode counts) and the time in microseconds (PIT counter 0, what Timed
 * games see), with the smallest and largest read count seen and a bar of the time; the four
 * buttons (pressed = highlighted). An axis that never drops (none there) shows "--".
 *
 * ESC twice quits, R resets the minimum and maximum. Build: tools/dos/build.sh (GNU as in
 * the m65build image). Licensed under GPL v3.
 */
        .code16
        .intel_syntax noprefix

        .equ    VID, 0xB800
        .equ    A_HEAD, 0x70                    /* black on grey */
        .equ    A_TITLE, 0x0F                   /* bright white */
        .equ    A_TEXT, 0x07
        .equ    A_DIM, 0x08
        .equ    A_ON, 0x0A                      /* bright green */
        .equ    A_VAL, 0x0E                     /* yellow */
        .equ    A_REPLY, 0x0B                   /* cyan */
        .equ    A_BAR, 0x0B

        .equ    LOGW, 39                        /* a log's width */
        .equ    LOGTOP, 3
        .equ    LOGBOT, 13
        .equ    COL_BIOS, 41
        .equ    ROW_TITLE, 2
        .equ    ROW_FLAGS, 14
        .equ    ROW_BYTES, 15
        .equ    ROW_MOUSE, 17
        .equ    ROW_JOY, 19
        .equ    ROW_AXES, 20
        .equ    ROW_HINT, 24
        .equ    BARW, 28
        .equ    BAR_US, 1150                    /* the time of a full bar */
        .equ    JOY_LIMIT, 4773                 /* 4 ms in PIT clocks: an axis that never drops */

        .globl  _start
_start:
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ax, 0x0003                      /* 80x25 text, cleared */
        int     0x10
        mov     ah, 0x01                        /* no cursor */
        mov     cx, 0x2000
        int     0x10
        mov     ax, 0x2523                      /* Ctrl+C / Ctrl+Break: ignored (DOS puts */
        mov     dx, offset ignore               /* its own back at the exit) */
        int     0x21
        mov     ax, 0x3515                      /* INT 15h: the keyboard intercept */
        int     0x21
        mov     word ptr [old15], bx
        mov     word ptr [old15 + 2], es
        mov     ax, 0x2515
        mov     dx, offset int15
        int     0x21
        call    pit_mode
        call    mouse_init
        call    joy_reset
        mov     ax, VID
        mov     es, ax
        call    draw_static

main:   call    do_scancodes
        call    do_bioskeys
        cmp     byte ptr [quit], 0
        jne     exit
        push    ds
        push    0x40
        pop     ds
        mov     ax, word ptr ds:[0x6C]          /* the BIOS's timer ticks (18.2 Hz) */
        pop     ds
        cmp     ax, [lasttick]
        je      main
        mov     [lasttick], ax
        call    do_flags
        call    do_mouse
        call    do_joystick
        jmp     main

exit:   push    ds
        lds     dx, dword ptr [old15]
        mov     ax, 0x2515
        int     0x21
        pop     ds
        mov     ax, 0x0003
        int     0x10
        mov     dx, offset msg_bye
        mov     ah, 0x09
        int     0x21
        mov     ax, 0x4C00
        int     0x21

ignore: iret

/*
 * INT 15h. AH=4Fh is the BIOS's keyboard intercept: AL = the scan code, CF set. The byte goes
 * into kb_buf; AL and the flags reach the BIOS's own handler unchanged.
 */
int15:  pushf
        cmp     ah, 0x4F
        jne     1f
        push    bx
        mov     bx, word ptr cs:[kb_head]
        mov     byte ptr cs:[bx + kb_buf], al
        inc     bx
        and     bx, 63
        cmp     bx, word ptr cs:[kb_tail]
        je      2f                              /* full: the byte is dropped */
        mov     word ptr cs:[kb_head], bx
2:      pop     bx
1:      popf
        jmp     dword ptr cs:[old15]

/* ------------------------------------------------------------------------------------------ */
/* The keyboard */

do_scancodes:
1:      mov     bx, [kb_tail]
        cmp     bx, [kb_head]
        je      2f
        mov     al, [bx + kb_buf]
        inc     bx
        and     bx, 63
        mov     [kb_tail], bx
        call    raw_byte
        call    scan_event
        jmp     1b
2:      ret

/* scan_event: the scan code byte in al, named, into the left log */
scan_event:
        cmp     al, 0xE0
        je      1f
        cmp     al, 0xE1
        jne     2f
1:      mov     [prefix], al                    /* a prefix: shown with the next byte */
        ret
2:      call    clrline
        mov     ah, al                          /* ah: the byte */
        xor     bx, bx
        mov     al, [prefix]
        or      al, al
        jz      3f
        call    lhex
3:      mov     bx, 3
        mov     al, ah
        call    lhex
        mov     bx, 7
        mov     cl, A_REPLY
        cmp     byte ptr [prefix], 0
        jne     se_key
        mov     si, offset s_ack                /* the keyboard's answers */
        cmp     ah, 0xFA
        je      se_name
        mov     si, offset s_resend
        cmp     ah, 0xFE
        je      se_name
        mov     si, offset s_echo
        cmp     ah, 0xEE
        je      se_name
        mov     si, offset s_overrun
        cmp     ah, 0xFF
        je      se_name
        cmp     ah, 0x00
        je      se_name
se_key: mov     al, ah
        and     al, 0x7F
        mov     si, offset s_pause
        cmp     byte ptr [prefix], 0xE1
        je      se_mb
        cmp     byte ptr [prefix], 0xE0
        jne     1f
        mov     si, offset e0names
        call    find
        jnc     se_mb
        mov     si, offset s_unknown
        jmp     se_mb
1:      mov     si, offset s_unknown
        cmp     al, 0x58
        ja      se_mb
        mov     si, offset names
        xor     cx, cx
        mov     cl, al
        call    nth
se_mb:  call    lstr
        mov     bx, 31
        mov     si, offset s_make
        mov     cl, A_VAL
        test    ah, 0x80
        jz      se_name
        mov     si, offset s_break
        mov     cl, A_TEXT
se_name:
        call    lstr
        mov     byte ptr [prefix], 0
        mov     dl, 0
        mov     ah, cl
        jmp     logline

/* raw_byte: al onto the line of the last 24 bytes */
raw_byte:
        push    ax
        xor     bx, bx
1:      mov     ah, [bx + hist + 1]
        mov     [bx + hist], ah
        inc     bx
        cmp     bx, 23
        jb      1b
        mov     [hist + 23], al
        mov     dh, ROW_BYTES
        mov     dl, 7
        call    at
        xor     bx, bx
2:      mov     al, [bx + hist]
        mov     ah, A_VAL
        call    hex8
        mov     ax, 0x0720
        stosw
        inc     bx
        cmp     bx, 24
        jb      2b
        pop     ax
        ret

do_bioskeys:
1:      mov     ah, 0x11                        /* a key waiting? */
        int     0x16
        jz      9f
        mov     ah, 0x10
        int     0x16
        cmp     ax, 0x011B                      /* ESC twice: quit */
        jne     2f
        cmp     word ptr [lastkey], 0x011B
        jne     2f
        mov     byte ptr [quit], 1
2:      mov     [lastkey], ax
        cmp     al, 'r'
        je      3f
        cmp     al, 'R'
        jne     4f
3:      call    joy_reset
4:      call    bios_event
        jmp     1b
9:      ret

/* bios_event: the key in ax (scan code, character), named, into the right log */
bios_event:
        call    clrline
        mov     dx, ax                          /* dh: scan code, dl: character */
        xor     bx, bx
        mov     al, dh
        call    lhex
        mov     al, dl
        call    lhex
        mov     bx, 6
        cmp     dl, 0
        je      be_ext
        cmp     dl, 0xE0
        je      be_ext
        mov     si, offset s_enter
        cmp     dl, 0x0D
        je      be_str
        mov     si, offset s_bksp
        cmp     dl, 0x08
        je      be_str
        mov     si, offset s_tab
        cmp     dl, 0x09
        je      be_str
        mov     si, offset s_esc
        cmp     dl, 0x1B
        je      be_str
        mov     si, offset s_space
        cmp     dl, 0x20
        je      be_str
        ja      1f
        mov     si, offset s_ctrl               /* 01h..1Fh: Ctrl+letter */
        call    lstr
        mov     al, dl
        add     al, '@'
        mov     [bx + line], al
        jmp     be_done
1:      mov     byte ptr [bx + line], 0x27      /* the character in quotes */
        mov     [bx + line + 1], dl
        mov     byte ptr [bx + line + 2], 0x27
        jmp     be_done
be_ext: mov     si, offset franges              /* the function keys */
1:      mov     al, [si]
        or      al, al
        jz      3f
        cmp     dh, al
        jb      2f
        cmp     dh, [si + 1]
        ja      2f
        mov     al, dh
        sub     al, [si]
        add     al, [si + 2]
        mov     si, word ptr [si + 3]
        call    lstr
        call    ldec2
        jmp     be_done
2:      add     si, 5
        jmp     1b
3:      mov     si, offset bkeys                /* the other keys */
        mov     al, dh
        call    find
        jnc     be_str
        mov     si, offset s_unknown
        cmp     dh, 0x10                        /* Alt+letter: the key's name */
        jb      be_str
        cmp     dh, 0x35
        ja      be_str
        mov     si, offset s_alt
        call    lstr
        mov     si, offset names
        xor     cx, cx
        mov     cl, dh
        call    nth
be_str: call    lstr
be_done:
        mov     dl, COL_BIOS
        mov     ah, A_VAL
        jmp     logline

/* do_flags: the BIOS's Shift, Ctrl, Alt and lock bits (40:17, 40:18, 40:96) */
do_flags:
        mov     si, offset flagtab
1:      lodsb
        or      al, al
        jz      3f
        mov     bl, al
        xor     bh, bh
        lodsb
        mov     cl, al                          /* the bit */
        lodsb
        mov     dl, al                          /* the column */
        push    ds
        push    0x40
        pop     ds
        mov     al, [bx]
        pop     ds
        mov     ah, A_DIM
        test    al, cl
        jz      2f
        mov     ah, A_ON
2:      mov     dh, ROW_FLAGS
        call    putsat
        jmp     1b
3:      ret

/* ------------------------------------------------------------------------------------------ */
/* The mouse */

mouse_init:
        mov     ax, 0x3533
        int     0x21
        mov     ax, es
        or      ax, bx
        jz      1f
        cmp     byte ptr es:[bx], 0xCF          /* IRET: no driver */
        je      1f
        xor     ax, ax
        int     0x33
        cmp     ax, 0xFFFF
        jne     1f
        cmp     bx, 0xFFFF                      /* FFFFh: two buttons */
        jne     2f
        mov     bx, 2
2:      mov     [nbtn], bx
        mov     byte ptr [mouse], 1
        mov     ax, cs
        mov     es, ax
        ret
1:      mov     byte ptr [mouse], 0
        mov     ax, cs
        mov     es, ax
        ret

do_mouse:
        cmp     byte ptr [mouse], 0
        jne     1f
        ret
1:      push    es
        mov     ax, 0x000B                      /* the movement since the last call */
        int     0x33
        mov     ax, cx
        or      ax, dx
        jz      2f
        mov     [mdx], cx
        mov     [mdy], dx
2:      mov     ax, 0x0003                      /* position and buttons */
        int     0x33
        pop     es
        push    bx
        push    dx
        mov     ax, cx
        mov     dh, ROW_MOUSE
        mov     dl, 24
        call    at
        mov     bl, A_VAL
        call    dec5
        pop     ax
        mov     dh, ROW_MOUSE
        mov     dl, 33
        call    at
        call    dec5
        mov     ax, [mdx]
        mov     dl, 65
        call    at
        call    sdec6
        mov     ax, [mdy]
        mov     dl, 72
        call    at
        call    sdec6
        pop     cx                              /* the buttons */
        mov     si, offset s_mleft
        mov     dl, 40
        mov     ch, 1
        call    mbutton
        mov     si, offset s_mright
        mov     dl, 45
        mov     ch, 2
        call    mbutton
        mov     si, offset s_mmid
        mov     dl, 51
        mov     ch, 4
        call    mbutton
        ret

/* mbutton: the name at si at column dl, highlighted if bit ch of cl is set */
mbutton:
        mov     ah, A_DIM
        test    cl, ch
        jz      1f
        mov     ah, A_ON
1:      mov     dh, ROW_MOUSE
        jmp     putsat

/* ------------------------------------------------------------------------------------------ */
/* The joystick */

joy_reset:
        push    ax
        mov     ax, 0xFFFF
        mov     [jmin], ax
        mov     [jmin + 2], ax
        mov     [jmin + 4], ax
        mov     [jmin + 6], ax
        xor     ax, ax
        mov     [jmax], ax
        mov     [jmax + 2], ax
        mov     [jmax + 4], ax
        mov     [jmax + 6], ax
        pop     ax
        ret

/* pit_mode: PIT counter 0 counts by 2 in mode 3 (always even), by 1 in mode 2 */
pit_mode:
        mov     byte ptr [pitstep], 2
        mov     cx, 16
1:      call    pit_read
        test    al, 1
        jz      2f
        mov     byte ptr [pitstep], 1
2:      loop    1b
        ret

/* pit_read: ax = PIT counter 0 (latched) */
pit_read:
        xor     al, al
        out     0x43, al
        in      al, 0x40
        mov     ah, al
        in      al, 0x40
        xchg    al, ah
        ret

/*
 * measure: start the game port's one-shots and poll port 201h with interrupts off until all
 * four axis bits dropped or 4 ms passed: per axis the reads (jcnt) and the time in us (jtim),
 * FFFFh for an axis that did not drop; jraw = port 201h afterwards.
 */
measure:
        mov     ax, 0xFFFF
        mov     [jcnt], ax
        mov     [jcnt + 2], ax
        mov     [jcnt + 4], ax
        mov     [jcnt + 6], ax
        mov     [jtim], ax
        mov     [jtim + 2], ax
        mov     [jtim + 4], ax
        mov     [jtim + 6], ax
        mov     al, [pitstep]
        xor     ah, ah
        mov     cx, JOY_LIMIT
        mul     cx
        mov     [dlimit], ax
        cli
        call    pit_read
        mov     [t0], ax
        mov     dx, 0x201
        out     dx, al
        xor     cx, cx                          /* cx: reads */
        mov     bl, 0x0F                        /* bl: the axes still high */
1:      in      al, dx
        inc     cx
        mov     ah, al
        not     ah
        and     ah, bl
        jnz     3f
        test    cl, 31                          /* every 32 reads: the time limit */
        jnz     1b
        call    pit_read
        mov     si, [t0]
        sub     si, ax
        cmp     si, [dlimit]
        jb      1b
        jmp     5f
3:      mov     [dropm], ah                     /* ah: the axes that dropped now */
        call    pit_read
        mov     si, [t0]
        sub     si, ax
        mov     ah, [dropm]
        xor     di, di
4:      shr     ah, 1
        jnc     2f
        mov     [di + jcnt], cx
        mov     [di + jtim], si
2:      add     di, 2
        cmp     di, 8
        jb      4b
        mov     al, [dropm]
        not     al
        and     bl, al
        jnz     1b
5:      in      al, dx
        mov     [jraw], al
        sti
        xor     di, di                          /* PIT counts to us: n / step * 838 / 1000 */
6:      mov     ax, [di + jtim]
        cmp     ax, 0xFFFF
        je      7f
        xor     dx, dx
        mov     cl, [pitstep]
        xor     ch, ch
        div     cx
        mov     cx, 838
        mul     cx
        mov     cx, 1000
        div     cx
        mov     [di + jtim], ax
7:      add     di, 2
        cmp     di, 8
        jb      6b
        ret

do_joystick:
        push    es
        call    measure
        pop     es
        mov     dh, ROW_JOY
        mov     dl, 25
        call    at
        mov     al, [jraw]
        mov     ah, A_VAL
        call    hex8
        mov     si, offset s_b1                 /* the buttons: bits 4..7, low = pressed */
        mov     dl, 37
        mov     ch, 0x10
1:      mov     ah, A_ON
        test    byte ptr [jraw], ch
        jz      2f
        mov     ah, A_DIM
2:      mov     dh, ROW_JOY
        call    putsat
        add     dl, 3
        shl     ch, 1
        jnz     1b
        xor     bx, bx                          /* the axes */
3:      mov     dh, bl
        shr     dh, 1
        add     dh, ROW_AXES
        mov     ax, [bx + jcnt]
        cmp     ax, 0xFFFF
        je      5f
        cmp     ax, [bx + jmin]
        jae     4f
        mov     [bx + jmin], ax
4:      cmp     ax, [bx + jmax]
        jbe     6f
        mov     [bx + jmax], ax
6:      mov     dl, 6
        call    at
        push    bx
        mov     bl, A_VAL
        call    dec5
        pop     bx
        mov     ax, [bx + jtim]
        mov     dl, 18
        call    at
        push    bx
        mov     bl, A_VAL
        call    dec5
        pop     bx
        jmp     7f
5:      mov     dl, 6                           /* no drop: none there */
        call    at
        mov     si, offset s_none
        mov     ah, A_DIM
        call    puts
        mov     dl, 18
        call    at
        mov     si, offset s_none
        call    puts
7:      mov     dl, 32
        call    at
        mov     ax, [bx + jmin]
        call    minmax
        mov     dl, 42
        call    at
        mov     ax, [bx + jmax]
        cmp     word ptr [bx + jmin], 0xFFFF
        jne     8f
        mov     ax, 0xFFFF
8:      call    minmax
        mov     dl, 50                          /* the bar: the time */
        call    at
        mov     ax, [bx + jcnt]
        cmp     ax, 0xFFFF
        mov     ax, 0
        je      9f
        mov     ax, [bx + jtim]
        mov     cx, BARW
        mul     cx
        mov     cx, BAR_US
        div     cx
        cmp     ax, BARW
        jbe     9f
        mov     ax, BARW
9:      mov     cx, ax
        push    cx
        mov     ax, A_BAR * 256 + 0xDB
        rep stosw
        pop     cx
        neg     cx
        add     cx, BARW
        mov     ax, A_DIM * 256 + 0xFA
        rep stosw
        add     bx, 2
        cmp     bx, 8
        jb      3b
        ret

/* minmax: ax as 5 digits, or "--" if FFFFh */
minmax: cmp     ax, 0xFFFF
        jne     1f
        mov     si, offset s_none
        mov     ah, A_DIM
        jmp     puts
1:      push    bx
        mov     bl, A_TEXT
        call    dec5
        pop     bx
        ret

/* ------------------------------------------------------------------------------------------ */
/* The screen (es = B800h) */

draw_static:
        xor     di, di                          /* the header */
        mov     cx, 80
        mov     ax, A_HEAD * 256 + ' '
        rep stosw
        mov     dx, 0x0001
        mov     ah, A_HEAD
        mov     si, offset s_head
        call    putsat
        mov     dx, ROW_TITLE * 256 + 0
        mov     ah, A_TITLE
        mov     si, offset s_tscan
        call    putsat
        mov     dl, COL_BIOS
        mov     si, offset s_tbios
        call    putsat
        mov     dx, ROW_FLAGS * 256 + 0
        mov     ah, A_TITLE
        mov     si, offset s_shift
        call    putsat
        mov     dh, ROW_BYTES
        mov     si, offset s_bytes
        call    putsat
        mov     dh, ROW_MOUSE
        mov     si, offset s_mouse
        call    putsat
        mov     dl, 8
        mov     ah, A_TEXT
        mov     si, offset s_nomouse
        cmp     byte ptr [mouse], 0
        je      1f
        mov     si, offset s_mlabels
        call    putsat
        mov     dl, 8                           /* the number of buttons */
        call    at
        mov     al, [nbtn]
        add     al, '0'
        mov     ah, A_VAL
        stosw
        jmp     2f
1:      call    putsat
2:      mov     dx, ROW_JOY * 256 + 0
        mov     ah, A_TITLE
        mov     si, offset s_joy
        call    putsat
        mov     dl, 10
        mov     ah, A_TEXT
        mov     si, offset s_jlabels
        call    putsat
        xor     bx, bx                          /* the axes' rows */
        mov     si, offset s_axes
3:      mov     dh, bl
        add     dh, ROW_AXES
        mov     dl, 2
        mov     ah, A_TITLE
        call    putsat                          /* si: the next axis name */
        push    si
        mov     dl, 12
        mov     ah, A_TEXT
        mov     si, offset s_alabels
        call    putsat
        mov     dl, 49
        call    at
        mov     ax, A_TEXT * 256 + '['
        stosw
        mov     dl, 50 + BARW
        call    at
        mov     ax, A_TEXT * 256 + ']'
        stosw
        pop     si
        inc     bx
        cmp     bx, 4
        jb      3b
        mov     dx, ROW_HINT * 256 + 0
        mov     ah, A_DIM
        mov     si, offset s_hint
        call    putsat
        ret

/* at: di = the screen offset of row dh, column dl */
at:     push    ax
        push    dx
        mov     al, 80
        mul     dh
        xor     dh, dh
        add     ax, dx
        shl     ax, 1
        mov     di, ax
        pop     dx
        pop     ax
        ret

/* puts: the zero-terminated string at si to es:di in attribute ah (si: past its end) */
puts:   lodsb
        or      al, al
        jz      1f
        stosw
        jmp     puts
1:      ret

/* putsat: the string at si at row dh, column dl, attribute ah */
putsat: call    at
        jmp     puts

/* hex8: al as two hex digits at es:di, attribute ah */
hex8:   push    ax
        push    cx
        mov     cl, ah
        push    ax
        shr     al, 4
        call    1f
        pop     ax
        and     al, 0x0F
        call    1f
        pop     cx
        pop     ax
        ret
1:      add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     ah, cl
        stosw
        ret

/* decbuf5: ax in decimal into decbuf, 5 characters right-aligned; si = its first digit */
decbuf5:
        push    ax
        push    cx
        push    dx
        mov     si, offset decbuf + 5
        mov     cx, 10
1:      xor     dx, dx
        div     cx
        add     dl, '0'
        dec     si
        mov     [si], dl
        or      ax, ax
        jnz     1b
        push    si
2:      cmp     si, offset decbuf
        je      3f
        dec     si
        mov     byte ptr [si], ' '
        jmp     2b
3:      pop     si
        pop     dx
        pop     cx
        pop     ax
        ret

/* dec5: ax as 5 digits, right-aligned, at es:di in attribute bl */
dec5:   push    ax
        push    cx
        push    si
        call    decbuf5
        mov     si, offset decbuf
        mov     ah, bl
        mov     cx, 5
1:      lodsb
        stosw
        loop    1b
        pop     si
        pop     cx
        pop     ax
        ret

/* sdec6: ax signed, 6 characters right-aligned with the sign before the digits, attribute bl */
sdec6:  push    ax
        push    cx
        push    dx
        push    si
        mov     dl, '+'
        or      ax, ax
        jns     1f
        mov     dl, '-'
        neg     ax
1:      call    decbuf5
        mov     byte ptr [si - 1], dl           /* decbuf - 1 for 5 digits: signbuf */
        dec     si
        mov     cx, offset decbuf + 5
        sub     cx, si                          /* the sign and the digits */
        mov     ah, bl
        push    cx
        neg     cx
        add     cx, 6
        mov     al, ' '
        rep stosw
        pop     cx
2:      lodsb
        stosw
        loop    2b
        pop     si
        pop     dx
        pop     cx
        pop     ax
        ret

/* logline: scroll the log at column dl up and write line into its last row, attribute ah */
logline:
        push    ds
        push    es
        pop     ds
        push    ax
        mov     dh, LOGTOP
1:      call    at
        mov     si, di
        add     si, 160
        mov     cx, LOGW
        rep movsw
        inc     dh
        cmp     dh, LOGBOT
        jb      1b
        pop     ax
        pop     ds
        call    at                              /* dh = LOGBOT */
        mov     si, offset line
        mov     cx, LOGW
2:      lodsb
        stosw
        loop    2b
        ret

/* clrline: line = spaces (ax kept) */
clrline:
        push    ax
        push    bx
        xor     bx, bx
1:      mov     byte ptr [bx + line], ' '
        inc     bx
        cmp     bx, LOGW
        jb      1b
        pop     bx
        pop     ax
        ret

/* lhex: al as two hex digits into line at bx (bx += 2; ax kept) */
lhex:   push    ax
        push    ax
        shr     al, 4
        call    1f
        pop     ax
        and     al, 0x0F
        call    1f
        pop     ax
        ret
1:      add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     [bx + line], al
        inc     bx
        ret

/* lstr: the zero-terminated string at si into line at bx (ax kept) */
lstr:   push    ax
1:      lodsb
        or      al, al
        jz      2f
        cmp     bx, LOGW
        jae     2f
        mov     [bx + line], al
        inc     bx
        jmp     1b
2:      pop     ax
        ret

/* ldec2: al (1..99) in decimal into line at bx */
ldec2:  push    ax
        aam
        or      ah, ah
        jz      1f
        add     ah, '0'
        mov     [bx + line], ah
        inc     bx
1:      add     al, '0'
        mov     [bx + line], al
        inc     bx
        pop     ax
        ret

/* nth: si = the cx-th zero-terminated string from si */
nth:    jcxz    2f
1:      lodsb
        or      al, al
        jnz     1b
        loop    1b
2:      ret

/* find: si = the name of code al in a table (.byte code, .asciz name, ..., .byte 0); CF if none */
find:   push    ax
        mov     ah, al
1:      lodsb
        or      al, al
        jz      3f
        cmp     al, ah
        je      4f
2:      lodsb
        or      al, al
        jnz     2b
        jmp     1b
3:      pop     ax
        stc
        ret
4:      pop     ax
        clc
        ret

/* ------------------------------------------------------------------------------------------ */
/* Text */

s_head:     .asciz "z486MEGA65 INPUT 1.0   ESC ESC: quit   R: reset joystick min/max"
s_tscan:    .asciz "Scan codes (8042 -> BIOS)"
s_tbios:    .asciz "Keys for programs (BIOS INT 16h)"
s_shift:    .asciz "Shift:"
s_bytes:    .asciz "Bytes:"
s_mouse:    .asciz "Mouse:"
s_nomouse:  .asciz "no mouse driver: load one first (e.g. CTMOUSE)"
s_mlabels:  .asciz "  buttons     x        y        Left Right Middle   move"
s_joy:      .asciz "Joystick:"
s_jlabels:  .asciz "port 201h  raw     buttons"
s_axes:     .asciz "X1"
            .asciz "Y1"
            .asciz "X2"
            .asciz "Y2"
s_alabels:  .asciz "reads       us  min       max"
s_hint:     .asciz "reads: Count-mode games see these; us: Timed games. CAPS LOCK = turbo (33 MHz)"
s_b1:       .asciz "B1"
            .asciz "B2"
            .asciz "B3"
            .asciz "B4"
s_mleft:    .asciz "Left"
s_mright:   .asciz "Right"
s_mmid:     .asciz "Middle"
s_none:     .asciz "   --"
s_make:     .asciz "make"
s_break:    .asciz "break"
s_ack:      .asciz "ack (keyboard)"
s_resend:   .asciz "resend (keyboard)"
s_echo:     .asciz "echo (keyboard)"
s_overrun:  .asciz "overrun / error"
s_pause:    .asciz "Pause sequence"
s_unknown:  .asciz "?"
s_enter:    .asciz "Enter"
s_bksp:     .asciz "Backspace"
s_tab:      .asciz "Tab"
s_esc:      .asciz "Esc"
s_space:    .asciz "Space"
s_ctrl:     .asciz "Ctrl+"
s_alt:      .asciz "Alt+"
s_fkey:     .asciz "F"
s_sfkey:    .asciz "Shift+F"
s_cfkey:    .asciz "Ctrl+F"
s_afkey:    .asciz "Alt+F"
msg_bye:    .ascii "INPUT: done.\r\n$"

/* scan code set 1, codes 00h..58h */
names:  .asciz "?",          "Esc",        "1",          "2",          "3"
        .asciz "4",          "5",          "6",          "7",          "8"
        .asciz "9",          "0",          "-",          "=",          "Backspace"
        .asciz "Tab",        "Q",          "W",          "E",          "R"
        .asciz "T",          "Y",          "U",          "I",          "O"
        .asciz "P",          "[",          "]",          "Enter",      "Left Ctrl"
        .asciz "A",          "S",          "D",          "F",          "G"
        .asciz "H",          "J",          "K",          "L",          ";"
        .asciz "'",          "`",          "Left Shift", "\\",         "Z"
        .asciz "X",          "C",          "V",          "B",          "N"
        .asciz "M",          ",",          ".",          "/",          "Right Shift"
        .asciz "Keypad *",   "Left Alt",   "Space",      "Caps Lock",  "F1"
        .asciz "F2",         "F3",         "F4",         "F5",         "F6"
        .asciz "F7",         "F8",         "F9",         "F10",        "Num Lock"
        .asciz "Scroll Lock", "Keypad 7",  "Keypad 8",   "Keypad 9",   "Keypad -"
        .asciz "Keypad 4",   "Keypad 5",   "Keypad 6",   "Keypad +",   "Keypad 1"
        .asciz "Keypad 2",   "Keypad 3",   "Keypad 0",   "Keypad .",   "SysRq"
        .asciz "?",          "\\ (102nd)", "F11",        "F12"

/* with the E0 prefix */
e0names:
        .byte 0x1C
        .asciz "Keypad Enter"
        .byte 0x1D
        .asciz "Right Ctrl"
        .byte 0x2A
        .asciz "(fake Left Shift)"
        .byte 0x36
        .asciz "(fake Right Shift)"
        .byte 0x35
        .asciz "Keypad /"
        .byte 0x37
        .asciz "Print Screen"
        .byte 0x38
        .asciz "Right Alt"
        .byte 0x46
        .asciz "Break"
        .byte 0x47
        .asciz "Home"
        .byte 0x48
        .asciz "Up"
        .byte 0x49
        .asciz "Page Up"
        .byte 0x4B
        .asciz "Left"
        .byte 0x4D
        .asciz "Right"
        .byte 0x4F
        .asciz "End"
        .byte 0x50
        .asciz "Down"
        .byte 0x51
        .asciz "Page Down"
        .byte 0x52
        .asciz "Insert"
        .byte 0x53
        .asciz "Delete"
        .byte 0x5B
        .asciz "Left Win"
        .byte 0x5C
        .asciz "Right Win"
        .byte 0x5D
        .asciz "Menu"
        .byte 0

/* the BIOS's function keys: first scan code, last, first number, name */
franges:
        .byte 0x3B, 0x44, 1
        .word s_fkey
        .byte 0x54, 0x5D, 1
        .word s_sfkey
        .byte 0x5E, 0x67, 1
        .word s_cfkey
        .byte 0x68, 0x71, 1
        .word s_afkey
        .byte 0x85, 0x86, 11
        .word s_fkey
        .byte 0x87, 0x88, 11
        .word s_sfkey
        .byte 0x89, 0x8A, 11
        .word s_cfkey
        .byte 0x8B, 0x8C, 11
        .word s_afkey
        .byte 0

/* the BIOS's other extended keys (character 00h or E0h) */
bkeys:  .byte 0x0F
        .asciz "Shift+Tab"
        .byte 0x47
        .asciz "Home"
        .byte 0x48
        .asciz "Up"
        .byte 0x49
        .asciz "Page Up"
        .byte 0x4B
        .asciz "Left"
        .byte 0x4D
        .asciz "Right"
        .byte 0x4F
        .asciz "End"
        .byte 0x50
        .asciz "Down"
        .byte 0x51
        .asciz "Page Down"
        .byte 0x52
        .asciz "Insert"
        .byte 0x53
        .asciz "Delete"
        .byte 0x73
        .asciz "Ctrl+Left"
        .byte 0x74
        .asciz "Ctrl+Right"
        .byte 0x75
        .asciz "Ctrl+End"
        .byte 0x76
        .asciz "Ctrl+Page Down"
        .byte 0x77
        .asciz "Ctrl+Home"
        .byte 0x84
        .asciz "Ctrl+Page Up"
        .byte 0x8D
        .asciz "Ctrl+Up"
        .byte 0x91
        .asciz "Ctrl+Down"
        .byte 0x92
        .asciz "Ctrl+Insert"
        .byte 0x93
        .asciz "Ctrl+Delete"
        .byte 0x97
        .asciz "Alt+Home"
        .byte 0x98
        .asciz "Alt+Up"
        .byte 0x99
        .asciz "Alt+Page Up"
        .byte 0x9B
        .asciz "Alt+Left"
        .byte 0x9D
        .asciz "Alt+Right"
        .byte 0x9F
        .asciz "Alt+End"
        .byte 0xA0
        .asciz "Alt+Down"
        .byte 0xA1
        .asciz "Alt+Page Down"
        .byte 0xA2
        .asciz "Alt+Insert"
        .byte 0xA3
        .asciz "Alt+Delete"
        .byte 0x01
        .asciz "Alt+Esc"
        .byte 0x0E
        .asciz "Alt+Backspace"
        .byte 0x1C
        .asciz "Alt+Enter"
        .byte 0x39
        .asciz "Alt+Space"
        .byte 0

/* the Shift line: BIOS data byte, bit, column, name */
flagtab:
        .byte 0x17, 0x02, 7
        .asciz "LShift"
        .byte 0x17, 0x01, 14
        .asciz "RShift"
        .byte 0x17, 0x04, 21
        .asciz "Ctrl"
        .byte 0x17, 0x08, 26
        .asciz "Alt"
        .byte 0x18, 0x01, 31
        .asciz "LCtrl"
        .byte 0x18, 0x02, 37
        .asciz "LAlt"
        .byte 0x96, 0x04, 42
        .asciz "RCtrl"
        .byte 0x96, 0x08, 48
        .asciz "RAlt"
        .byte 0x17, 0x40, 54
        .asciz "Caps"
        .byte 0x17, 0x20, 59
        .asciz "Num"
        .byte 0x17, 0x10, 63
        .asciz "Scroll"
        .byte 0x17, 0x80, 70
        .asciz "Insert"
        .byte 0

/* ------------------------------------------------------------------------------------------ */
/* Variables */

        .balign 2
kb_head:  .word 0
kb_tail:  .word 0
old15:    .word 0, 0
lastkey:  .word 0
lasttick: .word 0xFFFF
nbtn:     .word 0
mdx:      .word 0
mdy:      .word 0
t0:       .word 0
dlimit:   .word 0
jcnt:     .word 0, 0, 0, 0
jtim:     .word 0, 0, 0, 0
jmin:     .word 0, 0, 0, 0
jmax:     .word 0, 0, 0, 0
quit:     .byte 0
prefix:   .byte 0
pitstep:  .byte 2
mouse:    .byte 0
dropm:    .byte 0
jraw:     .byte 0
kb_buf:   .space 64
hist:     .space 24
line:     .space LOGW + 1
signbuf:  .space 1                         /* (sdec6's sign before 5 digits) */
decbuf:   .space 6
