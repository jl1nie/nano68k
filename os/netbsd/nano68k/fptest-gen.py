#!/usr/bin/env python3
"""fptest-gen.py > fptest-tab.h: the instructions, operands and expected results of fptest.c.

Nothing here comes from the FPSP, QEMU or an FPU. Exact operations use Python's integers and fractions; the
transcendental functions use decimal at 90 digits (exp and ln of the library, sine, cosine and arctangent by series).
Every expected number is the true value rounded to the destination's format. The tolerance of a function, in units of
the last place, is the error bound that Motorola states in the header of its FPSP source, rounded up.
"""
import math
import struct
from decimal import Decimal as D, getcontext, MAX_EMAX, MIN_EMIN
from fractions import Fraction as F

getcontext().prec = 90
getcontext().Emax = MAX_EMAX
getcontext().Emin = MIN_EMIN

RN, RZ, RM, RP = 0, 1, 2, 3
N, Z, I, NAN = 0x08000000, 0x04000000, 0x02000000, 0x01000000
BSUN, SNAN, OPERR, OVFL, UNFL, DZ, INEX2, INEX1 = 0x8000, 0x4000, 0x2000, 0x1000, 0x800, 0x400, 0x200, 0x100
FPSR_IN = 0x0F5AFF88   # stale condition codes and exception byte, a quotient, two accrued bits
BIAS = 16383


# ---- numbers ----
class X:
    """An extended number as it lies in memory: sign, 15-bit exponent, 64-bit mantissa."""

    def __init__(self, s, e, m):
        self.s, self.e, self.m = s, e, m

    def words(self):
        return (self.s << 31 | self.e << 16, self.m >> 32, self.m & 0xFFFFFFFF)

    def bytes(self):
        return struct.pack(">3I", *self.words())

    def isnan(self):
        return self.e == 0x7FFF and self.m & (1 << 63) - 1 != 0

    def isinf(self):
        return self.e == 0x7FFF and not self.isnan()

    def iszero(self):
        return self.e != 0x7FFF and self.m == 0

    def val(self):
        v = F(self.m) * F(2) ** (self.e - BIAS - 63)
        return -v if self.s else v

    def cc(self):
        c = N if self.s else 0
        if self.isnan():
            return c | NAN
        if self.isinf():
            return c | I
        return c | (Z if self.m == 0 else 0)


def zero(s=0):
    return X(s, 0, 0)


def inf(s=0):
    return X(s, 0x7FFF, 0)


QNAN = X(0, 0x7FFF, 0xFFFFFFFFFFFFFFFF)
SNANV = X(0, 0x7FFF, 0x8000000000000001)
MAXX = X(0, 0x7FFE, (1 << 64) - 1)


def ilog2(q):
    n = q.numerator.bit_length() - q.denominator.bit_length()
    return n if q >= F(2) ** n else n - 1


def rnd_int(q, mode, neg):
    """Integer from a nonnegative fraction, in the rounding mode of a number with sign neg."""
    i = q.numerator // q.denominator
    r = q - i
    if r == 0:
        return i
    if mode == RN:
        return i + (r > F(1, 2) or (r == F(1, 2) and i & 1))
    if mode == RZ:
        return i
    return i + (neg if mode == RM else not neg)


def rnd(v, mode=RN, prec=64, negzero=0):
    """(extended number, exception bits) for the exact value v."""
    if v == 0:
        return zero(negzero), 0
    neg = v < 0
    a = -v if neg else v
    e = max(ilog2(a), -BIAS)                   # exponent 0 is the smallest; below it the number is denormalized
    q = a / F(2) ** (e - prec + 1)
    i = rnd_int(q, mode, neg)
    exc = INEX2 if i != q else 0
    if i >> prec:
        i >>= 1
        e += 1
    tiny = a < F(2) ** -BIAS
    if tiny:
        exc |= UNFL
    if e > 0x7FFE - BIAS:
        big = mode == RZ or (mode == RM and not neg) or (mode == RP and neg)
        return (X(int(neg), MAXX.e, MAXX.m) if big else inf(int(neg))), OVFL | INEX2
    return X(int(neg), e + BIAS if i else 0, i << (64 - prec)), exc


def x(v):
    r, exc = rnd(F(v))
    assert not exc & INEX2, v
    if v == 0 and math.copysign(1, v) < 0:
        r.s = 1
    return r


def aexc(exc):
    a = 0
    if exc & (BSUN | SNAN | OPERR):
        a |= 0x80
    if exc & OVFL:
        a |= 0x40
    if exc & UNFL and exc & INEX2:
        a |= 0x20
    if exc & DZ:
        a |= 0x10
    if exc & (INEX1 | INEX2 | OVFL):
        a |= 0x08
    return a


# ---- formats of memory operands: (bytes, FMOVE's source specifier) ----
FMT = {"b": (1, 6), "w": (2, 4), "l": (4, 0), "s": (4, 1), "d": (8, 5), "x": (12, 2), "p": (12, 3)}


def pack_ieee(v, fmt):
    """Bytes of v in a format; v is a Python int or float, or an X for "x"."""
    if isinstance(v, bytes):
        return v
    if isinstance(v, X):
        assert fmt == "x"
        return v.bytes()
    if fmt in "bwl":
        return int(v).to_bytes(FMT[fmt][0], "big", signed=True)
    if fmt == "s":
        b = struct.pack(">f", v)
        assert struct.unpack(">f", b)[0] == v, v
        return b
    if fmt == "d":
        return struct.pack(">d", v)
    return x(v).bytes()


def ieee_value(b, fmt):
    """The number that bytes in format s or d stand for, as an X (denormals are normal numbers in extended)."""
    frac, ebits = (23, 8) if fmt == "s" else (52, 11)
    w = int.from_bytes(b, "big")
    s, e, m = w >> (frac + ebits), w >> frac & (1 << ebits) - 1, w & (1 << frac) - 1
    bias = (1 << ebits - 1) - 1
    if e == (1 << ebits) - 1:
        return X(s, 0x7FFF, (1 << 63 | m << 63 - frac) if m else 0)
    v = F(m + (1 << frac if e else 0)) * F(2) ** ((e or 1) - bias - frac)
    r = rnd(-v if s else v)[0]
    r.s = s
    return r


