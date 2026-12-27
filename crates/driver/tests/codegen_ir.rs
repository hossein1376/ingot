//! The IR golden and its determinism (B1). `small.ll` is the pinned text of
//! `tests/ir/small.ingot`; run with `INGOT_BLESS=1` to rewrite it.

use ingot_codegen::Program;
use ingot_driver::pipeline;
use std::path::{Path, PathBuf};

fn dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/ir")
}

#[test]
fn small_program_has_pinned_ir() {
    let path = dir().join("small.ingot");
    let options = pipeline::Options {
        roots: ingot_cfg::instances::Roots::Build,
        ..pipeline::Options::default()
    };
    let mut analysis = pipeline::analyze_path_with(&path, &options).expect("analyze");
    assert!(
        analysis.diagnostics.is_empty(),
        "{:?}",
        analysis.diagnostics
    );
    assert!(
        analysis.not_implemented.is_empty(),
        "{:?}",
        analysis.not_implemented
    );
    let ir = emit(&mut analysis);
    let expected = dir().join("small.ll");
    if std::env::var_os("INGOT_BLESS").is_some() {
        std::fs::write(&expected, &ir).expect("write golden");
        return;
    }
    let want = std::fs::read_to_string(&expected)
        .unwrap_or_else(|e| panic!("{}: {e}", expected.display()));
    assert_eq!(want, ir, "{}", expected.display());
}

#[test]
fn the_same_program_gives_byte_identical_ir() {
    let path = dir().join("small.ingot");
    let options = pipeline::Options {
        roots: ingot_cfg::instances::Roots::Build,
        ..pipeline::Options::default()
    };
    let mut first = pipeline::analyze_path_with(&path, &options).expect("analyze");
    let mut second = pipeline::analyze_path_with(&path, &options).expect("analyze");
    assert_eq!(emit(&mut first), emit(&mut second));
}

#[test]
fn implicit_std_eager_and_demand_lowering_agree_through_late_helpers() {
    use ingot_diag::timings::Timings;
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let path = root.join("examples/linefreq");
    let mut options = pipeline::Options {
        roots: ingot_cfg::instances::Roots::Build,
        ..Default::default()
    };
    let mut timings = Timings::new(true);
    let mut lazy = pipeline::analyze_path_timed(&path, &options, &mut timings).unwrap();
    assert!(lazy.accepted());
    let counts = timings.std_bodies().unwrap();
    assert!(0 < counts.lowered && counts.lowered < counts.typed);
    let front = lazy.front_end.as_ref().unwrap();
    let sema = &front.resolved.sema;
    let rt = sema.module_paths["std.sys.rt"];
    let key = ingot_cfg::CfgKey {
        owner: sema.module(rt).values["format_bytes"],
        body: ingot_cfg::BodyKey::Item,
    };
    assert!(lazy.library.get(key).is_none());
    let ir = emit(&mut lazy);
    assert!(lazy.library.get(key).is_some());
    assert!(ir.contains("std.sys.rt.format_bytes"));

    // A semantically inert manifest edit takes the eager path. Compare
    // exact output after instance discovery, check removal and IR generation.
    let manifest = ingot_driver::loader::std_root().unwrap().join("ingot.toml");
    options.load.overlays.insert(
        &manifest,
        std::fs::read_to_string(&manifest).unwrap() + "\n",
    );
    let mut timings = Timings::new(true);
    let mut eager = pipeline::analyze_path_timed(&path, &options, &mut timings).unwrap();
    assert!(eager.accepted());
    let counts = timings.std_bodies().unwrap();
    assert_eq!(counts.typed, counts.removal);
    assert!(eager.library.get(key).is_some());
    assert!(ir == emit(&mut eager));
}

/// The IR of one of `tests/ir/*.ingot`.
fn ir_of(name: &str) -> String {
    ir_at(&dir().join(name))
}

fn ir_at(path: &Path) -> String {
    ir_for(path, pipeline::Options::default().target)
}

fn ir_for(path: &Path, target: String) -> String {
    let options = pipeline::Options {
        target,
        roots: ingot_cfg::instances::Roots::Build,
        ..pipeline::Options::default()
    };
    let mut analysis = pipeline::analyze_path_with(path, &options).expect("analyze");
    assert!(
        analysis.diagnostics.is_empty(),
        "{:?}",
        analysis.diagnostics
    );
    emit(&mut analysis)
}

fn emit(analysis: &mut pipeline::Analysis) -> String {
    let front = analysis.front_end.as_mut().expect("front end");
    ingot_codegen::emit(Program {
        sources: &analysis.sources,
        sema: &front.resolved.sema,
        decls: &mut front.declarations,
        cfgs: &analysis.removed_cfgs,
        packages: &front.resolved.packages,
        library: &mut analysis.library,
        instances: &analysis.instances,
        checked: front.checked,
        checked_packages: &front.checked_packages,
        target: &analysis.target,
        test_build: false,
    })
    .expect("emit IR")
}

/// Check the final operand or alignment independently of a trailing location.
fn instruction(line: &str) -> &str {
    line.split_once(", !dbg !").map_or(line, |(op, _)| op)
}

/// Match a symbol's final name components, including a whole qualified
/// name after the length prefix when the short name would be ambiguous.
fn function_of<'a>(ir: &'a str, name: &str) -> &'a str {
    let suffix = format!(".{name}\"");
    let qualified = format!(":{name}\"");
    let start = ir
        .lines()
        .position(|l| l.starts_with("define") && (l.contains(&suffix) || l.contains(&qualified)))
        .unwrap_or_else(|| panic!("no function `{name}` in the IR"));
    let from: usize = ir.lines().take(start).map(|l| l.len() + 1).sum();
    let len = ir[from..].find("\n}\n").expect("an unterminated function");
    &ir[from..from + len]
}

