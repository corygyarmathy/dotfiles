package main

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// editor is the Neovim that a project's workspace is opened with. It listens
// on a socket of its own, so that closing the project can ask it to quit.
type editor struct {
	// socket is the address Neovim listens on.
	socket string
	// window is a file holding the address of the window Neovim is in. Every
	// Ghostty window belongs to one process, so Hyprland cannot say which
	// window that is.
	window string
}

func editorFor(p Project) editor {
	runtime := os.Getenv("XDG_RUNTIME_DIR")
	if runtime == "" {
		return editor{}
	}
	base := filepath.Join(runtime, "project-launcher", p.Slug)
	return editor{socket: base + ".sock", window: base + ".window"}
}

// running reports whether a Neovim is listening on the socket.
func (e editor) running() bool {
	if e.socket == "" {
		return false
	}
	conn, err := net.DialTimeout("unix", e.socket, time.Second)
	if err != nil {
		return false
	}
	conn.Close()
	return true
}

// command returns the command that starts Neovim. It leaves the socket out
// when it cannot be had, because opening the project matters more.
func (e editor) command() []string {
	plain := []string{"nvim"}
	// The project's last Neovim can outlive its workspace, if its window was
	// moved to another one. The socket and the record are still its own.
	if e.socket == "" || e.running() {
		return plain
	}
	if err := os.MkdirAll(filepath.Dir(e.socket), 0o700); err != nil {
		return plain
	}
	// A Neovim that was killed leaves these behind.
	for _, stale := range []string{e.socket, e.window} {
		if err := os.Remove(stale); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return plain
		}
	}
	return []string{"nvim", "--listen", e.socket}
}

// recordWindow notes which window Neovim is in, unless there is a note
// already: then the socket belongs to an earlier Neovim, not to this one.
func (e editor) recordWindow(address string) error {
	if e.window == "" {
		return nil
	}
	f, err := os.OpenFile(e.window, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if errors.Is(err, fs.ErrExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("recording the editor's window: %w", err)
	}
	_, err = f.WriteString(address)
	return errors.Join(err, f.Close())
}

// windowAddress returns the address of Neovim's window, or "" if Neovim is
// not running.
func (e editor) windowAddress() string {
	if !e.running() {
		return ""
	}
	address, err := os.ReadFile(e.window)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(address))
}

// quitExpr makes Neovim quit, asking about unsaved changes first.
//
// It is an expression rather than keys, because what keys do depends on the
// mode: in a prompt that is already open they would answer it, and the rest
// would edit the buffer. That prompt is mode "r", and is left alone. The quit
// is scheduled so that the reply does not wait for the user's answer.
const quitExpr = `luaeval('vim.schedule(function() ` +
	`if vim.api.nvim_get_mode().mode:sub(1, 1) ~= "r" then vim.cmd("confirm qall") end ` +
	`end)')`

// askToQuit asks Neovim to quit. It does not wait for it to have done so.
func (e editor) askToQuit() error {
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "nvim", "--server", e.socket, "--remote-expr", quitExpr).CombinedOutput()
	if err != nil {
		return fmt.Errorf("asking the editor to quit: %w: %s", err, strings.TrimSpace(string(out)))
	}
	return nil
}