def packed(sm, se, exp, digits):
    """Packed decimal: sign, sign of the exponent, three exponent digits, 17 mantissa digits as a string."""
    assert len(digits) == 17
    w0 = sm << 31 | se << 30 | int(f"{exp % 1000:03d}", 16) << 16 | int(f"{exp // 1000}", 16) << 12 | int(digits[0])
    return struct.pack(">I", w0) + bytes.fromhex(digits[1:])


def packed_of(text):
    """Packed decimal for a decimal literal with at most 17 significant digits."""
    t = D(text)
    sign, digs, e = t.as_tuple()
    s = "".join(map(str, digs)).lstrip("0")
    if not s:
        return packed(sign, 0, 0, "0" * 17)
    exp = e + len(s) - 1
    return packed(sign, int(exp < 0), abs(exp), s.ljust(17, "0"))


def packed_out(v, k, mode=RN):
    """(12 bytes, exception bits) that FMOVE.P with the k-factor must store for the number v."""
    exc = 0
    if k > 17:
        k, exc = 17, OPERR
    if v.val() == 0:
        return packed(v.s, 0, 0, "0" * 17), exc
    a = abs(v.val())
    il = math.floor(ilog2(a) * math.log10(2))
    while F(10) ** il > a:
        il -= 1
    while F(10) ** (il + 1) <= a:
        il += 1
    length = k if k > 0 else il + 1 - k
    length = min(max(length, 1), 17)
    q = a / F(10) ** (il - length + 1)
    i = rnd_int(q, mode, v.s)
    if i != q:
        exc |= INEX2
    if i == 10 ** length:
        i //= 10
        il += 1
    return packed(v.s, int(il < 0), abs(il), str(i).rjust(length, "0").ljust(17, "0")), exc


# ---- transcendental functions ----
def dec(v):
    return D(v.numerator) / D(v.denominator)


def atan_series(t):
    t = +t
    n = 0
    while abs(t) > D("0.05"):
        t = t / (1 + (1 + t * t).sqrt())
        n += 1
    s, p, k = t, t, 1
    while abs(p) > abs(t) * D("1e-85"):
        p *= -t * t
        k += 2
        s += p / k
    return s * 2 ** n


PI = 16 * atan_series(D(1) / 5) - 4 * atan_series(D(1) / 239)
LN2, LN10 = D(2).ln(), D(10).ln()


def sin_(v):
    v = v - (v / (2 * PI)).to_integral_value() * 2 * PI
    s, p, k = v, v, 1
    while p and abs(p) > abs(s) * D("1e-85"):
        p *= -v * v / ((k + 1) * (k + 2))
        k += 2
        s += p
    return s


def cos_(v):
    return sin_(PI / 2 - v) if abs(v) > D("0.7") else (1 - sin_(v) ** 2).sqrt()


def expm1_(v):
    if abs(v) > D("0.5"):
        return v.exp() - 1
    s, p, k = v, v, 1
    while p and abs(p) > abs(s) * D("1e-85"):
        k += 1
        p *= v / k
        s += p
    return s


def atan_(v):
    return atan_series(v)


def asin_(v):
    return PI / 2 * (1 if v > 0 else -1) if abs(v) == 1 else atan_(v / (1 - v * v).sqrt())


def log1p_(v):
    return (1 + v).ln() if abs(v) > D("0.001") else 2 * sum((v / (2 + v)) ** k / k for k in range(1, 61, 2))


def sinh_(v):
    return (expm1_(v) - expm1_(-v)) / 2


def cosh_(v):
    return (v.exp() + (-v).exp()) / 2


# name: (opmode, function, ulp of the FPSP's bound, operands)
TRANS = {
    "fsin": (0x0E, sin_, 1, [0.5, -2.25, 1.0, 100.0, 2.0 ** -20]),
    "fcos": (0x1D, cos_, 1, [0.5, -2.25, 1.0, 100.0, 2.0 ** -20]),
    "ftan": (0x0F, lambda v: sin_(v) / cos_(v), 3, [0.5, -2.25, 1.0, 100.0]),
    "fatan": (0x0A, atan_, 2, [0.5, -2.25, 1.0, 100.0, 0.001]),
    "fasin": (0x0C, asin_, 3, [0.5, -0.75, 1.0, 0.001]),
    "facos": (0x1C, lambda v: PI / 2 - asin_(v), 3, [0.5, -0.75, -1.0, 0.001]),
    "fsinh": (0x02, sinh_, 3, [0.5, -2.25, 10.5, 2.0 ** -20]),
    "fcosh": (0x19, cosh_, 3, [0.5, -2.25, 10.5]),
    "ftanh": (0x09, lambda v: sinh_(v) / cosh_(v), 3, [0.5, -2.25, 10.5, 2.0 ** -20]),
    "fatanh": (0x0D, lambda v: ((1 + v) / (1 - v)).ln() / 2, 3, [0.5, -0.75, 0.001]),
    "fetox": (0x10, lambda v: v.exp(), 1, [1.0, -2.25, 10.5, 11355.0, -11000.0, 2.0 ** -20]),
    "fetoxm1": (0x08, expm1_, 1, [0.5, -2.25, 10.5, 2.0 ** -20]),
    "ftwotox": (0x11, lambda v: (v * LN2).exp(), 2, [0.5, -2.25, 10.0, 1000.5]),
    "ftentox": (0x12, lambda v: (v * LN10).exp(), 2, [0.5, -2.25, 3.0, 300.5]),
    "flogn": (0x14, lambda v: v.ln(), 2, [2.0, 0.5, 1.0009765625, 10.5, 1e300]),
    "flognp1": (0x06, log1p_, 2, [0.5, -0.75, 10.5, 2.0 ** -20]),
    "flog10": (0x15, lambda v: v.ln() / LN10, 2, [2.0, 0.5, 100.0, 1e300]),
    "flog2": (0x16, lambda v: v.ln() / LN2, 2, [10.0, 0.75, 8.0, 1e300]),
}

# ---- cases ----
snips = {}     # assembly text -> number
cases = []


def snip(asm):
    return snips.setdefault(asm, len(snips))


