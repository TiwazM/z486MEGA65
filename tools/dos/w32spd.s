/*
 * z486 for MEGA65: W32SPD.COM, how fast the CPU writes and reads video memory: through the
 * banked window at A0000h and through the ET4000/W32i's CRTC 30h linear window (where UniVBE
 * puts it: 64 MB, CR30 = 10h, The 11th Hour), beside RAM. Plan 2026-12-12 (The 11th Hour runs
 * slowly on v042w4 with the CPU busy all the time: is it the screen writes?).
 *
 * W32SPD [base]   base = CR30 in hex, 4 MB units (default 10: 64 MB)
 *
 * Sets VESA mode 101h (640x480, 256 colours, as the game), moves the linear window to the base
 * (CR30, CR36 bit 4), and times 16 KB transfers with REP STOSD/STOSB/MOVSD/MOVSB in "unreal
 * mode" (DS and ES with a 4 GB limit, 32-bit addresses from real mode): each with the PIT's
 * counter 2 (1193182 Hz) and interrupts off, the fastest of five runs, in MB/s (10^6 bytes).
 * Needs plain DOS (no EMM386: the CPU must not run in virtual 8086 mode). Puts CR30, CR36,
 * port 61h and text mode back before it prints. Build: tools/dos/build.sh.
 * Licensed under GPL v3.
 */
        .code16
        .intel_syntax noprefix

        .equ    SIZE, 16384                     /* bytes a run */
        .equ    RUNS, 5

        .globl  _start
_start:
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        smsw    ax
        test    al, 1
        jz      1f
        mov     dx, offset s_v86
        call    puts
        jmp     9f
1:
        xor     eax, eax
        mov     ax, cs
        shl     eax, 4
        mov     [segphys], eax
        add     eax, offset gdt
        mov     [gdtr + 2], eax

        /* this program's block cut to 64 KB, then a 64 KB buffer */
        mov     ah, 0x4A
        mov     bx, 0x1000
        int     0x21
        jc      8f
        mov     ah, 0x48
        mov     bx, 0x1000
        int     0x21
        jnc     2f
8:      mov     dx, offset s_nomem
        call    puts
        jmp     9f
2:      movzx   eax, ax
        shl     eax, 4
        mov     [ram_a], eax                    /* the buffer's first 16 KB: a source */
        add     eax, 32768
        mov     [ram_b], eax                    /* 32 KB on: a destination */

        call    parse_arg
        movzx   eax, byte ptr [base]
        shl     eax, 22
        mov     [lin], eax

        /* the source pattern: the buffer's first 32 KB */
        push    es
        mov     ax, [ram_a + 2]
        shl     ax, 12
        mov     bx, [ram_a]
        shr     bx, 4
        or      ax, bx
        mov     es, ax
        xor     di, di
        mov     cx, 16384
        xor     ax, ax
3:      stosw
        add     ax, 0x3C6F
        loop    3b
        pop     es

        mov     ax, 0x4F02
        mov     bx, 0x101
        int     0x10
        cmp     ax, 0x004F
        je      4f
        mov     dx, offset s_nomode
        call    puts
        jmp     9f
4:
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
        mov     dx, 0x3CD                       /* bank 0 at A0000h */
        xor     al, al
        out     dx, al
        mov     dx, 0x3CB
        out     dx, al

        /* the PIT's counter 2: gate on, speaker off, mode 2 from 65536 */
        in      al, 0x61
        mov     [port61], al
        and     al, 0xFC
        or      al, 1
        out     0x61, al
        mov     al, 0xB4
        out     0x43, al
        xor     al, al
        out     0x42, al
        out     0x42, al

        mov     si, offset tests
5:      cmp     word ptr [si], 0
        je      6f
        push    si
        call    measure
        pop     si
        mov     [si + 4], ax                    /* PIT ticks */
        add     si, 8
        jmp     5b
6:
        mov     al, [port61]
        out     0x61, al
        mov     al, 0x30
        mov     ah, [cr30_old]
        call    crtc_wr
        mov     al, 0x36
        mov     ah, [cr36_old]
        call    crtc_wr
        mov     ax, 0x0003
        int     0x10

        mov     dx, offset s_head
        call    puts
        mov     al, [base]
        call    puthex
        mov     dx, offset s_head2
        call    puts
        movzx   eax, byte ptr [base]
        shl     eax, 2
        mov     dx, 0
        call    pdec
        mov     dx, offset s_head3
        call    puts

        mov     si, offset tests
