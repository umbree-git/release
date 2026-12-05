package main

import (
	"archive/zip"
	"bufio"
	"context"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/burrowee-git/release-kit/licensecheck"
)

func TestCutWithAPlantedGPLModuleStopsBeforePacking(t *testing.T) {
	repo := t.TempDir()
	writeFixtureModuleLicensed(t, repo, "GPL-3.0")
	out := t.TempDir()
	_, err := orchestrate(context.Background(), Options{
		Component: "umbree", OutDir: out, RepoDir: repo,
		MinisignKey: testMinisignKey(t),
	})
	if err == nil {
		t.Fatal("orchestrate with a GPL module succeeded, want a license finding")
	}
	for _, want := range []string{"license gate", fixtureDepPath + "@" + fixtureDepVersion, "license GPL", "refused"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("error %q does not name %q", err, want)
		}
	}
	zips, _ := filepath.Glob(filepath.Join(out, "*", "*.zip"))
	if len(zips) != 0 {
		t.Errorf("packing ran after a license finding: %v", zips)
	}
}

func TestCleanKitCarriesThirdPartyNotices(t *testing.T) {
	repo := t.TempDir()
	writeFixtureModule(t, repo)
	res, err := orchestrate(context.Background(), Options{
		Component: "umbree", OutDir: t.TempDir(), RepoDir: repo,
		MinisignKey: testMinisignKey(t),
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Zips) == 0 {
		t.Fatal("no zips")
	}
	for _, zp := range res.Zips {
		notices := zipEntry(t, zp, "THIRD_PARTY_NOTICES")
		for _, want := range []string{fixtureDepPath + " " + fixtureDepVersion, "License: MIT", "Copyright (c) 2012-2020 Mat Ryer", "THE SOFTWARE IS PROVIDED \"AS IS\""} {
			if !strings.Contains(notices, want) {
				t.Errorf("%s THIRD_PARTY_NOTICES lacks %q:\n%s", filepath.Base(zp), want, notices)
			}
		}
	}
}

func zipEntry(t *testing.T, zp, name string) string {
	t.Helper()
	r, err := zip.OpenReader(zp)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	for _, f := range r.File {
		if f.Name != name {
			continue
		}
		rc, err := f.Open()
		if err != nil {
			t.Fatal(err)
		}
		defer rc.Close()
		b, err := io.ReadAll(rc)
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	t.Fatalf("%s has no %s", zp, name)
	return ""
}

func TestLicensePolicyParsesAndListsTheThreeSets(t *testing.T) {
	path := filepath.Join(realRepoRoot(t), licensePolicyFile)
	if _, err := licensecheck.LoadPolicy(path); err != nil {
		t.Fatalf("LoadPolicy(%s): %v", path, err)
	}
	sets := policySets(t, path)
	want := map[string][]string{
		"allowed":         {"MIT", "MIT-0", "BSD-2-Clause", "BSD-3-Clause", "ISC", "Apache-2.0", "0BSD", "Zlib", "CC0-1.0", "Unlicense"},
		"ruling-required": {"MPL-2.0", "unrecognised"},
		"refused":         {"GPL", "LGPL", "AGPL", "SSPL", "BUSL", "Commons-Clause", "Non-Commercial", "none"},
	}
	for k, w := range want {
		if !slices.Equal(sets[k], w) {
			t.Errorf("%s set = %v, want %v", k, sets[k], w)
		}
	}
	if !slices.Equal(want["allowed"], licensecheck.Allowed) {
		t.Errorf("licensecheck.Allowed = %v, want %v", licensecheck.Allowed, want["allowed"])
	}
}

func policySets(t *testing.T, path string) map[string][]string {
	t.Helper()
	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	sets := map[string][]string{}
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		key, val, ok := strings.Cut(strings.TrimPrefix(sc.Text(), "# "), ": ")
		if ok && strings.HasPrefix(sc.Text(), "# ") && !strings.Contains(key, " ") {
			sets[key] = strings.Fields(val)
		}
	}
	return sets
}
