// Package core finds the addon's saved file, reads the ready-made exports the
// addon writes on logout, and sends new battles to the rating site.
package core

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const DefaultServer = "http://185.125.100.30:8081"
const SVName = "ForeverBGRating.lua"

type Config struct {
	Server   string   `json:"server"`
	GameDirs []string `json:"gameDirs"` // chosen by the player when auto search finds nothing
	// NoAutoAddon turns off installing and updating the addon in the game folder.
	NoAutoAddon bool `json:"noAutoAddon,omitempty"`
}

type CharState struct {
	SentSeq  int    `json:"sentSeq"`
	LastAt   int64  `json:"lastAt"`
	LastNew  int    `json:"lastNew"`
	LastCode string `json:"lastCode"`
}

type State struct {
	Files map[string]string       `json:"files"` // file -> "mtime:size" already handled
	Chars map[string]*CharState   `json:"chars"`
}

// Status is what the tray shows.
type Status struct {
	Found     []string
	LastChar  string // character of the last successful upload
	LastNew   int    // battles the site accepted in it
	LastOK    time.Time
	LastError string // "", "nogame", "network", or the site's code
	When      time.Time
}

type Uploader struct {
	Dir     string // where config.json / state.json live
	Cfg     Config
	St      State
	Extra   func() []string // extra roots (registry on Windows)
	Client  *http.Client
	roots   []string
	rootsAt time.Time
	exports map[string]Export // latest journal of every character seen
	events  []Event
	site    map[string]siteEntry
	mu      sync.Mutex
	status  Status
	OnState func(Status)
	Addon   *AddonPack  // the addon bundled with the program, if any
	addons  []AddonInfo // what the last addon check found
}

func New(dir string) *Uploader {
	u := &Uploader{Dir: dir, Client: &http.Client{Timeout: 30 * time.Second}}
	u.Cfg = Config{Server: DefaultServer}
	u.St = State{Files: map[string]string{}, Chars: map[string]*CharState{}}
	readJSON(filepath.Join(dir, "config.json"), &u.Cfg)
	readJSON(filepath.Join(dir, "state.json"), &u.St)
	if u.Cfg.Server == "" {
		u.Cfg.Server = DefaultServer
	}
	if u.St.Files == nil {
		u.St.Files = map[string]string{}
	}
	if u.St.Chars == nil {
		u.St.Chars = map[string]*CharState{}
	}
	u.exports = map[string]Export{}
	u.site = map[string]siteEntry{}
	return u
}

func readJSON(path string, v any) {
	if b, err := os.ReadFile(path); err == nil {
		_ = json.Unmarshal(b, v)
	}
}

func writeJSON(path string, v any) {
	_ = os.MkdirAll(filepath.Dir(path), 0o755)
	b, _ := json.MarshalIndent(v, "", "  ")
	tmp := path + ".tmp"
	if os.WriteFile(tmp, b, 0o644) == nil {
		_ = os.Rename(tmp, path)
	}
}

func (u *Uploader) SaveConfig() { writeJSON(filepath.Join(u.Dir, "config.json"), u.Cfg) }
func (u *Uploader) saveState()  { writeJSON(filepath.Join(u.Dir, "state.json"), u.St) }

func (u *Uploader) Status() Status {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.status
}

func (u *Uploader) setStatus(f func(*Status)) {
	u.mu.Lock()
	f(&u.status)
	s := u.status
	u.mu.Unlock()
	if u.OnState != nil {
		u.OnState(s)
	}
}

// ---------------------------------------------------------------- finding the game

var skipDirs = map[string]bool{"windows": true, "$recycle.bin": true, "system volume information": true,
	"programdata": true, "users": true, "recovery": true, "perflogs": true, "msocache": true}

