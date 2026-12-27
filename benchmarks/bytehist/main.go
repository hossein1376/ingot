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
		for _, b := range buf[:n] {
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
