#include "platform.h"

int main(void) {
    uint32_t c0 = rdcycle(), i0 = rdinstret();
    puts_("Hello from a five-stage RV32I pipeline!\n");
    uint32_t c1 = rdcycle(), i1 = rdinstret();
    puts_("printing that took ");
    put_dec(c1 - c0);
    puts_(" cycles and ");
    put_dec(i1 - i0);
    puts_(" instructions\n");
    CHECK(c1 > c0 && i1 > i0);
    return 0;
}
