#include "platform.h"

#define N 16

static int32_t a[N][N], b[N][N], c[N][N];

int main(void) {
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) {
            a[i][j] = i - 2 * j + 3;
            b[i][j] = (i * 7 + j * 3) % 11 - 5;
        }

    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) {
            int32_t s = 0;
            for (int k = 0; k < N; k++) s += a[i][k] * b[k][j];
            c[i][j] = s;
        }

    /* Check: sum of all entries of A*B equals (row sums of B) . (column sums of A). */
    int32_t total = 0, check = 0;
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) total += c[i][j];
    for (int k = 0; k < N; k++) {
        int32_t col_a = 0, row_b = 0;
        for (int i = 0; i < N; i++) col_a += a[i][k];
        for (int j = 0; j < N; j++) row_b += b[k][j];
        check += col_a * row_b;
    }
    puts_("16x16 matrix product checksum ");
    put_hex((uint32_t)total);
    putch('\n');
    CHECK(total == check);
    CHECK(c[3][5] == -54);
    return 0;
}
