//go:build !windows

// Command-line version for testing the uploader logic off Windows.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"foreverbg/uploader/core"
)

func main() {
	dir := flag.String("state", os.TempDir()+"/fbr-uploader", "state folder")
	server := flag.String("server", "", "site address")
	root := flag.String("root", "", "a folder to treat as a drive root")
	game := flag.String("game", "", "game folder chosen by the player")
	once := flag.Bool("once", true, "one pass and exit")
	force := flag.Bool("force", false, "re-send even if unchanged")
	dump := flag.Bool("dump", false, "print the window state as JSON and exit")
	flag.Parse()
	u := core.New(*dir)
	u.Addon = bundledAddon()
	if *server != "" {
		u.Cfg.Server = *server
	}
	if *game != "" {
		u.Cfg.GameDirs = []string{*game}
	}
	drives := []string{}
	if *root != "" {
		drives = append(drives, *root)
	}
	for {
		u.Pass(drives, *force)
		if *dump {
			b, _ := json.MarshalIndent(u.View(), "", " ")
			fmt.Println(string(b))
			return
		}
		s := u.Status()
		fmt.Printf("found=%v last=%q new=%d err=%q\n", s.Found, s.LastChar, s.LastNew, s.LastError)
		if *once {
			return
		}
		time.Sleep(10 * time.Second)
	}
}