#[test]
fn only_small_transitively_nonparking_direct_spawns_reach_the_service() {
    let ir = ir_of("spawn_workers.ingot");
    let numeric = function_of(&ir, "numeric");
    assert_eq!(numeric.matches("; spawn: pool-eligible").count(), 4);
    assert_eq!(numeric.matches(".task_spawn_pool\"(").count(), 4);
    assert!(function_of(&ir, "twice").contains(".pool_trap\"("));
    let fallback = function_of(&ir, "fallback");
    let reasons = [
        "recursion",
        "unsupported_data",
        "indirect",
        "unsafe_or_foreign",
        "yield_or_park",
        "budget",
        "abi",
    ];
    assert_eq!(
        fallback.matches("; spawn: cooperative").count(),
        reasons.len()
    );
    for reason in reasons {
        assert!(
            fallback.contains(&format!(
                "; spawn: cooperative reason={reason} polls_cancellation=false"
            )),
            "{reason}"
        );
    }
    assert!(!fallback.contains(".task_spawn_pool\"("));

    let polling = function_of(&ir, "polling");
    assert_eq!(
        polling
            .matches("; spawn: pool-eligible reason=polling polls_cancellation=true")
            .count(),
        3
    );
    assert!(polling.contains("; spawn: cooperative reason=yield_or_park polls_cancellation=true"));
    assert_eq!(polling.matches(".task_spawn_pool\"(").count(), 3);

    // Scheduler-only binaries need no thread or queue startup.
    let driver = Path::new(env!("CARGO_MANIFEST_DIR"));
    let ordinary = ir_at(&driver.join("../../conformance/concurrency/channel_deadlock.ingot"));
    assert!(!ordinary.contains("@pthread_create("));
    assert!(!ordinary.contains(".task_spawn_pool\"("));

    // A realistic multi-helper codec keeps I/O on the dispatcher.
    let pipeline = ir_at(&driver.join("../../examples/ipack"));
    let transform = function_of(&pipeline, "pipeline.transform");
    assert_eq!(transform.matches(".task_spawn_pool\"(").count(), 2);
    assert_eq!(
        function_of(&pipeline, "pipeline.run")
            .matches(".task_spawn\"(")
            .count(),
        1
    );
}

#[test]
fn large_channel_payloads_use_bulk_transfers_through_poll_and_result() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../conformance/concurrency/channel_large.ingot");
    let ir = ir_at(&source);
    // A word-by-word copy here created thousands of temporaries and
    // exhausted a 1 MiB worker stack in the fast pipeline.
    let send = function_of(&ir, "transmit");
    for op in ["@llvm.memmove", "@llvm.memset"] {
        assert!(
            send.lines()
                .any(|line| line.contains(op) && line.contains("i64 8193,"))
        );
    }
    let array = ir
        .lines()
        .find_map(|line| line.strip_suffix(" = type [8193 x i8]"))
        .expect("byte array type");
    let array_load = format!("load {array},");
    for body in ir.split("\ndefine ").skip(1) {
        let function = body.split_once("\n}").unwrap().0;
        let words = function.matches("load i64, ptr ").count();
        assert!(
            words < 8193 / 8,
            "expanded a full block into {words} word loads in {}",
            function.lines().next().unwrap()
        );
        assert!(!function.contains(&array_load));
    }
}

#[test]
fn seq_dispatch_checks_coverage_outside_the_kernel() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/kernels/seq.ingot");
    let ir = ir_at(&source);
    let apply = function_of(&ir, "apply");
    assert!(!apply.contains("std.sys.rt.trap"), "{apply}");
    assert!(apply.contains("llvm.sadd.sat.i32"), "{apply}");
    // The generic caller is specialized for std.exec.Seq. One domain
    // check and two length checks protect the entire loop.
    let run = ir
        .split("\n}\n")
        .find(|f| {
            f.lines()
                .any(|l| l.starts_with("define ") && l.contains("seq.run"))
        })
        .expect("sequential dispatch loop");
    let (entry, loop_body) = run.split_once("phi i64").expect("induction variable");
    assert_eq!(entry.matches("label %trap").count(), 3, "{run}");
    assert!(!loop_body.contains("label %trap"), "{run}");
    assert!(loop_body.contains("seq.apply\"("), "{run}");
}

// Check the two alternatives separately. Finding vector math somewhere
// in the loop would also pass with masked gathers on every iteration.
fn check_batch_memory(body: &str, element: &str, loads: usize) {
    let (_, paths) = body.split_once("\nsimd.full").expect("full SIMD batch");
    let (full, masked) = paths.split_once("\nsimd.masked").expect("masked fallback");
    let load = format!("load <4 x {element}>,");
    let store = format!("store <4 x {element}>");
    assert_eq!(full.matches(&load).count(), loads, "{full}");
    assert_eq!(full.matches(&store).count(), 1, "{full}");
    for line in full
        .lines()
        .filter(|l| l.contains(&load) || l.contains(&store))
    {
        assert!(
            instruction(line).ends_with("align 1") || instruction(line).ends_with("align 4"),
            "{line}"
        );
    }
    assert!(!full.contains("@llvm.masked."), "{full}");
    assert!(masked.contains("@llvm.masked.load."), "{masked}");
    assert!(masked.contains("@llvm.masked.store."), "{masked}");
}

