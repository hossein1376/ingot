package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
)

type summary struct {
	nodes, bytes uint64
}

func mix(h, n uint64) uint64 {
	return (h ^ n) * 1099511628211
}

func (s *summary) text(t string) uint64 {
	s.bytes += uint64(len(t))
	h := uint64(5)
	for i := 0; i < len(t); i++ {
		h = mix(h, uint64(t[i]))
	}
	return h
}

func (s *summary) visit(value any) uint64 {
	s.nodes++
	switch v := value.(type) {
	case nil:
		return 1
	case bool:
		if v {
			return 3
		}
		return 2
	case float64:
		// All fixtures contain only integers exactly representable in binary64.
		if float64(int64(v)) != v {
			panic("expected integers")
		}
		return mix(4, uint64(int64(v)))
	case string:
		return s.text(v)
	case []any:
		h := uint64(6)
		for _, item := range v {
			h = mix(h, s.visit(item))
		}
		return h
	case map[string]any:
		h := uint64(7)
		for key, item := range v {
			h += mix(s.text(key), s.visit(item))
		}
		return h
	default:
		panic("unexpected JSON value")
	}
}

func main() {
	input, err := io.ReadAll(os.Stdin)
	if err != nil {
		os.Exit(6)
	}
	var root any
	if json.Unmarshal(input, &root) != nil {
		os.Exit(1)
	}
	var s summary
	digest := s.visit(root)
	if _, err := fmt.Printf("%d\t%d\t%d\n", s.nodes, s.bytes, digest); err != nil {
		os.Exit(5)
	}
}
