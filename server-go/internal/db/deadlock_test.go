package db

import (
	"go/ast"
	"go/parser"
	"go/token"
	"io/fs"
	"path/filepath"
	"strings"
	"testing"
)

// outsideTx finds the uses of a DB field inside a function that is given a *db.Tx.
func outsideTx(fset *token.FileSet, file *ast.File) (found []string) {
	takesTx := func(f *ast.FuncType) bool {
		for _, p := range f.Params.List {
			if star, ok := p.Type.(*ast.StarExpr); ok {
				if sel, ok := star.X.(*ast.SelectorExpr); ok && sel.Sel.Name == "Tx" {
					return true
				}
			}
		}
		return false
	}
	check := func(body ast.Node) {
		ast.Inspect(body, func(n ast.Node) bool {
			if sel, ok := n.(*ast.SelectorExpr); ok && sel.Sel.Name == "DB" {
				if x, ok := sel.X.(*ast.Ident); !ok || x.Name != "db" { // not the type db.DB
					found = append(found, fset.Position(sel.Pos()).String())
				}
			}
			return true
		})
	}
	ast.Inspect(file, func(n ast.Node) bool {
		switch f := n.(type) {
		case *ast.FuncDecl:
			if f.Body != nil && takesTx(f.Type) {
				check(f.Body)
			}
		case *ast.FuncLit:
			if takesTx(f.Type) {
				check(f.Body)
			}
		}
		return true
	})
	return found
}

// SQLite has one writer: code in a transaction that writes through the DB instead of the tx waits for itself forever.
func TestTransactionsUseOnlyTheirTx(t *testing.T) {
	fset := token.NewFileSet()
	bad, err := parser.ParseFile(fset, "x.go", "package x\nfunc f(a API) { a.DB.Tx(ctx, func(tx *db.Tx) error { a.DB.Exec(ctx, ``); return nil }) }", 0)
	if err != nil || len(outsideTx(fset, bad)) != 1 {
		t.Fatalf("the check itself is broken: %v", err)
	}
	files := 0
	err = filepath.WalkDir("../..", func(path string, e fs.DirEntry, err error) error {
		if err != nil || e.IsDir() || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return err
		}
		file, err := parser.ParseFile(fset, path, nil, 0)
		if err != nil {
			return err
		}
		files++
		for _, at := range outsideTx(fset, file) {
			t.Errorf("%s: use the tx here, not the DB", at)
		}
		return nil
	})
	if err != nil || files < 40 {
		t.Fatalf("%d files, %v", files, err)
	}
}
