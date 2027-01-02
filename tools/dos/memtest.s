/*
 * z486 for MEGA65: MEMTEST.COM, one cache line that the CPU, the ISA DMA and the PC memory
 * window (qmon.py mem, pc_memwin.vhd / pcmem_port.sv) use at the same time (2027-01-02).
 *
 * The test line (16 bytes, its physical address on the screen; the fields after it in the
 * next line):
 *   +0..7   the DMA's bytes: the last 8 bytes of a floppy sector read into it by INT 13h
 *           (DMA writes; two sectors with different tails in turn, each checked), or with S
 *           a Sound Blaster playing them, 8-bit auto-init (DMA reads; 80h: silence)
 *   +8      a counter the CPU increments; it checks each time that it still holds what it
 *           wrote (+20 counts the times it did not: a write that was not its own)
 *   +12     the target: qmon.py pokes it through the memory window
 *   +16     the CPU's copy of the target, each round (qmon.py waits for its poke to show)
 *   +20     counter errors   +24 DMA errors (a sector's tail not as read at the start)
 *   +28     "MTST"           +32 DMA reads done   +36 sound IRQs   +40 mode (0, 1 floppy, 2 sound)
 * The CPU reads +8 and +12 in every round, so the line is in its L1 cache: a poke or a DMA
 * write is only seen through the snoop that drops it. qmon.py mem test ADDR checks it all.
 *
 * MEMTEST [S|N]: floppy A: (the default; a disk in A:, read only), S sound (BLASTER or
 * A220 I5 D1), N no DMA. ESC quits. Exit code 1 if an error was counted. Build:
 * tools/dos/build.sh. GPL-3.0.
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

        /* the mode from the command line */
        mov     byte ptr [mode], 1
        mov     si, 0x81
        xor     cx, cx
        mov     cl, [0x80]
1:      jcxz    2f
        lodsb
        dec     cx
        or      al, 0x20
        cmp     al, 's'
        jne     3f
        mov     byte ptr [mode], 2
3:      cmp     al, 'n'
        jne     1b
        mov     byte ptr [mode], 0
        jmp     1b
2:
        /* the line: 16-byte aligned, at least 504 bytes into the area, and the sector's
           buffer (line - 504 .. line + 7) within one 64 KB DMA page */
        mov     ax, cs
        movzx   eax, ax
        shl     eax, 4
        add     eax, offset area + 512 + 15
        and     eax, 0xFFFFFFF0
        mov     ecx, eax
        sub     ecx, 504
        shr     ecx, 16
        mov     edx, eax
        add     edx, 7
        shr     edx, 16
        cmp     ecx, edx
        je      4f
        add     eax, 7
        and     eax, 0xFFFF0000
        add     eax, 504 + 15
        and     eax, 0xFFFFFFF0
4:      mov     [line], eax
        mov     edx, eax
        shr     edx, 4
        mov     [lineseg], dx
        mov     fs, dx
        mov     edx, eax
        sub     edx, 504
        mov     ecx, edx
        shr     edx, 4
        mov     [bufseg], dx
        and     cx, 15
        mov     [bufoff], cx

        /* the fields */
        xor     eax, eax
        mov     bx, 0
5:      mov     dword ptr fs:[bx], eax
        add     bx, 4
        cmp     bx, 48
        jb      5b
        mov     dword ptr fs:[28], 0x5453544D           /* "MTST" */
        movzx   eax, byte ptr [mode]
        mov     dword ptr fs:[40], eax

        mov     dx, offset s_line
        call    puts
        mov     eax, [line]
        call    puthex32
        mov     dx, offset s_crlf
        call    puts

        cmp     byte ptr [mode], 1
        jne     6f
        call    fd_setup
        jmp     7f
6:      cmp     byte ptr [mode], 2
        jne     7f
        call    sb_setup
7:
        mov     dx, offset s_keys
        call    puts
        mov     ah, 0x03                                /* the status line: this row */
        xor     bh, bh
        int     0x10
        mov     [row], dh

        /* the rounds: EBX the counter as the CPU wrote it */
        xor     ebx, ebx
main_loop:
        mov     fs, [lineseg]
        xor     cx, cx
inner:
        mov     eax, dword ptr fs:[8]
        cmp     eax, ebx
        je      1f
        inc     dword ptr fs:[20]                       /* not what it wrote */
        mov     ebx, eax
