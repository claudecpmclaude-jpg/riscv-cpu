#include "test_macros.h"
TEST_BEGIN
    TEST_RR( 1, add,  0x00000000, 0x00000000, 0x00000000)
    TEST_RR( 2, add,  0x80000000, 0x7fffffff, 0x00000001)
    TEST_RR( 3, add,  0xfffffffe, 0xffffffff, 0xffffffff)
    TEST_RR( 4, sub,  0xffffffff, 0x00000000, 0x00000001)
    TEST_RR( 5, sub,  0x7fffffff, 0x80000000, 0x00000001)
    TEST_RR( 6, and,  0x0f000f00, 0xff00ff00, 0x0f0f0f0f)
    TEST_RR( 7, or,   0xff0fff0f, 0xff00ff00, 0x0f0f0f0f)
    TEST_RR( 8, xor,  0xf00ff00f, 0xff00ff00, 0x0f0f0f0f)
    TEST_RR( 9, slt,  0x00000001, 0x80000000, 0x00000000)
    TEST_RR(10, slt,  0x00000000, 0x7fffffff, 0x80000000)
    TEST_RR(11, sltu, 0x00000000, 0x80000000, 0x00000000)
    TEST_RR(12, sltu, 0x00000001, 0x7fffffff, 0x80000000)
    TEST_RR(13, sll,  0x80000000, 0x00000001, 31)
    TEST_RR(14, sll,  0x00000002, 0x00000001, 0xffffffe1)  /* only low 5 bits */
    TEST_RR(15, srl,  0x00000001, 0x80000000, 31)
    TEST_RR(16, sra,  0xffffffff, 0x80000000, 31)
    TEST_RR(17, sra,  0xc0000000, 0x80000000, 1)
    TEST_IMM(18, addi,  0x00000000, 0x00000001, -1)
    TEST_IMM(19, addi,  0x800007fe, 0x7fffffff, 0x7ff)
    TEST_IMM(20, slti,  0x00000001, 0xffffffff, 0)
    TEST_IMM(21, sltiu, 0x00000001, 0x00000000, -1)          /* -1 is 0xffffffff unsigned */
    TEST_IMM(22, andi,  0x00000700, 0xff00ff00, 0x7f0)
    TEST_IMM(23, ori,   0xfffffff0, 0x00000000, -16)
    TEST_IMM(24, xori,  0x00ff00f0, 0xff00ff0f, -1)
    TEST_IMM(25, slli,  0x00010000, 0x00000001, 16)
    TEST_IMM(26, srli,  0x0000ffff, 0xffff0000, 16)
    TEST_IMM(27, srai,  0xffffffff, 0xffff0000, 16)
    TEST_CASE(28, a0, 0x12345000, lui a0, 0x12345)
    TEST_CASE(29, a0, 0x00000000, li a0, 7; add zero, a0, a0; mv a0, zero)  /* x0 stays 0 */
    TEST_CASE(30, a0, 8, auipc a0, 0; auipc a1, 0; sub a0, a1, a0; addi a0, a0, 4)
TEST_END