#[test]
fn map_reduce_checks_both_callbacks_at_each_call_site() {
    let ir = ir_of("map_reduce.ingot");
    let mixed = function_of(&ir, "mixed");
    let choices: Vec<_> = mixed
        .lines()
        .filter_map(|line| line.trim().strip_prefix("; map_reduce: "))
        .collect();
    assert_eq!(
        choices,
        ["pool-eligible", "inline", "inline", "inline"],
        "{mixed}"
    );
    assert_eq!(
        mixed.matches("std.sys.rt.pool_map_reduce").count(),
        1,
        "{mixed}"
    );
    assert_eq!(mixed.matches("std.par.map_reduce").count(), 3, "{mixed}");
    for name in [
        "custom",
        "captured",
        "oversized",
        "recursive",
        "observes_cancel",
    ] {
        let body = function_of(&ir, name);
        assert!(body.contains("; map_reduce: inline"), "{body}");
        assert!(!body.contains("; map_reduce: pool-eligible"), "{body}");
        assert!(!body.contains("std.sys.rt.pool_map_reduce"), "{body}");
    }
    assert!(function_of(&ir, "read").contains(".pool_trap\"("));
    assert!(function_of(&ir, "add").contains(".pool_trap\"("));
}

#[test]
fn iwc_both_parallel_paths_share_the_pool() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/iwc");
    let ir = ir_at(&source);
    assert!(function_of(&ir, "chunked").contains("std.sys.rt.pool_map_reduce"));
    assert!(function_of(&ir, "partitioned").contains(".par_for_pool\"("));
}

#[test]
fn nbody_step_uses_ordinary_pool_chunks() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/nbody");
    let ir = ir_at(&source);
    let step = function_of(&ir, "step");
    assert!(step.contains(".par_for_pool\"("));
    assert!(!step.contains(".par_for_range\"("));
    let update = function_of(&ir, "nbody.update");
    assert!(update.contains("@llvm.sqrt.f64"));
    assert!(update.contains(".pool_trap\"("));
}

#[test]
fn par_for_checks_the_transitive_body_before_selecting_workers() {
    let ir = ir_at(&dir().join("par_for.ingot"));
    // Even a callee emitted before the loop can trap on a pool thread.
    assert!(function_of(&ir, "inc").contains(".pool_trap\"("));
    for name in ["numeric", "stepped", "split"] {
        let body = function_of(&ir, name);
        assert!(body.contains("; par_for: pool-eligible"), "{name}");
        assert!(body.contains(".par_for_pool\"("), "{name}");
    }
    for name in [
        "via_pointer",
        "recursive",
        "suspends",
        "observes_cancel",
        "foreign",
        "large_frame",
        "submits",
        "nested",
    ] {
        let body = function_of(&ir, name);
        assert!(body.contains("; par_for: inline"), "{name}");
        assert!(!body.contains("; par_for: pool-eligible"), "{name}");
        assert!(!body.contains(".par_for_pool\"("), "{name}");
        assert!(body.contains(".par_for_range\"("), "{name}");
    }
}

#[test]
fn parallel_dispatch_submits_a_simd_callback_to_the_kernel_pool() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/kernels/par.ingot");
    let ir = ir_at(&source);
    let chunk = function_of(&ir, "par_chunk");
    check_batch_memory(chunk, "i32", 4);
    assert!(chunk.contains("add <4 x i32>"));
    assert!(
        !chunk.contains(".stencil\"("),
        "scalar callback in parallel kernel"
    );
    assert!(
        ir.lines()
            .any(|line| line.contains("call void") && line.contains(".kernel_chunks\"("))
    );
    assert!(ir.contains("@pthread_create("));
}

#[test]
fn simd_kernels_widen_record_components_and_preserve_field_masks() {
    let source =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/kernels/simd_structs.ingot");
    let ir = ir_at(&source);
    let simd = dispatch_instance(&ir, "simd_structs.verify", "std.exec.Simd");
    for body in [simd, function_of(&ir, "adjust.par_chunk")] {
        // The nested i64 selects W = 2, even for the tag and i32x4 fields.
        for op in [
            "icmp eq <2 x i8>",
            "add <2 x i32>",
            "sub <2 x i64>",
            "@llvm.masked.gather.v2i64",
            "@llvm.masked.scatter.v2i8",
            "@llvm.masked.scatter.v2i32",
        ] {
            assert!(body.contains(op), "missing {op}");
        }
        assert!(!body.contains(".adjust\"("), "scalar kernel in a batch");
    }
}

#[test]
fn simd_parallel_reductions_share_one_area_for_the_largest_result() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../conformance/kernels/par_vector_reduce.ingot");
    let ir = ir_at(&source);
    let caller = function_of(&ir, "check");
    assert_eq!(caller.matches("%par.partials = alloca").count(), 1);
    assert!(caller.contains("%par.partials = alloca [1024 x i256], align 32"));
    let wide = function_of(&ir, "sum.par_chunk");
    assert!(wide.contains("add <2 x i64>") && wide.contains("store <4 x i64>"));
    let flags = function_of(&ir, "common.par_chunk");
    assert!(flags.contains("and <2 x i1>") && flags.contains("store <2 x i8>"));
}

#[test]
fn simd_dispatch_emits_vector_arithmetic_and_both_memory_paths() {
    let source =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/kernels/saxpy.ingot");
    let ir = ir_at(&source);
    let main = function_of(&ir, "main");
    check_batch_memory(main, "float", 2);
    for op in ["fmul <4 x float>", "fadd <4 x float>"] {
        assert!(main.contains(op), "missing SAXPY operation: {op}");
    }
    assert!(!main.contains(".saxpy\"("), "called the scalar kernel");
}

