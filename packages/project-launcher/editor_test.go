package main

import (
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

// startEditor starts a project's Neovim. It gets a terminal from script(1),
// because without one Neovim does not wait at a prompt.
func startEditor(t *testing.T) editor {
	t.Helper()
	// Not t.TempDir: its paths can be too long for a socket.
	runtime, err := os.MkdirTemp("", "pl")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(runtime) })
	t.Setenv("XDG_RUNTIME_DIR", runtime)
	t.Setenv("HOME", runtime)
	t.Setenv("TERM", "xterm-256color")

	e := editorFor(Project{Slug: "example"})
	command := strings.Join(append(e.command(), "--clean", "-n"), " ")
	cmd := exec.Command("script", "--quiet", "--command", command, "/dev/null")
	// Held open, because script(1) ends the terminal's input with its own.
	if _, err := cmd.StdinPipe(); err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
	})
	waitForRunning(t, e, true)
	// Neovim outlives its terminal while it waits at a prompt.
	pid, err := strconv.Atoi(eval(t, e, "getpid()"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = syscall.Kill(pid, syscall.SIGKILL) })
	return e
}

func waitForRunning(t *testing.T, e editor, want bool) {
	t.Helper()
	for deadline := time.Now().Add(10 * time.Second); e.running() != want; time.Sleep(20 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatalf("Neovim running is %v, want %v", !want, want)
		}
	}
}

func eval(t *testing.T, e editor, expr string) string {
	t.Helper()
	out, err := exec.Command("nvim", "--server", e.socket, "--remote-expr", expr).CombinedOutput()
	if err != nil {
		t.Fatalf("evaluating %s: %v: %s", expr, err, out)
	}
	return strings.TrimSpace(string(out))
}

func TestEditorQuitsWithNothingUnsaved(t *testing.T) {
	e := startEditor(t)
	if err := e.askToQuit(); err != nil {
		t.Fatal(err)
	}
	waitForRunning(t, e, false)
}

func TestEditorKeepsUnsavedChanges(t *testing.T) {
	e := startEditor(t)
	eval(t, e, `setline(1, "unsaved")`)

	// Twice, because the second finds the first one's prompt open.
	for i := 0; i < 2; i++ {
		if err := e.askToQuit(); err != nil {
			t.Fatal(err)
		}
	}
	if got := eval(t, e, "mode()"); got != "r" {
		t.Errorf("Neovim is in mode %q, want a prompt", got)
	}
	if got := eval(t, e, "getline(1)"); got != "unsaved" {
		t.Errorf("the buffer holds %q", got)
	}
}

func TestEditorWindowIsKnownOnlyWhileItRuns(t *testing.T) {
	e := startEditor(t)
	if err := e.recordWindow("0x1"); err != nil {
		t.Fatal(err)
	}
	if got := e.windowAddress(); got != "0x1" {
		t.Errorf("the window is %q, want 0x1", got)
	}

	// Opening the project again while that Neovim runs must not take over.
	if got := e.command(); len(got) != 1 {
		t.Errorf("a second Neovim would start as %q", got)
	}
	if err := e.recordWindow("0x2"); err != nil {
		t.Fatal(err)
	}
	if got := e.windowAddress(); got != "0x1" {
		t.Errorf("the window became %q, want 0x1", got)
	}

	if err := e.askToQuit(); err != nil {
		t.Fatal(err)
	}
	waitForRunning(t, e, false)
	if got := e.windowAddress(); got != "" {
		t.Errorf("the window is %q after Neovim quit", got)
	}
}
