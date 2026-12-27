package main

import (
	"bufio"
	"errors"
	"io"
	"os"
	"strconv"
)

type row struct {
	key   string
	count uint64
}

func main() {
	index := make(map[string]int)
	var rows []row
	in := bufio.NewReaderSize(os.Stdin, 8192)
	var spill []byte
	for {
		key, err := in.ReadSlice('\n')
		if errors.Is(err, bufio.ErrBufferFull) {
			spill = append(spill, key...)
			continue
		}
		eof := errors.Is(err, io.EOF)
		if err != nil && !eof {
			panic(err)
		}
		if eof && len(spill)+len(key) == 0 {
			break
		}
		if err == nil {
			key = key[:len(key)-1]
		}
		if len(spill) != 0 {
			key = append(spill, key...)
			spill = key[:0]
		}
		if i, ok := index[string(key)]; ok {
			if rows[i].count == ^uint64(0) {
				panic("count overflow")
			}
			rows[i].count++
		} else {
			owned := string(key)
			index[owned] = len(rows)
			rows = append(rows, row{owned, 1})
		}
	}
	out := bufio.NewWriterSize(os.Stdout, 65536)
	var digits [20]byte
	for _, r := range rows {
		out.Write(strconv.AppendUint(digits[:0], r.count, 10))
		out.WriteByte('\t')
		out.WriteString(r.key)
		out.WriteByte('\n')
	}
	if err := out.Flush(); err != nil {
		panic(err)
	}
}
