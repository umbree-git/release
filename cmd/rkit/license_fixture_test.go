package main

import (
	"archive/zip"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"testing"
)

const (
	fixtureDepPath    = "example.com/fixturedep"
	fixtureDepVersion = "v1.0.0"
	fixtureMainSrc    = "package main\n\nimport (\n\t\"fmt\"\n\n\t\"example.com/fixturedep\"\n)\n\nvar version string\n\nfunc main() { fmt.Println(version, fixturedep.Name) }\n"
)

func fixtureGoMod(module string) string {
	return "module " + module + "\n\ngo 1.25.0\n\nrequire " + fixtureDepPath + " " + fixtureDepVersion + "\n"
}

func useFixtureDep(t *testing.T, srcDir, license string) {
	t.Helper()
	root := t.TempDir()
	proxy := filepath.Join(root, "proxy")
	writeFixtureProxy(t, proxy, license)
	t.Setenv("GOPROXY", "file://"+filepath.ToSlash(proxy))
	t.Setenv("GOSUMDB", "off")
	t.Setenv("GOFLAGS", "-modcacherw")
	t.Setenv("GOMODCACHE", filepath.Join(root, "modcache"))
	t.Setenv("GOPATH", filepath.Join(root, "gopath"))
	t.Setenv("GOTOOLCHAIN", "local")
	tidy := exec.Command(filepath.Join(runtime.GOROOT(), "bin", "go"), "mod", "tidy")
	tidy.Dir = srcDir
	tidy.Env = append(os.Environ(), "GOWORK=off")
	if out, err := tidy.CombinedOutput(); err != nil {
		t.Fatalf("go mod tidy fixture: %v\n%s", err, out)
	}
}

func writeFixtureProxy(t *testing.T, proxy, license string) {
	t.Helper()
	text, err := os.ReadFile(filepath.Join("testdata", "licenses", license))
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(proxy, fixtureDepPath, "@v")
	gomod := "module " + fixtureDepPath + "\n\ngo 1.25.0\n"
	mustWriteFile(t, filepath.Join(dir, "list"), fixtureDepVersion+"\n")
	mustWriteFile(t, filepath.Join(dir, fixtureDepVersion+".info"), `{"Version":"`+fixtureDepVersion+`","Time":"2024-01-01T00:00:00Z"}`)
	mustWriteFile(t, filepath.Join(dir, fixtureDepVersion+".mod"), gomod)
	writeModuleZip(t, filepath.Join(dir, fixtureDepVersion+".zip"), map[string]string{
		"go.mod":  gomod,
		"lib.go":  "package fixturedep\n\nvar Name = \"fixturedep\"\n",
		"LICENSE": string(text),
	})
}

func writeModuleZip(t *testing.T, path string, files map[string]string) {
	t.Helper()
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	zw := zip.NewWriter(f)
	for name, body := range files {
		w, err := zw.Create(fixtureDepPath + "@" + fixtureDepVersion + "/" + name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := w.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := f.Close(); err != nil {
		t.Fatal(err)
	}
}
