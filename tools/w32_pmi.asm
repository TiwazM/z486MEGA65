; VESA 2.0 protected mode interface for the W32i BIOS patch (4F0Ah): the table and its 32-bit code.
; Position independent: callers copy CX bytes from C000:PMI_TAB and call the entries (near, 32-bit).
bits 32
tab:
        dw      setwin - tab
        dw      setstart - tab
        dw      setpal - tab
        dw      ports - tab
ports:
        dw      3CBh, 3CDh, 3C8h, 3C9h, 3D4h, 3D5h, 3DAh, 0FFFFh
        dw      0FFFFh                  ; no memory locations

; 4F05h: BH = 00h, BL = window (0 = A, the write bank; 1 = B, the read bank), DX = position (64 KB)
setwin:
        test    bh, bh
        jnz     .fail
        push    edx
        push    ecx
        mov     cl, dl                  ; the position
        mov     edx, 3CDh
        in      al, dx
        mov     ch, al
        test    bl, bl
        jnz     .b
        and     ch, 0F0h                ; A: 3CDh bits 0-3, 3CBh bits 0-1 (as C000:5DFC)
        mov     al, cl
        and     al, 0Fh
        or      al, ch
        out     dx, al
        mov     dl, 0CBh
        in      al, dx
        and     al, 0F0h
        shr     cl, 4
        or      al, cl
        out     dx, al
        jmp     .ok
.b:     and     ch, 0Fh                 ; B: 3CDh bits 4-7, 3CBh bits 4-5 (as C000:5E0F)
        mov     al, cl
        shl     al, 4
        or      al, ch
        out     dx, al
        mov     dl, 0CBh
        in      al, dx
        and     al, 0Fh
        and     cl, 0F0h
        or      al, cl
        out     dx, al
.ok:    pop     ecx
        pop     edx
        mov     ax, 4Fh
        ret
.fail:  mov     ax, 14Fh
        ret

; 4F07h: BL = 00h, or 80h at the vertical retrace; DX:CX = the CRTC start address (bytes / 4)
setstart:
        push    edx
        push    ecx
        push    ebx
        mov     bh, dl                  ; bits 16-19
        test    bl, 80h
        jz      .set
        mov     edx, 3DAh
.w1:    in      al, dx                  ; out of a retrace
        test    al, 8
        jnz     .w1
.w2:    in      al, dx                  ; into the next one
        test    al, 8
        jz      .w2
.set:   mov     edx, 3D4h
        mov     al, 0Dh                 ; CR0D bits 0-7
        out     dx, al
        inc     edx
        mov     al, cl
        out     dx, al
        dec     edx
        mov     al, 0Ch                 ; CR0C bits 8-15
        out     dx, al
        inc     edx
        mov     al, ch
        out     dx, al
        dec     edx
        mov     al, 33h                 ; CR33 bits 0-3: bits 16-19
        out     dx, al
        inc     edx
        in      al, dx
        and     al, 0F0h
        and     bh, 0Fh
        or      al, bh
        out     dx, al
        pop     ebx
        pop     ecx
        pop     edx
        mov     ax, 4Fh
        ret

; 4F09h: BL = 00h, or 80h at the vertical retrace; CX entries from DX; ES:EDI = blue, green, red, 0
setpal:
        test    bl, 7Fh
        jnz     .fail
        push    edx
        push    ecx
        push    edi
        test    bl, 80h
        jz      .go
        push    edx
        mov     edx, 3DAh
.w1:    in      al, dx
        test    al, 8
        jnz     .w1
.w2:    in      al, dx
        test    al, 8
        jz      .w2
        pop     edx
.go:    mov     al, dl
        mov     edx, 3C8h
        out     dx, al
        inc     edx
        movzx   ecx, cx
        jecxz   .done
.l:     mov     al, [es:edi + 2]        ; red
        out     dx, al
        mov     al, [es:edi + 1]        ; green
        out     dx, al
        mov     al, [es:edi]            ; blue
        out     dx, al
        add     edi, 4
        loop    .l
.done:  pop     edi
        pop     ecx
        pop     edx
        mov     ax, 4Fh
        ret
.fail:  mov     ax, 14Fh
        ret
tabend:
