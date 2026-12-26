//! LLVM 22's VectorizationFactor counts iterations, not bits. Index the
//! annotated IR immediately after LoopVectorize, from the same invocation
//! as the optimization record. A scalar remainder, vector epilogue and main
//! loop can all share a source position, so also match the lane count.

use std::collections::BTreeMap;

type Position<'a> = (&'a str, u32, u32);

#[derive(Default)]
pub(super) struct Widths<'a> {
    // Prefer vector memory accesses to widened arithmetic and induction
    // variables. Within a class report the widest matching data operation.
    by_site: BTreeMap<(&'a str, Position<'a>, u32), (bool, u32)>,
}

impl<'a> Widths<'a> {
    pub(super) fn parse(dump: &'a str) -> Self {
        let mut widths = Self::default();
        let mut function = "";
        let mut blocks = BTreeMap::new();
        let mut operations = Vec::new();
        let mut positions = Vec::new();
        for text in dump.lines() {
            // -print-changed=quiet -filter-passes=loop-vectorize
            if let Some((_, header)) = text.split_once("IR Dump After LoopVectorizePass on ") {
                function = header.trim_end_matches(" ***").trim_matches('"');
                blocks.clear();
                operations.clear();
                positions.clear();
                continue;
            }
            if function.is_empty() {
                continue;
            }
            if text == "}" {
                function = "";
                continue;
            }
            if !text.starts_with(' ') {
                if let Some((label, _)) = text.split_once(':') {
                    blocks.insert(label, (operations.len(), positions.len()));
                }
                continue;
            }
            let op = text.trim_start();
            if let Some(data) = vector_op(op) {
                operations.push(data);
            }
            if let Some(site) = location(op) {
                positions.push(site);
            }
            if !op.starts_with("br ") || !op.contains("!llvm.loop ") {
                continue;
            }
            // The back edge names a header we have already seen. Restrict
            // widths to that loop, even for two loops on one source line.
            let start = op
                .split("label %")
                .skip(1)
                .filter_map(|s| {
                    let label = s.split([',', ' ']).next()?;
                    blocks.get(label).copied()
                })
                .max();
            let Some((start, first)) = start else {
                continue;
            };
            // LLVM may put DebugLoc on a body instruction instead of the
            // header, especially after inlining. Index both locations, but
            // only for the vector factors actually used by this loop.
            let mut per_factor = BTreeMap::new();
            for &(vf, memory, bits) in &operations[start..] {
                let best = per_factor.entry(vf).or_insert((memory, bits));
                *best = (*best).max((memory, bits));
            }
            for (vf, width) in per_factor {
                for &site in &positions[first..] {
                    let best = widths.by_site.entry((function, site, vf)).or_default();
                    *best = (*best).max(width);
                }
            }
        }
        widths
    }

    pub(super) fn bits(
        &self,
        function: &str,
        file: &str,
        line: u32,
        column: u32,
        vf: u32,
    ) -> Option<u32> {
        self.by_site
            .get(&(function, (path(file), line, column), vf))
            .map(|&(_, bits)| bits)
    }
}

fn path(file: &str) -> &str {
    file.strip_prefix("./").unwrap_or(file)
}

fn location(instruction: &str) -> Option<Position<'_>> {
    // -print-inst-debug-locs includes a trailing inlining chain. The
    // vectorizer's DebugLoc is the original location, before that chain.
    let (_, annotation) = instruction.split_once(" ; ")?;
    let origin = annotation.split(" @[").next()?;
    let (prefix, col) = origin.rsplit_once(':')?;
    let (file, line) = prefix.rsplit_once(':')?;
    Some((path(file), line.parse().ok()?, col.parse().ok()?))
}

fn vector_op(inst: &str) -> Option<(u32, bool, u32)> {
    let op = inst.split_once(" = ").map_or(inst, |(_, rhs)| rhs);
    let (prefix, ty) = op.split_once('<')?;
    let opcode = prefix.split_whitespace().next()?;
    if matches!(
        opcode,
        "phi" | "shufflevector" | "insertelement" | "extractelement" | "getelementptr"
    ) {
        return None;
    }
    let (lanes, elem) = ty.split_once(" x ")?;
    let lanes: u32 = lanes.parse().ok()?;
    let bits = match elem.split_once('>')?.0 {
        "float" | "i32" => 32,
        "double" | "i64" => 64,
        "i8" => 8,
        "i16" => 16,
        _ => return None,
    };
    Some((
        lanes,
        matches!(opcode, "load" | "store"),
        lanes.checked_mul(bits)?,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn widths_distinguish_data_from_accumulators_epilogues_and_other_loops() {
        let ir = r#"*** IR Dump After LoopVectorizePass on sum ***
vector.body:                                      ; preds = %vector.body
  %x = load <8 x i8>, ptr %a, !dbg !11 ; lib/a.ingot:4:11 @[ b.ingot:1:1 ]
  %y = add <8 x i64> %acc, %wide
  br i1 %test, label %end, label %vector.body, !llvm.loop !1 ; ./lib/a.ingot:4:5 @[ b.ingot:1:1 ]
epilogue:
  %z = load <4 x i8>, ptr %a
  br i1 %done, label %epilogue, label %end, !llvm.loop !2 ; lib/a.ingot:4:5
34:
  store <8 x i16> %v, ptr %p
  br i1 %exit, label %end, label %34, !llvm.loop !3 ; lib/a.ingot:4:19
}
"#;
        let w = Widths::parse(ir);
        assert_eq!(w.bits("sum", "lib/a.ingot", 4, 5, 8), Some(64));
        assert_eq!(w.bits("sum", "lib/a.ingot", 4, 11, 8), Some(64));
        assert_eq!(w.bits("sum", "lib/a.ingot", 4, 5, 4), Some(32));
        assert_eq!(w.bits("sum", "lib/a.ingot", 4, 19, 8), Some(128));
        assert_eq!(w.bits("sum", "lib/a.ingot", 4, 5, 16), None);
        assert_eq!(w.bits("other", "lib/a.ingot", 4, 5, 8), None);
    }
}