1:      inc     ebx
        mov     dword ptr fs:[8], ebx
        mov     eax, dword ptr fs:[12]
        mov     dword ptr fs:[16], eax
        dec     cx
        jnz     inner

        push    ebx                                     /* the routines below use BX */
        cmp     byte ptr [mode], 1
        jne     2f
        call    fd_round
2:      call    status
        mov     ah, 0x01
        int     0x16
        jz      8f
        xor     ah, ah
        int     0x16
        cmp     al, 0x1B
        je      9f
8:      pop     ebx
        jmp     main_loop

        /* out */
9:      pop     ebx
        cmp     byte ptr [mode], 2
        jne     3f
        call    sb_stop
3:      mov     dx, offset s_crlf
        call    puts
        mov     fs, [lineseg]
        mov     eax, dword ptr fs:[20]
        or      eax, dword ptr fs:[24]
        mov     ax, 0x4C00
        jz      4f
        mov     al, 1
4:      int     0x21

/* ------------------------------------------------------------------------------------------
 * The floppy: find two sectors of A: (1..9, side 0, track 0) whose last 8 bytes differ
 * ---------------------------------------------------------------------------------------- */
fd_setup:
        mov     byte ptr [sec1], 1
        mov     cl, 1
        call    fd_read
        jc      fd_none
        mov     si, offset ref1
        call    fd_keep
        mov     cl, 2
1:      mov     [sec2], cl
        push    cx
        call    fd_read
        pop     cx
        jc      fd_none
        mov     si, offset ref2
        call    fd_keep
        mov     si, offset ref1
        mov     di, offset ref2
        mov     eax, [si]
        cmp     eax, [di]
        jne     2f
        mov     eax, [si + 4]
        cmp     eax, [di + 4]
        jne     2f
        inc     cl
        cmp     cl, 9
        jbe     1b
        mov     dx, offset s_fdsame                     /* only one tail: still a check */
        call    puts
2:      mov     dx, offset s_fdok
        call    puts
        ret
fd_none:
        mov     dx, offset s_fdnone
        call    puts
        mov     byte ptr [mode], 0
        mov     fs, [lineseg]
        mov     dword ptr fs:[40], 0
        ret

/* the tail as the CPU sees it in the line -> [SI] */
fd_keep:
        mov     fs, [lineseg]
        mov     eax, dword ptr fs:[0]
        mov     [si], eax
        mov     eax, dword ptr fs:[4]
        mov     [si + 4], eax
        ret

/* CL = sector: one sector of A: into the buffer; CF on an error (after 3 tries) */
fd_read:
        push    es
        mov     byte ptr [tries], 3
1:      mov     es, [bufseg]
        mov     bx, [bufoff]
        mov     ax, 0x0201
        xor     ch, ch
        xor     dx, dx
        push    cx
        int     0x13
        pop     cx
        jnc     2f
        xor     ax, ax
        xor     dx, dx
        int     0x13
        dec     byte ptr [tries]
        jnz     1b
        stc
2:      pop     es
        ret

/* each status round: the other sector; its tail must be in the line */
fd_round:
        mov     cl, [sec1]
        mov     si, offset ref1
        xor     byte ptr [which], 1
        jz      1f
        mov     cl, [sec2]
        mov     si, offset ref2
1:      push    si
        call    fd_read
        pop     si
        mov     fs, [lineseg]
        jc      2f
        inc     dword ptr fs:[32]
        mov     eax, dword ptr fs:[0]
        cmp     eax, [si]
        jne     2f
        mov     eax, dword ptr fs:[4]
        cmp     eax, [si + 4]
        je      3f
2:      inc     dword ptr fs:[24]
3:      ret

/* ------------------------------------------------------------------------------------------
 * The Sound Blaster: 8-bit auto-init playback of the line's 8 bytes (80h), 11 kHz, an IRQ
 * every 8 samples
 * ---------------------------------------------------------------------------------------- */
sb_setup:
        call    blaster
        cmp     byte ptr [sbirq], 7                     /* the handler does the master PIC only */
        ja      sb_none
        cmp     byte ptr [sbirq], 2
        jb      sb_none
        cmp     byte ptr [sbdma], 3
        ja      sb_none
        mov     fs, [lineseg]
        mov     dword ptr fs:[0], 0x80808080
        mov     dword ptr fs:[4], 0x80808080
        /* reset the DSP */
        mov     dx, [sbbase]
        add     dx, 6
        mov     al, 1
        out     dx, al
        mov     cx, 100
