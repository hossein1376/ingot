// Compile independently with the container's GCC. No LTO or Ingot headers.
#include <assert.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

typedef struct { long x, y; } Gp;
typedef struct { double x, y; } Fp;
typedef struct { struct { float x, y; } a; float b; } Triple;
typedef struct { double f; int n; } FpInt;
typedef struct { int n; double f; } IntFp;
typedef struct { Gp p; long z; } Large;

_Static_assert(sizeof(Large) == 24 && sizeof(Triple) == 12, "record sizes");
_Static_assert(offsetof(IntFp, f) == 8 && offsetof(FpInt, n) == 8, "mixed offsets");

extern void ig_exercise(void);
extern Large ig_gp(long, long, long, long, Gp, long);
extern Fp ig_fp(double, double, double, double, double, double, double, Fp, double);
extern FpInt ig_mixed(long, long, long, long, long, long, FpInt, double);
extern FpInt ig_callback(IntFp, IntFp (*)(FpInt));
extern Triple ig_triple(Triple);
extern unsigned char ig_lookup(unsigned char);
extern long ig_at(long);

// Override the object's weak fallback to inspect a real bounds failure.
typedef struct { const char *data; long len; } Bytes;
typedef struct { unsigned char code; Bytes file; int line, col; Bytes text; } TrapSite;
static int expect_bounds;
_Noreturn void trap(const TrapSite *, long, long, long) __asm__("ingot.rt.trap");
_Noreturn void trap(const TrapSite *site, long a, long b, long c) {
    assert(expect_bounds && site->code == 0 && a == -7 && b == 2 && c == 0);
    assert(site->line > 0 && site->col > 0);
    assert(site->file.len == 10 && !memcmp(site->file.data, "sysv.ingot", 10));
    exit(0);
}

Large c_gp(long a, long b, long c, long d, Gp p, long tail) {
    assert(a == 4 && b == 3 && c == 2 && d == 1);
    assert(p.x == 111 && p.y == -222 && tail == 37);
    return (Large){{p.y, p.x}, 12};
}

Fp c_fp(double a, double b, double c, double d, double e, double f, double g,
        Fp p, double tail) {
    assert(a == 7 && b == 6 && c == 5 && d == 4 && e == 3 && f == 2 && g == 1);
    assert(p.x == -3.5 && p.y == 4.5 && tail == 9);
    return (Fp){p.x + tail, p.y};
}

FpInt c_mixed(long a, long b, long c, long d, long e, long f, FpInt p, double tail) {
    assert(a == 6 && b == 5 && c == 4 && d == 3 && e == 2 && f == 1);
    assert(p.f == 8.25 && p.n == -77 && tail == 3.5);
    return (FpInt){p.f, p.n - 1};
}

static IntFp callback(FpInt p) {
    assert(p.f == -2.5 && p.n == 39);
    return (IntFp){p.n + 2, p.f * 2};
}

Triple c_triple(Triple t) {
    assert(t.a.x == 1.5f && t.a.y == 2 && t.b == -4);
    return (Triple){{t.b, t.a.x}, t.a.y};
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "bounds")) {
        expect_bounds = 1;
        ig_at(-7);
        return 1;
    }
    assert(ig_at(1) == 67);
    ig_exercise();  // Shared arm64 cases, including variadics and nullable callbacks.
    Large g = ig_gp(1, 2, 3, 4, (Gp){111, -222}, 37);
    assert(g.p.x == -222 && g.p.y == 111 && g.z == 49);
    Fp s = ig_fp(1, 2, 3, 4, 5, 6, 7, (Fp){-3.5, 4.5}, 9);
    assert(s.x == 4.5 && s.y == 5.5);
    FpInt m = ig_mixed(1, 2, 3, 4, 5, 6, (FpInt){8.25, -77}, 3.5);
    assert(m.f == 11.75 && m.n == -78);
    m = ig_callback((IntFp){39, -2.5}, callback);
    assert(m.f == -5 && m.n == 41);
    Triple t = ig_triple((Triple){{1.5f, 2}, -4});
    assert(t.a.x == -4 && t.a.y == 1.5f && t.b == -2);
    for (int i = 0; i < 256; i++)
        assert(ig_lookup(i) == (i < 64 ? i + 1 : 0));
    return 0;
}
