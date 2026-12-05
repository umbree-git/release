package main

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/burrowee-git/release-kit/build"
	"github.com/burrowee-git/release-kit/licensecheck"
)

const (
	licensePolicyFile  = "license-policy.txt"
	licenseNoticesFile = "THIRD_PARTY_NOTICES"
)

var licenseGate = scanLicenses

func scanLicenses(ctx context.Context, o Options, stamp string, arts []build.Artifact) (string, error) {
	pol, err := licensecheck.LoadPolicy(filepath.Join(o.RepoDir, licensePolicyFile))
	if err != nil {
		return "", fmt.Errorf("license gate: %w", err)
	}
	cache, err := goModCache(ctx, o.SrcDir)
	if err != nil {
		return "", fmt.Errorf("license gate: %w", err)
	}
	var mods []licensecheck.Module
	for _, a := range arts {
		m, err := licensecheck.ReadBinary(a.Path, cache)
		if err != nil {
			return "", fmt.Errorf("license gate: %s: %w", a.Path, err)
		}
		mods = append(mods, m...)
	}
	r := licensecheck.Scan(mods, pol)
	if err := r.Err(); err != nil {
		return "", fmt.Errorf("license gate: %w", err)
	}
	p := filepath.Join(o.OutDir, stamp, licenseNoticesFile)
	if err := os.WriteFile(p, []byte(r.Notices), 0o644); err != nil {
		return "", fmt.Errorf("license gate: %w", err)
	}
	return p, nil
}

func goModCache(ctx context.Context, srcDir string) (string, error) {
	cmd := exec.CommandContext(ctx, "go", "env", "GOMODCACHE")
	cmd.Dir = srcDir
	out, err := cmd.Output()
	if err != nil {
		return "", fmt.Errorf("go env GOMODCACHE: %w", err)
	}
	dir := strings.TrimSpace(string(out))
	if dir == "" {
		return "", fmt.Errorf("go env GOMODCACHE is empty")
	}
	return dir, nil
}
