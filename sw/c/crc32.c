#include "platform.h"

/* Bitwise CRC-32 (IEEE 802.3, reflected), no lookup table. */
static uint32_t crc32(const uint8_t *data, uint32_t len) {
    uint32_t crc = 0xffffffffu;
    for (uint32_t i = 0; i < len; i++) {
        crc ^= data[i];
        for (int b = 0; b < 8; b++) crc = (crc >> 1) ^ (0xedb88320u & -(crc & 1u));
    }
    return ~crc;
}

int main(void) {
    static const uint8_t check[] = "123456789";
    static const uint8_t fox[] = "The quick brown fox jumps over the lazy dog";

    uint32_t a = crc32(check, sizeof check - 1);
    uint32_t b = crc32(fox, sizeof fox - 1);
    puts_("crc32(\"123456789\") = 0x");
    put_hex(a);
    putch('\n');
    CHECK(a == 0xcbf43926u);  /* the standard check value */
    CHECK(b == 0x414fa339u);
    return 0;
}
