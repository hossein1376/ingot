#include <cstdio>
#include <cstdlib>
#include <vector>

int main(int argc, char** argv) {
    if (argc != 4) return 4;
    int w = std::atoi(argv[1]), h = std::atoi(argv[2]), limit = std::atoi(argv[3]);
    if (w < 1 || h < 1 || w > 4096 || h > 4096 || limit < 2 || limit > 65536) return 4;
    float dx = 3.0f / w, dy = 3.0f / h;
    std::vector<int> counts(w * h);
    for (int i = 0; i < w * h; ++i) {
        float x = -2.0f + (i % w + 0.5f) * dx;
        float y = -1.5f + (i / w + 0.5f) * dy;
        float a = 0, b = 0;
        int n = 0;
        while (n < limit) {
            float aa = a * a, bb = b * b;
            if (aa + bb > 4) break;
            b = 2 * a * b + y;
            a = aa - bb + x;
            ++n;
        }
        counts[i] = n;
    }
    std::printf("P5\n%d %d\n255\n", w, h);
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
