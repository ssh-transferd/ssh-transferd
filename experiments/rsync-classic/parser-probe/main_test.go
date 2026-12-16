package main

import (
	"strings"
	"testing"
)

func TestInspect(t *testing.T) {
	for _, input := range []string{
		`rsync --server -tre.iLsfxCIvu . /data/a\ b`,
		`rsync --server --sender -tre.iLsfxCIvu . '/data/a b'`,
		`rsync --server . '/data/$(literal)'`,
		`rsync --server . /data/é`,
	} {
		if _, err := inspect([]byte(input)); err != nil {
			t.Errorf("valid captured grammar %q: %v", input, err)
		}
	}
	for _, input := range []string{
		`rsync --server . /data/; id`, `rsync --server $(id) . /data/`,
		"rsync --server `id` . /data/", `rsync --server $HOME`,
		`rsync --server . /data/ | id`, `rsync --server . /data/ > /tmp/x`,
		`PATH=/tmp rsync --server . /data/`, `rsync --server . /data/ &`,
		`rsync --server . '/data/unterminated`, `id`, "rsync\x00 --server",
		strings.Repeat("a", maxInput+1),
	} {
		if _, err := inspect([]byte(input)); err == nil {
			t.Errorf("accepted active shell syntax: %q", input)
		}
	}
}

func FuzzInspect(f *testing.F) {
	for _, seed := range []string{`rsync --server . /data/`, `rsync --server -s`, `rsync --server $(id)`, `rsync --server . 'a b'`, "\x00"} {
		f.Add([]byte(seed))
	}
	f.Fuzz(func(t *testing.T, input []byte) {
		words, err := inspect(input)
		if err == nil && (len(words) < 2 || words[0] != "rsync" || words[1] != "--server") {
			t.Fatal("invalid accepted command shape")
		}
	})
}
