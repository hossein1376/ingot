#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string>
#include <utility>
#include <vector>

int main() {
    std::vector<std::string> rows;
    std::string line;
    char buf[8192];
    while (size_t n = std::fread(buf, 1, sizeof buf, stdin)) {
        const char* p = buf;
        const char* end = buf + n;
        while (p < end) {
            auto lf = static_cast<const char*>(std::memchr(p, '\n', end - p));
            line.append(p, (lf ? lf : end) - p);
            if (!lf) break;
            rows.push_back(std::move(line));
            line.clear();
            p = lf + 1;
        }
    }
    if (std::ferror(stdin)) return 6;
    if (!line.empty()) rows.push_back(std::move(line));

    std::sort(rows.begin(), rows.end());
    static char output[65536];
    if (std::setvbuf(stdout, output, _IOFBF, sizeof output)) return 5;
    for (const auto& row : rows) {
        if (std::fwrite(row.data(), 1, row.size(), stdout) != row.size() ||
            std::putchar('\n') == EOF) return 5;
    }
    return std::fflush(stdout) == 0 ? 0 : 5;
}
