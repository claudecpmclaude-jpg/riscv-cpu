#ifndef PLATFORM_H
#define PLATFORM_H

#include <stdint.h>

#define TOHOST  (*(volatile uint32_t *)0x00010000u)
#define CONSOLE (*(volatile uint8_t *)0x00010004u)

void exit(int code) __attribute__((noreturn));

static inline void putch(char c) { CONSOLE = (uint8_t)c; }

static inline void puts_(const char *s) {
    while (*s) putch(*s++);
}

static inline void put_hex(uint32_t v) {
    for (int i = 28; i >= 0; i -= 4) putch("0123456789abcdef"[(v >> i) & 0xf]);
}

static inline void put_dec(uint32_t v) {
    char buf[11];
    int n = 0;
    do {
        /* RV32I has no divide; libgcc provides __udivsi3/__umodsi3. */
        buf[n++] = (char)('0' + v % 10u);
        v /= 10u;
    } while (v);
    while (n) putch(buf[--n]);
}

static inline uint32_t rdcycle(void) {
    uint32_t v;
    __asm__ volatile("rdcycle %0" : "=r"(v));
    return v;
}

static inline uint32_t rdinstret(void) {
    uint32_t v;
    __asm__ volatile("rdinstret %0" : "=r"(v));
    return v;
}

#define CHECK(cond)                                         \
    do {                                                    \
        if (!(cond)) {                                      \
            puts_("CHECK failed at line ");                 \
            put_dec(__LINE__);                              \
            putch('\n');                                    \
            exit(1);                                        \
        }                                                   \
    } while (0)

#endif
