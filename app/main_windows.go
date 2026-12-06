//go:build windows

// Forever BG Rating: a tray app with a stats window that sends new battles
// from the addon's saved file to the rating site.
package main

import (
	"embed"
	"encoding/base64"
	"encoding/json"
	"io"
	"log"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"github.com/jchv/go-webview2"
	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"

	"foreverbg/uploader/core"
	"foreverbg/uploader/systray"
)

//go:embed icon.ico
var icon []byte

//go:embed ui/index.html
var uiTemplate string

//go:embed ui/fonts/*.woff2
var fontFS embed.FS

// uiHTML is the window page with the fonts inlined (the page is loaded from a
// string, so it cannot fetch files).
var uiHTML = func() string {
	h := uiTemplate
	for key, f := range map[string]string{"F400C": "cyrillic-400", "F400L": "latin-400", "F700C": "cyrillic-700", "F700L": "latin-700"} {
		b, _ := fontFS.ReadFile("ui/fonts/philosopher-" + f + "-normal.woff2")
		h = strings.ReplaceAll(h, "{{"+key+"}}", base64.StdEncoding.EncodeToString(b))
	}
	return h
}()

var version = "1.1.0" // set by the release build: -ldflags "-X main.version=..."

const (
	appName   = "ForeverBGRating"
	exeName   = "ForeverBGRatingUploader.exe"
	runKey    = `Software\Microsoft\Windows\CurrentVersion\Run`
	repoURL   = "https://github.com/SWITER92/forever-bg-rating"
	every     = 15 * time.Second
	showEvent = `Local\ForeverBGRatingUploaderShow`
	quitEvent = `Local\ForeverBGRatingUploaderQuit` // a newer copy asks the running one to make way
)

var (
	user32          = windows.NewLazySystemDLL("user32.dll")
	procShowWindow  = user32.NewProc("ShowWindow")
	procSetForegrnd = user32.NewProc("SetForegroundWindow")
	installedPath   string
)

func appDir() string {
	d := os.Getenv("LOCALAPPDATA")
	if d == "" {
		d, _ = os.UserConfigDir()
	}
	return filepath.Join(d, appName)
}

func msg(text string, warn bool) {
	t, _ := windows.UTF16PtrFromString(text)
	c, _ := windows.UTF16PtrFromString("Forever BG Rating")
	var flags uint32 = 0x40
	if warn {
		flags = 0x30
	}
	windows.MessageBox(0, t, c, flags|0x10000)
}

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	tmp := dst + ".new"
	out, err := os.Create(tmp)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	out.Close()
	_ = os.Remove(dst)
	return os.Rename(tmp, dst)
}

// selfInstall copies the program into %LOCALAPPDATA%\ForeverBGRating and
// starts it from there. Returns true when this copy should exit.
func selfInstall() bool {
	exe, err := os.Executable()
	if err != nil {
		return false
	}
	target := filepath.Join(appDir(), exeName)
	installedPath = target
	if strings.EqualFold(filepath.Clean(exe), filepath.Clean(target)) {
		return false
	}
	// a copy is already running from the installed place: ask it to quit so
	// this (usually newer) file can take its place, then start from there
	if signal(quitEvent) {
		for i := 0; i < 50 && copyFile(exe, target) != nil; i++ {
			time.Sleep(200 * time.Millisecond)
		}
	} else if signalRunning() {
		// a version from before the quit signal: it holds the file
		if copyFile(exe, target) != nil {
			msgBox("Forever BG Rating", "Сначала закрой старую версию программы: значок у часов → «Выход». Потом запусти этот файл снова.")
		}
		return true
	}
	_ = os.MkdirAll(appDir(), 0o755)
	if err := copyFile(exe, target); err != nil {
		log.Printf("install failed: %v", err)
		installedPath = exe
		return false
	}
	setAutostart(true)
	if err := exec.Command(target, "--first-run").Start(); err != nil {
		log.Printf("start installed copy: %v", err)
		return false
	}
	return true
}

