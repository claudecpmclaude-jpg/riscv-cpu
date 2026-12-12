# EXPECT: TRAP 2
#include "test_macros.h"
/* An all-zero word is a defined illegal instruction. Nothing after it may
 * retire, so the store to TOHOST below must never happen. */
TEST_BEGIN
    li a0, 1
    .word 0x00000000
    j pass
TEST_END