def case(group, name, asm, src=b"", a0=0, da0=0, fp1=None, fp3=None, fp4=None, e3=None, e4=None, tol=0, fpcr=0,
         exc=0, mask=0xFFFFFFFF, d2=None, ed2=None, ed2mask=0xFFFFFFFF, cc=None, quot=None, out=None, aex=None):
    """e3, e4: expected fp3 and fp4, None: unchanged. a0: offset of A0 from the source; da0: its change."""
    if cc is None:
        cc = (e3 if e3 else zero()).cc()
    if e3 and e3.isnan() and e4 is None:
        mask &= ~N
    fpsr = cc | ((FPSR_IN >> 16 & 0xFF if quot is None else quot) << 16) | exc | (FPSR_IN & 0xFF) | \
        (aexc(exc) if aex is None else aex)
    cases.append(dict(group=group, name=name, snip=snip(asm), src=src, a0=a0, da0=da0, fp1=fp1 or x(1.25),
                      fp3=fp3 or x(7.5), fp4=fp4 or x(-3.0), e3=e3, e4=e4, tol=tol, fpcr=fpcr, fpsr=fpsr, mask=mask,
                      d2=d2, ed2=ed2, ed2mask=ed2mask, out=out))


def txt(v):
    if isinstance(v, X):
        return "nan" if v.isnan() else "%08x.%08x%08x" % v.words()
    return repr(v)


def mem(op, fmt, v, **kw):
    """op.fmt (a0),fp3 with the operand in memory."""
    b = pack_ieee(v, fmt)
    case(kw.pop("group", op), f"{op}.{fmt} (a0) {kw.pop('label', txt(v))}", f"{op}{fmt} %a0@,%fp3", src=b, **kw)


def reg(op, v, **kw):
    """op.x fp1,fp3."""
    case(kw.pop("group", op), f"{op}.x fp1 {kw.pop('label', txt(v))}", f"{op}x %fp1,%fp3", fp1=v, **kw)


def value(v, mode=RN, prec=64, negzero=0):
    r, exc = rnd(v, mode, prec, negzero)
    return r, exc


# FMOVECR: every offset the 68881 defines
CONST = {0x00: PI, 0x0B: D(2).ln() / LN10, 0x0C: D(1).exp(), 0x0D: 1 / LN2, 0x0E: D(1).exp().ln() / LN10, 0x0F: D(0),
         0x30: LN2, 0x31: LN10}
CONST.update({0x32 + n: D(10) ** p for n, p in enumerate([0, 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096])})
# The 68881's ROM does not hold every constant correctly rounded (the FPSP's tables copy it: log10(2) and e to nearest
# are one unit low), so an inexact constant may be one unit off; pi and every exact constant must be right.
for off, c in CONST.items():
    e, ex = rnd(F(c))
    # log10(e): the FPSP's smovecr counts offset 0E as exact and leaves INEX2 clear; not checked
    case("fmovecr", f"fmovecr #0x{off:02x}", f"fmovecrx #{off},%fp3", e3=e, tol=1 if ex and off else 0, exc=ex & INEX2,
         mask=0xFFFFFFFF & ~INEX2 if off == 0x0E else 0xFFFFFFFF)
for off in (0x00, 0x0C, 0x30, 0x3A):
    for mode in (RZ, RM, RP):
        e, ex = rnd(F(CONST[off]), mode)
        case("fmovecr", f"fmovecr #0x{off:02x} mode {mode}", f"fmovecrx #{off},%fp3", e3=e, fpcr=mode << 4,
             tol=1 if off in (0x0C, 0x3A) else 0, exc=ex & INEX2)


def fint(v, mode):
    """FINT of an extended number."""
    if v.isnan() or v.isinf() or v.iszero():
        return v, 0
    a = abs(v.val())
    i = rnd_int(a, mode, v.s)
    r = rnd(F(-i if v.s else i), negzero=v.s)[0]
    return r, INEX2 if i != a else 0


for v in [2.5, -2.5, 3.5, 0.3, -0.3, 0.5, -0.75, 1234567.875, -2147483648.5, 2.0 ** 63, 5.0, 0.0, -0.0]:
    for mode in (RN, RZ, RM, RP):
        e, ex = fint(x(v), mode)
        mem("fint", "x", v, e3=e, exc=ex, fpcr=mode << 4, label=f"{v!r} mode {mode}", group="fint/fintrz")
    e, ex = fint(x(v), RZ)
    mem("fintrz", "x", v, e3=e, exc=ex, fpcr=RP << 4, group="fint/fintrz")
    reg("fintrz", x(v), e3=e, exc=ex, group="fint/fintrz")
for name in ("fint", "fintrz"):
    reg(name, inf(1), e3=inf(1), label="-inf", group="fint/fintrz")
    reg(name, QNAN, e3=QNAN, label="nan", group="fint/fintrz")
    e, ex = fint(x(-7.5), RN if name == "fint" else RZ)
    reg(name, x(-7.5), e3=e, exc=ex, label="-7.5", group="fint/fintrz")

# every transcendental, extended memory source, register source
for name, (opmode, fn, tol, args) in TRANS.items():
    for n, v in enumerate(args):
        if name in ("fsin", "ftan") and abs(v) > 15 * math.pi:
            # The FPSP reduces such an argument in a second way and is one unit outside its stated bound (QEMU's
            # port of the same code gives the same numbers).
            tol = TRANS[name][2] + 1
        else:
            tol = TRANS[name][2]
        t = fn(D(v))
        e, ex = rnd(F(t))
        ex |= INEX2
        (mem(name, "x", v, e3=e, tol=tol, exc=ex) if n != 1 else reg(name, x(v), e3=e, tol=tol, exc=ex, label=repr(v)))

# rounding modes and precision of the destination
for name, v in [("fetox", 1.0), ("fsin", 0.5), ("flogn", 10.5)]:
    _, fn, tol, _ = TRANS[name]
    for mode in (RZ, RM, RP):
        e, ex = rnd(F(fn(D(v))), mode)
        mem(name, "x", v, e3=e, tol=tol, exc=INEX2, fpcr=mode << 4, label=f"{v!r} mode {mode}", group="rounding")
    for prec, code in ((24, 1), (53, 2)):
        e, ex = rnd(F(fn(D(v))), RN, prec)
        mem(name, "x", v, e3=e, tol=0, exc=INEX2, fpcr=code << 6, label=f"{v!r} precision {prec}", group="rounding")

