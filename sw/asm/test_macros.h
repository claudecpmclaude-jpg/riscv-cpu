/* Self-checking assembly tests.
 *
 * Every test case puts its number in gp (x3) first. On a mismatch the
 * program jumps to `fail`, which reports (gp << 1) | 1 to TOHOST, so the
 * testbench prints the number of the failing case. */
#define TOHOST_ADDR 0x10000

#define TEST_BEGIN          \
    .section .text.init;    \
    .globl _start;          \
_start:                     \
    li gp, 0;

#define TEST_END            \
pass:                       \
    li a0, 1;               \
    li t6, TOHOST_ADDR;     \
    sw a0, 0(t6);           \
1:  j 1b;                   \
fail:                       \
    slli a0, gp, 1;         \
    ori a0, a0, 1;          \
    li t6, TOHOST_ADDR;     \
    sw a0, 0(t6);           \
2:  j 2b;

/* Run `code`, then compare `reg` with `expected` (uses t5 as scratch). */
#define TEST_CASE(n, reg, expected, code...) \
test_##n:                                    \
    li gp, n;                                \
    code;                                    \
    li t5, expected;                         \
    bne reg, t5, fail;

#define TEST_RR(n, inst, expected, v1, v2) \
    TEST_CASE(n, a2, expected, li a0, v1; li a1, v2; inst a2, a0, a1)

#define TEST_IMM(n, inst, expected, v1, imm) \
    TEST_CASE(n, a2, expected, li a0, v1; inst a2, a0, imm)
