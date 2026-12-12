# Startup code for C programs: set up gp and sp, clear .bss, call main and
# report its return value to the testbench through TOHOST.

    .section .text.init
    .globl _start
_start:
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop
    la      sp, __stack_top

    la      t0, __bss_start
    la      t1, __bss_end
1:  bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b
2:
    call    main
    # fallthrough: a0 holds the exit code
    .globl exit
exit:
    slli    a0, a0, 1
    ori     a0, a0, 1
    li      t0, 0x10000
    sw      a0, 0(t0)
3:  j       3b