# operand formats, from memory and from a data register
for name in ("fsin", "fetox", "fintrz", "flogn"):
    for fmt, v in [("b", 3), ("w", 300), ("l", 100000), ("s", 2.75), ("d", 2.7182818284590451), ("x", 2.75)]:
        if name == "fintrz":
            v = -v
            e, ex = fint(x(v), RZ)
            tol = 0
        else:
            if name != "flogn" and fmt in "wl":
                v = {"w": 30, "l": -20}[fmt]
            tol = TRANS[name][2]
            e, ex = rnd(F(TRANS[name][1](D(v))))
            ex |= INEX2
        mem(name, fmt, v, e3=e, exc=ex, tol=tol, group="formats")
        if fmt in "bwls":
            b = pack_ieee(v, fmt)
            d2 = int.from_bytes(b, "big") | (0xA5A5A5A5 << 8 * len(b) & 0xFFFFFFFF)
            case("formats", f"{name}.{fmt} d2 {v}", f"{name}{fmt} %d2,%fp3", d2=d2, e3=e, exc=ex, tol=tol)

# addressing modes: assembly, offset of A0 from the operand, change of A0
for name in ("fintrz", "fatan"):
    for fmt, v in [("b", -3), ("w", 299), ("l", -100001), ("s", 2.75), ("d", -2.7182818284590451), ("x", 10.5),
                   ("p", "-12.375")]:
        size = FMT[fmt][0]
        number = F(D(v)) if fmt == "p" else F(v)
        if name == "fintrz":
            e, ex = fint(rnd(number)[0], RZ)
            tol = 0
        else:
            e, ex = rnd(F(atan_(dec(number))))
            ex |= INEX2
            tol = 2
        b = packed_of(v) if fmt == "p" else pack_ieee(v, fmt)
        modes = [("(a0)+", "%a0@+", 0, size), ("-(a0)", "%a0@-", size, -size), ("d16(a0)", "%a0@(-200)", 200, 0),
                 ("(8,a0,d1.l)", "%a0@(8,%d1:l)", None, 0), ("abs", "fptest_buffer+64", 0, 0)]
        for label, ea, a0, da0 in modes:
            case("addressing", f"{name}.{fmt} {label} {v}", f"{name}{fmt} {ea},%fp3", src=b,
                 a0="INDEX" if a0 is None else a0, da0=da0, e3=e, exc=ex, tol=tol)
        # PC-relative and immediate: the operand is in the instruction stream
        longs = ".byte " + ",".join(str(c) for c in (b if size > 1 else b + b"\0"))
        case("addressing", f"{name}.{fmt} d16(pc) {v}", f"{name}{fmt} %pc@(1f),%fp3; rts; 1: {longs}", e3=e, exc=ex,
             tol=tol)
        opmode = 0x03 if name == "fintrz" else 0x0A
        body = (b"\0" + b) if size == 1 else b
        words = ".word 0xf23c," + str(0x4000 | FMT[fmt][1] << 10 | 3 << 7 | opmode)
        case("addressing", f"{name}.{fmt} #imm {v}", f"{words}; .byte " + ",".join(map(str, body)), e3=e, exc=ex,
             tol=tol)

# the FPU's own arithmetic with a memory operand that moves A0
for label, ea, a0, da0 in [("(a0)+", "%a0@+", 0, 8), ("-(a0)", "%a0@-", 8, -8)]:
    case("addressing", f"fadd.d {label} 2.5", f"faddd {ea},%fp3", src=pack_ieee(2.5, "d"), a0=a0, da0=da0, e3=x(10.0))

# modulo and remainder: exact result, quotient byte
for a, b in [(7.5, 2.0), (-7.5, 2.0), (7.5, -2.0), (5.0, 3.0), (100000.25, 0.75), (2.0 ** 100, 3.0), (1.0, 3.0),
             (6.0, 2.0), (9.0, 2.0), (1e300, 7.0), (0.0, 5.0)]:
    for name in ("fmod", "frem"):
        qq = F(a) / F(b)
        q = rnd_int(abs(qq), RZ if name == "fmod" else RN, 0)
        q = q if qq >= 0 else -q
        r = F(a) - q * F(b)
        e = rnd(r, negzero=int(math.copysign(1, a) < 0))[0]
        quot = (int(qq < 0) << 7) | (abs(q) & 0x7F)
        reg(name, x(b), fp3=x(a), e3=e, quot=quot, label=f"{a!r} by {b!r}", group="fmod/frem")
    mem("fmod", "d", b, fp3=x(a), e3=rnd(F(a) - F(b) * int(F(a) / F(b)), negzero=int(math.copysign(1, a) < 0))[0],
        quot=(int(F(a) / F(b) < 0) << 7) | (abs(int(F(a) / F(b))) & 0x7F), label=f"{b!r} into {a!r}", group="fmod/frem")

# scale, exponent, mantissa
for a, n in [(1.5, 3), (-1.5, -3), (3.0, 100), (1.0, -16000), (7.0, 0)]:
    e = rnd(F(a) * F(2) ** n)[0]
    reg("fscale", x(n), fp3=x(a), e3=e, label=f"{a!r} by {n}", group="fscale/fgetexp/fgetman")
    mem("fscale", "l", n, fp3=x(a), e3=e, label=f"{a!r} by {n}", group="fscale/fgetexp/fgetman")
mem("fscale", "s", 2.75, fp3=x(3.0), e3=x(12.0), group="fscale/fgetexp/fgetman")
mem("fscale", "s", -2.75, fp3=x(3.0), e3=x(0.75), group="fscale/fgetexp/fgetman")
for v in [1.5, -1234567.0, 0.0009765625, 1e300, 1.0, -0.0]:
    if v == 0:
        ex_, man = zero(1), zero(1)
    else:
        k = ilog2(abs(F(v)))
        ex_, man = x(k), rnd(F(v) / F(2) ** k)[0]
    mem("fgetexp", "x", v, e3=ex_, group="fscale/fgetexp/fgetman")
    reg("fgetman", x(v), e3=man, label=repr(v), group="fscale/fgetexp/fgetman")
mem("fgetexp", "d", 40.0, e3=x(5), group="fscale/fgetexp/fgetman")
mem("fgetman", "d", -40.0, e3=x(-1.25), group="fscale/fgetexp/fgetman")

