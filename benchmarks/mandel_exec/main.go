// GOEXPERIMENT=simd go build main.go
// GODEBUG=simd=128 GOMAXPROCS=N ./main WIDTH HEIGHT LIMIT VIEW EXECUTOR N
package main

import (
	"fmt"
	"os"
	"simd"
	"strconv"
	"sync"
	"sync/atomic"
)

type image struct {
	width, limit      int
	left, top, dx, dy float32
}

func (im image) point(i int) (float32, float32) {
	// Explicit conversions require rounding before the additions.
	x := im.left + float32((float32(i%im.width)+0.5)*im.dx)
	y := im.top + float32((float32(i/im.width)+0.5)*im.dy)
	return x, y
}

func (im image) scalar(counts []int32) {
	for i := range counts {
		x, y := im.point(i)
		var a, b float32
		var n int32
		for n < int32(im.limit) {
			aa, bb := float32(a*a), float32(b*b)
			if aa+bb > 4 {
				break
			}
			a, b = aa-bb+x, float32(2*a*b)+y
			n++
		}
		counts[i] = n
	}
}

func vector(im image, counts []int32, base int) {
	// Four lanes are required at startup. Full-vector loads and stores
	// avoid AVX2-only broadcasts and partial stores in Go 1.27 on x86.
	lanes := simd.LoadInt32s([]int32{0, 1, 2, 3})
	four := simd.LoadFloat32s([]float32{4, 4, 4, 4})
	two := simd.LoadFloat32s([]float32{2, 2, 2, 2})
	for i := 0; i < len(counts); i += 4 {
		var xs, ys [4]float32
		for j := range xs {
			xs[j], ys[j] = im.point(base + i + j)
		}
		x, y := simd.LoadFloat32s(xs[:]), simd.LoadFloat32s(ys[:])
		left := int32(len(counts) - i)
		active := lanes.Less(simd.LoadInt32s([]int32{left, left, left, left}))
		var a, b simd.Float32s
		var n simd.Int32s
		for step := 0; step < im.limit; step++ {
			aa, bb := a.Mul(a), b.Mul(b)
			active = active.And(aa.Add(bb).LessEqual(four))
			// Each true mask lane is -1. The portable API has no Any.
			bits := active.ToInt32s()
			var mask [4]int32
			bits.Store(mask[:])
			if mask == [4]int32{} {
				break
			}
			a, b = aa.Sub(bb).Add(x), two.Mul(a).Mul(b).Add(y)
			n = n.Sub(bits)
		}
		if len(counts)-i >= 4 {
			n.Store(counts[i:])
		} else {
			var tail [4]int32
			n.Store(tail[:])
			copy(counts[i:], tail[:])
		}
	}
}

func (im image) parallel(counts []int32, workers int) {
	// Same grain and ticket order as Ingot exec.par. Only the last
	// chunk can have a partial vector.
	grain := (max(256, (len(counts)+1023)/1024) + 3) &^ 3
	if workers == 1 || len(counts) <= grain {
		for start := 0; start < len(counts); start += grain {
			vector(im, counts[start:min(start+grain, len(counts))], start)
		}
		return
	}
	var next atomic.Int64
	claim := func() {
		for {
			start := (int(next.Add(1)) - 1) * grain
			if start >= len(counts) {
				return
			}
			vector(im, counts[start:min(start+grain, len(counts))], start)
		}
	}
	var wg sync.WaitGroup
	for i := 1; i < workers; i++ {
		wg.Go(claim)
	}
	claim()
	wg.Wait()
}

func number(s string, lo, hi int) int {
	n, err := strconv.Atoi(s)
	if err != nil || n < lo || n > hi {
		os.Exit(4)
	}
	return n
}

func main() {
	if len(os.Args) != 7 {
		os.Exit(4)
	}
	w, h := number(os.Args[1], 1, 4096), number(os.Args[2], 1, 4096)
	limit := number(os.Args[3], 2, 65536)
	mode, workers := os.Args[5], number(os.Args[6], 1, 64)
	if mode != "par" && workers != 1 {
		os.Exit(4)
	}
	if mode != "scalar" && (simd.Emulated() || simd.VectorBitSize() != 128) {
		panic("hardware 128-bit SIMD required (GODEBUG=simd=128)")
	}
	var left, top, span float32
	switch os.Args[4] {
	case "full":
		left, top, span = -2, -1.5, 3
	case "interior":
		left, top, span = -0.125, -0.125, 0.25
	case "exterior":
		left, top, span = 2, 2, 1
	default:
		os.Exit(4)
	}
	im := image{w, limit, left, top, span / float32(w), span / float32(h)}
	counts := make([]int32, w*h)
	switch mode {
	case "scalar":
		im.scalar(counts)
	case "simd":
		vector(im, counts, 0)
	case "par":
		im.parallel(counts, workers)
	default:
		os.Exit(4)
	}
	if _, err := fmt.Printf("P5\n%d %d\n255\n", w, h); err != nil {
		os.Exit(5)
	}
	var buf [16384]byte
	for len(counts) > 0 {
		n := min(len(counts), len(buf))
		for i, c := range counts[:n] {
			buf[i] = byte(255 - (int(c)-1)*255/(limit-1))
		}
		if _, err := os.Stdout.Write(buf[:n]); err != nil {
			os.Exit(5)
		}
		counts = counts[n:]
	}
}
