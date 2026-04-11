.section .text.startup
.global _start

_start:
    /* 1. Thiết lập Stack Pointer (0x20000) */
    la sp, _stack_top

    /* 2. Thiết lập Global Pointer (Tắt relaxation) */
    .option push
    .option norelax
    la gp, __global_pointer$
    .option pop

    /* ĐÃ LOẠI BỎ ĐOẠN XÓA BSS VÌ PHẦN CỨNG ĐÃ SET 0 */

    /* 3. Nhảy thẳng đến main của CoreMark */
    jal main

_exit_loop:
    ecall
    j _exit_loop