#include "test_macros.h"

/* rdinstret counts every instruction retired before it, exactly. */
TEST_BEGIN
    TEST_CASE(1, a2, 4, rdinstret a0; nop; nop; nop; rdinstret a1; sub a2, a1, a0)
    TEST_CASE(2, a2, 1, rdinstret a0; rdinstret a1; sub a2, a1, a0)
    /* cycle counter moves forward */
    TEST_CASE(3, a2, 1, rdcycle a0; nop; rdcycle a1; sltu a2, a0, a1)
    /* high halves read as zero in a short run */
    TEST_CASE(4, a0, 0, rdcycleh a0)
    TEST_CASE(5, a0, 0, rdinstreth a0)
    /* fence is a no-op */
    TEST_CASE(6, a0, 5, li a0, 5; fence; fence.i)
TEST_END
