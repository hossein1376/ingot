package main

import (
	"fmt"
	"os"
	"strconv"
)

func main() {
	w, _ := strconv.Atoi(os.Args[1])
	h, _ := strconv.Atoi(os.Args[2])
	limit, _ := strconv.Atoi(os.Args[3])
	if w < 1 || h < 1 || w > 4096 || h > 4096 || limit < 2 || limit > 65536 {
		os.Exit(4)
	}
	dx, dy := 3/float32(w), 3/float32(h)
	counts := make([]int32, w*h)
	for i := range counts {
		// Explicit conversions round the products before the additions.
		x := -2 + float32((float32(i%w)+0.5)*dx)
		y := -1.5 + float32((float32(i/w)+0.5)*dy)
		var a, b float32
		var n int32
		for n < int32(limit) {
			aa, bb := float32(a*a), float32(b*b)
			if aa+bb > 4 {
				break
			}
			b = float32(2*a*b) + y
			a = aa - bb + x
			n++
		}
		counts[i] = n
	}
	fmt.Printf("P5\n%d %d\n255\n", w, h)
	var buf [16384]byte
	used := 0
	for _, n := range counts {
		buf[used] = byte(255 - (int(n)-1)*255/(limit-1))
		used++
		if used == len(buf) {
			if _, err := os.Stdout.Write(buf[:]); err != nil {
				panic(err)
			}
			used = 0
		}
	}
	if _, err := os.Stdout.Write(buf[:used]); err != nil {
		panic(err)
	}
}
