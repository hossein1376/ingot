"""Closed decoder for the phase 9 snapshots. Emit data, never analysis."""

import argparse
import json
from pathlib import Path

from import_graphs import (
    ROOT,
    array,
    decimal,
    digest,
    fields,
    fingerprint,
    number,
    qualified,
    require,
    seq,
    unique,
)

HERE = ROOT / "borrowing"
TYPES = {
    "&mut List": "Mut",
    "&List": "Ref",
    "[]i64": "SliceTy",
    "i64": "I64",
    "bool": "Flag",
    "?i64": "Opt",
}
METHODS = {"std.list.impl." + m: m.title() + "Call" for m in ("items", "len", "pop")}
MODES = {"shared": "Shared", "exclusive": "Exclusive"}
ACTIONS = dict(
    zip(
        ("shared", "exclusive", "copy", "move", "assign", "end"),
        ("Share", "Request", "Read", "Consume", "Write", "EndSlot"),
    )
)
CODES = {f"E110{i}": f"E110{i}" for i in range(1, 6)}
STATES = {"moved": "Moved", "maybe": "Maybe"}


def tag(table, value):
    require(type(value) is str and value in table, f"unsupported tag {value!r}")
    return table[value]


def bit(x):
    require(type(x) is bool, "expected Boolean")
    return str(x).lower()


def opt(f, x):
    return "None" if x is None else f"(Some {f(x)})"


def group(xs, count, encode):
    return seq(encode(*array(x, count)) for x in array(xs))


def path(x):
    require(x in ([], ["deref"]), "unsupported path")
    return bit(bool(x))


PUSH = "std.list.impl.push"
PUSH_ABI = {
    "receiver": "&mut List", "item": "i64", "return": "void",
    "error": "std.mem.AllocErr", "from": None,
}
V2 = HERE / "reservation"