#[test]
fn simd_loop_helpers_use_their_own_exit_structure() {
    let kernels = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/kernels");
    let common = ir_at(&kernels.join("simd_loop_exit.ingot"));
    for callback in ["mix.par_chunk", "selected.par_chunk", "wide.par_chunk"] {
        let body = function_of(&common, callback);
        assert!(body.contains("\nsimd.loop"));
        assert!(!body.contains("\nsimd.sweep"));
    }
    // Only x splits. Both the conditional update of y and the two
    // writes to z must retain a single masked recurrence each.
    let wide = function_of(&common, "wide.par_chunk");
    let phis = loop_phis(wide, "<2 x double>");
    assert_eq!(phis.len(), 4);
    for (name, update) in phis {
        if wide.contains(&format!("fmul <2 x double> {name},")) {
            assert!(wide.contains(&format!("{update} = fadd <2 x double>")));
        } else {
            assert!(wide.contains(&format!("{update} = select <2 x i1>")));
        }
    }

    // The kernel and its helper both have early returns inside their loops.
    let multiple = ir_at(&kernels.join("simd_loops.ingot"));
    let main = function_of(&multiple, "main");
    assert!(main.contains("\nsimd.sweep"));
    assert!(!main.contains("\nsimd.loop"));
}

// (header name, back-edge input), independent of temporary numbering.
fn loop_phis<'a>(body: &'a str, ty: &str) -> Vec<(&'a str, &'a str)> {
    let prefix = format!(" = phi {ty} [ ");
    body.lines()
        .filter_map(|line| line.trim().split_once(&prefix))
        .map(|(name, arms)| {
            let (_, back) = arms.split_once("], [ ").unwrap();
            (name, back.split_once(',').unwrap().0)
        })
        .collect()
}

fn dispatch_instance<'a>(ir: &'a str, wrapper: &str, executor: &str) -> &'a str {
    ir.split("\n}\n")
        .find(|body| {
            body.lines().any(|line| {
                line.starts_with("define ") && line.contains(wrapper) && line.contains(executor)
            })
        })
        .unwrap_or_else(|| panic!("missing {wrapper} for {executor}"))
}

#[test]
fn mandel_simd_loops_only_repeat_the_escape_recurrence() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/mandel");
    let ir = ir_at(&source);
    let simd = dispatch_instance(&ir, "mandel.dispatch_escape", "std.exec.Simd");
    for body in [simd, function_of(&ir, "escape.par_chunk")] {
        let (setup, rest) = body.split_once("\nsimd.loop").expect("isolated loop");
        let (hot, finish) = rest.split_once("\nsimd.done").expect("common exit");
        assert!(setup.contains("sdiv <4 x i32>"));
        assert!(setup.contains("srem <4 x i32>"));
        // The guard takes the unblended increment. The final output
        // takes the count that preserved each lane on its exit.
        assert_eq!(hot.matches(" = phi ").count(), 5, "{hot}");
        let phis = loop_phis(hot, "<4 x i32>");
        assert_eq!(phis.len(), 2);
        for (name, update) in phis {
            if hot.contains(&format!("icmp slt <4 x i32> {name},")) {
                assert!(hot.contains(&format!("{update} = add <4 x i32> {name},")));
            } else {
                assert!(hot.contains(&format!("{update} = select <4 x i1>")));
                assert!(finish.contains(&format!(".store.v4i32.p0(<4 x i32> {update},")));
            }
        }
        assert!(hot.contains("fmul <4 x float>"));
        assert!(hot.contains("@llvm.vector.reduce.or.v4i1"));
        for op in ["sdiv", "srem", "store", "sitofp"] {
            assert!(!hot.contains(op), "repeated {op} in {hot}");
        }
        assert!(finish.contains("@llvm.masked.store.v4i32"));
    }
}

#[test]
fn simd_contiguous_neighbors_only_gather_at_the_edges() {
    let source =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/kernels/simd_masks.ingot");
    let ir = ir_at(&source);
    let compare = function_of(&ir, "compare");
    // at_clamped(i - 1), at_or(i + 2, ...) and the current output.
    check_batch_memory(compare, "i32", 3);
    assert_eq!(compare.matches("@llvm.masked.gather.v4i32").count(), 2);
}

#[test]
fn pgmblur_dispatch_specializes_each_pass_for_both_executors() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/pgmblur");
    let ir = ir_at(&source);
    for (kernel, operation) in [
        ("horizontal", "@llvm.masked.gather.v4i32"),
        ("vertical", "lshr <4 x i32>"),
    ] {
        let wrapper = format!("pgmblur.dispatch_{kernel}");
        let instance = |executor: &str| dispatch_instance(&ir, &wrapper, executor);
        let scalar_call = format!("pgmblur.{kernel}\"(");
        let seq = instance("std.exec.Seq");
        assert!(
            seq.contains(&scalar_call),
            "missing sequential {kernel} call"
        );
        let simd = instance("std.exec.Simd");
        check_batch_memory(simd, "i32", 3);
        assert!(!simd.contains(&scalar_call), "scalar call in SIMD {kernel}");
        for op in [
            operation,
            "mul <4 x i32>",
            "add <4 x i32>",
            "call void @llvm.masked.store.v4i32",
        ] {
            assert!(simd.contains(op), "missing {op} in SIMD {kernel}");
        }
    }
}

#[test]
fn simd_loads_use_vector_ir_without_assuming_vector_alignment() {
    let source =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/simd/vector_values.ingot");
    let ir = ir_at(&source);
    let block = function_of(&ir, "block");
    assert!(block.contains("ret <4 x float>"), "{block}");
    assert_eq!(block.matches("std.sys.rt.trap").count(), 1, "{block}");
    assert!(
        block.lines().any(|line| line.contains("load <4 x float>,")
            && (instruction(line).ends_with("align 1") || instruction(line).ends_with("align 4"))),
        "{block}"
    );
    let compare = function_of(&ir, "compare");
    assert!(compare.contains("fcmp olt <4 x float>"), "{compare}");
    let rails = function_of(&ir, "rail_hits");
    assert!(rails.contains("load <8 x i16>,"), "{rails}");
    assert!(rails.contains("icmp eq <8 x i16>"), "{rails}");
}

