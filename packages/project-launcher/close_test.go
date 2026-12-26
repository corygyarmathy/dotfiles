package main

import (
	"encoding/json"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"testing"
)

// fakeHyprland answers hyprctl's queries from files, and its command socket by
// noting each dispatch. It shows what is sent, not that Hyprland accepts it.
type fakeHyprland struct {
	t   *testing.T
	dir string

	mu         sync.Mutex
	dispatches []string
	windows    []string
	// staysOpen is a window that ignores being closed.
	staysOpen string
}

var closeRe = regexp.MustCompile(`^hl\.dsp\.window\.close\(\{ window = "address:(0x\w+)" \}\)$`)

// startHyprland opens the project "example" with the given windows. It uses the
// XDG_RUNTIME_DIR that startEditor made.
func startHyprland(t *testing.T, staysOpen string, windows ...string) *fakeHyprland {
	t.Helper()
	runtime := os.Getenv("XDG_RUNTIME_DIR")
	h := &fakeHyprland{t: t, dir: filepath.Join(runtime, "hypr", "test"), staysOpen: staysOpen, windows: windows}
	for _, dir := range []string{h.dir, filepath.Join(runtime, "projects", "example")} {
		if err := os.MkdirAll(dir, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	// Called as `hyprctl -j <query>`.
	script := "#!/bin/sh\nexec cat \"" + h.dir + "/$2.json\"\n"
	if err := os.WriteFile(filepath.Join(h.dir, "hyprctl"), []byte(script), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", h.dir+":"+os.Getenv("PATH"))
	t.Setenv("HYPRLAND_INSTANCE_SIGNATURE", "test")
	t.Setenv("PROJECT_LAUNCHER_DIRS", filepath.Join(runtime, "projects"))
	h.focusWorkspace("example")
	h.writeClients()

	listener, err := net.Listen("unix", filepath.Join(h.dir, ".socket.sock"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { listener.Close() })
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			buf := make([]byte, 4096)
			n, _ := conn.Read(buf)
			h.dispatch(strings.TrimPrefix(string(buf[:n]), "dispatch "))
			_, _ = conn.Write([]byte("ok"))
			conn.Close()
		}
	}()
	return h
}

func (h *fakeHyprland) write(query string, v any) {
	data, err := json.Marshal(v)
	if err != nil {
		h.t.Error(err)
		return
	}
	// Renamed into place, so that a query never reads half a file.
	path := filepath.Join(h.dir, query+".json")
	if err := os.WriteFile(path+".new", data, 0o600); err != nil {
		h.t.Error(err)
	}
	if err := os.Rename(path+".new", path); err != nil {
		h.t.Error(err)
	}
}

func (h *fakeHyprland) focusWorkspace(name string) {
	h.write("activeworkspace", workspaceState{Name: name})
}

func (h *fakeHyprland) writeClients() {
	clients := []clientRef{{Address: "0xe", Workspace: workspaceState{Name: "elsewhere"}}}
	for _, address := range h.windows {
		clients = append(clients, clientRef{Address: address, Workspace: workspaceState{Name: "example"}})
	}
	h.write("clients", clients)
}

func (h *fakeHyprland) dispatch(expr string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.dispatches = append(h.dispatches, expr)
	if m := closeRe.FindStringSubmatch(expr); m != nil && m[1] != h.staysOpen {
		h.windows = slices.DeleteFunc(h.windows, func(a string) bool { return a == m[1] })
		h.writeClients()
	}
}

func (h *fakeHyprland) expect(want ...string) {
	h.t.Helper()
	h.mu.Lock()
	defer h.mu.Unlock()
	if !slices.Equal(h.dispatches, want) {
		h.t.Errorf("dispatched %q, want %q", h.dispatches, want)
	}
}

func shortRuntimeDir(t *testing.T) {
	t.Helper()
	// Not t.TempDir: its paths can be too long for a socket.
	runtime, err := os.MkdirTemp("", "pl")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(runtime) })
	t.Setenv("XDG_RUNTIME_DIR", runtime)
}

const (
	closeA = `hl.dsp.window.close({ window = "address:0xa" })`
	closeB = `hl.dsp.window.close({ window = "address:0xb" })`
	focusA = `hl.dsp.focus({ window = "address:0xa" })`
)

// leave is sent last by every close. Hyprland decides whether it moves.
var leave = fmt.Sprintf(leaveLua, "example")

func TestCloseNamesEachWindow(t *testing.T) {
	shortRuntimeDir(t)
	h := startHyprland(t, "", "0xa", "0xb")
	if err := runClose(); err != nil {
		t.Fatal(err)
	}
	h.expect(closeA, closeB, leave)
}

func TestCloseFocusesAWindowThatStaysOpen(t *testing.T) {
	shortRuntimeDir(t)
	h := startHyprland(t, "0xa", "0xa", "0xb")
	if err := runClose(); err != nil {
		t.Fatal(err)
	}
	h.expect(closeA, closeB, focusA, leave)
}

func TestCloseNotifiesOnAnotherWorkspace(t *testing.T) {
	shortRuntimeDir(t)
	h := startHyprland(t, "0xa", "0xa")
	h.focusWorkspace("elsewhere")
	notified := filepath.Join(h.dir, "notified")
	script := "#!/bin/sh\necho \"$@\" >> \"" + notified + "\"\n"
	if err := os.WriteFile(filepath.Join(h.dir, "notify-send"), []byte(script), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := focusLeftOpen("example", []string{"0xa"}); err != nil {
		t.Fatal(err)
	}
	h.expect()
	if got, _ := os.ReadFile(notified); !strings.Contains(string(got), "example still has a window open") {
		t.Errorf("notified %q", got)
	}
}

func TestCloseAsksTheEditorToQuit(t *testing.T) {
	socket := startEditor(t)
	if err := linkEditor("0xa", socket); err != nil {
		t.Fatal(err)
	}
	h := startHyprland(t, "", "0xa", "0xb")
	if err := runClose(); err != nil {
		t.Fatal(err)
	}
	waitForRunning(t, socket, false)
	// The fake's editor window outlives Neovim, so it is focused.
	h.expect(closeB, focusA, leave)
}
