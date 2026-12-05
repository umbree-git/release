package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/burrowee-git/release-kit/build"
)

func buildFixtureBinary(t *testing.T, license string) (Options, []build.Artifact) {
	t.Helper()
	repo := t.TempDir()
	mustWriteFile(t, filepath.Join(repo, "go.mod"), fixtureGoMod("fixture"))
	mustWriteFile(t, filepath.Join(repo, "cmd", "umbree", "main.go"), fixtureMainSrc)
	policy, err := os.ReadFile(filepath.Join(realRepoRoot(t), licensePolicyFile))
	if err != nil {
		t.Fatal(err)
	}
	mustWriteFile(t, filepath.Join(repo, licensePolicyFile), string(policy))
	useFixtureDep(t, license)
	out := t.TempDir()
	bin := filepath.Join(out, "stamp", "linux-amd64", "umbree")
	cmd := exec.Command("go", "build", "-o", bin, "./cmd/umbree")
	cmd.Dir = repo
	cmd.Env = append(os.Environ(), "GOWORK=off", "CGO_ENABLED=0")
	if b, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("go build fixture: %v\n%s", err, b)
	}
	o := Options{Component: "umbree", OutDir: out, RepoDir: repo, SrcDir: repo}
	return o, []build.Artifact{{Bin: "umbree", OS: "linux", Arch: "amd64", Path: bin}}
}

func TestLicenseGateRefusesAPlantedGPLModule(t *testing.T) {
	o, arts := buildFixtureBinary(t, "GPL-3.0")
	_, err := scanLicenses(context.Background(), o, "stamp", arts)
	if err == nil {
		t.Fatal("scanLicenses passed a GPL module")
	}
	for _, want := range []string{"license gate", fixtureDepPath + "@" + fixtureDepVersion, "license GPL", "refused"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("error %q does not name %q", err, want)
		}
	}
	if _, serr := os.Stat(filepath.Join(o.OutDir, "stamp", licenseNoticesFile)); serr == nil {
		t.Error("notices written despite a finding")
	}
}

func TestLicenseGateWritesNoticesForACleanBinary(t *testing.T) {
	o, arts := buildFixtureBinary(t, "MIT")
	p, err := scanLicenses(context.Background(), o, "stamp", arts)
	if err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{fixtureDepPath + " " + fixtureDepVersion, "License: MIT", "Copyright (c) 2012-2020 Mat Ryer"} {
		if !strings.Contains(string(b), want) {
			t.Errorf("notices lack %q:\n%s", want, b)
		}
	}
}

func TestLicenseGateRefusesABrokenPolicy(t *testing.T) {
	o, arts := buildFixtureBinary(t, "MIT")
	mustWriteFile(t, filepath.Join(o.RepoDir, licensePolicyFile), "ruling example.com/x >=v1 GPL op-ref\n")
	if _, err := scanLicenses(context.Background(), o, "stamp", arts); err == nil || !strings.Contains(err.Error(), "license gate") {
		t.Fatalf("scanLicenses with a ruling for a refused license = %v, want a license gate error", err)
	}
}

func TestCutStopsOnALicenseFindingBeforePacking(t *testing.T) {
	installFakeGo(t)
	licenseGate = func(context.Context, Options, string, []build.Artifact) (string, error) {
		return "", errors.New("license gate: example.com/gpl@v1.0.0: license GPL: refused")
	}
	repo := t.TempDir()
	writeFixtureModule(t, repo)
	out := t.TempDir()
	_, err := orchestrate(context.Background(), Options{Component: "umbree", OutDir: out, RepoDir: repo})
	if err == nil || !strings.Contains(err.Error(), "license GPL: refused") {
		t.Fatalf("orchestrate = %v, want the license finding", err)
	}
	if zips, _ := filepath.Glob(filepath.Join(out, "*", "*.zip")); len(zips) != 0 {
		t.Errorf("packing ran after a license finding: %v", zips)
	}
}

func TestEveryKitCarriesTheGateNotices(t *testing.T) {
	installFakeGo(t)
	repo := t.TempDir()
	writeFixtureModule(t, repo)
	res, err := orchestrate(context.Background(), Options{Component: "umbree", OutDir: t.TempDir(), RepoDir: repo})
	if err != nil {
		t.Fatal(err)
	}
	for _, zp := range res.Zips {
		if got := zipEntry(t, zp, licenseNoticesFile); got != "fake notices\n" {
			t.Errorf("%s %s = %q, want the gate's notices", filepath.Base(zp), licenseNoticesFile, got)
		}
	}
}