#[test]
fn simd_memory_checks_precede_unaligned_writes() {
    let simd = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/simd");
    let ir = ir_at(&simd.join("store.ingot"));
    let stores = function_of(&ir, "round_trip");
    // A checked store and a tail, plus an unchecked load and store.
    assert_eq!(stores.matches("std.sys.rt.trap").count(), 2, "{stores}");
    assert_eq!(
        stores
            .lines()
            .filter(
                |line| line.contains("store <4 x float>") && instruction(line).ends_with("align 1")
            )
            .count(),
        2,
        "{stores}"
    );
    assert!(stores.contains("@llvm.masked.store.v4f32.p0"), "{stores}");
    assert!(function_of(&ir, "tails").contains("@llvm.masked.store.v64i8.p0"));

    let ir = ir_at(&simd.join("gather_scatter.ingot"));
    let gather = function_of(&ir, "gather");
    assert_eq!(gather.matches("std.sys.rt.trap").count(), 1, "{gather}");
    assert!(
        gather.contains("@llvm.masked.gather.v4f32.v4p0"),
        "{gather}"
    );
    let scatter = function_of(&ir, "scatter");
    let (before, _) = scatter
        .split_once("@llvm.masked.scatter.v4f32.v4p0")
        .expect("scatter");
    assert_eq!(before.matches("br i1 ").count(), 2, "{scatter}");
    assert_eq!(scatter.matches("std.sys.rt.trap").count(), 2, "{scatter}");
}

#[test]
fn simd_lane_operations_keep_vector_values_in_ir() {
    let simd = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/simd");
    let ir = ir_at(&simd.join("lanes.ingot"));
    let pick = function_of(&ir, "pick");
    assert!(pick.contains("select <8 x i1>"), "{pick}");
    assert!(!pick.contains("br i1 "), "{pick}");
    // Lane expressions call last(8) and next(2) at compile time.
    assert!(ir.lines().any(
        |line| line.contains("insertelement <8 x i16>") && instruction(line).ends_with("i64 7")
    ));
    assert!(!ir.contains(".last\"("));

    let ir = ir_at(&simd.join("shuffle.ingot"));
    let one = function_of(&ir, "one");
    let two = function_of(&ir, "two");
    assert!(!ir.contains(".next\"("));
    assert!(
        one.contains("shufflevector <4 x float>") && one.contains("ret <8 x float>"),
        "{one}"
    );
    assert!(
        two.contains("shufflevector <4 x float>") && two.contains("ret <4 x float>"),
        "{two}"
    );
    assert!(!one.contains("std.sys.rt.trap") && !two.contains("std.sys.rt.trap"));
}

#[test]
fn simd_fallback_divides_by_a_safe_divisor_in_every_lane() {
    let source =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/simd/integer_math.ingot");
    let ir = ir_at(&source);
    for (name, sign, n, bits) in [("check", "s", 4, 32), ("unsigned", "u", 2, 64)] {
        let body = function_of(&ir, name);
        for op in ["div", "rem"] {
            let inst = format!(" = {sign}{op} <{n} x i{bits}> ");
            let mut operations = body.lines().filter(|l| l.contains(&inst)).peekable();
            assert!(operations.peek().is_some(), "no {inst} in {name}");
            for line in operations {
                // Selecting a fallback after dividing cannot protect the division.
                let (_, divisor) = instruction(line).rsplit_once(", ").unwrap();
                let guard = format!("{divisor} = select <{n} x i1> ");
                let one = format!(", <{n} x i{bits}> splat (i{bits} 1),");
                assert!(
                    body.lines()
                        .any(|l| l.trim_start().starts_with(&guard) && l.contains(&one)),
                    "unguarded {line}"
                );
            }
        }
    }
}

#[test]
fn simd_lookup_handles_all_table_widths_without_memory_indexing() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../conformance/simd/lookup.ingot");
    let ir = ir_at(&source);
    for (name, registers, batches) in [
        ("bytes", 1, 1),
        ("longer", 1, 4),
        ("paired", 2, 2),
        ("wider", 4, 1),
    ] {
        let body = function_of(&ir, name);
        let builtin = format!("@llvm.aarch64.neon.tbl{registers}.");
        assert_eq!(body.matches(&builtin).count(), batches, "{body}");
        assert!(
            !body.contains("extractelement") && !body.contains("br i1 "),
            "{body}"
        );
    }
}

#[test]
fn simd_conversions_saturate_before_out_of_range_values_can_escape() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../conformance/simd/vector_conversions.ingot");
    let ir = ir_at(&source);
    let floats = function_of(&ir, "floats");
    for op in [
        "llvm.fptosi.sat.v4i32.v4f64",
        "llvm.fptoui.sat.v4i64.v4f64",
        "llvm.fptosi.sat.v4i64.v4f64",
    ] {
        assert!(floats.contains(op), "missing {op} in {floats}");
    }
    let nearest = function_of(&ir, "nearest");
    for op in [
        "sitofp <4 x i64>",
        "uitofp <4 x i64>",
        "fptrunc <4 x double>",
    ] {
        assert!(nearest.contains(op), "missing {op} in {nearest}");
    }
}

#[test]
fn pcmstat_widens_before_vector_multiplication_and_accumulation() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/pcmstat_stream");
    let ir = ir_at(&source);
    for op in [
        "load <16 x i8>,",
        "call <16 x i8> @llvm.masked.load.",
        "sext <8 x i16>",
        "mul <8 x i32>",
        "sext <8 x i32>",
        "add <8 x i64>",
        "call i64 @llvm.vector.reduce.add.v8i64",
    ] {
        assert!(ir.contains(op), "missing PCM vector operation: {op}");
    }
}

