#!/usr/bin/env python3
"""
nrvcc - let ordinary C loops use the systolic array.

    python nrvcc.py filter.c -o filter_nrv.c          loops marked with  #pragma nrv
    python nrvcc.py filter.c -o filter_nrv.c --auto   every loop nest that qualifies
    python nrvcc.py filter.c                          only report, write nothing

The input is a plain C file. In front of a loop nest you write one line,

    #pragma nrv
    for (int i = 0; i < 16; i++)
        for (int j = 0; j < 16; j++) {
            int s = 0;
            for (int k = 0; k < 32; k++)
                s += A[i][k] * B[k][j];
            C[i][j] = s >> 7;
        }

and the output file contains the same nest plus a description of it for libnrv (trip counts and
strides, taken from the index expressions). Your loops stay in the file: they run whenever the array
is missing, or slower, or the types do not fit, so the program always computes the same numbers.
Without nrvcc the pragma is ignored by any C compiler and the program still works.

What is recognised: loops with fixed bounds around one or more sums  s += a[..] * b[..], where a and b
are int8_t, uint8_t or int16_t arrays (or pointers) whose indices are linear in the loop variables.
Anything may happen with s before and after the sum. For every nest that does not qualify, nrvcc says
in one sentence why.

No dependencies: Python 3.6 or later.
"""
import argparse
import os
import re
import sys


class No(Exception):
    """The nest cannot be offloaded; the text says why."""


# ------------------------------------------------------------------------------------ tokens
TOKEN = re.compile(r'''
    (?P<ws>[ \t\r\n]+|\\\n) | (?P<com>//[^\n]*|/\*.*?\*/) | (?P<str>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')
  | (?P<pp>(?m:^)[ \t]*\#(?:[^\n\\]|\\.|\\\n)*) | (?P<num>\.?[0-9](?:[eEpP][+-]|[0-9A-Za-z_.])*)
  | (?P<id>[A-Za-z_]\w*)
  | (?P<op><<=|>>=|\.\.\.|->|\+\+|--|<<|>>|<=|>=|==|!=|&&|\|\||[-+*/%&|^]=|[-+*/%&|^~!<>=?:;,.(){}\[\]\#])
''', re.X | re.S)


class Tok(object):
    __slots__ = ("kind", "text", "pos", "end")

    def __init__(self, kind, text, pos, end):
        self.kind, self.text, self.pos, self.end = kind, text, pos, end


def tokenize(src):
    out, i = [], 0
    while i < len(src):
        m = TOKEN.match(src, i)
        if not m:
            i += 1                      # stray character: not ours to judge
            continue
        kind = m.lastgroup
        if kind == "ws":
            # a '#' only starts a directive at the beginning of a line; skip leading blanks with it
            nl = m.group().rfind("\n")
            if nl >= 0:
                m2 = re.compile(r'[ \t]*#(?:[^\n\\]|\\.|\\\n)*').match(src, i + nl + 1)
                if m2:
                    out.append(Tok("pp", m2.group().strip(), m2.start(), m2.end()))
                    i = m2.end()
                    continue
        elif kind != "com":
            out.append(Tok(kind, m.group(), m.start(), m.end()))
        i = m.end()
    return out


# ------------------------------------------------------------------------------- expressions
class E(object):
    """Expression node: op, args, source text."""
    __slots__ = ("op", "a", "text")

    def __init__(self, op, a, text):
        self.op, self.a, self.text = op, a, text


TYPE_WORDS = {"char", "short", "int", "long", "signed", "unsigned", "float", "double", "const", "volatile", "register", "static",
              "size_t", "ssize_t", "ptrdiff_t", "bool", "_Bool"}
BINARY = [["||"], ["&&"], ["|"], ["^"], ["&"], ["==", "!="], ["<", ">", "<=", ">="], ["<<", ">>"], ["+", "-"], ["*", "/", "%"]]
ASSIGN = {"=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="}


def is_type_word(t):
    return t.kind == "id" and (t.text in TYPE_WORDS or re.match(r"u?int(_fast|_least)?\d+_t$", t.text) is not None)


