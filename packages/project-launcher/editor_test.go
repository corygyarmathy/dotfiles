package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

// startEditor starts a Neovim as the launcher does, in an XDG_RUNTIME_DIR of
// its own, and returns its socket. It gets a terminal from script(1),
// because without one Neovim does not wait at a prompt.
func startEditor(t *testing.T) (socket string) {
	t.Helper()
	shortRuntimeDir(t)
	return startEditorHere(t)
}

// startEditorHere is startEditor in the XDG_RUNTIME_DIR there is already.
func startEditorHere(t *testing.T) (socket string) {
	t.Helper()
	t.Setenv("HOME", os.Getenv("XDG_RUNTIME_DIR"))
	t.Setenv("TERM", "xterm-256color")

	args, socket := editorCommand()
	if socket == "" {
		t.Fatalf("Neovim would start as %q", args)
	}
	command := strings.Join(append(args, "--clean", "-n"), " ")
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
	waitForRunning(t, socket, true)
	// Neovim outlives its terminal while it waits at a prompt.
	pid, err := strconv.Atoi(eval(t, socket, "getpid()"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = syscall.Kill(pid, syscall.SIGKILL) })
	return socket
}

func waitForRunning(t *testing.T, socket string, want bool) {
	t.Helper()
	for deadline := time.Now().Add(10 * time.Second); answers(socket) != want; time.Sleep(20 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatalf("Neovim running is %v, want %v", !want, want)
		}
	}
}

func eval(t *testing.T, socket string, expr string) string {
	t.Helper()
	out, err := exec.Command("nvim", "--server", socket, "--remote-expr", expr).CombinedOutput()
	if err != nil {
		t.Fatalf("evaluating %s: %v: %s", expr, err, out)
	}
	return strings.TrimSpace(string(out))
}

func TestEditorQuitsWithNothingUnsaved(t *testing.T) {
	socket := startEditor(t)
	if err := askToQuit(socket); err != nil {
		t.Fatal(err)
	}
	waitForRunning(t, socket, false)
}

func TestEditorKeepsUnsavedChanges(t *testing.T) {
	socket := startEditor(t)
	eval(t, socket, `setline(1, "unsaved")`)

	// Twice, because the second finds the first one's prompt open.
	for i := 0; i < 2; i++ {
		if err := askToQuit(socket); err != nil {
			t.Fatal(err)
		}
	}
	if got := eval(t, socket, "mode()"); got != "r" {
		t.Errorf("Neovim is in mode %q, want a prompt", got)
	}
	if got := eval(t, socket, "getline(1)"); got != "unsaved" {
		t.Errorf("the buffer holds %q", got)
	}
}

func TestEditorKeepsRunningTerminalJobs(t *testing.T) {
	socket := startEditor(t)
	eval(t, socket, `execute("terminal sleep 60")`)

	if err := askToQuit(socket); err != nil {
		t.Fatal(err)
	}
	for deadline := time.Now().Add(10 * time.Second); eval(t, socket, "mode()") != "r"; time.Sleep(20 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatal("Neovim did not ask about the job")
		}
	}
}

func TestEditorQuitsAfterTerminalJobEnds(t *testing.T) {
	socket := startEditor(t)
	eval(t, socket, `execute("terminal true")`)
	eval(t, socket, `jobwait([&channel], 5000)`)

	if err := askToQuit(socket); err != nil {
		t.Fatal(err)
	}
	waitForRunning(t, socket, false)
}

func TestEditorIsFoundByItsWindow(t *testing.T) {
	first := startEditor(t)
	if err := linkEditor("0x1", first); err != nil {
		t.Fatal(err)
	}
	// A second editor does not disturb the first, even while that one runs on.
	second := startEditorHere(t)
	if err := linkEditor("0x2", second); err != nil {
		t.Fatal(err)
	}
	if got := editorIn("0x3"); got != "" {
		t.Errorf("a window without an editor has %q", got)
	}

	if err := askToQuit(editorIn("0x2")); err != nil {
		t.Fatal(err)
	}
	waitForRunning(t, second, false)
	if got := editorIn("0x2"); got != "" {
		t.Errorf("the window has %q after Neovim quit", got)
	}
	if editorIn("0x1") == "" {
		t.Error("the first editor is gone")
	}

	// Starting another clears away what the second left, and only that.
	editorCommand()
	if _, err := os.Lstat(filepath.Join(editorDir(), "0x2")); !os.IsNotExist(err) {
		t.Errorf("the dead link is still there: %v", err)
	}
	if editorIn("0x1") == "" {
		t.Error("the first editor's link was cleared away")
	}
}
