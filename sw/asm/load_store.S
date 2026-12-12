#include "test_macros.h"
TEST_BEGIN
    la s0, data

    TEST_CASE( 1, a0, 0xffffff80, lb  a0, 0(s0))
    TEST_CASE( 2, a0, 0x00000080, lbu a0, 0(s0))
    TEST_CASE( 3, a0, 0x0000007f, lb  a0, 1(s0))
    TEST_CASE( 4, a0, 0xffff8001, lh  a0, 2(s0))
    TEST_CASE( 5, a0, 0x00008001, lhu a0, 2(s0))
    TEST_CASE( 6, a0, 0x80017f80, lw  a0, 0(s0))
    TEST_CASE( 7, a0, 0xdeadbeef, lw  a0, 4(s0))
    TEST_CASE( 8, a0, 0xffffffde, lb  a0, 7(s0))
    TEST_CASE( 9, a0, 0xffffdead, lh  a0, 6(s0))

    /* byte and halfword stores only touch their own bytes */
    TEST_CASE(10, a0, 0xaabbcc11, li t0, 0xaabbccdd; sw t0, 8(s0); li t1, 0x11; sb t1, 8(s0); lw a0, 8(s0))
    TEST_CASE(11, a0, 0x22bbcc11, li t1, 0x22; sb t1, 11(s0); lw a0, 8(s0))
    TEST_CASE(12, a0, 0x3344cc11, li t1, 0x3344; sh t1, 10(s0); lw a0, 8(s0))
    TEST_CASE(13, a0, 0x33445566, li t1, 0x5566; sh t1, 8(s0); lw a0, 8(s0))

    /* negative offsets */
    TEST_CASE(14, a0, 0xdeadbeef, addi t0, s0, 8; lw a0, -4(t0))

    /* store then load of the same address back to back */
    TEST_CASE(15, a0, 0x01020304, li t0, 0x01020304; sw t0, 12(s0); lw a0, 12(s0))
TEST_END

    .data
    .align 4
data:
    .byte 0x80, 0x7f, 0x01, 0x80
    .word 0xdeadbeef
    .word 0
    .word 0