# FSINCOS: cosine to fp4, sine to fp3; condition codes of the sine
for n, v in enumerate([0.5, -2.25, 4.0, 100.0]):
    s, c = rnd(F(sin_(D(v))))[0], rnd(F(cos_(D(v))))[0]
    tol = 2 if v > 15 * math.pi else 1
    case("fsincos", f"fsincos.x (a0) {v}", "fsincosx %a0@,%fp4:%fp3", src=x(v).bytes(), e3=s, e4=c, tol=tol, exc=INEX2)
    case("fsincos", f"fsincos.x fp1 {v}", "fsincosx %fp1,%fp4:%fp3", fp1=x(v), e3=s, e4=c, tol=tol, exc=INEX2)
    case("fsincos", f"fsincos.d (a0) {v}", "fsincosd %a0@,%fp4:%fp3", src=pack_ieee(v, "d"), e3=s, e4=c, tol=tol,
         exc=INEX2)
s, c = rnd(F(sin_(D(1))))[0], rnd(F(cos_(D(1))))[0]
case("fsincos", "fsincos.x fp1 into fp1:fp3", "fsincosx %fp1,%fp1:%fp3", fp1=x(1.0), e3=s, tol=1, exc=INEX2,
     mask=0xFFFFFFFF)
cases[-1]["skip_fp"] = 1
case("fsincos", "fsincos.x fp1 into fp3:fp3", "fsincosx %fp1,%fp3:%fp3", fp1=x(1.0), e3=s, tol=1, exc=INEX2)
case("fsincos", "fsincos.w d2 1", "fsincosw %d2,%fp4:%fp3", d2=0x55550001, e3=s, e4=c, tol=1, exc=INEX2)

# special operands
for name in ("fsin", "fcos", "ftan"):
    reg(name, inf(0), e3=QNAN, exc=OPERR, label="+inf", group="special")
    mem(name, "x", QNAN, e3=QNAN, label="nan", group="special")
    mem(name, "x", SNANV, e3=QNAN, exc=SNAN, label="snan", group="special")
for name, v, e, ex in [
        ("fsin", zero(1), zero(1), 0), ("fcos", zero(1), x(1.0), 0), ("fatan", inf(1), rnd(F(-PI / 2))[0], INEX2),
        ("fetox", inf(0), inf(0), 0), ("fetox", inf(1), zero(0), 0), ("fetox", zero(0), x(1.0), 0),
        ("fetoxm1", inf(1), x(-1.0), 0), ("ftwotox", inf(1), zero(0), 0), ("ftentox", zero(1), x(1.0), 0),
        ("flogn", zero(0), inf(1), DZ), ("flogn", zero(1), inf(1), DZ), ("flogn", x(-1.0), QNAN, OPERR),
        ("flogn", inf(0), inf(0), 0), ("flogn", x(1.0), zero(0), 0), ("flog10", zero(0), inf(1), DZ),
        ("flog2", x(-2.0), QNAN, OPERR), ("flognp1", x(-1.0), inf(1), DZ), ("flognp1", x(-2.0), QNAN, OPERR),
        ("fatanh", x(1.0), inf(0), DZ), ("fatanh", x(-1.0), inf(1), DZ), ("fatanh", x(2.0), QNAN, OPERR),
        ("fasin", x(2.0), QNAN, OPERR), ("facos", x(-2.0), QNAN, OPERR), ("fsinh", inf(1), inf(1), 0),
        ("fcosh", inf(1), inf(0), 0), ("ftanh", inf(1), x(-1.0), 0), ("fgetexp", inf(0), QNAN, OPERR),
        ("fgetman", inf(1), QNAN, OPERR), ("fetox", QNAN, QNAN, 0), ("flogn", SNANV, QNAN, SNAN)]:
    mem(name, "x", v, e3=e, exc=ex, label=("snan" if v is SNANV else "nan" if v.isnan() else
                                          ("-" if v.s else "+") + ("inf" if v.isinf() else str(abs(float(v.val()))))),
        group="special")
for name, a, b, e, ex in [("fmod", x(3.0), zero(0), QNAN, OPERR), ("frem", inf(0), x(3.0), QNAN, OPERR),
                          ("fmod", x(3.0), inf(0), x(3.0), 0), ("fscale", x(3.0), inf(0), QNAN, OPERR),
                          ("fmod", QNAN, x(3.0), QNAN, 0), ("fscale", inf(1), x(2.0), inf(1), 0)]:
    reg(name, b, fp3=a, e3=e, exc=ex, group="special", label=f"{txt(a)},{txt(b)}",
        quot=0 if name != "fscale" and e.e != 0x7FFF else None,
        mask=0xFF00FFFF if name != "fscale" else 0xFFFFFFFF)

# overflow and underflow
huge = X(0, 0x7FFE, 1 << 63)
tiny = X(0, 1, 1 << 63)
noinex = 0xFFFFFFFF & ~INEX2
under = 0xFFFFFFFF & ~(INEX2 | 0x28)
for name, v, mode in [("fetox", 20000.0, RN), ("fetox", 11357.0, RN), ("fetox", 20000.0, RZ), ("fcosh", -20000.0, RN),
                      ("fsinh", -20000.0, RN), ("ftwotox", 17000.0, RN), ("ftentox", 5000.0, RM)]:
    neg = name == "fsinh"
    e = X(int(neg), MAXX.e, MAXX.m) if mode in (RZ, RM) else inf(int(neg))
    mem(name, "x", v, e3=e, exc=OVFL | INEX2, fpcr=mode << 4, group="range", label=f"{v!r} mode {mode}")
for name, v in [("fetox", -20000.0), ("ftwotox", -17000.0), ("ftentox", -5000.0)]:
    mem(name, "x", v, e3=zero(0), exc=UNFL | INEX2, group="range", label=repr(v))
for name, v in [("fetox", -11390.0), ("ftwotox", -16400.0), ("ftwotox", -16440.0)]:
    t = F(TRANS[name][1](D(v))) if v != int(v) or name != "ftwotox" else F(2) ** int(v)
    e = rnd(t)[0]
    mem(name, "x", v, e3=e, exc=UNFL | INEX2, tol=2, mask=under, group="range", label=repr(v))
