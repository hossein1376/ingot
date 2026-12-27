#include <cinttypes>
#include <cstdio>

int main() {
    unsigned char buf[65536];
    uint64_t total[256] = {};
    while (size_t n = std::fread(buf, 1, sizeof buf, stdin)) {
        uint64_t block[256] = {};
        for (size_t i = 0; i < n; ++i) ++block[buf[i]];
        for (int i = 0; i < 256; ++i) {
            if (block[i] > UINT64_MAX - total[i]) return 2;
            total[i] += block[i];
        }
    }
    if (std::ferror(stdin)) return 6;
    for (int i = 0; i < 256; ++i) {
        if (std::printf("%d\t%" PRIu64 "\n", i, total[i]) < 0) return 5;
    }
    return std::fflush(stdout) == 0 ? 0 : 5;
}
