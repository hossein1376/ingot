// WIDTH HEIGHT LIMIT VIEW EXECUTOR WORKERS
use std::io::{self, Write};
use std::sync::atomic::{AtomicPtr, AtomicUsize, Ordering};
use std::thread;

// Both native targets guarantee these 128-bit operations. An active lane
// contributes -1 to the comparison mask, so subtract it to increment counts.
#[cfg(target_arch = "aarch64")]
#[inline]
fn group(xs: [f32; 4], ys: [f32; 4], valid: i32, limit: i32) -> [i32; 4] {
    use std::arch::aarch64::*;
    let mut counts = [0; 4];
    // SAFETY: NEON is available and each pointer spans exactly four elements.
    unsafe {
        let x = vld1q_f32(xs.as_ptr());
        let y = vld1q_f32(ys.as_ptr());
        let lanes = vld1q_s32([0, 1, 2, 3].as_ptr());
        let mut active = vcltq_s32(lanes, vdupq_n_s32(valid));
        let (mut a, mut b) = (vdupq_n_f32(0.0), vdupq_n_f32(0.0));
        let mut n = vdupq_n_s32(0);
        for _ in 0..limit {
            let aa = vmulq_f32(a, a);
            let bb = vmulq_f32(b, b);
            active = vandq_u32(active, vcleq_f32(vaddq_f32(aa, bb), vdupq_n_f32(4.0)));
            if vmaxvq_u32(active) == 0 {
                break;
            }
            b = vaddq_f32(vmulq_f32(vmulq_n_f32(a, 2.0), b), y);
            a = vaddq_f32(vsubq_f32(aa, bb), x);
            n = vsubq_s32(n, vreinterpretq_s32_u32(active));
        }
        vst1q_s32(counts.as_mut_ptr(), n);
    }
    counts
}

#[cfg(target_arch = "x86_64")]
#[inline]
fn group(xs: [f32; 4], ys: [f32; 4], valid: i32, limit: i32) -> [i32; 4] {
    use std::arch::x86_64::*;
    let mut counts = [0; 4];
    // SAFETY: x86-64 includes SSE2. Use unaligned loads/stores on four lanes.
    unsafe {
        let x = _mm_loadu_ps(xs.as_ptr());
        let y = _mm_loadu_ps(ys.as_ptr());
        let mut active = _mm_cmplt_epi32(_mm_setr_epi32(0, 1, 2, 3), _mm_set1_epi32(valid));
        let (mut a, mut b) = (_mm_setzero_ps(), _mm_setzero_ps());
        let mut n = _mm_setzero_si128();
        for _ in 0..limit {
            let aa = _mm_mul_ps(a, a);
            let bb = _mm_mul_ps(b, b);
            let keep = _mm_cmple_ps(_mm_add_ps(aa, bb), _mm_set1_ps(4.0));
            active = _mm_and_si128(active, _mm_castps_si128(keep));
            if _mm_movemask_ps(_mm_castsi128_ps(active)) == 0 {
                break;
            }
            b = _mm_add_ps(_mm_mul_ps(_mm_mul_ps(_mm_set1_ps(2.0), a), b), y);
            a = _mm_add_ps(_mm_sub_ps(aa, bb), x);
            n = _mm_sub_epi32(n, active);
        }
        _mm_storeu_si128(counts.as_mut_ptr().cast(), n);
    }
    counts
}

struct Image {
    width: usize,
    limit: i32,
    left: f32,
    top: f32,
    dx: f32,
    dy: f32,
}

impl Image {
    fn point(&self, i: usize) -> (f32, f32) {
        let x = self.left + ((i % self.width) as f32 + 0.5) * self.dx;
        let y = self.top + ((i / self.width) as f32 + 0.5) * self.dy;
        (x, y)
    }

    fn scalar(&self, counts: &mut [i32]) {
        for (i, count) in counts.iter_mut().enumerate() {
            let (x, y) = self.point(i);
            let (mut a, mut b) = (0.0f32, 0.0f32);
            let mut n = 0;
            while n < self.limit {
                let (aa, bb) = (a * a, b * b);
                if aa + bb > 4.0 {
                    break;
                }
                b = 2.0 * a * b + y;
                a = aa - bb + x;
                n += 1;
            }
            *count = n;
        }
    }

    fn simd(&self, counts: &mut [i32], base: usize) {
        for (k, out) in counts.chunks_mut(4).enumerate() {
            let mut x = [0.0; 4];
            let mut y = [0.0; 4];
            for j in 0..4 {
                (x[j], y[j]) = self.point(base + 4 * k + j);
            }
            let ns = group(x, y, out.len() as i32, self.limit);
            out.copy_from_slice(&ns[..out.len()]);
        }
    }

    fn parallel(&self, counts: &mut [i32], workers: usize) {
        let size = counts.len();
        let grain = size.div_ceil(1024).max(256).next_multiple_of(4);
        if workers == 1 || size <= grain {
            for (k, chunk) in counts.chunks_mut(grain).enumerate() {
                self.simd(chunk, k * grain);
            }
            return;
        }
        let ptr = AtomicPtr::new(counts.as_mut_ptr());
        let next = AtomicUsize::new(0);
        let claim = || {
            let p = ptr.load(Ordering::Relaxed);
            loop {
                let start = next.fetch_add(1, Ordering::Relaxed) * grain;
                if start >= size {
                    return;
                }
                let len = grain.min(size - start);
                // SAFETY: each ticket owns one disjoint, in-bounds subrange.
                // No other access to counts until all scoped threads have joined.
                let chunk = unsafe { std::slice::from_raw_parts_mut(p.add(start), len) };
                self.simd(chunk, start);
            }
        };
        thread::scope(|s| {
            for _ in 1..workers {
                s.spawn(claim);
            }
            claim();
        });
    }
}

fn main() -> io::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    assert_eq!(args.len(), 7);
    let w: usize = args[1].parse().unwrap();
    let h: usize = args[2].parse().unwrap();
    let limit: i32 = args[3].parse().unwrap();
    let workers: usize = args[6].parse().unwrap();
    assert!((1..=4096).contains(&w) && (1..=4096).contains(&h) && (2..=65536).contains(&limit));
    assert!((1..=64).contains(&workers) && (args[5] == "par" || workers == 1));
    let (left, top, span) = match args[4].as_str() {
        "full" => (-2.0, -1.5, 3.0),
        "interior" => (-0.125, -0.125, 0.25),
        "exterior" => (2.0, 2.0, 1.0),
        _ => panic!("invalid view"),
    };
    let image = Image {
        width: w,
        limit,
        left,
        top,
        dx: span / w as f32,
        dy: span / h as f32,
    };
    let mut counts = vec![0; w * h];
    match args[5].as_str() {
        "scalar" => image.scalar(&mut counts),
        "simd" => image.simd(&mut counts, 0),
        "par" => image.parallel(&mut counts, workers),
        _ => panic!("invalid executor"),
    }
    let mut out = io::stdout().lock();
    writeln!(out, "P5\n{w} {h}\n255")?;
    let mut buf = [0u8; 16384];
    for chunk in counts.chunks(buf.len()) {
        for (i, n) in chunk.iter().enumerate() {
            buf[i] = (255 - (n - 1) * 255 / (limit - 1)) as u8;
        }
        out.write_all(&buf[..chunk.len()])?;
    }
    out.flush()
}