7:      cmp     word ptr [si], 0
        je      9f
        push    si
        mov     dx, [si + 6]
        call    puts
        movzx   ecx, word ptr [si + 4]
        call    mbps
        pop     si
        add     si, 8
        jmp     7b

9:      mov     ax, 0x4C00
        int     0x21

/* ---------------------------------------------------------------------------------------- */

/* ax = the fewest PIT ticks of RUNS runs of the test at si: .word routine, .byte dst, src */
measure:
        mov     word ptr [best], 0xFFFF
        mov     byte ptr [tries], RUNS
        mov     bl, [si + 2]
        call    where
        mov     [dst], eax
        mov     bl, [si + 3]
        call    where
        mov     [src], eax
        mov     bx, [si]
1:      cli
        call    unreal
        mov     esi, [src]
        mov     edi, [dst]
        push    ds
        push    es
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        call    pit_read
        mov     bp, ax
        call    bx
        call    pit_read
        pop     es
        pop     ds
        sti
        sub     bp, ax                          /* it counts down */
        cmp     bp, [best]
        jae     2f
        mov     [best], bp
2:      dec     byte ptr [tries]
        jnz     1b
        mov     ax, [best]
        ret

/* eax = the address for code bl: 0 RAM (source), 1 RAM (destination), 2 A0000h, 3 window */
where:
        cmp     bl, 1
        jb      1f
        je      2f
        cmp     bl, 2
        je      3f
        mov     eax, [lin]
        ret
1:      mov     eax, [ram_a]
        ret
2:      mov     eax, [ram_b]
        ret
3:      mov     eax, 0xA0000
        ret