#[test]
fn large_byte_array_zeroes_lower_to_a_single_memset_per_assignment() {
    let ir = ir_of("byte_zero.ingot");
    for name in ["main", "clear"] {
        let body = function_of(&ir, name);
        let mut calls = body
            .lines()
            .filter(|line| line.contains("call void @llvm.memset."));
        let call = calls.next().expect("one memset");
        assert!(
            instruction(call).ends_with(", i8 0, i64 65537, i1 false)"),
            "{call}"
        );
        assert!(calls.next().is_none(), "{body}");
    }
}

#[test]
fn large_indirect_arguments_stay_in_memory_through_generic_calls() {
    let ir = ir_of("byte_zero.ingot");
    let boxed = function_of(&ir, "boxed");
    assert!(boxed.contains("call void @llvm.memset."), "{boxed}");
    assert!(boxed.contains("call void @llvm.memmove."), "{boxed}");
    // Follow the type of the caller's cleared argument through Box.init
    // and write_value. A single full-width load/store anywhere on this
    // path can blow the native stack in the fast pipeline.
    let ty = ir
        .lines()
        .find_map(|line| line.strip_suffix(" = type [49152 x i8]"))
        .unwrap();
    let buffers = ir
        .lines()
        .find_map(|line| {
            let (name, fields) = line.split_once(" = type { ")?;
            fields.starts_with(&format!("{ty}, ")).then_some(name)
        })
        .unwrap();
    assert!(!ir.contains(&format!("load {buffers},")));
    assert!(!ir.contains(&format!("store {buffers} ")));
}

#[test]
fn scalar_temporaries_preserve_debug_storage_checks_and_snapshots() {
    let source = dir().join("temporaries.ingot");
    let ir = ir_at(&source);
    let checked = function_of(&ir, "checked");
    // Just the two source parameters and the named sum, even though the
    // checked arithmetic needs several snapshots across guard branches.
    assert_eq!(checked.matches("alloca i64").count(), 3, "{checked}");
    assert_eq!(checked.matches("#dbg_declare(").count(), 3, "{checked}");
    assert_eq!(
        checked.matches(".with.overflow.i64").count(),
        3,
        "{checked}"
    );
    assert_eq!(checked.matches("std.sys.rt.trap").count(), 3, "{checked}");
    let snapshot = function_of(&ir, "snapshot");
    assert!(snapshot.contains("std.sys.rt.trap"), "{snapshot}");
    build_and_run(&source, "scalar-temporaries");
}

#[test]
fn abi_scratch_is_cleared_at_its_full_width() {
    let ir = ir_of("temporaries.ingot");
    for name in ["main", "checked_byte", "maybe_byte"] {
        let body = function_of(&ir, name);
        for bytes in [8, 16] {
            let allocation = format!(" = alloca [{bytes} x i8],");
            let stores = body
                .lines()
                .filter_map(|line| {
                    let (slot, _) = line.split_once(&allocation)?;
                    Some(format!(
                        "store i{} 0, ptr {}, align 1",
                        bytes * 8,
                        slot.trim()
                    ))
                })
                .collect::<Vec<_>>();
            assert!(!stores.is_empty(), "{name}: {bytes}");
            for store in stores {
                assert!(
                    body.lines().any(|l| instruction(l).trim() == store),
                    "{name}: {store}"
                );
            }
        }
    }
}

#[test]
fn bulk_returns_stay_in_memory_across_calls_and_spawn() {
    let source = dir().join("bulk_return.ingot");
    let check = |ir: &str| {
        let make = function_of(ir, "make");
        assert!(make.starts_with("define internal void "), "{make}");
        assert!(
            make.contains("ptr sret(") && make.contains("align 64 %res"),
            "{make}"
        );
        assert!(make.contains("@llvm.memmove.p0.p0.i64(ptr %res,"), "{make}");
        assert!(function_of(ir, "empty").contains("@llvm.memset.p0.i64(ptr %res,"));
        assert!(function_of(ir, "named").contains("@llvm.memmove.p0.p0.i64(ptr %res, ptr @const."));
        assert!(!function_of(ir, "small").contains("sret("));
        let reader = ir
            .lines()
            .find(|line| {
                line.starts_with("define ")
                    && line.contains("std.io.LineReader")
                    && line.contains("]].init")
            })
            .expect("LineReader.init");
        for line in [reader, make.lines().next().unwrap()] {
            // Large aggregate SSA transfers caused enormous register spills
            // at -O0 and explosive SROA and debug tracking after inlining at -O2.
            let ty = line
                .split_once("sret(")
                .unwrap()
                .1
                .split_once(')')
                .unwrap()
                .0;
            for op in ["load", "store", "call", "ret"] {
                assert!(
                    !ir.contains(&format!("{op} {ty},")) && !ir.contains(&format!("{op} {ty} ")),
                    "{op} {ty}"
                );
            }
        }
        assert!(ir.contains("call void %fp(ptr sret("));
    };
    check(&ir_at(&source));
    if cfg!(target_os = "macos") {
        check(&ir_for(&source, "x86_64-linux-baseline".into()));
    }
    build_and_run(&source, "bulk-return");
}

