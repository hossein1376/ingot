#include <simdjson.h>
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <stdexcept>
#include <string>
#include <string_view>

using namespace simdjson::dom;

static uint64_t mix(uint64_t h, uint64_t n) {
    return (h ^ n) * 1099511628211ULL;
}

struct Summary {
    uint64_t nodes = 0, bytes = 0;

    uint64_t text(std::string_view s) {
        bytes += s.size();
        uint64_t h = 5;
        for (unsigned char b : s) h = mix(h, b);
        return h;
    }

    uint64_t visit(element v) {
        ++nodes;
        switch (v.type()) {
            case element_type::NULL_VALUE: return 1;
            case element_type::BOOL: return v.get_bool().value() ? 3 : 2;
            case element_type::INT64: return mix(4, v.get_int64().value());
            case element_type::UINT64: return mix(4, v.get_uint64().value());
            case element_type::STRING: return text(v.get_string().value());
            case element_type::ARRAY: {
                uint64_t h = 6;
                auto items = v.get_array().value();
                for (auto item : items) h = mix(h, visit(item));
                return h;
            }
            case element_type::OBJECT: {
                uint64_t h = 7;
                auto members = v.get_object().value();
                for (auto member : members) {
                    auto key = text(member.key);
                    h += mix(key, visit(member.value));
                }
                return h;
            }
            default: throw std::runtime_error("expected integers");
        }
    }
};

int main() {
    std::string input;
    char buf[8192];
    while (size_t n = std::fread(buf, 1, sizeof buf, stdin)) input.append(buf, n);
    if (std::ferror(stdin)) return 6;

    parser p;
    element root;
    if (p.parse(input).get(root)) return 1;
    Summary s;
    auto digest = s.visit(root);
    std::cout << s.nodes << '\t' << s.bytes << '\t' << digest << '\n';
    return std::cout.flush() ? 0 : 5;
}