class Parser(object):
    def __init__(self, src, toks, i):
        self.src, self.t, self.i = src, toks, i

    def peek(self, k=0):
        return self.t[self.i + k].text if self.i + k < len(self.t) and self.t[self.i + k].kind != "pp" else None

    def next(self, want=None):
        if self.i >= len(self.t):
            raise No("the file ends inside the loop")
        t = self.t[self.i]
        if t.kind == "pp":
            raise No("there is a preprocessor line (%s) inside the loop" % t.text.split("\n")[0])
        if want is not None and t.text != want:
            raise No("I expected `%s` but found `%s`" % (want, t.text))
        self.i += 1
        return t

    def span(self, i0):
        """source text of tokens i0 .. now, comments removed"""
        out, last = [], None
        for t in self.t[i0:self.i]:
            if last is not None and t.pos > last:
                out.append(" ")
            out.append(t.text)
            last = t.end
        return "".join(out)

    # precedence climbing
    def expr(self):
        i0, e = self.i, self.assign()
        while self.peek() == ",":
            self.next()
            e = E(",", [e, self.assign()], None)
            e.text = self.span(i0)
        return e

    def assign(self):
        i0, e = self.i, self.cond()
        if self.peek() in ASSIGN:
            op = self.next().text
            r = self.assign()
            e = E("assign", [op, e, r], self.span(i0))
        return e

    def cond(self):
        i0, e = self.i, self.binary(0)
        if self.peek() == "?":
            self.next()
            b = self.expr()
            self.next(":")
            e = E("?:", [e, b, self.cond()], self.span(i0))
        return e

    def binary(self, level):
        if level == len(BINARY):
            return self.unary()
        i0, e = self.i, self.binary(level + 1)
        while self.peek() in BINARY[level]:
            op = self.next().text
            r = self.binary(level + 1)
            e = E(op, [e, r], self.span(i0))
        return e

    def type_name(self):
        """( type ) at the cursor -> its text, else None"""
        j = self.i + 1
        n = 0
        while j < len(self.t) and (is_type_word(self.t[j]) or (n and self.t[j].text == "*")):
            j += 1
            n += 1
        if n and j < len(self.t) and self.t[j].text == ")":
            text = " ".join(t.text for t in self.t[self.i + 1:j])
            self.i = j + 1
            return text
        return None

    def unary(self):
        i0, t = self.i, self.peek()
        if t in ("+", "-", "*", "&", "!", "~", "++", "--"):
            self.next()
            return E("u" + t, [self.unary()], self.span(i0))
        if t == "sizeof":
            self.next()
            if self.peek() == "(" and self.type_name() is not None:
                return E("num", [], self.span(i0))
            self.unary()
            return E("num", [], self.span(i0))
        if t == "(":
            ty = self.type_name()
            if ty is not None:
                return E("cast", [ty, self.unary()], self.span(i0))
        return self.postfix()

    def postfix(self):
        i0 = self.i
        t = self.next()
        if t.text == "(":
            e = self.expr()
            self.next(")")
            e = E("()", [e], self.span(i0))
        elif t.kind == "id":
            e = E("id", [], t.text)
        elif t.kind in ("num", "str"):
            e = E("num", [], t.text)
        else:
            raise No("I do not understand `%s` here" % t.text)
        while True:
            p = self.peek()
            if p == "[":
                self.next()
                ix = self.expr()
                self.next("]")
                e = E("[]", [e, ix], self.span(i0))
            elif p == "(":
                self.next()
                args = []
                while self.peek() != ")":
                    args.append(self.assign())
                    if self.peek() == ",":
                        self.next()
                self.next(")")
                e = E("call", [e] + args, self.span(i0))
            elif p in (".", "->"):
                self.next()
                self.next()
                e = E("member", [e], self.span(i0))
            elif p in ("++", "--"):
                self.next()
                e = E("post" + p, [e], self.span(i0))
            else:
                return e

    # ------------------------------------------------------------------------- statements
    def statement(self):
        i0, t = self.i, self.peek()
        s = None
        if t == "for":
            s = self.for_loop()
        elif t == "{":
            self.next()
            body = []
            while self.peek() != "}":
                body.append(self.statement())
            self.next()
            s = S("block", body)
        elif t == ";":
            self.next()
            s = S("empty")
        elif t in ("if", "while", "do", "switch", "goto", "return", "break", "continue", "asm", "__asm__", "case", "default"):
            raise No("the loop contains `%s`; only `for` loops and simple statements are possible" % t)
        elif self.is_decl():
            s = self.declaration()
        else:
            s = S("expr", self.expr())
            self.next(";")
        s.i0, s.i1 = i0, self.i
        return s

    def is_decl(self):
        t = self.t[self.i]
        if is_type_word(t):
            return True
        return t.kind == "id" and self.i + 1 < len(self.t) and self.t[self.i + 1].kind == "id"      # q15_t s

    def declaration(self):
        i0 = self.i
        while is_type_word(self.t[self.i]) or (self.t[self.i].kind == "id" and self.t[self.i + 1].kind == "id"):
            self.next()
        ty, items = self.span(i0), []
        while True:
            if self.peek() == "*":
                raise No("the loop declares a pointer (`%s *...`); write the accesses with an index instead" % ty)
            name = self.next()
            if name.kind != "id":
                raise No("I do not understand the declaration `%s %s`" % (ty, name.text))
            if self.peek() == "[":
                raise No("the loop declares the array `%s`" % name.text)
            init = None
            if self.peek() == "=":
                self.next()
                init = self.assign()
            items.append((name.text, init))
            if self.next().text == ";":
                break
        return S("decl", items, ty)

    def for_loop(self):
        self.next("for")
        self.next("(")
        L = S("for")
        L.outside = True                                    # loop variable declared before the loop
        if self.peek() != ";" and self.is_decl():
            d = self.declaration()
            if len(d.a[0]) != 1:
                raise No("a `for` declares more than one variable")
            (L.var, lo), L.outside = d.a[0][0], False
            if lo is None:
                raise No("loop variable `%s` has no start value" % L.var)
        else:
            e = None if self.peek() == ";" else self.expr()
            self.next(";")
            if e is None or e.op != "assign" or e.a[0] != "=" or e.a[1].op != "id":
                raise No("a `for` does not start with `variable = value`")
            L.var, lo = e.a[1].text, e.a[2]
        if self.peek() == ";":
            raise No("the loop over `%s` has no end condition" % L.var)
        c = strip(self.expr())
        self.next(";")
        u = None if self.peek() == ")" else strip(self.expr())
        self.next(")")
        # step
        step = None
        if u is not None:
            if u.op in ("u++", "post++", "u--", "post--") and strip(u.a[0]).text == L.var:
                step = ("1", u.op.endswith("--"))
            elif u.op == "assign" and u.a[1].text == L.var:
                r = strip(u.a[2])
                if u.a[0] in ("+=", "-="):
                    step = (r.text, u.a[0] == "-=")
                elif u.a[0] == "=" and r.op in ("+", "-") and strip(r.a[0]).text == L.var:
                    step = (r.a[1].text, r.op == "-")
                if step:
                    check_constant(strip(u.a[2]) if u.a[0] != "=" else strip(r.a[1]), L.var)
        if step is None:
            raise No("I cannot see by how much `%s` changes per iteration" % L.var)
        # condition
        op, l, r = c.op, None, None
        if op in ("<", "<=", ">", ">=", "!="):
            l, r = strip(c.a[0]), strip(c.a[1])
            if r.text == L.var and l.text != L.var:
                l, r, op = r, l, {"<": ">", "<=": ">=", ">": "<", ">=": "<=", "!=": "!="}[op]
        if l is None or l.text != L.var:
            raise No("the end condition of the loop over `%s` is not a comparison with a bound" % L.var)
        down = step[1]
        if op == "!=" and step[0] != "1" or (not down and op in (">", ">=")) or (down and op in ("<", "<=")):
            raise No("the loop over `%s` counts away from its end" % L.var)
        L.lo, L.hi, L.step, L.down = lo, r, step[0], down
        L.incl = op in ("<=", ">=")
        L.body = self.statement()
        return L


