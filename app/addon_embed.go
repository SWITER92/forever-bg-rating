package main

import (
	"embed"
	"io/fs"

	"foreverbg/uploader/core"
)

// The addon of this release, copied into app/addon before the build
// (see .github/workflows/release.yml), so the program can install it.
//
//go:embed all:addon
var addonFS embed.FS

func bundledAddon() *core.AddonPack {
	toc, err := addonFS.ReadFile("addon/" + core.AddonName + "/" + core.AddonName + ".toc")
	if err != nil {
		return nil
	}
	sub, err := fs.Sub(addonFS, "addon")
	if err != nil {
		return nil
	}
	return &core.AddonPack{FS: sub, Version: core.TocVersion(toc)}
}