for a, n, mode in [(1.5, 20000, RN), (-1.5, 17000, RZ), (1.5, -20000, RN), (1.5 * 2.0 ** -100, -16300, RN)]:
    e, ex = rnd(F(a) * F(2) ** n, mode)
    if abs(n) > 16500:
        ex |= INEX2 | (UNFL if n < 0 else 0)
    mem("fscale", "l", n, fp3=x(a), e3=e, exc=ex, fpcr=mode << 4, mask=noinex if n > 0 else under,
        group="range", label=f"{a!r} by {n} mode {mode}")

# hardware arithmetic whose result leaves the format: the 68040 hands these to the FPSP
for name, a, b, mode in [("fadd", MAXX, MAXX, RN), ("fmul", huge, x(4.0), RN), ("fmul", huge, x(-4.0), RZ),
                         ("fdiv", huge, tiny, RN), ("fmul", tiny, x(0.125), RN), ("fdiv", tiny, x(3.0), RN),
                         ("fmul", tiny, tiny, RN), ("fmul", tiny, tiny, RP), ("fsub", X(0, 1, (1 << 63) + 5), tiny, RN)]:
    va, vb = a.val(), b.val()
    t = {"fadd": va + vb, "fsub": va - vb, "fmul": va * vb, "fdiv": va / vb}[name]
    e, ex = rnd(t, mode)
    reg(name, b, fp3=a, e3=e, exc=ex, fpcr=mode << 4, mask=noinex if ex & OVFL else 0xFFFFFFFF, group="range",
        label=f"{txt(a)},{txt(b)} mode {mode}")

# data types the 68040's FPU does not handle: denormals and unnormals
dx = X(0, 0, 0x0000000100000000)             # extended denormal, 2^-16414
dxbig = X(1, 0, 0x7FFFFFFFFFFFFFFF)          # the largest, negative
un = X(0, 0x3FFF, 0x2000000000000000)        # unnormal 0.25
un2 = X(1, 0x4010, 0x0000000000000003)       # unnormal, small mantissa
unz = X(0, 0x4005, 0)                        # unnormal zero
ds = bytes.fromhex("00000003")               # single denormals
dsneg = bytes.fromhex("807fffff")
dd = bytes.fromhex("0000000000000007")       # double denormals
ddbig = bytes.fromhex("800fffffffffffff")
operands = [("x", "ext denorm", dx.bytes(), dx), ("x", "ext -denorm", dxbig.bytes(), dxbig), ("x", "unnormal", un.bytes(), un),
            ("x", "unnormal 2", un2.bytes(), un2), ("x", "unnormal zero", unz.bytes(), zero()),
            ("s", "sgl denorm", ds, ieee_value(ds, "s")), ("s", "sgl -denorm", dsneg, ieee_value(dsneg, "s")),
            ("d", "dbl denorm", dd, ieee_value(dd, "d")), ("d", "dbl -denorm", ddbig, ieee_value(ddbig, "d"))]
