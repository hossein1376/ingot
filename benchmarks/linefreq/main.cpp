#include <charconv>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <unordered_map>
#include <vector>

int main() {
    std::unordered_map<std::string, uint64_t> counts;
    std::vector<const decltype(counts)::value_type*> order;
    std::string key;
    auto increment = [&]() {
        auto [entry, inserted] = counts.try_emplace(key, 0);
        // Rehashing invalidates iterators but preserves pointers to entries.
        if (inserted) order.push_back(&*entry);
        if (entry->second == UINT64_MAX) return false;
        ++entry->second;
        key.clear();
        return true;
    };

    char input[8192];
    while (size_t n = std::fread(input, 1, sizeof input, stdin)) {
        const char* p = input;
        const char* end = input + n;
        while (p < end) {
            auto lf = static_cast<const char*>(std::memchr(p, '\n', end - p));
            key.append(p, (lf ? lf : end) - p);
            if (!lf) break;
            if (!increment()) return 2;
            p = lf + 1;
        }
    }
    if (std::ferror(stdin)) return 6;
    if (!key.empty() && !increment()) return 2;

    static char output[65536];
    if (std::setvbuf(stdout, output, _IOFBF, sizeof output)) return 5;
    for (auto entry : order) {
        char digits[21];
        char* end = std::to_chars(digits, digits + 20, entry->second).ptr;
        *end++ = '\t';
        auto& line = entry->first;
        if (std::fwrite(digits, 1, end - digits, stdout) != size_t(end - digits) ||
            std::fwrite(line.data(), 1, line.size(), stdout) != line.size() ||
            std::putchar('\n') == EOF) return 5;
    }
    return std::fflush(stdout) == 0 ? 0 : 5;
}
