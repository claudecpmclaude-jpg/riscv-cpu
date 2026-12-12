#include "test_macros.h"

/* Every case here depends on forwarding or on the load-use stall. */
TEST_BEGIN
    la s0, data

    /* EX/MEM -> EX forwarding into both operands */
    TEST_CASE( 1, a2, 6, li a0, 3; add a1, a0, a0; add a2, a1, a1; srli a2, a2, 1; addi a2, a2, 0)

    /* MEM/WB -> EX forwarding (one instruction in between) */
    TEST_CASE( 2, a2, 7, li a0, 5; nop; addi a2, a0, 2)

    /* WB -> ID through the register file bypass (two in between) */
    TEST_CASE( 3, a2, 9, li a0, 4; nop; nop; addi a2, a0, 5)

    /* the newest value wins when both stages hold the same register */
    TEST_CASE( 4, a2, 3, li a0, 1; li a0, 2; li a0, 3; mv a2, a0)

    /* load-use: the dependent instruction must stall one cycle */
    TEST_CASE( 5, a1, 0x12345679, lw a0, 0(s0); addi a1, a0, 1)

    /* load-use into the address of the next load (pointer chasing) */
    TEST_CASE( 6, a1, 0x12345678, lw a0, 4(s0); lw a1, 0(a0))

    /* load then store of the loaded value */
    TEST_CASE( 7, a1, 0x12345678, lw a0, 0(s0); sw a0, 8(s0); lw a1, 8(s0))

    /* load-use into a branch */
    TEST_CASE( 8, a2, 1, li a2, 0; lw a0, 0(s0); li a1, 0x12345678; lw a0, 0(s0); beq a0, a1, 1f; j 2f; 1: li a2, 1; 2: nop)

    /* load into x0 must not create a stall or a value */
    TEST_CASE( 9, a1, 1, lw zero, 0(s0); addi a1, zero, 1)

    /* forwarding into jalr */
    TEST_CASE(10, a0, 1, li a0, 0; la t0, 1f; jalr zero, 0(t0); j 2f; 1: li a0, 1; 2: nop)

    /* a long dependent chain */
    TEST_CASE(11, a0, 32, li a0, 1; add a0, a0, a0; add a0, a0, a0; add a0, a0, a0; add a0, a0, a0; add a0, a0, a0)
TEST_END

    .data
    .align 4
data:
    .word 0x12345678
    .word data
    .word 0
