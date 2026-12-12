# EXPECT: TRAP 0
#include "test_macros.h"
TEST_BEGIN
    la t0, 1f
    addi t0, t0, 2
    jr t0
1:  j pass
TEST_END
