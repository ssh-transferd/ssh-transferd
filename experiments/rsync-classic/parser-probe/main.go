// This research probe never executes a command and does not authorize rsync options.
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"

	"mvdan.cc/sh/v3/syntax"
)

const maxInput = 16384

func literalParts(parts []syntax.WordPart) bool {
	for _, part := range parts {
		switch p := part.(type) {
		case *syntax.Lit, *syntax.SglQuoted:
		case *syntax.DblQuoted:
			if !literalParts(p.Parts) {
				return false
			}
		default:
			return false
		}
	}
	return true
}

// inspect returns printed shell words, NOT decoded argv and NOT an execution plan.
func inspect(input []byte) ([]string, error) {
	if len(input) > maxInput || bytes.IndexByte(input, 0) >= 0 {
		return nil, errors.New("invalid input size or NUL")
	}
	f, err := syntax.NewParser(syntax.Variant(syntax.LangPOSIX), syntax.KeepComments(true)).Parse(bytes.NewReader(input), "request")
	if err != nil {
		return nil, err
	}
	if len(f.Stmts) != 1 || len(f.Last) != 0 {
		return nil, errors.New("one command required")
	}
	s := f.Stmts[0]
	if s.Background || s.Negated || s.Coprocess || len(s.Redirs) != 0 || len(s.Comments) != 0 {
		return nil, errors.New("command modifiers refused")
	}
	call, ok := s.Cmd.(*syntax.CallExpr)
	if !ok || len(call.Assigns) != 0 || len(call.Args) < 2 {
		return nil, errors.New("plain command required")
	}
	if call.Args[0].Lit() != "rsync" || call.Args[1].Lit() != "--server" {
		return nil, errors.New("rsync server grammar required")
	}
	var words []string
	for _, word := range call.Args {
		if !literalParts(word.Parts) {
			return nil, errors.New("expansion refused")
		}
		var buf bytes.Buffer
		if err := syntax.NewPrinter().Print(&buf, word); err != nil {
			return nil, err
		}
		words = append(words, buf.String())
	}
	return words, nil
}

func main() {
	input, err := io.ReadAll(io.LimitReader(os.Stdin, maxInput+1))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	words, err := inspect(input)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	if err := json.NewEncoder(os.Stdout).Encode(struct {
		Scope string   `json:"scope"`
		Words []string `json:"shell_words_not_argv"`
	}{"syntax observation only; no option authorization or execution", words}); err != nil {
		os.Exit(2)
	}
}
