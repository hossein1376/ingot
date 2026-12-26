//! The target catalogue (§24). Host detection chooses a default, never the
//! features, layout or ABI of an explicitly selected target.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Abi {
    AppleArm64,
    SystemVAMD64,
    MicrosoftX64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Object {
    MachO,
    Elf,
    Coff,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Linker {
    Darwin,
    Gnu,
    Msvc,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DebugFormat {
    Dsym,
    Dwarf,
    Pdb,
}

/// Ingot's fixed §24.3/§25 layout, independent of the C data model.
/// In particular, the Windows ABI does not change Ingot's i64 lengths.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DataLayout {
    pub pointer_bytes: u64,
    pub pointer_align: u64,
    pub little_endian: bool,
}

pub const LAYOUT: DataLayout = DataLayout {
    pointer_bytes: 8,
    pointer_align: 8,
    little_endian: true,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Platform {
    pub os: &'static str,
    pub arch: &'static str,
    pub page_size: u64,
    pub layout: DataLayout,
    pub abi: Abi,
    pub object: Object,
    pub linker: Linker,
    pub debug: DebugFormat,
    pub triple: &'static str,
}

const MACOS: Platform = Platform {
    os: "macos",
    arch: "aarch64",
    page_size: 16384,
    layout: LAYOUT,
    abi: Abi::AppleArm64,
    object: Object::MachO,
    linker: Linker::Darwin,
    debug: DebugFormat::Dsym,
    triple: "arm64-apple-macosx14.0.0",
};

const LINUX: Platform = Platform {
    os: "linux",
    arch: "x86_64",
    page_size: 4096,
    layout: LAYOUT,
    abi: Abi::SystemVAMD64,
    object: Object::Elf,
    linker: Linker::Gnu,
    debug: DebugFormat::Dwarf,
    triple: "x86_64-unknown-linux-gnu",
};

const WINDOWS: Platform = Platform {
    os: "windows",
    arch: "x86_64",
    page_size: 4096,
    layout: LAYOUT,
    abi: Abi::MicrosoftX64,
    object: Object::Coff,
    linker: Linker::Msvc,
    debug: DebugFormat::Pdb,
    triple: "x86_64-pc-windows-msvc",
};

/// Clang uses different switches for architectural feature selection.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CpuFlag {
    Mcpu(&'static str),
    March(&'static str),
}

impl CpuFlag {
    pub fn clang_arg(self) -> String {
        match self {
            Self::Mcpu(name) => format!("-mcpu={name}"),
            Self::March(name) => format!("-march={name}"),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Target {
    pub name: &'static str,
    pub platform: &'static Platform,
    pub cpu: &'static str,
    pub cpu_flag: CpuFlag,
    pub features: &'static [&'static str],
    pub simd_bits: i128,
    pub cache_line: i128,
    pub hybrid_cores: bool,
    pub smt: bool,
    pub gpu_unified: bool,
}

/// The feature names of the M4 Pro: the rows of its column in section 24.1, in lower
/// case.
pub const M4_FEATURES: [&str; 10] = [
    "neon", "sme", "sme2", "lse", "crc32", "aes", "sha2", "sha3", "fp16", "dotprod",
];

/// The feature names of the 7800X3D, used for both Zen 4 targets: the rows of its
/// column in section 24.1, in lower case.
pub const ZEN4_FEATURES: [&str; 25] = [
    "sse2",
    "avx512f",
    "avx512cd",
    "avx512bw",
    "avx512dq",
    "avx512vl",
    "avx512ifma",
    "avx512vbmi",
    "avx512vbmi2",
    "avx512vnni",
    "avx512bitalg",
    "avx512vpopcntdq",
    "avx512bf16",
    "avx2",
    "fma3",
    "bmi1",
    "bmi2",
    "popcnt",
    "lzcnt",
    "movbe",
    "adx",
    "aesni",
    "vaes",
    "gfni",
    "sha",
];

const M4: Target = Target {
    name: "aarch64-macos-m4",
    platform: &MACOS,
    cpu: "m4",
    cpu_flag: CpuFlag::Mcpu("apple-m4"),
    features: &M4_FEATURES,
    simd_bits: 128,
    cache_line: 128,
    hybrid_cores: true,
    smt: false,
    gpu_unified: true,
};

const LINUX_ZEN4: Target = Target {
    name: "x86_64-linux-znver4",
    platform: &LINUX,
    cpu: "znver4",
    cpu_flag: CpuFlag::March("znver4"),
    features: &ZEN4_FEATURES,
    simd_bits: 512,
    cache_line: 64,
    hybrid_cores: false,
    smt: true,
    gpu_unified: false,
};

const WINDOWS_ZEN4: Target = Target {
    name: "x86_64-windows-znver4",
    platform: &WINDOWS,
    ..LINUX_ZEN4
};

const BASELINE: Target = Target {
    name: "x86_64-linux-baseline",
    platform: &LINUX,
    cpu: "baseline",
    cpu_flag: CpuFlag::March("x86-64"),
    features: &["sse2"],
    simd_bits: 128,
    cache_line: 64,
    hybrid_cores: false,
    smt: false,
    gpu_unified: false,
};

/// Target order is observable in reports and multi-target diagnostics.
pub const PROFILES: [Target; 4] = [M4, LINUX_ZEN4, WINDOWS_ZEN4, BASELINE];

pub const TARGETS: [&str; PROFILES.len()] = {
    let mut names = [""; PROFILES.len()];
    let mut i = 0;
    while i < names.len() {
        names[i] = PROFILES[i].name;
        i += 1;
    }
    names
};

/// Linux x86-64 makes no host CPU assumptions beyond the base ISA.
pub const HOST: Option<Target> = if cfg!(all(target_os = "macos", target_arch = "aarch64")) {
    Some(M4)
} else if cfg!(all(target_os = "linux", target_arch = "x86_64")) {
    Some(BASELINE)
} else if cfg!(all(target_os = "windows", target_arch = "x86_64")) {
    Some(WINDOWS_ZEN4)
} else {
    None
};

pub const DEFAULT_TARGET: &str = Target::default_target().name;

impl Target {
    pub fn by_name(name: &str) -> Option<Self> {
        PROFILES.into_iter().find(|t| t.name == name)
    }

    /// Retain the original checking default on unrecognized hosts.
    pub const fn default_target() -> Self {
        match HOST {
            Some(host) => host,
            None => M4,
        }
    }

    /// A known but unguaranteed feature is false. Only completely unknown
    /// names are errors (E1606).
    pub fn has(&self, name: &str) -> Option<bool> {
        if self.features.contains(&name) {
            Some(true)
        } else if PROFILES.iter().any(|p| p.features.contains(&name)) {
            Some(false)
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profile_names_are_unique_and_layout_is_portable() {
        for (i, p) in PROFILES.iter().enumerate() {
            assert_eq!(Target::by_name(TARGETS[i]).as_ref(), Some(p));
            assert!(!TARGETS[..i].contains(&p.name));
            assert_eq!(p.platform.layout.pointer_bytes, 8);
            assert_eq!(p.platform.layout.pointer_align, 8);
            assert!(p.platform.layout.little_endian);
            assert!(p.platform.page_size.is_power_of_two());
            assert!(p.platform.triple.contains(p.platform.os));
        }
        if let Some(host) = HOST {
            assert_eq!(host.platform.os, std::env::consts::OS);
            assert_eq!(host.platform.arch, std::env::consts::ARCH);
            assert_eq!(host.name, DEFAULT_TARGET);
        }
    }

    #[test]
    fn baseline_and_specialization_share_the_linux_platform_only() {
        assert_eq!(BASELINE.platform, LINUX_ZEN4.platform);
        assert_ne!(BASELINE.platform.abi, WINDOWS_ZEN4.platform.abi);
        assert_eq!(BASELINE.cpu_flag.clang_arg(), "-march=x86-64");
        assert_eq!(LINUX_ZEN4.cpu_flag.clang_arg(), "-march=znver4");
        assert_eq!(M4.cpu_flag.clang_arg(), "-mcpu=apple-m4");
        for p in PROFILES {
            assert_eq!(p.has("sse2"), Some(p.platform.arch == "x86_64"));
            assert_eq!(p.has("avx2"), Some(p.cpu == "znver4"));
            assert_eq!(p.has("neon"), Some(p.cpu == "m4"));
            assert_eq!(p.has("unknown"), None);
        }
    }
}