class S(object):
    """Statement node."""

    def __init__(self, kind, *a):
        self.kind, self.a = kind, a
        self.i0 = self.i1 = 0


def strip(e):
    while e.op == "()":
        e = e.a[0]
    return e


def walk(e):
    yield e
    for x in e.a:
        if isinstance(x, E):
            for y in walk(x):
                yield y


def names(e):
    return {x.text for x in walk(e) if x.op == "id"}


def check_constant(e, var):
    if strip(e).op == "num" and not re.match(r"^0*[1-9]", strip(e).text) and not strip(e).text.startswith("0x"):
        raise No("the loop over `%s` has step %s" % (var, e.text))


# --------------------------------------------------------------------------- linear indices
def par(t):
    return t if re.match(r"^[\w.]+$", t) or (t.startswith("(") and closes(t)) else "(" + t + ")"


def closes(t):
    d = 0
    for i, c in enumerate(t):
        d += (c == "(") - (c == ")")
        if d == 0:
            return i == len(t) - 1
    return False


def plus(a, b):
    return b if a == "0" else a if b == "0" else "%s + %s" % (a, par(b) if b.startswith("-") else b)


def times(a, b):
    return "0" if "0" in (a, b) else b if a == "1" else a if b == "1" else "%s * %s" % (par(a), par(b))


def neg(a):
    return "0" if a == "0" else a[1:] if re.match(r"^-\w+$", a) else "-" + par(a)


def linear(e, loops, changed, what):
    """e = const + sum coef[v] * v over the loop variables; returns {None: const, v: coef} as C text"""
    e = strip(e)
    used = names(e)
    if not (used & loops):
        bad = used & changed
        if bad:
            raise No("the index `%s` of %s uses `%s`, which changes inside the loop" % (e.text, what, sorted(bad)[0]))
        for x in walk(e):
            if x.op in ("call", "assign", "u++", "u--", "post++", "post--"):
                raise No("the index `%s` of %s is more than a plain expression" % (e.text, what))
        return {None: e.text}
    if e.op == "id":
        return {None: "0", e.text: "1"}
    if e.op in ("+", "-"):
        a, b = linear(e.a[0], loops, changed, what), linear(e.a[1], loops, changed, what)
        for k, v in b.items():
            a[k] = plus(a.get(k, "0"), neg(v) if e.op == "-" else v)
        return a
    if e.op == "u-":
        return {k: neg(v) for k, v in linear(e.a[0], loops, changed, what).items()}
    if e.op == "u+":
        return linear(e.a[0], loops, changed, what)
    if e.op == "cast" and "*" not in e.a[0] and not re.search(r"8|16|char|short|float|double", e.a[0]):
        return linear(e.a[1], loops, changed, what)
    if e.op in ("*", "<<"):
        a, b = e.a
        if e.op == "*" and names(a) & loops and names(b) & loops:
            raise No("the index `%s` of %s multiplies two loop variables" % (e.text, what))
        if e.op == "<<":
            if names(b) & loops:
                raise No("the index `%s` of %s is not linear in the loop variables" % (e.text, what))
            f = "(1 << %s)" % par(linear(b, loops, changed, what)[None])
        else:
            if not names(b) & loops:
                a, b = b, a
            f = linear(a, loops, changed, what)[None]
            a = b
        return {k: times(v, f) for k, v in linear(a, loops, changed, what).items()}
    if e.op in ("%", "&"):
        raise No("the index `%s` of %s wraps around (`%s`): copy the ring buffer into a straight array first" % (e.text, what, e.op))
    raise No("the index `%s` of %s is not linear in the loop variables" % (e.text, what))


