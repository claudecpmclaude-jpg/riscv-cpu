#include "platform.h"

#define N 400

static int32_t data[N];

static uint32_t lcg_state = 12345u;
static uint32_t lcg(void) {
    lcg_state = lcg_state * 1103515245u + 12345u;  /* uses __mulsi3 */
    return lcg_state >> 1;
}

static void swap(int32_t *a, int32_t *b) {
    int32_t t = *a;
    *a = *b;
    *b = t;
}

static void quicksort(int32_t *v, int lo, int hi) {
    while (lo < hi) {
        int32_t pivot = v[(lo + hi) / 2];
        int i = lo, j = hi;
        while (i <= j) {
            while (v[i] < pivot) i++;
            while (v[j] > pivot) j--;
            if (i <= j) swap(&v[i++], &v[j--]);
        }
        /* recurse into the smaller half to bound the stack */
        if (j - lo < hi - i) {
            quicksort(v, lo, j);
            lo = i;
        } else {
            quicksort(v, i, hi);
            hi = j;
        }
    }
}

int main(void) {
    uint32_t sum_before = 0, sum_after = 0;
    for (int i = 0; i < N; i++) {
        data[i] = (int32_t)(lcg() % 20001u) - 10000;
        sum_before += (uint32_t)data[i];
    }
    quicksort(data, 0, N - 1);
    for (int i = 0; i < N; i++) {
        sum_after += (uint32_t)data[i];
        if (i) CHECK(data[i - 1] <= data[i]);
    }
    CHECK(sum_before == sum_after);
    puts_("sorted 400 numbers, min ");
    if (data[0] < 0) putch('-');
    put_dec((uint32_t)(data[0] < 0 ? -data[0] : data[0]));
    puts_(" max ");
    put_dec((uint32_t)data[N - 1]);
    putch('\n');
    return 0;
}
