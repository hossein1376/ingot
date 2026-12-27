// clang++ -O2 -ffp-contract=off -std=c++17 -pthread
// WIDTH HEIGHT LIMIT VIEW EXECUTOR WORKERS
#include <algorithm>
#include <atomic>
#include <charconv>
#include <cstdio>
#include <cstdlib>
#include <string_view>
#include <thread>
#include <vector>

using F4 = float __attribute__((ext_vector_type(4)));
using I4 = int __attribute__((ext_vector_type(4)));

struct Image {
    int width, limit;
    float left, top, dx, dy;

    float x(int i) const { return left + (i % width + 0.5f) * dx; }
    float y(int i) const { return top + (i / width + 0.5f) * dy; }

    void scalar(int* out, int size) const {
        for (int i = 0; i < size; ++i) {
            float cx = x(i), cy = y(i), a = 0, b = 0;
            int n = 0;
            while (n < limit) {
                float aa = a * a, bb = b * b;
                if (aa + bb > 4.0f) break;
                b = 2.0f * a * b + cy;
                a = aa - bb + cx;
                ++n;
            }
            out[i] = n;
        }
    }

    void simd(int* out, int start, int end) const {
        for (int i = start; i < end; i += 4) {
            F4 cx, cy;
            for (int j = 0; j < 4; ++j) {
                cx[j] = x(i + j);
                cy[j] = y(i + j);
            }
            I4 active = I4{0, 1, 2, 3} < (end - i);
            I4 counts{};
            F4 a{}, b{};
            for (int step = 0; step < limit; ++step) {
                F4 aa = a * a, bb = b * b;
                active &= aa + bb <= 4.0f;
                if (!__builtin_reduce_or(active)) break;
                b = 2.0f * a * b + cy;
                a = aa - bb + cx;
                counts -= active; // true lanes are all ones
            }
            for (int j = 0; j < std::min(4, end - i); ++j) out[i + j] = counts[j];
        }
    }

    void parallel(int* out, int size, int workers) const {
        // Same grain and ticket order as exec.par, including caller participation.
        int grain = (std::max(256, (size + 1023) / 1024) + 3) & ~3;
        if (workers == 1 || size <= grain) {
            for (int i = 0; i < size; i += grain) simd(out, i, std::min(i + grain, size));
            return;
        }
        std::atomic<int> next{0};
        auto claim = [&]() {
            for (;;) {
                int i = next.fetch_add(1, std::memory_order_relaxed) * grain;
                if (i >= size) return;
                simd(out, i, std::min(i + grain, size));
            }
        };
        std::vector<std::thread> threads;
        for (int i = 1; i < workers; ++i) threads.emplace_back(claim);
        claim();
        for (auto& thread : threads) thread.join();
    }
};

int positive(std::string_view s, int hi) {
    int n;
    auto end = s.data() + s.size();
    auto parsed = std::from_chars(s.data(), end, n);
    if (parsed.ec != std::errc{} || parsed.ptr != end || n < 1 || n > hi) std::exit(4);
    return n;
}

int main(int argc, char** argv) {
    if (argc != 7) return 4;
    int w = positive(argv[1], 4096), h = positive(argv[2], 4096);
    int limit = positive(argv[3], 65536), workers = positive(argv[6], 64);
    std::string_view view = argv[4], mode = argv[5];
    if (limit < 2 || (mode != "par" && workers != 1)) return 4;
    float left, top, span;
    if (view == "full") {
        left = -2.0f; top = -1.5f; span = 3.0f;
    } else if (view == "interior") {
        left = top = -0.125f; span = 0.25f;
    } else if (view == "exterior") {
        left = top = 2.0f; span = 1.0f;
    } else return 4;
    Image image{w, limit, left, top, span / w, span / h};
    std::vector<int> counts(w * h);
    if (mode == "scalar") image.scalar(counts.data(), w * h);
    else if (mode == "simd") image.simd(counts.data(), 0, w * h);
    else if (mode == "par") image.parallel(counts.data(), w * h, workers);
    else return 4;

    if (std::printf("P5\n%d %d\n255\n", w, h) < 0) return 5;
    unsigned char buf[16384];
    size_t used = 0;
    for (int n : counts) {
        buf[used++] = 255 - (n - 1) * 255 / (limit - 1);
        if (used == sizeof buf) {
            if (std::fwrite(buf, 1, used, stdout) != used) return 5;
            used = 0;
        }
    }
    if (std::fwrite(buf, 1, used, stdout) != used) return 5;
    return std::fflush(stdout) == 0 ? 0 : 5;
}