// WowRoots returns folders that look like a World of Warcraft install.
func WowRoots(drives []string, extra []string) []string {
	seen := map[string]bool{}
	var out []string
	add := func(p string) {
		p = filepath.Clean(p)
		k := strings.ToLower(p)
		if seen[k] {
			return
		}
		if st, err := os.Stat(p); err == nil && st.IsDir() {
			seen[k] = true
			out = append(out, p)
		}
	}
	for _, e := range extra {
		add(e)
	}
	for _, d := range drives {
		for _, sub := range []string{"World of Warcraft", `Program Files (x86)\World of Warcraft`, `Program Files\World of Warcraft`,
			`Games\World of Warcraft`, `Battle.net\World of Warcraft`, `Blizzard\World of Warcraft`} {
			add(filepath.Join(d, filepath.FromSlash(strings.ReplaceAll(sub, `\`, "/"))))
		}
		// two levels deep: X:\Something\World of Warcraft
		lvl1, _ := os.ReadDir(d)
		for _, a := range lvl1 {
			if !a.IsDir() || skipDirs[strings.ToLower(a.Name())] {
				continue
			}
			p1 := filepath.Join(d, a.Name())
			if strings.Contains(strings.ToLower(a.Name()), "warcraft") {
				add(p1)
			}
			lvl2, _ := os.ReadDir(p1)
			for _, b := range lvl2 {
				if b.IsDir() && strings.Contains(strings.ToLower(b.Name()), "warcraft") {
					add(filepath.Join(p1, b.Name()))
				}
			}
		}
	}
	return out
}

// SavedFiles finds ForeverBGRating.lua under any client folder (_retail_, the
// Forever client, ...) of the given roots, or directly under a client folder.
func SavedFiles(roots []string) []string {
	var out []string
	seen := map[string]bool{}
	for _, r := range roots {
		for _, pat := range []string{
			filepath.Join(r, "*", "WTF", "Account", "*", "SavedVariables", SVName),
			filepath.Join(r, "WTF", "Account", "*", "SavedVariables", SVName),
		} {
			m, _ := filepath.Glob(pat)
			for _, f := range m {
				k := strings.ToLower(f)
				if !seen[k] {
					seen[k] = true
					out = append(out, f)
				}
			}
		}
	}
	return out
}

// ---------------------------------------------------------------- reading the saved file

var exportRe = regexp.MustCompile(`"(FBR1~(?:[^"\\]|\\.|\\\r?\n)*)"`)

// unquote reverses Lua string escapes as the game writes them.
func unquote(s string) string {
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c != '\\' || i+1 >= len(s) {
			b.WriteByte(c)
			continue
		}
		i++
		switch n := s[i]; n {
		case 'n', '\n':
			b.WriteByte('\n')
		case '\r':
			if i+1 < len(s) && s[i+1] == '\n' {
				i++
			}
			b.WriteByte('\n')
		case 'r':
			b.WriteByte('\r')
		case 't':
			b.WriteByte('\t')
		case '\\', '"', '\'':
			b.WriteByte(n)
		default:
			if n >= '0' && n <= '9' {
				j := i
				for j < len(s) && j < i+3 && s[j] >= '0' && s[j] <= '9' {
					j++
				}
				v, _ := strconv.Atoi(s[i:j])
				b.WriteByte(byte(v))
				i = j - 1
			} else {
				b.WriteByte(n)
			}
		}
	}
	return b.String()
}

type Export struct {
	Char    string
	Text    string
	LastSeq int
	Count   int
}

func ParseExports(data []byte) []Export {
	var out []Export
	for _, m := range exportRe.FindAllSubmatch(data, -1) {
		text := unquote(string(m[1]))
		lines := strings.Split(strings.TrimSpace(text), "\n")
		head := strings.Split(lines[0], "~")
		if len(head) != 3 || len(lines) < 2 {
			continue
		}
		last := strings.Split(lines[len(lines)-1], "~")
		seq := 0
		if len(last) > 1 {
			seq, _ = strconv.Atoi(last[1])
		}
		out = append(out, Export{Char: decodeField(head[2]), Text: text, LastSeq: seq, Count: len(lines) - 1})
	}
	return out
}

func decodeField(s string) string {
	re := regexp.MustCompile(`%([0-9A-F]{2})`)
	return re.ReplaceAllStringFunc(s, func(x string) string {
		v, _ := strconv.ParseUint(x[1:], 16, 8)
		return string(rune(v))
	})
}

// ---------------------------------------------------------------- sending

type uploadResult struct {
	OK       bool   `json:"ok"`
	Code     string `json:"code"`
	Accepted int    `json:"accepted"`
	Known    int    `json:"known"`
	Seq      int    `json:"seq"`
	Detail   string `json:"detail"`
}

var ErrNetwork = errors.New("network")

func (u *Uploader) send(text string) (*uploadResult, error) {
	req, _ := http.NewRequest("POST", strings.TrimRight(u.Cfg.Server, "/")+"/api/upload", bytes.NewBufferString(text))
	req.Header.Set("Content-Type", "text/plain; charset=utf-8")
	req.Header.Set("User-Agent", "ForeverBGRatingUploader/1")
	resp, err := u.Client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrNetwork, err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	var r uploadResult
	if err := json.Unmarshal(body, &r); err != nil {
		return nil, fmt.Errorf("%w: HTTP %d", ErrNetwork, resp.StatusCode)
	}
	return &r, nil
}

// ---------------------------------------------------------------- one pass

// Pass looks for the saved files and sends whatever is new. force re-reads
// files even if they did not change.
func (u *Uploader) Pass(drives []string, force bool) {
	var extra []string
	if u.Extra != nil {
		extra = u.Extra()
	}
	// looking through the drives is slow-ish, so do it every 10 minutes,
	// on demand, or while nothing has been found yet
	rescan := force || u.roots == nil || len(u.status.Found) == 0 || time.Since(u.rootsAt) > 10*time.Minute
	if rescan {
		u.roots = WowRoots(drives, append(append([]string{}, u.Cfg.GameDirs...), extra...))
		u.rootsAt = time.Now()
	}
	all := append(append([]string{}, u.roots...), u.Cfg.GameDirs...)
	files := SavedFiles(all)
	if rescan || u.addons == nil {
		u.syncAddon(all, files)
	}
	u.setStatus(func(s *Status) {
		s.Found = files
		if len(files) > 0 && s.LastError == "nogame" {
			s.LastError = ""
		}
	})
	if len(files) == 0 {
		u.setStatus(func(s *Status) { s.LastError = "nogame" })
		return
	}
	changed := false
	for _, f := range files {
		st, err := os.Stat(f)
		if err != nil {
			continue
		}
		mt := fmt.Sprintf("%d:%d", st.ModTime().UnixNano(), st.Size())
		if !force && u.St.Files[f] == mt {
			continue
		}
		data, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		allSent := true
		for _, ex := range ParseExports(data) {
			u.mu.Lock()
			u.exports[ex.Char] = ex
			u.mu.Unlock()
			cs := u.St.Chars[ex.Char]
			if cs == nil {
				cs = &CharState{}
				u.St.Chars[ex.Char] = cs
			}
			if ex.LastSeq <= cs.SentSeq && !force {
				continue
			}
			r, err := u.send(ex.Text)
			if err != nil {
				allSent = false
				u.setStatus(func(s *Status) { s.LastError = "network"; s.When = time.Now() })
				u.addEvent(Event{At: time.Now().Unix(), Char: ex.Char, Code: "network"})
				continue
			}
			cs.LastAt, cs.LastCode = time.Now().Unix(), r.Code
			u.addEvent(Event{At: time.Now().Unix(), Char: ex.Char, New: r.Accepted, Code: r.Code})
			u.forgetSite(ex.Char)
			if r.OK {
				cs.SentSeq, cs.LastNew = ex.LastSeq, r.Accepted
				ch, n := ex.Char, r.Accepted
				u.setStatus(func(s *Status) {
					s.LastChar, s.LastNew, s.LastOK, s.LastError, s.When = ch, n, time.Now(), "", time.Now()
				})
			} else {
				code := r.Code
				u.setStatus(func(s *Status) { s.LastError = code; s.When = time.Now() })
				if code == "rate" {
					allSent = false
				}
			}
			changed = true
		}
		if allSent {
			u.St.Files[f] = mt
			changed = true
		}
	}
	if changed {
		u.saveState()
	}
}

// ---------------------------------------------------------------- for the window

type Event struct {
	At   int64  `json:"at"`
	Char string `json:"char"`
	New  int    `json:"new"`
	Code string `json:"code"`
}

func (u *Uploader) addEvent(e Event) {
	u.mu.Lock()
	u.events = append(u.events, e)
	if len(u.events) > 50 {
		u.events = u.events[len(u.events)-50:]
	}
	u.mu.Unlock()
}

type View struct {
	Version   string      `json:"version"`
	Server    string      `json:"server"`
	GameDirs  []string    `json:"gameDirs"`
	Found     []string    `json:"found"`
	State     string      `json:"state"` // ok, nogame, network, or a site code
	LastChar  string      `json:"lastChar"`
	LastNew   int         `json:"lastNew"`
	LastOK    int64       `json:"lastOk"`
	Chars     []Character `json:"chars"`
	Sent      map[string]int `json:"sent"`
	Events    []Event     `json:"events"`
	Autostart bool        `json:"autostart"`
	Addon     []AddonInfo `json:"addon"`
	AddonVer  string      `json:"addonVer"`
	AutoAddon bool        `json:"autoAddon"`
	FirstRun  bool        `json:"firstRun"`
}

func (u *Uploader) View() View {
	u.mu.Lock()
	defer u.mu.Unlock()
	v := View{Server: u.Cfg.Server, GameDirs: u.Cfg.GameDirs, Found: u.status.Found, State: u.status.LastError,
		LastChar: u.status.LastChar, LastNew: u.status.LastNew, Sent: map[string]int{}}
	if v.State == "" {
		v.State = "ok"
	}
	if !u.status.LastOK.IsZero() {
		v.LastOK = u.status.LastOK.Unix()
	}
	for _, ex := range u.exports {
		v.Chars = append(v.Chars, ParseJournal(ex))
	}
	sort.Slice(v.Chars, func(i, j int) bool {
		a, b := v.Chars[i], v.Chars[j]
		if len(a.Battles) > 0 && len(b.Battles) > 0 {
			return a.Battles[0].EnterAt > b.Battles[0].EnterAt
		}
		return a.ID < b.ID
	})
	for k, cs := range u.St.Chars {
		v.Sent[k] = cs.SentSeq
	}
	for i := len(u.events) - 1; i >= 0; i-- {
		v.Events = append(v.Events, u.events[i])
	}
	v.Addon = append([]AddonInfo{}, u.addons...)
	v.AutoAddon = !u.Cfg.NoAutoAddon
	if u.Addon != nil {
		v.AddonVer = u.Addon.Version
	}
	return v
}

type siteEntry struct {
	at   time.Time
	body []byte
}

func (u *Uploader) forgetSite(id string) {
	u.mu.Lock()
	delete(u.site, id)
	u.mu.Unlock()
}

// SitePlayer returns the site's profile JSON for a character ("null" if the
// site does not know it yet), cached for a minute.
func (u *Uploader) SitePlayer(id string) string {
	u.mu.Lock()
	if e, ok := u.site[id]; ok && time.Since(e.at) < time.Minute {
		u.mu.Unlock()
		return string(e.body)
	}
	u.mu.Unlock()
	resp, err := u.Client.Get(strings.TrimRight(u.Cfg.Server, "/") + "/api/player/" + url.PathEscape(id))
	if err != nil {
		return `{"error":"network"}`
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode == 404 {
		body = []byte("null")
	} else if resp.StatusCode != 200 || !json.Valid(body) {
		return `{"error":"network"}`
	}
	u.mu.Lock()
	u.site[id] = siteEntry{time.Now(), body}
	u.mu.Unlock()
	return string(body)
}