class Ref(object):
    """One array element whose position is linear in the loop variables."""

    def __init__(self, e, loops, changed, written=frozenset()):
        e = strip(e)
        self.text = e.text
        idx = []
        if e.op == "u*":                                    # *(p + i)
            p = strip(e.a[0])
            if p.op in ("post++", "post--", "u++", "u--"):
                raise No("`%s` moves a pointer; write the access with an index, like p[i]" % e.text)
            # split the sum into the pointer and the index: the first term is taken as the pointer
            terms = []
            q = p
            while strip(q).op in ("+", "-"):
                q = strip(q)
                terms.append((q.op, q.a[1]))
                q = q.a[0]
            base, q = strip(q), None
            for op, t in reversed(terms):
                q = t if q is None and op == "+" else E(op, [q or E("num", [], "0"), t], "%s %s %s" % (q.text if q else "0", op, t.text))
            idx, e = [q or E("num", [], "0")], base
        while e.op == "[]":
            idx.insert(0, e.a[1])
            e = strip(e.a[0])
        if not idx:
            raise No("`%s` is not an array element" % self.text)
        for x in walk(e):
            if x.op in ("call", "assign", "u++", "u--", "post++", "post--"):
                raise No("the array `%s` is computed inside the loop" % e.text)
        if names(e) & loops:
            raise No("which array is used (`%s`) depends on a loop variable" % e.text)
        if names(e) & changed:
            raise No("the pointer `%s` changes inside the loop" % e.text)
        self.base = par(e.text)
        self.name = e.text
        self.lin = [linear(i, loops, changed | written, "`%s`" % e.text) for i in idx]

    def element(self, at):
        """C text of the element with the loop variables replaced by at[v]"""
        t = self.base
        for l in self.lin:
            s = l[None]
            for v, c in sorted((k, c) for k, c in l.items() if k):
                s = plus(s, times(c, par(at[v])))
            t += "[%s]" % s
        return t

    def stride(self, L):
        """C text: elements moved per iteration of loop L"""
        t, zero = "0", self.base + "".join("[0]" for _ in self.lin)
        for d, l in enumerate(self.lin):
            c = l.get(L.var, "0")
            if c == "0":
                continue
            if d < len(self.lin) - 1:                       # size of one step of this dimension, in elements
                c = times(c, "(int)(sizeof(%s) / sizeof(%s))" % (self.base + "[0]" * (d + 1), zero))
            t = plus(t, c)
        t = times(t, L.step)
        return neg(t) if L.down else t


# -------------------------------------------------------------------------------- the nest
WIDEN = re.compile(r"^(const )?(signed )?(int|long|long int|long long|long long int|short|int16_t|int32_t|int64_t|int_fast\d+_t|ptrdiff_t|ssize_t)$")


def factor(e):
    e = strip(e)
    while e.op == "cast":
        if not WIDEN.match(e.a[0]):
            raise No("the factor `%s` is converted to %s" % (e.text, e.a[0]))
        e = strip(e.a[1])
    return e


def product(e):
    """e = a * b -> the two factors"""
    e = strip(e)
    while e.op == "cast" and WIDEN.match(e.a[0]) and not re.search(r"16|short", e.a[0]):
        e = strip(e.a[1])
    if e.op != "*":
        raise No("the sum adds `%s`, not a product of two array elements" % e.text)
    f = [factor(x) for x in e.a]
    for x in f:
        if x.op == "*":
            raise No("`%s` is a product of more than two factors; multiply by the constant after the sum" % e.text)
        if x.op in ("+", "-"):
            raise No("the factor `%s` is a sum; if it subtracts an offset, multiply out: sum (x-z)*w = sum x*w - z * sum w" % x.text)
    return f


def loop_header_ok(L, loops, changed):
    for e, w in ((L.lo, "start"), (L.hi, "end")):
        dep = names(e) & (loops - {L.var})
        if dep:
            raise No("the %s of the loop over `%s` depends on `%s` (the nest is not a rectangular box)" % (w, L.var, sorted(dep)[0]))
        if names(e) & changed or L.var in names(e):
            raise No("the %s of the loop over `%s` changes inside the nest" % (w, L.var))
        for x in walk(e):
            if x.op in ("call", "assign", "u++", "u--", "post++", "post--"):
                raise No("the %s of the loop over `%s` calls a function or changes something" % (w, L.var))
    if L.var in changed:
        raise No("the loop variable `%s` is changed in the loop body" % L.var)


