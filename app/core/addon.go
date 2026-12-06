package core

// Installing and updating the ForeverBGRating addon. The program carries the
// addon of its own release and puts it into the game's AddOns folder, so a
// player only has to run the program.
//
// It only ever writes its own folder, Interface\AddOns\ForeverBGRating, and
// only in these clients:
//   - the WoW Forever client folder (_forever_);
//   - any other client where the addon is already installed or has saved a
//     journal, so a copy the player put there himself stays up to date.
// Retail, Classic and other clients without the addon are never touched.

import (
	"io/fs"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const AddonName = "ForeverBGRating"

// AddonPack is the addon bundled with the program: FS holds the folder
// ForeverBGRating with its files, Version comes from its .toc.
type AddonPack struct {
	FS      fs.FS
	Version string
}

// AddonInfo describes the addon in one game client.
type AddonInfo struct {
	Client  string `json:"client"`  // the client folder, e.g. ...\World of Warcraft\_forever_
	Version string `json:"version"` // installed version, "" if none
	Did     string `json:"did"`     // "installed", "updated" or "error" on the last check, else ""
	At      int64  `json:"at"`
	Err     string `json:"err,omitempty"`
}

// isClient tells a game client folder (_retail_, _forever_, ...) or one that
// already holds Interface or WTF.
func isClient(p string) bool {
	b := strings.ToLower(filepath.Base(p))
	if len(b) > 2 && strings.HasPrefix(b, "_") && strings.HasSuffix(b, "_") {
		return true
	}
	for _, d := range []string{"Interface", "WTF"} {
		if st, err := os.Stat(filepath.Join(p, d)); err == nil && st.IsDir() {
			return true
		}
	}
	return false
}

// clientDirs lists client folders in the roots (a root may be a World of
// Warcraft folder or a client folder itself).
func clientDirs(roots []string) []string {
	seen := map[string]bool{}
	var out []string
	add := func(p string) {
		k := strings.ToLower(filepath.Clean(p))
		if !seen[k] {
			seen[k] = true
			out = append(out, filepath.Clean(p))
		}
	}
	for _, r := range roots {
		if isClient(r) {
			add(r)
			continue
		}
		ents, _ := os.ReadDir(r)
		for _, e := range ents {
			if e.IsDir() && isClient(filepath.Join(r, e.Name())) {
				add(filepath.Join(r, e.Name()))
			}
		}
	}
	return out
}

// addonTargets picks the clients the program looks after.
func addonTargets(roots, saved []string) []string {
	seen := map[string]bool{}
	var out []string
	add := func(p string) {
		k := strings.ToLower(filepath.Clean(p))
		if !seen[k] {
			seen[k] = true
			out = append(out, filepath.Clean(p))
		}
	}
	for _, c := range clientDirs(roots) {
		if strings.EqualFold(filepath.Base(c), "_forever_") {
			add(c)
		} else if _, err := os.Stat(filepath.Join(c, "Interface", "AddOns", AddonName, AddonName+".toc")); err == nil {
			add(c)
		}
	}
	// client\WTF\Account\<acc>\SavedVariables\ForeverBGRating.lua
	for _, f := range saved {
		c := f
		for i := 0; i < 5; i++ {
			c = filepath.Dir(c)
		}
		add(c)
	}
	return out
}

// TocVersion reads "## Version:" from a .toc file's text.
func TocVersion(toc []byte) string {
	for _, ln := range strings.Split(string(toc), "\n") {
		ln = strings.TrimSpace(ln)
		if strings.HasPrefix(ln, "## Version:") {
			return strings.TrimSpace(strings.TrimPrefix(ln, "## Version:"))
		}
	}
	return ""
}

func installedVersion(client string) string {
	b, err := os.ReadFile(filepath.Join(client, "Interface", "AddOns", AddonName, AddonName+".toc"))
	if err != nil {
		return ""
	}
	v := TocVersion(b)
	if v == "" {
		v = "0"
	}
	return v
}

// Newer reports whether version a is higher than b ("0.3.0" > "0.2.4").
func Newer(a, b string) bool {
	pa, pb := strings.Split(a, "."), strings.Split(b, ".")
	for i := 0; i < len(pa) || i < len(pb); i++ {
		var x, y int
		if i < len(pa) {
			x, _ = strconv.Atoi(pa[i])
		}
		if i < len(pb) {
			y, _ = strconv.Atoi(pb[i])
		}
		if x != y {
			return x > y
		}
	}
	return false
}

// installAddon writes the bundled addon into the client. The new copy is
// written next to the old one first and swapped in by renaming, so a failure
// half way never leaves a broken addon behind.
func installAddon(pack *AddonPack, client string) error {
	addons := filepath.Join(client, "Interface", "AddOns")
	if err := os.MkdirAll(addons, 0o755); err != nil {
		return err
	}
	tmp := filepath.Join(addons, "."+AddonName+".new")
	old := filepath.Join(addons, "."+AddonName+".old")
	dst := filepath.Join(addons, AddonName)
	os.RemoveAll(tmp)
	os.RemoveAll(old)
	err := fs.WalkDir(pack.FS, AddonName, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel := strings.TrimPrefix(strings.TrimPrefix(p, AddonName), "/")
		target := filepath.Join(tmp, filepath.FromSlash(rel))
		if d.IsDir() {
			return os.MkdirAll(target, 0o755)
		}
		b, err := fs.ReadFile(pack.FS, p)
		if err != nil {
			return err
		}
		return os.WriteFile(target, b, 0o644)
	})
	if err != nil {
		os.RemoveAll(tmp)
		return err
	}
	if _, err := os.Stat(dst); err == nil {
		if err := os.Rename(dst, old); err != nil {
			os.RemoveAll(tmp)
			return err
		}
	}
	if err := os.Rename(tmp, dst); err != nil {
		os.Rename(old, dst) // put the old one back
		os.RemoveAll(tmp)
		return err
	}
	os.RemoveAll(old)
	return nil
}

// syncAddon installs or updates the addon where needed and records what it
// found for the window.
func (u *Uploader) syncAddon(roots, saved []string) {
	if u.Addon == nil {
		return
	}
	var infos []AddonInfo
	for _, c := range addonTargets(roots, saved) {
		have := installedVersion(c)
		info := AddonInfo{Client: c, Version: have}
		if !u.Cfg.NoAutoAddon && (have == "" || Newer(u.Addon.Version, have)) {
			if err := installAddon(u.Addon, c); err != nil {
				info.Did, info.Err = "error", err.Error()
				u.addEvent(Event{At: time.Now().Unix(), Char: c, Code: "addon_error"})
			} else {
				info.Version, info.At = u.Addon.Version, time.Now().Unix()
				info.Did = "updated"
				if have == "" {
					info.Did = "installed"
				}
				u.addEvent(Event{At: time.Now().Unix(), Char: u.Addon.Version, Code: "addon_" + info.Did})
			}
		}
		infos = append(infos, info)
	}
	// keep "installed/updated" visible until the next program start
	u.mu.Lock()
	prev := map[string]AddonInfo{}
	for _, p := range u.addons {
		prev[strings.ToLower(p.Client)] = p
	}
	for i, in := range infos {
		if p, ok := prev[strings.ToLower(in.Client)]; ok && in.Did == "" && p.Did != "" && p.Did != "error" {
			infos[i].Did, infos[i].At = p.Did, p.At
		}
	}
	u.addons = infos
	u.mu.Unlock()
}
