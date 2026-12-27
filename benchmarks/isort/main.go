package main

import (
	"bufio"
	"errors"
	"io"
	"os"
	"sort"
)

func main() {
	in := bufio.NewReaderSize(os.Stdin, 8192)
	var rows []string
	for {
		row, err := in.ReadString('\n')
		if errors.Is(err, io.EOF) {
			if len(row) > 0 {
				rows = append(rows, row)
			}
			break
		}
		if err != nil {
			panic(err)
		}
		rows = append(rows, row[:len(row)-1])
	}

	sort.Strings(rows)
	out := bufio.NewWriterSize(os.Stdout, 65536)
	for _, row := range rows {
		out.WriteString(row)
		out.WriteByte('\n')
	}
	if err := out.Flush(); err != nil {
		panic(err)
	}
}