def translate(g, stem, v2=False):
    schema, target, phase, api, body, mapping, evidence = fields(
        g, "schema target phase interface body source_map evidence"
    )
    require(
        schema == ("ingot.borrow.v2" if v2 else "ingot.borrow.v1")
        and target == "aarch64-macos-m4"
        and type(phase) is int
        and phase == 9,
        "wrong format",
    )
    owner, nominal, params, ret, methods = fields(
        api, "function List params return callees"
    )
    expected = [[0, "&mut List"]]
    if not v2:
        expected.append([1, "i64"])
    require(
        nominal == "std.list.List[i64,std.mem.Heap]"
        and ret == "i64"
        and array(params) == expected
        and all(type(p[0]) is int for p in params),
        "wrong ABI",
    )
    require(type(methods) is dict, "missing method table")
    types = TYPES.copy()
    if v2:
        require(methods.get(PUSH) == PUSH_ABI, "wrong push contract")
        require(owner == stem + ".append", "wrong function")
        types.update({"void ! std.mem.AllocErr": "Reply", "void": "UnitTy", "u8": "U8"})
    signatures = []
    for method, info in methods.items():
        if v2 and method == PUSH:
            signatures.append("Sig PushCall Mut Reply false")
            continue
        recv, result, flow = fields(info, "receiver return from")
        if flow is not None:
            number(flow, 1)
        signatures.append(
            f"Sig {tag(METHODS, method)} {tag(TYPES, recv)} "
            f"{tag(TYPES, result)} {bit(flow is not None)}"
        )
    entry, decls, blocks = fields(body, "entry locals blocks")
    kinds = {"param": "Param", "temp": "Temp", "user": "User"}
    declarations = group(decls, 2, lambda k, t: f"({tag(kinds, k)}, {tag(types, t)})")
    require(
        decls[:len(params)] == [["param", p[1]] for p in params]
        and all(k != "param" for k, _ in decls[len(params):]),
        "invalid parameters",
    )
    file, sha, decl, names, sites = fields(mapping, "file sha256 function locals sites")
    require(file == stem + ".ingot", "wrong file")
    src = ((V2 if v2 else HERE) / file).read_bytes()
    require(sha == digest(src), "stale source")
    array(sites, len(array(blocks)))

    def span(p):
        a, b = array(p, 2)
        number(b, len(src) + 1)
        number(a, b + 1)
        src[:a].decode()
        src[:b].decode()
        return f"({a},{b})"

    span(decl)
    for item in array(names, len(decls)):
        label, p, q = array(item, 3)
        require(label is None or type(label) is str, "bad local name")
        span(p)
        span(q)

    def local(n):
        return number(n, len(decls))

    def block(b):
        return number(b, len(blocks))

    def arg(a):
        match array(a):
            case ["copy" | "move" as k, n]:
                return f"({k.title()} {local(n)})"
            case ["i64", z]:
                return f"(Num ({decimal(z, -(2**63), 2**63)})%Z)"
            case ["move_payload", n, v] if v2:
                return f"(Payload {local(n)} {number(v, 2)})"
            case ["bool", v]:
                return f"(Bit {bit(v)})"
        raise ValueError(f"bad operand {a}")

    def rhs(r):
        match array(r):
            case ["borrow", m, two, ["deref", n]]:
                return f"Borrow {tag(MODES, m)} {bit(two)} {local(n)}"
            case ["len", n] if v2:
                return f"Size {local(n)}"
            case ["tag", n] if v2:
                return f"TagOf {local(n)}"
            case ["use", a]:
                return f"Use {arg(a)}"
            case ["<", x, y]:
                return f"Less {arg(x)} {arg(y)}"
            case [">=", x, y]:
                return f"Geq {arg(x)} {arg(y)}"
            case ["copy_index", v, x]:
                return f"Indexed {local(v)} {arg(x)}"
        raise ValueError(f"unsupported rvalue {r}")

    def operation(inst, last):
        match last, array(inst):
            case False, ["start", n]:
                return f"Start {local(n)}"
            case False, ["end", n]:
                return f"Stop {local(n)}"
            case False, ["assign", n, r]:
                return f"Assign {local(n)} ({rhs(r)})"
            case False, ["check", "T01", v, a]:
                return f"CheckAt {local(v)} {arg(a)}"
            case False, ["discard", a]:
                return f"Discard {arg(a)}"
            case True, ["goto", b]:
                return f"Jump {block(b)}"
            case True, ["branch", a, t, f]:
                return f"Branch {arg(a)} {block(t)} {block(f)}"
            case True, ["call", m, a, n, b] if m in methods:
                return f"Call {tag(METHODS, m)} {arg(a)} {local(n)} {block(b)}"
            case True, ["call", m, a, x, n, b] if v2 and m == PUSH:
                return f"Push {arg(a)} {arg(x)} {local(n)} {block(b)}"
            case True, ["switch", a, arms, b] if v2:
                cases = group(arms, 2, lambda t, q: f"({decimal(t, 0, 256)},{block(q)})")
                return f"Switch {arg(a)} {cases} {block(b)}"
            case False, ["variant", l, v, name, holds] if v2:
                require(name == ("ok", "err")[number(v, 2)], "wrong variant")
                return f"Variant {local(l)} {v} {bit(holds)}"
            case True, ["return", a, n]:
                return f"Return {arg(a)} {opt(local, n)}"
        raise ValueError(f"unsupported operation {inst}")

    code = []
    for b, rows in enumerate(blocks):
        require(array(rows), "empty block")
        array(sites[b], len(rows))
        out = []
        for i, row in enumerate(rows):
            slot, inst = array(row, 2)
            require(number(slot, len(rows)) == i, "ambiguous site")
            p, read = array(sites[b][i], 2)
            out.append(
                f"Row {i} ({operation(inst, i + 1 == len(rows))}) {span(p)} {opt(span, read)}"
            )
        code.append(seq(out))

    body_hash, decision, diags, loans, points = fields(
        evidence, "sha256 decision diagnostics loans points"
    )
    require(body_hash == fingerprint(g), "stale fingerprint")
    require(decision in ("accepted", "rejected"), "bad verdict")
    diagnostics = []
    for d in array(diags):
        error, filename, p, labels = fields(d, "code file span related")
        left, right = array(labels, 2)
        require(
            filename == file
            and array(left, 3)[:2] == ["borrow", file]
            and array(right, 3)[:2] == ["later_use", file],
            "unsupported diagnostic",
        )
        diagnostics.append(
            f"Diagnostic {tag(CODES, error)} {span(p)} {span(left[2])} {span(right[2])}"
        )

    def loan(k):
        return number(k, len(loans))

    tickets = []
    for info in array(loans):
        k, site, order, n, proj, m, two, on, p = fields(
            info, "id site seq root path mode two_phase on_local span"
        )
        b, j = array(site, 2)
        number(j, len(blocks[block(b)]))
        tickets.append(
            f"Ticket {loan(k)} ({b},{j}) {number(order, 1)} {local(n)} "
            f"{path(proj)} {tag(MODES, m)} {bit(two)} {bit(on)} {span(p)}"
        )

    def origin(k, n):
        constructor = tag({"param": "ParamId", "inner": "Inner", "loan": "LoanId"}, k)
        return f"{constructor} {loan(n) if k == 'loan' else number(n, len(params))}"

    def place(n):
        match n:
            case ["payload", l, v] if v2:
                return f"Part {local(l)} {number(v, 2)}"
        return f"Whole {local(n)}"

    def projection(proj):
        match proj:
            case [["payload", v]] if v2:
                return f"(FieldOf {number(v, 2)})"
        return "Deref" if path(proj) == "true" else "Direct"

    def access(k, n, proj, activation, conflicts, p):
        bad = group(conflicts, 2, lambda j, c: f"({loan(j)},{tag(CODES, c)})")
        return f"Access {tag(ACTIONS, k)} {local(n)} {projection(proj)} {opt(loan, activation)} {bad} {span(p)}"

    claims = []
    for b, group_rows in enumerate(array(points, len(blocks))):
        out = []
        for row in array(group_rows, len(blocks[b])):
            j, moves, origins, needed, active, accesses = array(row, 6)
            mv = group(moves, 2, lambda n, v: f"({place(n)},{tag(STATES, v)})")
            os = group(origins, 2, lambda n, v: f"({local(n)},{group(v, 2, origin)})")
            uses = seq(str(local(n)) for n in array(needed))
            live = group(active, 3, lambda k, x, p: f"({loan(k)},{bit(x)},{span(p)})")
            out.append(
                f"Point {number(j, len(group_rows))} {mv} {os} {uses} {live} {group(accesses, 6, access)}"
            )
        claims.append(seq(out))
    return (
        f"Definition {stem} := Graph {qualified(owner)} {seq(signatures)} {block(entry)} "
        f"{declarations}\n  {seq(code)}.\nDefinition {stem}_claims := Evidence "
        f"{bit(decision == 'accepted')} {seq(diagnostics)} {seq(tickets)}\n  {seq(claims)}.\n"
    )


def generate(snapshots=HERE / "baseline"):
    """Keep BothGates claims pinned to c9661b0. Sources are shared with current exports."""
    text = (
        "From Stdlib Require Import List ZArith String.\nRequire Import Storage PhaseSyntax.\n"
        "Import ListNotations.\nOpen Scope string_scope.\nOpen Scope nat_scope.\n"
    )
    for stem in ("shared_len", "pop_live", "pop_after"):
        data = json.loads(
            (snapshots / (stem + ".json")).read_text(), object_pairs_hook=unique
        )
        text += translate(data, stem)
    for stem in ("push_between", "push_before", "push_through", "push_len"):
        data = json.loads((snapshots / "reservation" / (stem + ".json")).read_text(), object_pairs_hook=unique)
        text += translate(data, stem, v2=True)
    return text


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("current", type=Path, nargs="?")
    args = parser.parse_args()
    args.baseline.write_text(generate(), encoding="utf8")
    if args.current:
        args.current.write_text(generate(HERE), encoding="utf8")