/* DS and ES with a 4 GB limit (unreal mode); interrupts off; DS = ES = CS after */
unreal:
        push    eax
        push    bx
        lgdt    [gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        jmp     1f
1:      mov     bx, 8
        mov     ds, bx
        mov     es, bx
        and     al, 0xFE
        mov     cr0, eax
        jmp     2f
2:      mov     bx, cs
        mov     ds, bx
        mov     es, bx
        pop     bx
        pop     eax
        ret

/* ax = the PIT's counter 2 now */
pit_read:
        mov     al, 0x80
        out     0x43, al
        in      al, 0x42
        mov     ah, al
        in      al, 0x42
        xchg    al, ah
        ret

/* the transfers: ESI the source, EDI the destination, DS = ES = 0 (4 GB limits) */
t_stosd:
        mov     ecx, SIZE / 4
        mov     eax, 0x5AA5C33C
        rep stos dword ptr es:[edi], eax
        ret
t_stosb:
        mov     ecx, SIZE
        mov     al, 0x5A
        rep stos byte ptr es:[edi], al
        ret
t_movsd:
        mov     ecx, SIZE / 4
        rep movs dword ptr es:[edi], dword ptr [esi]
        ret
t_movsb:
        mov     ecx, SIZE
        rep movs byte ptr es:[edi], byte ptr [esi]
        ret

/* "  nn.nn MB/s": SIZE bytes in ecx PIT ticks (MB/s * 100 = SIZE * 1193182 / ticks / 10^4) */
mbps:
        or      ecx, ecx
        jnz     1f
        inc     ecx
1:      imul    ecx, ecx, 10000
        mov     eax, SIZE
        mov     ebx, 1193182
        mul     ebx
        div     ecx
        push    eax
        xor     edx, edx
        mov     ebx, 100
        div     ebx
        push    edx
        mov     dx, 4
        call    pdec
        mov     al, '.'
        call    putc
        pop     eax
        cmp     eax, 10
        jae     2f
        push    ax
        mov     al, '0'
        call    putc
        pop     ax
2:      mov     dx, 0
        call    pdec
        pop     eax
        mov     dx, offset s_mbs
        jmp     puts

/* eax in decimal, right-aligned in dx columns */
pdec:
        push    dx
        mov     di, offset numend
        mov     ecx, 10
        xor     bx, bx
1:      xor     edx, edx
        div     ecx
        add     dl, '0'
        dec     di
        mov     [di], dl
        inc     bx
        or      eax, eax
        jnz     1b
        pop     dx
        sub     dx, bx
        jle     3f
2:      mov     al, ' '
        call    putc
        dec     dx
        jnz     2b
3:      mov     al, [di]
        call    putc
        inc     di
        dec     bx
        jnz     3b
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
        add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
putc:
        push    ax
        push    dx
        mov     dl, al
        mov     ah, 0x02
        int     0x21
        pop     dx
        pop     ax
        ret

puts:
        push    ax
        mov     ah, 0x09
        int     0x21
        pop     ax
        ret

/* the command line: an optional base in hex */
parse_arg:
        mov     si, 0x81
1:      lodsb
        cmp     al, ' '
        je      1b
        cmp     al, 0x0D
        je      3f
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

/* the tests: routine, destination, source (0 RAM, 1 RAM 32 KB on, 2 A0000h, 3 the window),
   PIT ticks (filled), the name */
tests:
        .word   t_stosd
        .byte   1, 0
        .word   0, n_ram_fill
        .word   t_movsd
        .byte   1, 0
        .word   0, n_ram_copy
        .word   t_stosd
        .byte   2, 0
        .word   0, n_a0_fill
        .word   t_stosb
        .byte   2, 0
        .word   0, n_a0_fillb
        .word   t_movsd
        .byte   2, 0
        .word   0, n_a0_copy
        .word   t_movsd
        .byte   1, 2
        .word   0, n_a0_read
        .word   t_movsb
        .byte   1, 2
        .word   0, n_a0_readb
        .word   t_stosd
        .byte   3, 0
        .word   0, n_lin_fill
        .word   t_stosb
        .byte   3, 0
        .word   0, n_lin_fillb
        .word   t_movsd
        .byte   3, 0
        .word   0, n_lin_copy
        .word   t_movsd
        .byte   1, 3
        .word   0, n_lin_read
        .word   t_movsb
        .byte   1, 3
        .word   0, n_lin_readb
        .word   0

n_ram_fill:   .ascii "RAM     fill          REP STOSD   $"
n_ram_copy:   .ascii "RAM     RAM -> RAM    REP MOVSD   $"
n_a0_fill:    .ascii "A0000h  fill          REP STOSD   $"
n_a0_fillb:   .ascii "A0000h  fill          REP STOSB   $"
n_a0_copy:    .ascii "A0000h  RAM -> A0000h REP MOVSD   $"
n_a0_read:    .ascii "A0000h  A0000h -> RAM REP MOVSD   $"
n_a0_readb:   .ascii "A0000h  A0000h -> RAM REP MOVSB   $"
n_lin_fill:   .ascii "window  fill          REP STOSD   $"
n_lin_fillb:  .ascii "window  fill          REP STOSB   $"
n_lin_copy:   .ascii "window  RAM -> window REP MOVSD   $"
n_lin_read:   .ascii "window  window -> RAM REP MOVSD   $"
n_lin_readb:  .ascii "window  window -> RAM REP MOVSB   $"

s_v86:    .ascii "W32SPD: the CPU runs in virtual 8086 mode (EMM386?): needs plain DOS\r\n$"
s_nomem:  .ascii "W32SPD: not enough memory (128 KB)\r\n$"
s_nomode: .ascii "W32SPD: the BIOS does not set VESA mode 0101\r\n$"
s_head:   .ascii "W32SPD: 16 KB a run, the fastest of 5, mode 101h; window at CR30 $"
s_head2:  .ascii "h ($"
s_head3:  .ascii " MB)\r\n$"
s_mbs:    .ascii " MB/s\r\n$"

base:     .byte  0x10
tries:    .byte  0
port61:   .byte  0
cr30_old: .byte  0
cr36_old: .byte  0
best:     .word  0
segphys:  .long  0
ram_a:    .long  0
ram_b:    .long  0
lin:      .long  0
src:      .long  0
dst:      .long  0
num:      .space 12
numend:

        .balign 8
/* the descriptors for unreal mode: null, data base 0 limit 4 GB (G = 1) */
gdt:      .word  0, 0, 0, 0
          .word  0xFFFF, 0x0000, 0x9200, 0x008F
gdtr:     .word  15
          .long  0
