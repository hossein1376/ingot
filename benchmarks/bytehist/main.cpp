#include <cinttypes>
#include <cstdio>

int main() {
    unsigned char buf[65536];
    uint64_t total[256] = {};
    while (size_t n = std::fread(buf, 1, sizeof buf, stdin)) {
        uint64_t block[256] = {};
        size_t pos = 0;
        if (n >= 4096) {
            // A 64 KiB block contributes at most 8,192 counts per bank.
            uint16_t banks[8][256] = {};
            for (; pos + 8 <= n; pos += 8) {
                for (size_t lane = 0; lane < 8; ++lane) {
                    ++banks[lane][buf[pos + lane]];
                }
            }
            for (int b = 0; b < 256; ++b) {
                for (auto& bank : banks) block[b] += bank[b];
            }
        }
        for (; pos < n; ++pos) ++block[buf[pos]];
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