fn build_and_run(source: &Path, name: &str) {
    use std::{fs, process::Command};
    let tmp = std::env::temp_dir().join(format!("ingot-{name}-{}", std::process::id()));
    fs::create_dir_all(&tmp).unwrap();
    let exe = tmp.join("probe");
    for fast in [true, false] {
        let mut build = Command::new(env!("CARGO_BIN_EXE_ingot"));
        build.arg("build");
        if fast {
            build.arg("--fast");
        }
        let out = build.arg(source).arg("-o").arg(&exe).output().unwrap();
        assert!(out.status.success(), "fast={fast}: {out:?}");
        let run = Command::new(&exe).output().unwrap();
        assert!(run.status.success(), "fast={fast}: {run:?}");
    }
    fs::remove_dir_all(tmp).unwrap();
}

#[test]
fn generic_returns_use_the_instantiated_optional_abi() {
    let ir = ir_of("generic_optional.ingot");
    let defs: Vec<_> = ir
        .lines()
        .filter(|l| l.starts_with("define") && l.contains("generic_optional.pass"))
        .collect();
    assert_eq!(defs.len(), 2, "{defs:?}");
    assert!(defs.iter().any(|l| l.contains("{ i8, i64 } @")), "{defs:?}");
    assert!(
        defs.iter()
            .any(|l| l.contains(" i8 @") && l.contains("ptr %res")),
        "{defs:?}"
    );
}

#[test]
fn only_a_break_reaches_the_end_of_an_unconditional_loop() {
    // An extra return without a value or result payload would fail IR emission.
    let ir = ir_of("terminal_loop.ingot");
    for name in ["plain", "labeled"] {
        let body = function_of(&ir, name);
        assert_eq!(body.matches("ret i64").count(), 1, "{body}");
    }
    let body = function_of(&ir, "fallible");
    assert_eq!(body.matches("ret ").count(), 2, "{body}");
}

#[test]
fn match_else_lowers_even_without_other_patterns() {
    let ir = ir_of("match_else.ingot");
    for (name, value) in [("statement", 17), ("expression", 19), ("only", 23)] {
        let body = function_of(&ir, name);
        assert!(body.contains(&format!("i64 {value}")), "{body}");
    }
}

#[test]
fn replace_checks_the_slot_and_invalidates_the_old_known_variant() {
    let ir = ir_of("replace.ingot");
    let indexed = function_of(&ir, "indexed");
    assert!(indexed.contains("std.sys.rt.trap"), "{indexed}");
    let order = function_of(&ir, "replaced_order");
    assert!(order.contains("acquire"), "{order}");
}

/// Pipeline section 7: an atomic builtin is one instruction with the given order, and
/// an order that is not known becomes a branch over its values, one instruction each.
#[test]
fn a_known_atomic_order_is_one_instruction_and_any_other_is_a_switch() {
    let ir = ir_of("atomic.ingot");

    let known = function_of(&ir, "load_relaxed");
    assert_eq!(known.matches("load atomic i64").count(), 1, "{known}");
    assert!(known.contains(" monotonic, align 8"), "{known}");
    assert!(
        !known.contains("switch") && !known.contains("phi"),
        "{known}"
    );

    let unknown = function_of(&ir, "add_any");
    assert_eq!(unknown.matches("switch").count(), 1, "{unknown}");
    assert_eq!(unknown.matches("atomicrmw add").count(), 5, "{unknown}");
    for order in ["monotonic", "acquire", "release", "acq_rel", "seq_cst"] {
        let arm = format!(", i64 1 {order}, align 8");
        assert_eq!(unknown.matches(&arm).count(), 1, "{order}: {unknown}");
    }

    // Both orders unknown: a switch on the success order, and in each arm one on the
    // failure order, so every pair gets its own instruction and none is adjusted.
    let both = function_of(&ir, "exchange_any");
    assert_eq!(both.matches("switch").count(), 1 + 5 + 1, "{both}");
    assert_eq!(both.matches("cmpxchg ptr").count(), 5 * 3, "{both}");
    assert!(both.contains(", i64 1, i64 2 monotonic seq_cst, align 8"));
}

/// A static that holds a `Cell` is written through `&`, so its global is not `constant`;
/// any other static keeps being one.
#[test]
fn a_static_with_interior_mutability_is_a_writable_global() {
    let ir = ir_of("atomic.ingot");
    // The runtime also has a one-byte reporting guard. Identify this
    // fixture's Atomic[i64] and [2]i64 by their storage, not global IDs.
    let globals: Vec<&str> = ir
        .lines()
        .filter(|l| {
            l.starts_with("@static.") && (l.contains("[8 x i8]") || l.contains("[16 x i8]"))
        })
        .collect();
    assert_eq!(globals.len(), 2, "{globals:?}");
    let writable: Vec<&&str> = globals
        .iter()
        .filter(|l| l.contains(" private global "))
        .collect();
    let fixed: Vec<&&str> = globals
        .iter()
        .filter(|l| l.contains(" private constant "))
        .collect();
    assert_eq!((writable.len(), fixed.len()), (1, 1), "{globals:?}");
    assert!(
        writable[0].contains("[8 x i8]") && writable[0].contains("align 8"),
        "{writable:?}"
    );
    assert!(fixed[0].contains("[16 x i8]"), "{fixed:?}");
    assert!(!writable[0].contains("unnamed_addr"), "{writable:?}");
}

#[test]
fn variadic_calls_name_the_fixed_prefix_even_when_either_half_is_empty() {
    let ir = ir_of("variadic.ingot");
    assert!(ir.contains("declare i32 @probe(i32, ...)"));
    assert!(ir.contains("declare void @tail(...)"));
    let calls = ir
        .lines()
        .filter(|l| l.contains("call i32 (i32, ...) @probe("))
        .map(instruction)
        .collect::<Vec<_>>();
    assert_eq!(calls.len(), 2, "{calls:?}");
    assert!(!calls[0].split("@probe(").nth(1).unwrap().contains(','));
    assert!(
        calls[1].contains(", i32 ")
            && calls[1].contains(", double ")
            && calls[1].contains(", ptr ")
    );
    assert!(ir.contains("call void (...) @tail(i64 "));
}

