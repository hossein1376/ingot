package main

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
)

func main() {
	var total [256]uint64
	var buf [65536]byte
	for {
		n, err := os.Stdin.Read(buf[:])
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			panic(err)
		}
		var block [256]uint64
		data := buf[:n]
		if n >= 4096 {
			// A 64 KiB block contributes at most 8,192 counts per bank.
			var banks [8][256]uint16
			for len(data) >= 8 {
				for lane, b := range data[:8] {
					banks[lane][b]++
				}
				data = data[8:]
			}
			for b := range block {
				for lane := range banks {
					block[b] += uint64(banks[lane][b])
				}
			}
		}
		for _, b := range data {
			block[b]++
		}
		for i, count := range block {
			if count > ^uint64(0)-total[i] {
				panic("count overflow")
			}
			total[i] += count
		}
	}
	out := bufio.NewWriter(os.Stdout)
	for i, n := range total {
		fmt.Fprintf(out, "%d\t%d\n", i, n)
	}
	if err := out.Flush(); err != nil {
		panic(err)
	}
}