def trip(L):
    a, b = (L.hi.text, L.lo.text) if L.down else (L.lo.text, L.hi.text)
    n = par(b) if a == "0" else "%s - %s" % (par(b), par(a))
    if L.incl:
        n += " + 1"
    return n if L.step == "1" else "nrv__steps(%s, %s)" % (n, L.step)


class Sum(object):
    """One reduction: K loops around  target += a * b"""

    def __init__(self, loops, target, a, b, first):
        self.k, self.target, self.a, self.b, self.first = loops, target, a, b, first


class Nest(object):
    def __init__(self, src, toks, i, auto):
        self.src, self.toks, self.auto = src, toks, auto
        p = Parser(src, toks, i)
        self.root = p.statement()
        self.i0, self.i1 = i, p.i
        self.sums, self.stores, self.scalars, self.calls = [], [], set(), []
        self.locals, self.trust = {}, set()
        self.vars, self.changed = set(), set()
        self.scan(self.root)
        self.written = set()                                # names of arrays the nest writes
        for t in self.stores:
            while t.op in ("[]", "()", "u*", "+", "-"):
                t = t.a[0]
            self.written.add(t.text)
        self.collect(self.root, [])
        if not self.sums:
            raise No("there is no sum of products (s += a[..] * b[..]) in it")

    # names that the nest changes (other than loop variables), and all loop variables
    def scan(self, s):
        if s.kind == "for":
            if s.var in self.vars:
                raise No("two loops use the variable `%s`" % s.var)
            self.vars.add(s.var)
            self.scan(s.body)
        elif s.kind == "block":
            for x in s.a[0]:
                self.scan(x)
        elif s.kind == "decl":
            for n, init in s.a[0]:
                if init is None:
                    self.locals[n] = s.a[1]
                self.locals[n] = s.a[1]
                self.changed.add(n)
                if init is not None:
                    self.effects(init)
        elif s.kind == "expr":
            self.effects(s.a[0])

    def effects(self, e):
        for x in walk(e):
            t = None
            if x.op == "assign":
                t = strip(x.a[1])
            elif x.op in ("u++", "u--", "post++", "post--"):
                t = strip(x.a[0])
            elif x.op == "call":
                self.calls.append(x)
            if t is None:
                continue
            if t.op == "id":
                self.changed.add(t.text)
            elif t.op in ("[]", "u*"):
                self.stores.append(t)
            else:
                raise No("it writes to `%s`" % t.text)

    @staticmethod
    def mac(s):
        """statement  target += a * b  (or target = target + a * b) -> (target, product) or None"""
        while s.kind == "block" and len(s.a[0]) == 1:
            s = s.a[0][0]
        if s.kind != "expr":
            return None
        e = strip(s.a[0])
        if e.op != "assign":
            return None
        op, l, r = e.a
        if op == "+=":
            return strip(l), r
        if op == "=" and strip(r).op == "+":
            r = strip(r)
            for x, y in (r.a, r.a[::-1]):
                if strip(x).text == strip(l).text:
                    return strip(l), y
        return None

    def collect(self, s, outer):
        """find the innermost sums below statement s; outer = loops around it"""
        if s.kind == "block":
            for x in s.a[0]:
                self.collect(x, outer)
        elif s.kind == "for":
            chain, b = [s], s.body
            while True:
                while b.kind == "block" and len(b.a[0]) == 1:
                    b = b.a[0][0]
                if b.kind != "for":
                    break
                chain.append(b)
                b = b.body
            m = self.mac(b)
            if m is None:
                self.collect(s.body, outer + [s])
                return
            target, prod = m
            tn = names(target)
            if target.op == "id":                           # all loops around  s += ...  are the sum
                self.sums.append((outer, chain, target, prod, s, False))
                return
            inner = [L for L in chain if L.var not in tn]
            if not inner:
                raise No("every iteration adds to another element of `%s`%s" % (
                    target.text, "; for the product of two polynomials call nrv_convolve()" if len(chain) > 1 else ""))
            if inner == chain:                              # Y[i] fixed: like a scalar
                self.sums.append((outer, chain, target, prod, s, False))
            else:                                           # Y[..] += a * b inside all loops: their order does not matter
                self.sums.append((outer + [L for L in chain if L.var in tn], inner, target, prod, s, True))
        elif s.kind == "expr" and self.mac(s) and strip(self.mac(s)[1]).op == "*":
            pass                                            # one single product: not worth it

    # ----------------------------------------------------------------------------- output
    def generate(self, uid):
        loops = self.vars
        parts = []
        for n, (outer, inner, target, prod, stmt, perfect) in enumerate(self.sums):
            fa, fb = product(prod)
            a, b = Ref(fa, loops, self.changed, self.written), Ref(fb, loops, self.changed, self.written)
            for r in (a, b):
                for l in r.lin:
                    alien = [v for v in l if v and v not in [L.var for L in outer + inner]]
                    if alien:
                        raise No("`%s` uses the variable of another loop, `%s`" % (r.text, alien[0]))
            for L in outer + inner:
                loop_header_ok(L, loops, self.changed | self.written)
            if len(outer) + len(inner) > 6:
                raise No("it has more than 6 nested loops")
            parts.append((outer, inner, target, a, b, stmt, perfect))
        for c in self.calls:
            if not self.auto:
                self.trust.add("`%s` does not change the factors" % c.a[0].text)
        if self.auto and self.calls:
            raise No("it calls `%s` (mark the loop with `#pragma nrv` if that function does not change the arrays)" % self.calls[0].a[0].text)

        whole = self.whole(parts, uid)
        return whole if whole else self.streams(parts, uid)

    def nest_init(self, name, outer, inner, a, b, y, ty, add, static=""):
        """C text declaring an nrv_nest_t"""
        at = {L.var: L.lo.text for L in outer + inner}
        rows = []
        for q, L in enumerate(outer + inner):
            rows.append("{ (int32_t)(%s), (int32_t)(%s), (int32_t)(%s), (int32_t)(%s) }" %
                        (trip(L), y(q, L), a.stride(L), b.stride(L)))
        ea, eb = a.element(at), b.element(at)
        return ("%snrv_nest_t %s = { %s, &%s, &%s, %s, NRV__T(&%s), NRV__T(&%s), %d, %d, {\n            %s } };\n" %
                (static, name, "0" if y is None else self.y0(at), ea, eb, ty, ea, eb, add, len(rows), ",\n            ".join(rows)), ea, eb)

    y_ref = None

    def y0(self, at):
        return "&" + self.y_ref.element(at) if self.y_ref else "0"

    def text(self, i0, i1):
        return self.src[self.toks[i0].pos:self.toks[i1 - 1].end]

    def line(self, i):
        return self.src.count("\n", 0, self.toks[i].pos) + 1

    def whole(self, parts, uid):
        """The entire nest is  Y[..] = sum  or  Y[..] += sum: one library call, no code per output."""
        if len(parts) != 1:
            return None
        outer, inner, target, a, b, stmt, perfect = parts[0]
        # chain of single loops from the root down to the statement(s) around the sum
        s = self.root
        chain = []
        while True:
            while s.kind == "block" and len(s.a[0]) == 1:
                s = s.a[0][0]
            if s.kind != "for" or (not perfect and s in inner):
                break
            chain.append(s)
            s = s.body
        if sorted(id(L) for L in chain) != sorted(id(L) for L in (outer + inner if perfect else outer)):
            return None
        add, y, accu = 0, None, None
        if perfect or (s.kind == "for" and target.op != "id"):      # for ... for ...  Y[..] += a * b;
            y, add = target, 1
        elif s.kind == "block":
            st = [x for x in s.a[0] if x.kind != "empty"]
            if target.op == "id":                           # int s = 0; for k s += ...; Y[..] = s;
                if len(st) != 3 or st[1] is not stmt:
                    return None
                if not self.sets_zero(st[0], target) or st[2].kind != "expr":
                    return None
                e = strip(st[2].a[0])
                if e.op != "assign" or e.a[0] not in ("=", "+="):
                    return None
                r = strip(e.a[2])
                if r.op != "id" or r.text != target.text:
                    return None
                y, add, accu = strip(e.a[1]), int(e.a[0] == "+="), target.text
            else:                                           # Y[..] = 0; for k Y[..] += ...
                if len(st) != 2 or st[1] is not stmt or not self.sets_zero(st[0], target):
                    return None
                y = target
        if y is None or y.op not in ("[]", "u*"):
            return None
        try:
            self.y_ref = Ref(y, self.vars, self.changed)
        except No:
            if add and target.op != "id":
                raise
            return None
        for L in inner:
            if any(L.var in l for l in self.y_ref.lin):
                return None
        if not add and any(all(l.get(L.var, "0") == "0" for l in self.y_ref.lin) for L in outer):
            return None                                     # e.g. a repeat loop: the last value counts, not the sum
        yr = self.y_ref
        ey = yr.element({L.var: L.lo.text for L in outer + inner})
        decl, ea, eb = self.nest_init("nrv_q", outer, inner, a, b, lambda q, L: yr.stride(L), "NRV__TY(&%s)" % ey, add)
        cond = "nrv_q.ty != NRV_NONE && nrv_q.ta != NRV_NONE && nrv_q.tx != NRV_NONE"
        if not add:
            cond += " && nrv__once(&nrv_q, %d)" % len(outer)
        same = ""
        if accu is not None:
            # the accumulator must have the type of the output, else the sum could be cut off or rounded in between
            ty = self.locals.get(accu)
            same = " && NRV__TY((__typeof__(%s) *)0) == NRV__TY(&%s)" % (ty if ty else accu, ey)
        done = "".join("        %s = %s;\n" % (L.var, self.after(L)) for L in outer + inner if L.outside)
        if accu is not None and accu not in self.locals:
            last = {L.var: self.last(L) for L in outer + inner}
            done += "        %s = %s;\n" % (accu, yr.element(last))
        out = "{   int nrv_r = 0;\n    {   /* whole nest: one library call */\n        const " + decl
        out += "        if (%s%s) {\n            NRV__LINK_FOR(NRV__T(&%s), NRV__T(&%s), %d);\n            nrv_r = nrv__go(&nrv_q);\n        }\n    }\n" % (cond, same, ea, eb, len(inner))
        alone = "    if (nrv_r <= 0) {\n#line %d\n%s\n    }\n" % (self.line(self.i0), self.text(self.i0, self.i1))
        if done:
            alone += "    else {\n%s    }\n" % done
        if accu is not None:                                # e.g. int16_t output: the array cannot write it, the loop can
            kept = self.y_ref
            alone = "    if (NRV__TY(&%s) != NRV_NONE%s) {\n%s    } else\n%s\n" % (ey, same, alone, self.streams(parts, uid))
            self.y_ref = kept
        self.kind = "whole nest: %s %s %s * %s" % (yr.text, "+=" if add else "= sum of", a.text, b.text)
        return out + alone + "}"

    @staticmethod
    def sets_zero(s, target):
        if s.kind == "decl":
            return len(s.a[0]) == 1 and s.a[0][0][0] == target.text and s.a[0][0][1] is not None and strip(s.a[0][0][1]).text in ("0", "0L", "0LL")
        if s.kind == "expr":
            e = strip(s.a[0])
            return e.op == "assign" and e.a[0] == "=" and strip(e.a[1]).text == target.text and strip(e.a[2]).text in ("0", "0L", "0LL")
        return False

    @staticmethod
    def after(L):
        return "%s %s nrv__trips(%s) * %s" % (par(L.lo.text), "-" if L.down else "+", trip(L), par(L.step))

    @staticmethod
    def last(L):
        return "%s %s (nrv__trips(%s) - 1) * %s" % (par(L.lo.text), "-" if L.down else "+", trip(L), par(L.step))

    def streams(self, parts, uid):
        """General body: the loops stay, but each inner sum is taken from a buffer that the array fills ahead."""
        edits, decls, kinds = [], "", []
        for n, (outer, inner, target, a, b, stmt, perfect) in enumerate(parts):
            if perfect:
                raise No("`%s` is summed over inner loops that also move it, next to other statements" % target.text)
            if target.op != "id":
                at0 = {L.var: L.lo.text for L in outer + inner}
                elem = Ref(target, self.vars, self.changed).element(at0)    # the loop variables are not declared yet
            for r in self.stores:
                w = strip(r)
                while w.op in ("[]", "()", "u*", "+", "-", "cast"):
                    w = strip(w.a[1] if w.op == "cast" else w.a[0])
                for o in (a, b):
                    if w.text == o.name:
                        raise No("the loop writes to `%s` and also uses it as a factor" % o.name)
            name = "nrv_s%d_%d" % (uid, n)
            self.y_ref = None
            decl, ea, eb = self.nest_init("nrv_q", outer, inner, a, b, lambda q, L: "0", "NRV_NONE", 0)
            t = target.text
            ty = "NRV__TY((__typeof__(%s) *)0)" % (elem if target.op != "id" else self.locals.get(t, t))
            writes = {}
            for r in self.stores:
                try:
                    w = Ref(r, self.vars, self.changed)
                    if any(v and v not in [L.var for L in outer] for l in w.lin for v in l):
                        raise No("")
                    writes[w.text] = w
                except No:
                    if self.auto:
                        raise No("the loop writes to `%s` at a position I cannot follow" % strip(r).text)
                    self.trust.add("`%s` does not overlap the factors" % strip(r).text)
            decls += "    nrv_stream_t %s;\n    {   %s" % (name, decl)
            decls += "        NRV__LINK_FOR(NRV__T(&%s), NRV__T(&%s), %d);\n" % (ea, eb, len(inner))
            decls += "        nrv__stream_open(&%s, &nrv_q, %s, %d, %d, %d);\n" % (name, ty, len(outer), n, len(parts))
            for w in writes.values():
                at0 = {L.var: L.lo.text for L in outer + inner}
                st = ", ".join("(int32_t)(%s)" % w.stride(L) for L in outer) or "0"
                decls += "        { const int32_t nrv_st[] = { %s };\n          nrv__stream_guard(&%s, &%s, sizeof(%s), nrv_st); }\n" % (
                    st, name, w.element(at0), w.element(at0))
            decls += "    }\n"
            # if (stream has the sum) target += value; else original loop
            done = "".join(" %s = %s;" % (L.var, self.after(L)) for L in inner if L.outside)
            head = "if (nrv__stream(&%s)) { %s += NRV__VALUE(%s, %s);%s }\nelse\n#line %d\n" % (
                name, t, name, t, done, self.line(stmt.i0))
            edits.append((stmt.i0, head))
            kinds.append("%s = sum of %s * %s" % (t, a.text, b.text))
        # splice
        out, pos = "", self.toks[self.i0].pos
        for i, head in sorted(edits):
            out += self.src[pos:self.toks[i].pos] + "\n" + head
            pos = self.toks[i].pos
        out += self.src[pos:self.toks[self.i1 - 1].end]
        self.kind = "inner sum%s ahead of the loop: %s" % ("s" if len(kinds) > 1 else "", "; ".join(kinds))
        return "{\n%s#line %d\n%s\n}" % (decls, self.line(self.i0), out)


