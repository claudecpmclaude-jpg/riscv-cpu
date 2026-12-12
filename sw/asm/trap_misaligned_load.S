# EXPECT: TRAP 4
#include "test_macros.h"
/* The add before the faulting load must retire; the store after it must not. */
TEST_BEGIN
    li a0, 2
    add a1, a0, a0
    lw a2, 2(zero)
    sw a1, 0(zero)
    j pass
TEST_END