1:      in      al, dx
        loop    1b
        xor     al, al
        out     dx, al
        mov     dx, [sbbase]
        add     dx, 0x0E
        mov     cx, 0xFFFF
2:      in      al, dx
        test    al, 0x80
        jnz     3f
        loop    2b
        jmp     sb_none
3:      mov     dx, [sbbase]
        add     dx, 0x0A
        in      al, dx
        cmp     al, 0xAA
        jne     sb_none
        /* the IRQ */
        cli
        mov     al, [sbirq]
        add     al, 8
        mov     [sbvec], al
        mov     ah, 0x35
        int     0x21
        mov     [oldisr], bx
        mov     [oldisr + 2], es
        mov     ax, cs
        mov     es, ax
        mov     dx, offset sb_isr
        mov     al, [sbvec]
        mov     ah, 0x25
        int     0x21
        in      al, 0x21
        mov     [oldmask], al
        mov     cl, [sbirq]
        mov     ah, 1
        shl     ah, cl
        not     ah
        and     al, ah
        out     0x21, al
        sti
        /* the DMA channel: auto-init, memory to the card */
        mov     al, [sbdma]
        or      al, 4
        out     0x0A, al
        xor     al, al
        out     0x0C, al
        mov     al, [sbdma]
        or      al, 0x58
        out     0x0B, al
        movzx   bx, byte ptr [sbdma]
        mov     dl, [dma_addr + bx]
        xor     dh, dh
        mov     eax, [line]
        out     dx, al
        mov     al, ah
        out     dx, al
        inc     dx                                      /* the count port */
        mov     al, 7
        out     dx, al
        xor     al, al
        out     dx, al
        mov     dl, [dma_page + bx]
        mov     eax, [line]
        shr     eax, 16
        out     dx, al
        mov     al, [sbdma]
        out     0x0A, al
        /* the DSP: 11025 Hz, a block of 8, auto-init 8-bit output */
        mov     al, 0x40
        call    dsp_wr
        mov     al, 165
        call    dsp_wr
        mov     al, 0x48
        call    dsp_wr
        mov     al, 7
        call    dsp_wr
        xor     al, al
        call    dsp_wr
        mov     al, 0x1C
        call    dsp_wr
        mov     dx, offset s_sbok
        call    puts
        ret
sb_none:
        mov     dx, offset s_sbnone
        call    puts
        mov     byte ptr [mode], 0
        mov     fs, [lineseg]
        mov     dword ptr fs:[40], 0
        ret

sb_stop:
        mov     al, 0xDA                                /* out of auto-init */
        call    dsp_wr
        mov     al, 0xD0
        call    dsp_wr
        mov     al, [sbdma]
        or      al, 4
        out     0x0A, al
        cli
        mov     al, [oldmask]
        out     0x21, al
        push    ds
        mov     dx, [oldisr]
        mov     ds, [oldisr + 2]
        mov     al, cs:[sbvec]
        mov     ah, 0x25
        int     0x21
        pop     ds
        sti
        ret

dsp_wr:
        push    dx
        push    ax
        mov     dx, [sbbase]
        add     dx, 0x0C
1:      in      al, dx
        test    al, 0x80
        jnz     1b
        pop     ax
        out     dx, al
        pop     dx
        ret

sb_isr:
        push    ax
        push    dx
        push    ds
        mov     dx, cs:[sbbase]
        add     dx, 0x0E
        in      al, dx                                  /* the 8-bit IRQ's acknowledge */
        mov     ds, cs:[lineseg]
        inc     dword ptr ds:[36]
        mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     dx
        pop     ax
        iret

/* BLASTER=A220 I5 D1 from the environment (else those) */
blaster:
        push    es
        mov     es, [0x2C]
        xor     di, di
1:      cmp     byte ptr es:[di], 0
        je      9f
        mov     si, offset s_blaster
        push    di
        mov     cx, 8
        repe    cmpsb
        pop     bx
        je      2f
        mov     di, bx
3:      inc     di                                      /* the next variable */
        cmp     byte ptr es:[di - 1], 0
        jne     3b
        jmp     1b
2:      mov     al, es:[di]
        inc     di
        or      al, al
        jz      9f
        or      al, 0x20
        cmp     al, 'a'
        jne     4f
        call    env_hex
        mov     [sbbase], ax
        jmp     2b