# --------------------------------------------------------------------------------- driver
def end_of_statement(toks, i):
    """index after the `for` statement that starts at token i (by matching brackets only)"""
    def bracket(i):
        d = 0
        while i < len(toks):
            d += toks[i].text in ("(", "{", "[") and toks[i].kind == "op"
            d -= toks[i].text in (")", "}", "]") and toks[i].kind == "op"
            i += 1
            if d == 0:
                return i
        return i
    while i < len(toks) and toks[i].text == "for":
        i = bracket(i + 1)
    if i < len(toks) and toks[i].text == "{":
        return bracket(i)
    while i < len(toks) and toks[i].text != ";":
        i = bracket(i) if toks[i].text in ("(", "{", "[") else i + 1
    return i + 1


def translate(src, name, auto=False):
    """-> (new source, report lines, number of nests done, number refused)"""
    toks = tokenize(src)
    out, report, done, refused = [], [], 0, 0
    pos, i, marked = 0, 0, False

    def line(i):
        return src.count("\n", 0, toks[i].pos) + 1

    def attempt(i, stop, mark, outer_why=None):
        """translate the nest at token i, or else nests inside it; returns the number done"""
        nonlocal pos
        try:
            n = Nest(src, toks, i, not mark)
            if outer_why and not any(p[0] for p in n.sums):
                raise No("a single sum")               # not worth a call per execution
            new = n.generate(i)
        except No as no:
            why = str(no)
            k, count = i + 1, 0
            while k < stop:
                if toks[k].kind == "id" and toks[k].text == "for":
                    e = end_of_statement(toks, k)
                    c = attempt(k, e, mark, outer_why or why)
                    count += c
                    if c:
                        k = e
                        continue
                k += 1
            if not count:
                reasons.append((i, why))
            return count
        out.append(src[pos:toks[i].pos] + new)
        pos = toks[n.i1 - 1].end
        out.append("\n#line %d\n" % (src.count("\n", 0, pos) + 1) + " " * (pos - src.rfind("\n", 0, pos) - 1))
        note = ""
        if n.trust and mark:
            note += " (trusting your pragma that %s)" % ", ".join(sorted(n.trust))
        if outer_why:
            note += " (inner loops only: %s)" % outer_why
        report.append("%s:%d: offloaded, %s%s" % (name, line(i), n.kind, note))
        return 1

    while i < len(toks):
        t = toks[i]
        if t.kind == "pp":
            if re.match(r"#\s*pragma\s+nrv\b", t.text):
                if i + 1 >= len(toks) or toks[i + 1].text != "for":
                    raise SystemExit("nrvcc: %s:%d: `#pragma nrv` must stand directly before a `for`" % (name, line(i)))
                marked = True
                out.append(src[pos:t.pos] + "/* #pragma nrv */")
                pos = t.end
        elif t.kind == "id" and t.text == "for" and (marked or auto):
            stop, reasons = end_of_statement(toks, i), []
            n = attempt(i, stop, marked)
            done += n
            if not n:
                why = reasons[-1][1]                        # the reason for the outermost loop
                report.append("%s:%d: %s: %s. It stays plain C." % (name, line(i), "NOT offloaded" if marked else "skipped", why))
                refused += marked
            marked, i = False, stop
            continue
        i += 1
    text = "".join(out) + src[pos:]
    if done:
        text = '#include <nrv_loops.h>  /* added by nrvcc */\n#line 1 "%s"\n' % name.replace("\\", "/") + text
    return text, report, done, refused


def main():
    ap = argparse.ArgumentParser(description="Let ordinary C loops use the systolic array (see the top of this file).")
    ap.add_argument("input", help="C file")
    ap.add_argument("-o", "--output", help="translated C file (default: only report)")
    ap.add_argument("--auto", action="store_true", help="also try loops without #pragma nrv")
    ap.add_argument("--strict", action="store_true", help="exit with status 1 if a marked loop was refused")
    ap.add_argument("-q", "--quiet", action="store_true", help="print only refusals")
    a = ap.parse_args()
    with open(a.input, encoding="utf-8", errors="surrogateescape", newline="") as f:
        src = f.read().replace("\r\n", "\n")
    out, report, done, refused = translate(src, a.input, a.auto)
    if a.output:
        d = os.path.dirname(os.path.abspath(a.output))
        if not os.path.isdir(d):
            os.makedirs(d)
        with open(a.output, "w", encoding="utf-8", errors="surrogateescape", newline="\n") as f:
            f.write(out)
    for r in report:
        if not a.quiet or "NOT offloaded" in r:
            print("nrvcc: " + r)
    return 1 if a.strict and refused else 0


if __name__ == "__main__":
    sys.exit(main())