#[test]
fn byte_slice_comparisons_use_guarded_memcmp_including_nested_keys() {
    let ir = ir_of("byte_comparisons.ingot");
    assert_eq!(ir.matches("declare i32 @memcmp(ptr, ptr, i64)").count(), 1);
    // Both Eq and Ord compare one mutable slice and a pair of shared
    // slices (one in an optional). The i8 slice keeps its signed loop.
    let mut keys = 0;
    for body in ir.split("\n}\n") {
        let Some(header) = body.lines().find(|l| l.starts_with("define ")) else {
            continue;
        };
        let calls = body.matches("call i32 @memcmp(").count();
        if header.contains("[i8]") {
            assert_eq!(calls, 0, "{header}");
        }
        if calls == 0 {
            continue;
        }
        keys += 1;
        let expected = if header.contains("sm[u8]") { 1 } else { 2 };
        assert_eq!(calls, expected, "{header}");
        assert_eq!(body.matches("phi i32 [ 0,").count(), calls);
        assert_eq!(body.matches("label %bytes").count(), calls);
        assert!(body.contains("icmp ne i64"), "{body}");
        if header.contains(".Eq.eq") {
            assert!(body.contains("icmp eq i64") && body.contains("and i1"));
            assert!(!body.contains("call i32 @llvm.bswap"));
        } else {
            assert_eq!(body.matches("call i32 @llvm.bswap.i32").count(), 2 * calls);
            assert_eq!(body.matches("label %word").count(), calls);
            assert_eq!(
                body.lines()
                    .filter(|l| l.contains("icmp uge i64") && instruction(l).ends_with(", 4"))
                    .count(),
                calls
            );
            assert_eq!(
                body.lines()
                    .filter(|l| l.contains("load i32, ptr") && instruction(l).ends_with("align 1"))
                    .count(),
                2 * calls
            );
            for op in [
                "icmp ult i64",
                "icmp ugt i64",
                "icmp slt i32",
                "icmp sgt i32",
            ] {
                assert!(body.contains(op), "missing {op} in {header}");
            }
        }
    }
    assert_eq!(keys, 4);
}

#[test]
fn byte_slice_comparisons_leave_program_c_symbols_alone() {
    let exported = ir_of("export_bcmp.ingot");
    assert!(exported.contains("define i64 @bcmp()"));
    assert!(!exported.contains("declare i32 @memcmp"));
    assert!(!exported.contains("call i32 @memcmp"));
    let imported = ir_of("extern_memcmp.ingot");
    assert_eq!(imported.matches("declare i32 @memcmp").count(), 1);
    // Only the explicit extern call in main.
    assert_eq!(imported.matches("call i32 @memcmp").count(), 1);
    assert!(function_of(&imported, "main").contains("call i32 @memcmp"));
}

#[test]
fn c_abi_links_independent_callers_and_callees_in_both_directions() {
    use ingot_codegen::llvm;
    use ingot_sema::target::{Abi, HOST};
    use std::{fs, process::Command};

    // Keep the C compiler's view of these declarations independent of Ingot's.
    // In particular no inlining or LTO may hide a calling convention mismatch.
    let host = HOST.expect("supported native host");
    let ir = ir_for(&dir().join("c_abi.ingot"), host.name.into());
    let (tiny, mixed, switch) = match host.platform.abi {
        Abi::AppleArm64 => ("i64", "[2 x i64]", "sys/switch.s"),
        Abi::SystemVAMD64 => ("i24", "i64, i32", "sys/switch_linux.s"),
        Abi::MicrosoftX64 => panic!("no Windows C oracle yet"),
    };
    // The machine may happen to preserve high bits even if a required
    // extension is missing. Check the IR contract as well as the results.
    assert!(ir.contains(&format!(
        "declare i24 @c_tiny({tiny}, i8 signext, i16 zeroext, i1 zeroext)"
    )));
    assert!(ir.contains(&format!("define signext i8 @ig_code({tiny} ")));
    assert!(ir.contains("call signext i8 @c_check()"));
    assert!(ir.contains("declare void @c_empty(i32, i32)"));
    assert!(ir.contains(&format!("call void (ptr, {mixed}, ...) @c_var(ptr sret(")));
    let tmp = std::env::temp_dir().join(format!("ingot-c-abi-{}", std::process::id()));
    fs::create_dir_all(&tmp).unwrap();
    let ll = tmp.join("test.ll");
    fs::write(&ll, &ir).unwrap();
    let asm = ingot_driver::loader::std_root().unwrap().join(switch);
    let obj = tmp.join("oracle.o");
    let exe = tmp.join("test");
    let clang = llvm::find().expect("pinned clang");
    for fast in [true, false] {
        let compiled = Command::new(&clang)
            .arg(format!("--target={}", host.platform.triple))
            .arg(host.cpu_flag.clang_arg())
            .args(["-std=gnu11", "-Wall", "-Werror"])
            .arg(if fast { "-O0" } else { "-O2" })
            .arg("-c")
            .arg(dir().join("c_abi.c"))
            .arg("-o")
            .arg(&obj)
            .output()
            .unwrap();
        assert!(compiled.status.success(), "{compiled:?}");
        llvm::link(&ll, &exe, fast, host.name, &[asm.clone(), obj.clone()])
            .expect("link C and Ingot");
        let run = Command::new(&exe).output().unwrap();
        assert!(run.status.success(), "fast={fast}: {run:?}");
    }
    fs::remove_dir_all(tmp).unwrap();
}
