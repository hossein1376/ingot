"""Strict ingot.read_at.v1 data translation. No control-flow or bounds analysis."""

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TYPES = {"i64": "Word", "bool": "Flag", "[]i64": "View", "error": "ErrorTy"}
PHASES = ("before", "after")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unique(items):
    result = dict(items)
    require(len(result) == len(items), "duplicate JSON field")
    return result


def fields(obj, names):
    require(type(obj) is dict and obj.keys() == set(names.split()), f"expected {names}")
    return (obj[k] for k in names.split())


def array(xs, size=None):
    require(type(xs) is list and (size is None or len(xs) == size), "bad array or arity")
    return xs


def seq(xs):
    return "[" + "; ".join(xs) + "]"


def string(s):
    require(type(s) is str and re.fullmatch(r"[a-zA-Z0-9_.-]+", s), "unsupported name")
    return f'"{s}"'


def qualified(name):
    require(type(name) is str and re.fullmatch(
        r"[A-Za-z_][A-Za-z_0-9]*(?:\.[A-Za-z_][A-Za-z_0-9]*)+", name),
        "unsupported qualified name")
    return string(name)


def number(n, limit):
    require(type(n) is int and 0 <= n < limit, f"invalid reference or offset {n!r}")
    return n


def decimal(s, lo, hi):
    require(type(s) is str and re.fullmatch(r"0|-?[1-9][0-9]*", s), "bad decimal")
    require(lo <= int(s) < hi, "literal out of range")
    return s


def digest(data):
    return hashlib.sha256(data).hexdigest()


def fingerprint(g):
    data = json.dumps([g["interface"], g["body"]], separators=(",", ":"), ensure_ascii=False)
    return digest(data.encode())