func setAutostart(on bool) {
	k, _, err := registry.CreateKey(registry.CURRENT_USER, runKey, registry.SET_VALUE|registry.QUERY_VALUE)
	if err != nil {
		return
	}
	defer k.Close()
	if on {
		_ = k.SetStringValue(appName, `"`+installedPath+`" --tray`)
	} else {
		_ = k.DeleteValue(appName)
	}
}

func isAutostart() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	_, _, err = k.GetStringValue(appName)
	return err == nil
}

func registryRoots() []string {
	var out []string
	try := func(path, name string) {
		for _, access := range []uint32{registry.QUERY_VALUE | registry.WOW64_32KEY, registry.QUERY_VALUE | registry.WOW64_64KEY} {
			k, err := registry.OpenKey(registry.LOCAL_MACHINE, path, access)
			if err != nil {
				continue
			}
			if v, _, err := k.GetStringValue(name); err == nil && v != "" {
				v = filepath.Clean(v)
				out = append(out, v, filepath.Dir(v))
			}
			k.Close()
		}
	}
	try(`SOFTWARE\Blizzard Entertainment\World of Warcraft`, "InstallPath")
	try(`SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\World of Warcraft`, "InstallLocation")
	return out
}

func fixedDrives() []string {
	var out []string
	mask, _ := windows.GetLogicalDrives()
	for i := 2; i < 26; i++ {
		if mask&(1<<uint(i)) == 0 {
			continue
		}
		d := string(rune('A'+i)) + `:\`
		p, _ := windows.UTF16PtrFromString(d)
		if windows.GetDriveType(p) == windows.DRIVE_FIXED {
			out = append(out, d)
		}
	}
	return out
}

func pickFolder() string {
	ps := `Add-Type -AssemblyName System.Windows.Forms;` +
		`$f = New-Object System.Windows.Forms.FolderBrowserDialog;` +
		`$f.Description = 'Выбери папку World of Warcraft (в ней лежат папки клиентов, например _retail_)';` +
		`$f.ShowNewFolderButton = $false;` +
		`[Console]::OutputEncoding = [Text.Encoding]::UTF8;` +
		`if ($f.ShowDialog() -eq 'OK') { $f.SelectedPath }`
	cmd := exec.Command("powershell", "-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-Command", ps)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000}
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

func openURL(u string) {
	verb, _ := windows.UTF16PtrFromString("open")
	file, _ := windows.UTF16PtrFromString(u)
	_ = windows.ShellExecute(0, verb, file, nil, nil, windows.SW_SHOWNORMAL)
}

// ---------------------------------------------------------------- one copy only

var procDwmSetAttr = windows.NewLazySystemDLL("dwmapi.dll").NewProc("DwmSetWindowAttribute")

// themeWindow paints the Windows title bar and window border in the
// program's colours instead of the system accent colour. Windows 10 only
// takes the dark title bar; the colours need Windows 11.
func themeWindow(hwnd uintptr) {
	set := func(attr uintptr, v uint32) {
		procDwmSetAttr.Call(hwnd, attr, uintptr(unsafe.Pointer(&v)), 4)
	}
	rgb := func(r, g, b uint32) uint32 { return r | g<<8 | b<<16 } // COLORREF is 0x00BBGGRR
	set(20, 1)                                                     // DWMWA_USE_IMMERSIVE_DARK_MODE
	set(19, 1)                                                     // the same on Windows 10 before 20H1
	set(34, rgb(0x6b, 0x52, 0x26))                                 // DWMWA_BORDER_COLOR: the gold edge of the frames
	set(35, rgb(0x14, 0x10, 0x0c))                                 // DWMWA_CAPTION_COLOR: dark stone
	set(36, rgb(0xff, 0xd2, 0x4a))                                 // DWMWA_TEXT_COLOR: gold
}

// signal sets a named event of the running copy, if there is one.
func signal(event string) bool {
	name, _ := windows.UTF16PtrFromString(event)
	h, err := windows.OpenEvent(0x0002 /* EVENT_MODIFY_STATE */, false, name)
	if err != nil {
		return false
	}
	defer windows.CloseHandle(h)
	return windows.SetEvent(h) == nil
}

func msgBox(title, text string) {
	t, _ := windows.UTF16PtrFromString(title)
	m, _ := windows.UTF16PtrFromString(text)
	windows.MessageBox(0, m, t, windows.MB_OK|windows.MB_ICONINFORMATION)
}

// signalRunning asks an already running copy to show its window.
func signalRunning() bool {
	name, _ := windows.UTF16PtrFromString(showEvent)
	h, err := windows.OpenEvent(0x0002 /* EVENT_MODIFY_STATE */, false, name)
	if err != nil {
		return false
	}
	defer windows.CloseHandle(h)
	return windows.SetEvent(h) == nil
}

// ---------------------------------------------------------------- the window

type app struct {
	u        *core.Uploader
	kick     chan bool
	mu       sync.Mutex
	wv       webview2.WebView
	firstRun bool
}

func (a *app) send(force bool) {
	select {
	case a.kick <- force:
	default:
	}
}

func (a *app) refreshWindow() {
	a.mu.Lock()
	w := a.wv
	a.mu.Unlock()
	if w != nil {
		w.Dispatch(func() { w.Eval("window.fbrUpdate && window.fbrUpdate()") })
	}
}

func (a *app) state() string {
	v := a.u.View()
	v.Version, v.Autostart, v.FirstRun = version, isAutostart(), a.firstRun
	b, _ := json.Marshal(v)
	return string(b)
}

func (a *app) action(name, arg string) string {
	switch name {
	case "send":
		a.send(true)
	case "site":
		openURL(a.u.Cfg.Server)
	case "profile":
		openURL(strings.TrimRight(a.u.Cfg.Server, "/") + "/?p=" + url.QueryEscape(arg) + "#player")
	case "github":
		openURL(repoURL)
	case "folder":
		openURL(appDir())
	case "autostart":
		setAutostart(arg == "on")
	case "autoaddon":
		a.u.Cfg.NoAutoAddon = arg != "on"
		a.u.SaveConfig()
		a.send(true)
		time.Sleep(time.Second)
	case "pick":
		if p := pickFolder(); p != "" {
			a.u.Cfg.GameDirs = []string{p}
			a.u.SaveConfig()
			a.send(true)
			time.Sleep(2 * time.Second)
		}
	}
	return "{}"
}

func (a *app) openWindow() {
	a.mu.Lock()
	if a.wv != nil {
		hwnd := uintptr(a.wv.Window())
		a.mu.Unlock()
		procShowWindow.Call(hwnd, 9) // SW_RESTORE
		procSetForegrnd.Call(hwnd)
		return
	}
	a.mu.Unlock()
	go func() {
		runtime.LockOSThread()
		defer runtime.UnlockOSThread()
		w := webview2.NewWithOptions(webview2.WebViewOptions{
			AutoFocus: true,
			DataPath:  filepath.Join(appDir(), "webview"),
			WindowOptions: webview2.WindowOptions{
				Title: "Forever BG Rating", Width: 1180, Height: 760, IconId: 2, Center: true,
			},
		})
		if w == nil {
			msg("Не удалось открыть окно: в Windows нет компонента Microsoft Edge WebView2.\n\n"+
				"Сейчас откроется страница Microsoft, откуда его можно поставить. Отправка боёв при этом продолжает работать.", true)
			openURL("https://go.microsoft.com/fwlink/p/?LinkId=2124703")
			return
		}
		w.SetSize(1000, 640, webview2.HintMin)
		themeWindow(uintptr(w.Window()))
		_ = w.Bind("fbrState", a.state)
		_ = w.Bind("fbrSite", a.u.SitePlayer)
		_ = w.Bind("fbrAction", a.action)
		w.SetHtml(uiHTML)
		a.mu.Lock()
		a.wv = w
		a.mu.Unlock()
		w.Run()
		a.mu.Lock()
		a.wv = nil
		a.firstRun = false
		a.mu.Unlock()
		w.Destroy()
	}()
}

// ---------------------------------------------------------------- main

func main() {
	_ = os.MkdirAll(appDir(), 0o755)
	if f, err := os.OpenFile(filepath.Join(appDir(), "uploader.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644); err == nil {
		if st, _ := f.Stat(); st != nil && st.Size() > 1<<20 {
			_ = f.Truncate(0)
		}
		log.SetOutput(f)
	}
	if selfInstall() {
		return
	}
	mutexName, _ := windows.UTF16PtrFromString(`Local\ForeverBGRatingUploader`)
	if _, err := windows.CreateMutex(nil, false, mutexName); err == windows.ERROR_ALREADY_EXISTS {
		signalRunning()
		return
	}
	evName, _ := windows.UTF16PtrFromString(showEvent)
	ev, _ := windows.CreateEvent(nil, 0, 0, evName)
	qName, _ := windows.UTF16PtrFromString(quitEvent)
	qev, _ := windows.CreateEvent(nil, 0, 0, qName)

	a := &app{u: core.New(appDir()), kick: make(chan bool, 1)}
	a.u.Addon = bundledAddon()
	a.u.Extra = registryRoots
	arg := ""
	if len(os.Args) > 1 {
		arg = os.Args[1]
	}
	a.firstRun = arg == "--first-run"

	go func() {
		runtime.LockOSThread()
		systray.Run(func() { a.trayReady() }, func() {})
		os.Exit(0)
	}()
	go func() {
		for {
			windows.WaitForSingleObject(ev, windows.INFINITE)
			a.openWindow()
		}
	}()
	go func() {
		windows.WaitForSingleObject(qev, windows.INFINITE)
		log.Printf("a newer copy asked to make way")
		systray.Quit()
		time.Sleep(2 * time.Second)
		os.Exit(0)
	}()
	go func() {
		force := true
		for {
			a.u.Pass(fixedDrives(), force)
			force = false
			select {
			case f := <-a.kick:
				force = f
			case <-time.After(every):
			}
		}
	}()
	if arg != "--tray" {
		a.openWindow()
	}
	select {}
}

var stateText = map[string]string{
	"nogame": "Не нашёл журнал аддона", "network": "Сайт недоступен, попробую позже", "rate": "Слишком часто, подожду",
	"other_install": "Персонаж привязан к другой установке", "edited": "Журнал изменён, сайт не принял",
}

func (a *app) trayReady() {
	systray.SetIcon(icon)
	systray.SetTooltip("Forever BG Rating")
	mOpen := systray.AddMenuItem("Открыть окно", "")
	mStatus := systray.AddMenuItem("Ищу игру…", "")
	mStatus.Disable()
	systray.AddSeparator()
	mSend := systray.AddMenuItem("Отправить сейчас", "")
	mSite := systray.AddMenuItem("Открыть сайт", "")
	systray.AddSeparator()
	mQuit := systray.AddMenuItem("Выход", "")

	a.u.OnState = func(s core.Status) {
		t := "Слежу за журналом аддона"
		switch {
		case s.LastError != "":
			if x := stateText[s.LastError]; x != "" {
				t = x
			} else {
				t = "Сайт не принял журнал"
			}
		case !s.LastOK.IsZero():
			t = "Отправлено в " + s.LastOK.Format("15:04")
		case len(s.Found) == 0:
			t = "Ищу игру…"
		}
		mStatus.SetTitle(t)
		systray.SetTooltip("Forever BG Rating\n" + t)
		a.refreshWindow()
	}
	for {
		select {
		case <-mOpen.ClickedCh:
			a.openWindow()
		case <-mSend.ClickedCh:
			a.send(true)
		case <-mSite.ClickedCh:
			openURL(a.u.Cfg.Server)
		case <-mQuit.ClickedCh:
			systray.Quit()
			return
		}
	}
}
