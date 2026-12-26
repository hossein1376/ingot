//! The language view of the shared target profiles (§24.3). All three
//! consumers (when, constant evaluation, and ordinary expressions) must
//! see the same selected field values.

pub use ingot_targets::*;

/// A shorthand such as `.baseline` is valid even when another CPU
/// profile is selected. Derive the set directly from the catalogue.
pub(crate) fn known_variant(name: &str, value: &str) -> bool {
    PROFILES
        .iter()
        .any(|p| matches!(field(p, name), Some(Field::Enum { variant, .. }) if variant == value))
}

pub(crate) enum Field {
    Int(i128),
    Bool(bool),
    Enum {
        field: &'static str,
        ty: &'static str,
        variant: &'static str,
    },
    Has,
}

pub(crate) fn field(target: &Target, name: &str) -> Option<Field> {
    Some(match name {
        "os" => Field::Enum {
            field: "os",
            ty: "TargetOs",
            variant: target.platform.os,
        },
        "arch" => Field::Enum {
            field: "arch",
            ty: "TargetArch",
            variant: target.platform.arch,
        },
        "cpu" => Field::Enum {
            field: "cpu",
            ty: "TargetCpu",
            variant: target.cpu,
        },
        "simd_bits" => Field::Int(target.simd_bits),
        "cache_line" => Field::Int(target.cache_line),
        "page_size" => Field::Int(i128::from(target.platform.page_size)),
        "hybrid_cores" => Field::Bool(target.hybrid_cores),
        "smt" => Field::Bool(target.smt),
        "gpu_unified" => Field::Bool(target.gpu_unified),
        "has" => Field::Has,
        _ => return None,
    })
}
