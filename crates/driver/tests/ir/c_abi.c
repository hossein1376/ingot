// Independent Apple arm64 prototypes for the calls in c_abi.ingot.
#include <assert.h>
#include <stdarg.h>
#include <stddef.h>

typedef struct {} Empty;
typedef struct { signed char x; unsigned char y; _Bool on; } Tiny;
typedef struct { float f; Tiny t; int n; } Mixed;
typedef struct { Mixed m; unsigned long id; Tiny tail; } Big;
typedef struct { float a, b; } FPair;
typedef struct { FPair a, b; float last; } Five;
typedef struct { double a, b; } Pair;
typedef struct { Pair a, b; } Quad;
typedef struct { Big (*apply)(Big); int tag; } Hooks;

_Static_assert(sizeof(Tiny) == 3 && sizeof(Mixed) == 12, "small records");
_Static_assert(sizeof(Big) == 32 && _Alignof(Big) == 8, "indirect record");
_Static_assert(offsetof(Mixed, n) == 8 && offsetof(Big, id) == 16, "padding");

extern Tiny ig_tiny(Tiny, signed char, unsigned short, _Bool);
extern signed char ig_code(Tiny);
extern Mixed ig_words(long, long, long, long, long, long, long, Mixed, signed char, Tiny);
extern Quad ig_floats(double, double, double, double, double, double, double, Quad, double);
extern Big ig_big(Big);

static const Tiny tiny = {-7, 241, 1};
static const Mixed mixed = {2.5f, {-7, 241, 1}, 123456};
static const Big big = {{2.5f, {-7, 241, 1}, 123456}, 4294967301UL, {-7, 241, 1}};

Tiny c_tiny(Tiny t, signed char x, unsigned short y, _Bool on) {
    assert(t.x == -7 && t.y == 241 && t.on && x == -113 && y == 65530 && !on);
    return (Tiny){x, t.y, on};
}

// Leave one register free in each class, too few for the next record.
Mixed c_words(long a, long b, long c, long d, long e, long f, long g,
              Mixed m, signed char x, Tiny t) {
    assert(a + b + c + d + e + f + g == 28);
    assert(m.f == 2.5f && m.t.y == 241 && m.n == 123456 && x == -3 && t.x == -7 && t.on);
    return (Mixed){m.f, t, -m.n};
}

Quad c_floats(double a, double b, double c, double d, double e, double f, double g,
              Quad q, double h) {
    assert(a + b + c + d + e + f + g == 28 && h == 9);
    assert(q.a.a == 1.5 && q.a.b == -2 && q.b.a == 3 && q.b.b == 4);
    return (Quad){q.b, q.a};
}

// Two pairs are homogeneous. Adding a fifth float makes an indirect record.
Five c_five(FPair p, Five v) {
    assert(p.a == 1 && p.b == -2 && v.a.b == 4 && v.b.a == 5 && v.last == 7);
    return (Five){v.b, v.a, p.b};
}

Big c_big(Big b) {
    assert(b.m.t.x == -7 && b.m.n == 123456 && b.id == 4294967301UL && b.tail.y == 241);
    b.id += 8;
    b.tail.x = -30;
    return b;
}

Big c_var(Mixed m, ...) {
    va_list args;
    va_start(args, m);
    assert(m.t.on && m.f == 2.5f && va_arg(args, int) == -42 && va_arg(args, double) == 8.5);
    va_end(args);
    return (Big){m, 987, m.t};
}

Hooks c_hooks(Hooks h) {
    if (h.tag == 7) {
        assert(!h.apply);
        return h;
    }
    assert(h.tag == 11 && h.apply && h.apply(big).id == 4294967304UL);
    return (Hooks){c_big, h.tag + 1};
}

Empty c_empty(int a, Empty e, int b) {
    assert(a == 123 && b == 456);
    return e;
}

signed char c_check(void) {
    Tiny s = ig_tiny(tiny, -113, 65530, 0);
    assert(s.x == -113 && s.y == 241 && !s.on);
    Mixed w = ig_words(1, 2, 3, 4, 5, 6, 7, mixed, -3, tiny);
    assert(w.f == 2.5f && w.t.x == -7 && w.t.on && w.n == -123456);
    Quad q = {{1.5, -2}, {3, 4}};
    Quad r = ig_floats(1, 2, 3, 4, 5, 6, 7, q, 9);
    assert(r.a.a == 3 && r.a.b == 4 && r.b.a == 1.5 && r.b.b == -2);
    Big b = ig_big(big);
    assert(b.id == 4294967304UL && b.m.t.on && b.tail.x == -7);
    return ig_code(s);
}