def translate(g, name, stage, *, source=None):
    schema, target, phase, api, body, evidence, mapping = fields(
        g, "schema target phase interface body evidence source_map")
    require(schema == "ingot.read_at.v1" and target == "aarch64-macos-m4" and phase == stage,
            "unsupported schema, target or phase")
    fn, params, ret, err, contract, assumptions = fields(
        api, "function params return error contract requires")
    nominal, variant, tag_ty, tag = fields(err, "type variant tag_type tag")
    require((variant, tag_ty, ret) == ("outside", "u8", "i64"), "unsupported signature")
    require(contract == "ReadAt.contract" and
            assumptions == ["ReadAt.i64", "Slices.represents", "stable_slice"], "unknown goal")
    entry, decls, blocks = fields(body, "entry locals blocks")
    array(decls)
    array(blocks)

    def local(l):
        return number(l, len(decls))

    def block(b):
        return number(b, len(blocks))

    for i, p in enumerate(array(params, 2)):
        l, t = array(p, 2)
        require(local(l) == i and t == ("[]i64", "i64")[i], "unsupported parameters")
    declarations = []
    for i, d in enumerate(decls):
        k, t = array(d, 2)
        require(k == ("param" if i < 2 else "temp") and t in TYPES, "bad declaration")
        require(i >= 2 or t == params[i][1], "inconsistent parameter")
        declarations.append(f'({k.title()}, {TYPES[t]})')
    signature = (f'Signature {qualified(fn)} [(0, View); (1, Word)] Word '
                 f'{qualified(nominal)} {decimal(tag, 0, 256)}')

    def arg(x):
        k, v = array(x, 2)
        if k == "copy":
            return f"(Copy {local(v)})"
        if k == "i64":
            return f"(Int ({decimal(v, -2**63, 2**63)})%Z)"
        if k == "bool" and type(v) is bool:
            return f"(BoolLit {str(v).lower()})"
        raise ValueError(f"unsupported operand {x}")

    def rhs(r):
        match array(r):
            case ["use", x]: return f"Use {arg(x)}"
            case ["<", x, y]: return f"Less {arg(x)} {arg(y)}"
            case [">=", x, y]: return f"AtLeast {arg(x)} {arg(y)}"
            case ["len", s]: return f"Len {local(s)}"
            case ["copy_index", s, x]: return f"Indexed {local(s)} {arg(x)}"
            case ["variant", "error", v] if number(v, 1) == 0: return "MakeOutside"
        raise ValueError(f"unsupported rvalue {r}")

    def operation(op, last):
        match last, array(op):
            case False, ["start", l]: return f"Start {local(l)}"
            case False, ["end", l]: return f"End {local(l)}"
            case False, ["assign", l, r]: return f"Assign {local(l)} ({rhs(r)})"
            case False, ["check", "T01", s, x]: return f"Bounds {local(s)} {arg(x)}"
            case True, ["goto", b]: return f"Jump {block(b)}"
            case True, ["branch", x, t, f]: return f"Cond {arg(x)} {block(t)} {block(f)}"
            case True, ["return", x, l]: return f"Success {arg(x)} {local(l)}"
            case True, ["fail", x, l]: return f"Failure {arg(x)} {local(l)}"
        raise ValueError(f"unsupported or misplaced operation {op}")

    file, sha, decl, names, sites = fields(mapping, "file sha256 function locals sites")
    require(file == name + ".ingot", "wrong source file")
    src = (ROOT / file if source is None else source).read_bytes()
    require(sha == digest(src), "stale source")

    def span(p):
        a, b = array(p, 2)
        number(b, len(src) + 1)
        number(a, b + 1)
        src[:a].decode()
        src[:b].decode()
        return f"({a}, {b})"

    local_map = []
    for item in array(names, len(decls)):
        n, p, d = array(item, 3)
        ident = "None" if n is None else "Some " + string(n)
        local_map.append(f"({ident}, {span(p)}, {span(d)})")
    site_map = []
    for group in array(sites, len(blocks)):
        spans = []
        for item in array(group):
            p, r = array(item, 2)
            read = "None" if r is None else "Some " + span(r)
            spans.append(f"({span(p)}, {read})")
        site_map.append(seq(spans))

    old, new, check, op, load, decision = fields(
        evidence, "before_sha256 after_sha256 check_site check load_site decision")
    require(decision in ("removed", "retained"), "bad decision")
    require((old if stage == "before" else new) == fingerprint(g), "stale fingerprint")

    def site(p):
        b, slot = array(p, 2)
        number(slot, len(sites[block(b)]))
        return f"({b}, {slot})"

    require(site(check) != site(load) and array(op, 4)[0] == "check", "bad evidence")
    code = []
    for b, group in enumerate(blocks):
        require(array(group), "empty block")
        expected = [i for i in range(len(sites[b]))
                    if not (stage == "after" and decision == "removed" and check == [b, i])]
        rows = []
        for j, item in enumerate(array(group, len(expected))):
            slot, inst = array(item, 2)
            require(number(slot, len(sites[b])) == expected[j], "ambiguous site")
            rows.append(f"({slot}, {operation(inst, j == len(group)-1)})")
        code.append(seq(rows))
    prefix = "split" if name == "read_split" else "combined"
    key = ("trial" if source is not None else prefix) + "_" + stage
    body_text = ";\n    ".join(code)
    return f"""
Definition {key} := Graph ({signature}) {block(entry)}
  {seq(declarations)}
  [ {body_text} ].
Definition {key}_claim := Claim {site(check)} ({operation(op, False)})
  {site(load)} {decision.title()}.
Definition {key}_meta := Metadata {string(target)} {string(stage)}
  {string(contract)} {seq(map(string, assumptions))} {string(old)} {string(new)}
  (Mapping {string(file)} {string(sha)} {span(decl)}
    {seq(local_map)}
    {seq(site_map)}).
"""


def translate_pair(pair, name, *, source=None):
    array(pair, 2)
    data = "".join(translate(g, name, phase, source=source)
                   for g, phase in zip(pair, PHASES))
    for field in ("evidence", "source_map"):
        require(pair[0][field] == pair[1][field], f"inconsistent {field}")
    return data


def generate():
    output = [("From Stdlib Require Import List ZArith String.\nRequire Import ExportSyntax.\n"
              "Import ListNotations.\nOpen Scope string_scope.\nOpen Scope nat_scope.\n")]
    for name in ("read_split", "read_at"):
        pair = []
        for phase in PHASES:
            path = ROOT / "graphs" / f"{name}.{phase}.json"
            g = json.loads(path.read_text(encoding="utf8"), object_pairs_hook=unique)
            pair.append(g)
        output.append(translate_pair(pair, name))
    return "".join(output)


if __name__ == "__main__":
    Path(sys.argv[1]).write_text(generate(), encoding="utf8")
