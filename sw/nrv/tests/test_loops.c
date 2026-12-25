/* Runs every kernel of loops.c twice, as written and as translated by nrvcc.py, on random data and on
 * several arrays (software model), and compares all outputs. */
#include "mock_hw.h"
#include "../nrv.h"
#include "loops.h"

static uint64_t rs = 88172645463325252ull;
static uint32_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)(rs >> 11); }
static void fill(void *p, size_t n) { for (size_t i = 0; i < n; i++) ((uint8_t *)p)[i] = (uint8_t)(rnd() % 9 ? rnd() : rnd() & 1 ? 0x80 : 0x7F); }
static int bad;
static unsigned long used[3];
static int8_t a[8192], b[8192];
static union { int8_t b[8192]; int16_t s[4096]; float f[2048]; frame_t fr; } u, v;
static int32_t o1[4096], o2[4096], bias[10];

#define SAME(name) do { used[nrv_last()->where]++; if (memcmp(o1, o2, sizeof o1)) { printf("MISMATCH %s (N=%u, ran on %d)\n", name, hw.n, nrv_last()->where); bad++; } } while (0)

static void round_(int force)
{
    fill(a, sizeof a); fill(b, sizeof b); fill(&u, sizeof u); fill(&v, sizeof v);
    fill(o1, sizeof o1); memcpy(o2, o1, sizeof o1);
    for (int i = 0; i < 10; i++) bias[i] = (int32_t)(rnd() % 20000) - 10000;
    nrv_force(force);
#define A2(t, n) (const t (*)[n])(const void *)
    matmul_c(A2(int8_t, 32)a, A2(int8_t, 16)b, (int32_t (*)[16])o1); matmul_nrv(A2(int8_t, 32)a, A2(int8_t, 16)b, (int32_t (*)[16])o2); SAME("matmul");
    int times = (int)(rnd() % 5), step = (int)(rnd() % 20);
    repeat_c(A2(int8_t, 32)a, A2(int8_t, 16)b, (int32_t (*)[16])o1, times); repeat_nrv(A2(int8_t, 32)a, A2(int8_t, 16)b, (int32_t (*)[16])o2, times); SAME("repeat");
    repeat_element_c((const int8_t (*)[24][40])(const void *)a, b, o1); repeat_element_nrv((const int8_t (*)[24][40])(const void *)a, b, o2); SAME("repeat_element");
    scaled_element_c(A2(int8_t, 40)a, b, o1); scaled_element_nrv(A2(int8_t, 40)a, b, o2); SAME("scaled_element");
    for (int i = 0; i < 4096; i++) v.s[i] = (int16_t)(v.s[i] / 40);      /* the sums must fit int32_t */
    float_sum_c(A2(int16_t, 40)u.s, v.s, o1); float_sum_nrv(A2(int16_t, 40)u.s, v.s, o2); SAME("float_sum");
    overlapped_c(A2(int8_t, 32)a, A2(int8_t, 16)b, o1, step); overlapped_nrv(A2(int8_t, 32)a, A2(int8_t, 16)b, o2, step); SAME("overlapped");
    if (matmul_ikj_c(a, (uint8_t *)b, o1, 9, 13, 21) != matmul_ikj_nrv(a, (uint8_t *)b, o2, 9, 13, 21)) { printf("MISMATCH loop variables\n"); bad++; }
    SAME("matmul_ikj");
    matvec_c(A2(int8_t, 40)a, u.s, o1); matvec_nrv(A2(int8_t, 40)a, u.s, o2); SAME("matvec");
    int taps = 1 + (int)(rnd() % 70), n = 1 + (int)(rnd() % 300);
    fir_q15_c(u.s, v.s, (int16_t *)o1, taps, n); fir_q15_nrv(u.s, v.s, (int16_t *)o2, taps, n); SAME("fir_q15");
    conv_s8_c((const int8_t (*)[14][6])(const void *)a, (const int8_t (*)[3][3][6])(const void *)b, bias, (int8_t (*)[12][10])o1);
    conv_s8_nrv((const int8_t (*)[14][6])(const void *)a, (const int8_t (*)[3][3][6])(const void *)b, bias, (int8_t (*)[12][10])o2); SAME("conv_s8");
    two_sums_c(a, b, u.b, o1); two_sums_nrv(a, b, u.b, o2); SAME("two_sums");
    blur_c((uint8_t *)a, (uint8_t *)b, (uint16_t *)o1, 50, 40); blur_nrv((uint8_t *)a, (uint8_t *)b, (uint16_t *)o2, 50, 40); SAME("blur");
    narrow_c(A2(int8_t, 30)a, b, (int16_t *)o1); narrow_nrv(A2(int8_t, 30)a, b, (int16_t *)o2); SAME("narrow");
    if (dot_c(u.s, v.s, 900) != dot_nrv(u.s, v.s, 900)) { printf("MISMATCH dot\n"); bad++; }
    for (int i = 0; i < 2048; i++) { u.f[i] = (float)(int8_t)rnd() / 7; v.f[i] = (float)(int8_t)rnd() / 3; }
    floats_c(u.f, v.f, (float *)o1); floats_nrv(u.f, v.f, (float *)o2); SAME("floats");
    triangle_c(A2(int8_t, 12)a, (int32_t (*)[12])o1); triangle_nrv(A2(int8_t, 12)a, (int32_t (*)[12])o2); SAME("triangle");
    fill(&u, sizeof u);
    autocorr_c(&u.fr, (int64_t *)o1); autocorr_nrv(&u.fr, (int64_t *)o2); SAME("autocorr");
    decimate_c(u.s, b, o1); decimate_nrv(u.s, b, o2); SAME("decimate");
    dct2_c(A2(int8_t, 8)a, A2(uint8_t, 8)b, (int32_t (*)[8])o1); dct2_nrv(A2(int8_t, 8)a, A2(uint8_t, 8)b, (int32_t (*)[8])o2); SAME("dct2");
    maybe_overlap_c(a, b, o1); maybe_overlap_nrv(a, b, o2); SAME("maybe_overlap");
    nested_c(a, b, o1); nested_nrv(a, b, o2); SAME("nested");
    /* outputs written over the matrix: every row changes what later rows read */
    static int32_t m1[1024], m2[1024];
    fill(m1, sizeof m1); memcpy(m2, m1, sizeof m1);
    int at = (int)(rnd() % 200);
    maybe_overlap_c((int8_t *)m1, b, m1 + at); maybe_overlap_nrv((int8_t *)m2, b, m2 + at);
    if (memcmp(m1, m2, sizeof m1)) { printf("MISMATCH overlap not noticed\n"); bad++; }
}

