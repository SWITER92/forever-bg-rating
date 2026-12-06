package core

import (
	"os"
	"path/filepath"
	"testing"
	"testing/fstest"
)

func pack(v string) *AddonPack {
	return &AddonPack{Version: v, FS: fstest.MapFS{
		"ForeverBGRating/ForeverBGRating.toc": {Data: []byte("## Interface: 16001\n## Version: " + v + "\n")},
		"ForeverBGRating/Core.lua":            {Data: []byte("-- core " + v)},
	}}
}

func TestSyncAddon(t *testing.T) {
	root := filepath.Join(t.TempDir(), "World of Warcraft")
	forever := filepath.Join(root, "_forever_")
	retail := filepath.Join(root, "_retail_")
	classic := filepath.Join(root, "_classic_")
	for _, d := range []string{forever, filepath.Join(retail, "Interface", "AddOns", "Other"), classic} {
		os.MkdirAll(d, 0o755)
	}
	// the player put an old copy into Classic himself
	os.MkdirAll(filepath.Join(classic, "Interface", "AddOns", AddonName), 0o755)
	os.WriteFile(filepath.Join(classic, "Interface", "AddOns", AddonName, AddonName+".toc"), []byte("## Version: 0.2.4\n"), 0o644)
	os.WriteFile(filepath.Join(classic, "Interface", "AddOns", AddonName, "Old.lua"), []byte("x"), 0o644)

	u := New(t.TempDir())
	u.Addon = pack("0.3.0")
	u.syncAddon([]string{root}, nil)

	if v := installedVersion(forever); v != "0.3.0" {
		t.Fatalf("forever: %q", v)
	}
	if v := installedVersion(classic); v != "0.3.0" {
		t.Fatalf("classic update: %q", v)
	}
	if _, err := os.Stat(filepath.Join(classic, "Interface", "AddOns", AddonName, "Old.lua")); err == nil {
		t.Fatal("old files left behind")
	}
	if _, err := os.Stat(filepath.Join(retail, "Interface", "AddOns", AddonName)); err == nil {
		t.Fatal("retail must not be touched")
	}
	if ents, _ := os.ReadDir(filepath.Join(forever, "Interface", "AddOns")); len(ents) != 1 {
		t.Fatalf("leftovers in AddOns: %v", ents)
	}
	got := map[string]string{}
	for _, a := range u.addons {
		got[filepath.Base(a.Client)] = a.Did
	}
	if got["_forever_"] != "installed" || got["_classic_"] != "updated" || len(got) != 2 {
		t.Fatalf("infos: %v", got)
	}

	// same version again: nothing to do, status kept from the last change
	u.syncAddon([]string{root}, nil)
	if u.addons[0].Did == "" {
		t.Fatal("status lost")
	}
	// a newer copy already installed is never downgraded
	os.WriteFile(filepath.Join(forever, "Interface", "AddOns", AddonName, AddonName+".toc"), []byte("## Version: 0.9.0\n"), 0o644)
	u2 := New(t.TempDir())
	u2.Addon = pack("0.3.0")
	u2.syncAddon([]string{root}, nil)
	if v := installedVersion(forever); v != "0.9.0" {
		t.Fatalf("downgraded to %q", v)
	}
	// switched off: nothing is written
	os.RemoveAll(filepath.Join(forever, "Interface"))
	u3 := New(t.TempDir())
	u3.Addon = pack("0.3.0")
	u3.Cfg.NoAutoAddon = true
	u3.syncAddon([]string{root}, nil)
	if installedVersion(forever) != "" {
		t.Fatal("installed while switched off")
	}
	// a client found only through its saved journal
	beta := filepath.Join(root, "_classic_beta_")
	sv := filepath.Join(beta, "WTF", "Account", "ACC", "SavedVariables", SVName)
	os.MkdirAll(filepath.Dir(sv), 0o755)
	os.WriteFile(sv, []byte("x"), 0o644)
	u4 := New(t.TempDir())
	u4.Addon = pack("0.3.0")
	u4.syncAddon(nil, []string{sv})
	if installedVersion(beta) != "0.3.0" {
		t.Fatal("client with a journal not updated")
	}
}

func TestNewer(t *testing.T) {
	for _, c := range []struct {
		a, b string
		want bool
	}{{"0.3.0", "0.2.4", true}, {"0.2.4", "0.3.0", false}, {"0.3.0", "0.3.0", false}, {"0.10.0", "0.9.9", true}, {"1.0", "0.9.9", true}, {"0.3.0", "0", true}} {
		if Newer(c.a, c.b) != c.want {
			t.Errorf("Newer(%s,%s)", c.a, c.b)
		}
	}
}
