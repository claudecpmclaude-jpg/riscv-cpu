#include "test_macros.h"

/* Each case sets a0 = 1 only if the branch behaves as expected. */
#define TEST_BR_TAKEN(n, inst, v1, v2) \
    TEST_CASE(n, a0, 1, li a0, 0; li a1, v1; li a2, v2; inst a1, a2, 1f; j 2f; 1: li a0, 1; 2: nop)
#define TEST_BR_NOT(n, inst, v1, v2) \
    TEST_CASE(n, a0, 1, li a0, 1; li a1, v1; li a2, v2; inst a1, a2, 1f; j 2f; 1: li a0, 0; 2: nop)

TEST_BEGIN
    TEST_BR_TAKEN( 1, beq,  5, 5)
    TEST_BR_NOT  ( 2, beq,  5, 6)
    TEST_BR_TAKEN( 3, bne,  5, 6)
    TEST_BR_NOT  ( 4, bne,  5, 5)
    TEST_BR_TAKEN( 5, blt,  -1, 0)
    TEST_BR_NOT  ( 6, blt,  0, -1)
    TEST_BR_TAKEN( 7, bge,  0, -1)
    TEST_BR_TAKEN( 8, bge,  3, 3)
    TEST_BR_TAKEN( 9, bltu, 0, -1)
    TEST_BR_NOT  (10, bltu, -1, 0)
    TEST_BR_TAKEN(11, bgeu, -1, 0)
    TEST_BR_NOT  (12, bgeu, 0, -1)

    /* jal writes the return address and jumps */
    TEST_CASE(13, a0, 1, li a0, 0; jal ra, 1f; j 2f; 1: li a0, 1; jr ra; 2: nop)

    /* jalr clears bit 0 of the target and links pc+4 */
    TEST_CASE(14, a0, 1, li a0, 0; la t0, 1f; addi t0, t0, 1; jalr ra, 0(t0); j 2f; 1: li a0, 1; jr ra; 2: nop)

    /* jalr where rd == rs1: the old rs1 value must be used for the target */
    TEST_CASE(15, a0, 1, li a0, 0; la t0, 1f; jalr t0, 0(t0); j 2f; 1: li a0, 1; 2: nop)

    /* a loop: sum 1..100, exercises the predictor on a backward branch */
    TEST_CASE(16, a0, 5050, li a0, 0; li a1, 100; 1: add a0, a0, a1; addi a1, a1, -1; bnez a1, 1b)

    /* nested loops with a branch whose direction flips */
    TEST_CASE(17, a0, 50, li a0, 0; li a1, 10; 1: li a2, 10; 2: andi a3, a2, 1; beqz a3, 3f; addi a0, a0, 1; 3: addi a2, a2, -1; bnez a2, 2b; addi a1, a1, -1; bnez a1, 1b)

    /* function call and return through the stack */
    TEST_CASE(18, a0, 42, li sp, 0x8000; li a0, 40; call add2; nop)
TEST_END

add2:
    addi sp, sp, -16
    sw ra, 12(sp)
    addi a0, a0, 2
    lw ra, 12(sp)
    addi sp, sp, 16
    ret