int main(void)
{
    static const struct { uint32_t n, w, x; int arr, cfu, dma; const char *name; } prof[] = {
        { 4, 1024, 1024, 1, 0, 1, "4x4 array" }, { 8, 1024, 1024, 1, 0, 1, "8x8 array" }, { 16, 16384, 4096, 1, 0, 0, "16x16 array" },
        { 4, 4096, 1024, 1, 1, 0, "4x4 array + CFU" }, { 0, 0, 0, 0, 0, 0, "plain C" } };
    for (unsigned p = 0; p < sizeof prof / sizeof prof[0]; p++) {
        mock_setup(prof[p].n, prof[p].w, prof[p].x, prof[p].arr, prof[p].cfu, prof[p].dma);
        memset(used, 0, sizeof used);
        int was = bad;
        for (int i = 0; i < 30 && bad - was < 5; i++) round_(i % 3 == 0 ? -1 : i % 3 == 1 ? NRV_ON_ARRAY : prof[p].cfu ? NRV_ON_CFU : -1);
        printf("%s %-16s last call of each kernel: C %lu, array %lu, CFU %lu\n", bad == was ? "PASS" : "FAIL", prof[p].name, used[0], used[1], used[2]);
    }
    printf(bad ? "NRVCC LOOP TESTS FAILED\n" : "NRVCC LOOP TESTS PASSED\n");
    return bad != 0;
}
