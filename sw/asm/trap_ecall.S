# EXPECT: TRAP 11
#include "test_macros.h"
TEST_BEGIN
    li a0, 1
    ecall
    j pass
TEST_END