4:      cmp     al, 'i'
        jne     5f
        call    env_dec
        mov     [sbirq], al
        jmp     2b
5:      cmp     al, 'd'
        jne     2b
        call    env_dec
        mov     [sbdma], al
        jmp     2b
9:      pop     es
        ret
/* hex digits at ES:DI -> AX */
env_hex:
        xor     ax, ax
1:      mov     bl, es:[di]
        cmp     bl, '0'
        jb      3f
        cmp     bl, '9'
        jbe     2f
        or      bl, 0x20
        cmp     bl, 'a'
        jb      3f
        cmp     bl, 'f'
        ja      3f
        sub     bl, 'a' - 10 - '0'
2:      sub     bl, '0'
        shl     ax, 4
        or      al, bl
        inc     di
        jmp     1b
3:      ret
/* decimal digits at ES:DI -> AX */
env_dec:
        push    dx
        xor     ax, ax
1:      mov     bl, es:[di]
        cmp     bl, '0'
        jb      2f
        cmp     bl, '9'
        ja      2f
        sub     bl, '0'
        mov     dx, 10
        mul     dx
        add     al, bl
        adc     ah, 0
        inc     di
        jmp     1b
2:      pop     dx
        ret

/* ------------------------------------------------------------------------------------------
 * The status line
 * ---------------------------------------------------------------------------------------- */
status:
        mov     ah, 0x02
        xor     bh, bh
        mov     dh, [row]
        xor     dl, dl
        int     0x10
        mov     fs, [lineseg]
        mov     dx, offset s_cnt
        call    puts
        mov     eax, dword ptr fs:[8]
        call    puthex32
        mov     dx, offset s_tgt
        call    puts
        mov     eax, dword ptr fs:[16]
        call    puthex32
        mov     dx, offset s_err
        call    puts
        mov     eax, dword ptr fs:[20]
        call    puthex32
        mov     dx, offset s_dma
        call    puts
        mov     eax, dword ptr fs:[32]
        call    puthex32
        mov     dx, offset s_derr
        call    puts
        mov     eax, dword ptr fs:[24]
        call    puthex32
        mov     dx, offset s_irq
        call    puts
        mov     eax, dword ptr fs:[36]
        call    puthex32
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
puthex32:
        push    eax
        shr     eax, 16
        call    puthex16
        pop     eax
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

/* the 8-bit channels' address and page ports (0..3) */
dma_addr: .byte 0x00, 0x02, 0x04, 0x06
dma_page: .byte 0x87, 0x83, 0x81, 0x82

s_title:  .ascii "MEMTEST: a cache line for the CPU, the DMA and qmon.py's memory window\r\n$"
s_line:   .ascii "test line at $"
s_crlf:   .ascii "\r\n$"
s_keys:   .ascii "qmon.py mem test <that address>; ESC quits\r\n(cnt: the CPU's counter, echo: its copy of the target, err: counter errors,\r\n dma: DMA reads, derr: DMA errors, irq: sound IRQs)\r\n$"
s_fdok:   .ascii "DMA: floppy A:, sector reads into the line (DMA writes)\r\n$"
s_fdsame: .ascii "(no two sectors of A: with different tails: one sector only)\r\n$"
s_fdnone: .ascii "DMA: no readable disk in A: - CPU and window only\r\n$"
s_sbok:   .ascii "DMA: Sound Blaster playing the line (DMA reads)\r\n$"
s_sbnone: .ascii "DMA: no Sound Blaster DSP - CPU and window only\r\n$"
s_blaster: .ascii "BLASTER="
s_cnt:    .ascii "cnt $"
s_tgt:    .ascii " echo $"
s_err:    .ascii " err $"
s_dma:    .ascii " dma $"
s_derr:   .ascii " derr $"
s_irq:    .ascii " irq $"

mode:     .byte 0
row:      .byte 0
tries:    .byte 0
which:    .byte 0
sec1:     .byte 1
sec2:     .byte 2
sbirq:    .byte 5
sbdma:    .byte 1
sbvec:    .byte 0
oldmask:  .byte 0
          .balign 4
sbbase:   .word 0x220
lineseg:  .word 0
bufseg:   .word 0
bufoff:   .word 0
oldisr:   .word 0, 0
line:     .long 0
ref1:     .long 0, 0
ref2:     .long 0, 0

          .balign 16
area:     .space 2048
