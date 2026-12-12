#include "platform.h"

#define LIMIT 10000

static uint8_t composite[LIMIT + 1];

int main(void) {
    uint32_t count = 0;
    for (uint32_t i = 2; i <= LIMIT; i++) {
        if (composite[i]) continue;
        count++;
        for (uint32_t j = i + i; j <= LIMIT; j += i) composite[j] = 1;
    }
    puts_("primes below 10000: ");
    put_dec(count);
    putch('\n');
    CHECK(count == 1229);
    return 0;
}