for fmt, label, b, v in operands:
    val, sign = v.val(), v.s
    forms = [("fmove", val), ("fabs", abs(val)), ("fneg", -val), ("fadd", F(3) + val), ("fsub", F(3) - val),
             ("fmul", F(3) * val), ("fdiv", F(3) / val if val else None)]
    for name, t in forms:
        if name == "fdiv" and t is None:
            e, ex = inf(0), DZ
        else:
            nz = {"fabs": 0, "fneg": sign ^ 1}.get(name, sign)
            e, ex = rnd(t, negzero=nz)
        mem(name, fmt, b, fp3=x(3.0), e3=e, exc=ex, group="unsupported", label=label,
            mask=0xFFFFFFFF & ~INEX2 if ex & OVFL else 0xFFFFFFFF)
    t = val - F(3)
    case("unsupported", f"fcmp.{fmt} {label}", f"fcmp{fmt} %a0@,%fp3", src=b, fp3=x(3.0),
         cc=(N if F(3) - val < 0 else Z if F(3) == val else 0))
    case("unsupported", f"ftst.{fmt} {label}", f"ftst{fmt} %a0@", src=b, cc=zero(sign).cc() if val == 0 else v.cc() & N)
    if val >= 0 and fmt == "x" and val:
        k = ilog2(val)
        if k % 2:
            k -= 1
        root = math.isqrt(int(val / F(2) ** k * F(2) ** 128))
        s = F(root, 2 ** 64) * F(2) ** (k // 2)
        exact = s * s == val
        e = rnd(s if exact else s + F(2) ** (k // 2 - 70))[0]
        mem("fsqrt", fmt, b, e3=e, exc=0 if exact else INEX2, group="unsupported", label=label)
# denormal operands in the destination register, and results that stay tiny
for name, a, b in [("fadd", dx, dx), ("fmul", dx, x(2.0 ** 100)), ("fadd", un, x(1.0)), ("fmul", dx, x(0.5)),
                   ("fsub", dxbig, dxbig), ("fdiv", dx, un), ("fmul", un2, un)]:
    va, vb = a.val(), b.val()
    t = {"fadd": va + vb, "fsub": va - vb, "fmul": va * vb, "fdiv": va / vb}[name]
    e, ex = rnd(t)
    reg(name, b, fp3=a, e3=e, exc=ex, group="unsupported", label=f"{txt(a)},{txt(b)}")
# denormal operands of software functions
reg("fgetexp", dx, e3=x(ilog2(dx.val())), group="unsupported", label="ext denorm")
reg("fgetman", dxbig, e3=rnd(dxbig.val() / F(2) ** ilog2(abs(dxbig.val())))[0], group="unsupported", label="ext -denorm")
reg("fintrz", dx, e3=zero(0), exc=INEX2, group="unsupported", label="ext denorm")
reg("fint", dx, e3=x(1.0), exc=INEX2, fpcr=RP << 4, group="unsupported", label="ext denorm to +inf")
reg("fcos", dx, e3=x(1.0), exc=INEX2, group="unsupported", label="ext denorm")
reg("fetox", dx, e3=x(1.0), exc=INEX2, group="unsupported", label="ext denorm")
reg("fsin", dx, e3=dx, exc=UNFL | INEX2, mask=under, group="unsupported", label="ext denorm")
e = rnd(F((D(dx.m).ln() + (-BIAS - 63) * LN2)))[0]
reg("flogn", dx, e3=e, exc=INEX2, tol=2, group="unsupported", label="ext denorm")
reg("fsin", un, e3=rnd(F(sin_(D("0.25"))))[0], exc=INEX2, tol=1, group="unsupported", label="unnormal")
e = rnd(F(TRANS["fetox"][1](dec(ieee_value(ds, "s").val()))))[0]
mem("fetox", "s", ds, e3=e, exc=INEX2, tol=1, group="unsupported", label="sgl denorm")


# moves out: to memory through A1 (A0 here), and to a data register
def store(group, name, asm, v, data, exc=0, fpcr=0, mask=0xFFFFFFFF, d3=None, da0=0, a0=0):
    case(group, name, asm, fp1=v, cc=FPSR_IN & 0x0F000000, exc=exc, fpcr=fpcr, mask=mask, out=data, da0=da0, a0=a0)
    if d3 is not None:
        cases[-1]["d3"] = d3


def ieee_out(v, fmt, mode=RN):
    """Bytes and exceptions of FMOVE to single or double."""
    frac, ebits = (23, 8) if fmt == "s" else (52, 11)
    bias = (1 << ebits - 1) - 1
    val = abs(v.val())
    size = (frac + ebits + 1) // 8
    if val == 0:
        return (v.s << frac + ebits).to_bytes(size, "big"), 0
    e = max(ilog2(val), 1 - bias)
    i = rnd_int(val / F(2) ** (e - frac), mode, v.s)
    exc = INEX2 if i != val / F(2) ** (e - frac) else 0
    if val < F(2) ** (1 - bias):
        exc |= UNFL
    if i >> frac + 1:
        i >>= 1
        e += 1
    if e > bias:
        big = mode == RZ or (mode == RM and not v.s) or (mode == RP and v.s)
        w = ((1 << ebits) - 2 << frac | (1 << frac) - 1) if big else ((1 << ebits) - 1 << frac)
        return (v.s << frac + ebits | w).to_bytes(size, "big"), OVFL | INEX2
    be = e + bias if i >> frac else 0
    return (v.s << frac + ebits | be << frac | i & (1 << frac) - 1).to_bytes(size, "big"), exc


for label, v in [("ext denorm", dx), ("unnormal", un), ("unnormal 2", un2)]:
    r, ex = rnd(v.val(), negzero=v.s)     # a denormal that is stored raises UNFL
    store("unsupported", f"fmove.x fp1,(a0) {label}", "fmovex %fp1,%a0@", v, r.bytes(), exc=ex)
    for fmt in "sd":
        data, ex = ieee_out(r, fmt)
        store("unsupported", f"fmove.{fmt} fp1,(a0) {label}", f"fmove{fmt} %fp1,%a0@", v, data, exc=ex,
              mask=under if ex & UNFL else 0xFFFFFFFF)
    for fmt in "bwl":
        i = rnd_int(abs(r.val()), RN, r.s)
        store("unsupported", f"fmove.{fmt} fp1,(a0) {label}", f"fmove{fmt} %fp1,%a0@", v,
              (-i if r.s else i).to_bytes(FMT[fmt][0], "big", signed=True), exc=INEX2 if i != abs(r.val()) else 0)
for v, fmt, mode in [(X(0, 0x3FFF - 130, 0xC000000000000000), "s", RN), (x(2.0 ** 200), "s", RN), (x(-2.0 ** 200), "s", RZ),
                     (x(2.0 ** -200), "s", RP), (X(0, 0x3FFF - 1050, 1 << 63), "d", RN), (x(1e300), "s", RN)]:
    data, ex = ieee_out(v, fmt, mode)
    store("range", f"fmove.{fmt} fp1,(a0) {txt(v)} mode {mode}", f"fmove{fmt} %fp1,%a0@", v, data, exc=ex, fpcr=mode << 4,
          mask=noinex if ex & OVFL else under if ex & UNFL else 0xFFFFFFFF)
for fmt, v, w, ex in [("b", x(1000.0), 127, OPERR), ("w", x(-100000.0), -32768, OPERR), ("l", x(3e9), 0x7FFFFFFF, OPERR)]:
    store("range", f"fmove.{fmt} fp1,(a0) {float(v.val())}", f"fmove{fmt} %fp1,%a0@", v,
          w.to_bytes(FMT[fmt][0], "big", signed=True), exc=ex, mask=noinex)
# data register destinations
for fmt, label, v in [("s", "unnormal", un), ("l", "ext denorm", dx), ("w", "unnormal", un2), ("b", "unnormal", un)]:
    r = rnd(v.val())[0]
    if fmt == "s":
        data, ex = ieee_out(r, "s")
        want, msk = int.from_bytes(data, "big"), 0xFFFFFFFF
    else:
        i = rnd_int(abs(r.val()), RN, r.s)
        ex = INEX2 if i != abs(r.val()) else 0
        msk = (1 << 8 * FMT[fmt][0]) - 1
        want = (0x12345678 & ~msk) | ((-i if r.s else i) & msk)
    case("unsupported", f"fmove.{fmt} fp1,d2 {label}", f"fmove{fmt} %fp1,%d2", fp1=v, d2=0x12345678, ed2=want,
         cc=FPSR_IN & 0x0F000000, exc=ex)

# packed decimal in
for text in ["0", "-0", "1", "-1", "12345", "1.5", "-0.25", "123456789012345.5", "1E27", "-1E-27", "9.9999999999999999E99",
             "1.2345678901234567E-300", "3E999"]:
    t = D(text)
    e, ex = rnd(F(t), negzero=t.as_tuple().sign)
    mag = abs(t.adjusted()) if t else 0
    case("packed in", f"fmove.p (a0),fp3 {text}", "fmovep %a0@,%fp3", src=packed_of(text), e3=e,
         exc=INEX1 if ex & INEX2 else 0, tol=0 if mag <= 27 else 2)
case("packed in", "fmove.p (a0),fp3 -inf", "fmovep %a0@,%fp3", src=bytes.fromhex("ffff00000000000000000000"), e3=inf(1))
for name, a, b in [("fadd", 2.0, "2.5"), ("fmul", -4.0, "0.125")]:
    v = F(D(b))
    t = F(a) + v if name == "fadd" else F(a) * v
    case("packed in", f"{name}.p (a0),fp3 {b}", f"{name}p %a0@,%fp3", src=packed_of(b), fp3=x(a), e3=rnd(t)[0])

# packed decimal out, static and dynamic k-factor
for v, k, mode in [(1.0, 17, RN), (-1.5, 2, RN), (12345.0, 5, RN), (12345.0, 3, RN), (12345.0, 3, RP), (-12345.0, 3, RM),
                   (12345.0, 0, RN), (12345.678901, -3, RN), (0.0009765625, 7, RN), (-0.0, 5, RN), (1e300, 6, RN),
                   (2.0 ** -300, 6, RN), (math.pi, 17, RN), (9.999, 2, RN), (123.456, 18, RN), (0.001953125, -9, RN),
                   (2.5, 1, RN), (3.5, 1, RN), (-2.5, 1, RZ), (1e20, 1, RN)]:
    data, ex = packed_out(x(v), k, mode)
    mask = 0xFFFFFFFF & ~INEX2 if ex & OPERR else 0xFFFFFFFF
    store("packed out", f"fmove.p fp1,(a0){{#{k}}} {v!r} mode {mode}", f"fmovep %fp1,%a0@{{#{k}}}", x(v), data, exc=ex,
          fpcr=mode << 4, mask=mask)
    store("packed out", f"fmove.p fp1,(a0){{d3={k}}} {v!r} mode {mode}", "fmovep %fp1,%a0@{%d3}", x(v), data, exc=ex,
          fpcr=mode << 4, mask=mask, d3=k & 0xFFFFFFFF)
data = packed_out(x(-1234.5), 5)[0]
store("packed out", "fmove.p fp1,(a0)+", "fmovep %fp1,%a0@+{#5}", x(-1234.5), data, da0=12)
store("packed out", "fmove.p fp1,-(a0)", "fmovep %fp1,%a0@-{#5}", x(-1234.5), data, da0=-12, a0=12)
store("packed out", "fmove.p fp1,d16(a0)", "fmovep %fp1,%a0@(-200){#5}", x(-1234.5), data, a0=200)
store("packed out", "fmove.p fp1,abs", "fmovep %fp1,fptest_buffer+64{#5}", x(-1234.5), data)


# cases run again with the operand across a page boundary, on pages the process does not have yet
# The FPU's own operand first, then what the FPSP copies in and out, then operands of unimplemented instructions.
# On AP68040 b16aa6a the machine stops at the fourth (fmove.x out), and stopped at the last when that came first.
PAGED = ["fadd.d (a0)+ 2.5", "fadd.d -(a0) 2.5", "fmove.x (a0) ext denorm", "fmove.x fp1,(a0) ext denorm",
         "fmove.d fp1,(a0) unnormal", "fmove.l fp1,(a0) unnormal 2", "fmove.p fp1,(a0){#17} %r mode 0" % math.pi,
         "fmove.p fp1,(a0)+", "fmove.p fp1,-(a0)", "fmove.p (a0),fp3 1.2345678901234567E-300",
         "fintrz.p (a0)+ -12.375", "fsincos.d (a0) 4.0", "fatan.x -(a0) 10.5", "fatan.l (8,a0,d1.l) -100001",
         "fintrz.d (a0)+ -2.718281828459045"]
byname = {c["name"]: n for n, c in enumerate(cases)}
assert len(byname) == len(cases), "two cases of one name"

# ---- the C header ----
def c3(v):
    return "{0x%08x,0x%08x,0x%08x}" % v.words()


def cbytes(b):
    b = b.ljust(12, b"\0")
    return "{0x%08x,0x%08x,0x%08x}" % struct.unpack(">3I", b)


print("/* Generated by fptest-gen.py; do not edit. */")
for asm, n in snips.items():
    body = asm if "rts" in asm else asm + "; rts"
    print(f'__asm(".text; .even; s{n}: {body}; .even");')
    print(f'extern void s{n}(void) __asm("s{n}");')
print("static const struct fpcase table[] = {")
for c in cases:
    flags = []
    if c["e3"] is not None:
        flags.append("HAS3")
    if c["e4"] is not None:
        flags.append("HAS4")
    if c.get("skip_fp"):
        flags.append("SKIP1")
    if c["a0"] == "INDEX":
        flags.append("INDEXED")
        c["a0"] = 0
    if c["d2"] is not None:
        flags.append("HASD2")
    if c["ed2"] is not None:
        flags.append("ED2")
    if "d3" in c:
        flags.append("HASD3")
    out = c["out"]
    if out is not None:
        flags.append("OUT")
    name = c["name"].replace("\\", "\\\\").replace('"', '\\"')
    print(f'{{"{c["group"]}","{name}",s{c["snip"]},{"|".join(flags) or 0},{cbytes(c["src"])},{len(c["src"])},'
          f'{c["a0"]},{c["da0"]},{c3(c["fp1"])},{c3(c["fp3"])},{c3(c["fp4"])},{c3(c["e3"] or zero())},'
          f'{c3(c["e4"] or zero())},{c["tol"]},0x{c["fpcr"]:x},0x{c["fpsr"]:08x},0x{c["mask"] & 0xFFFFFFFF:08x},'
          f'0x{(c["d2"] or 0):08x},0x{(c["ed2"] or 0):08x},0x{c.get("d3", 0):08x},{cbytes(out or b"")},{len(out or b"")}}},')
print("};")
print("static const int paged[] = {%s};" % ",".join(str(byname[n]) for n in PAGED))
# a packed number and its value for each of four processes, in the program file 64 KiB apart
slots = ["1234.5", "-0.015625", "6.25E10", "-9999999"]
for n, t in enumerate(slots):
    print('__asm(".section .rodata; .balign 4096; .space 65536; .globl fromdisk%d; fromdisk%d: .long 0x%08x,0x%08x,0x%08x; .text");'
          % ((n, n) + struct.unpack(">3I", packed_of(t))))
    print('extern const u32 fromdisk%d[3] __asm("fromdisk%d");' % (n, n))
print("static const u32 fromdisk_value[4][3] = {%s};" % ",".join(c3(x(float(t))) for t in slots))
