package main

import (
	"context"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// Each Neovim the launcher starts listens on a socket of its own, so that
// closing the project can ask it to quit. Every Ghostty window belongs to one
// process, so Hyprland cannot say which window a Neovim is in. A link named
// after the window's address leads to the socket instead.

// editorDir returns the directory of the sockets and links, or "" if there is
// nowhere to put them.
func editorDir() string {
	runtime := os.Getenv("XDG_RUNTIME_DIR")
	if runtime == "" {
		return ""
	}
	return filepath.Join(runtime, "project-launcher")
}

// editorCommand returns the command that starts Neovim, and the socket it will
// listen on. It leaves the socket out when it cannot be had, because opening
// the project matters more.
func editorCommand() (command []string, socket string) {
	dir := editorDir()
	if dir == "" || os.MkdirAll(dir, 0o700) != nil {
		return []string{"nvim"}, ""
	}
	removeDeadEditors(dir)
	socket = filepath.Join(dir, strconv.FormatInt(time.Now().UnixNano(), 36)+".sock")
	return []string{"nvim", "--listen", socket}, socket
}

// removeDeadEditors removes the links and sockets that no Neovim answers on.
func removeDeadEditors(dir string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, e := range entries {
		path := filepath.Join(dir, e.Name())
		if e.Type()&(os.ModeSymlink|os.ModeSocket) != 0 && !answers(path) {
			_ = os.Remove(path)
		}
	}
}

// answers reports whether a Neovim is listening on the socket.
func answers(socket string) bool {
	conn, err := net.DialTimeout("unix", socket, time.Second)
	if err != nil {
		return false
	}
	conn.Close()
	return true
}

// linkEditor notes that the Neovim on the socket is in the window with the
// given address.
func linkEditor(address, socket string) error {
	link := filepath.Join(editorDir(), address)
	// An earlier window can have had the same address.
	_ = os.Remove(link)
	if err := os.Symlink(socket, link); err != nil {
		return fmt.Errorf("noting the editor's window: %w", err)
	}
	return nil
}

// editorIn returns the socket of the Neovim in the window with the given
// address, or "" if the launcher started none there or it has quit.
func editorIn(address string) string {
	dir := editorDir()
	if dir == "" {
		return ""
	}
	link := filepath.Join(dir, address)
	if !answers(link) {
		return ""
	}
	return link
}

// quitExpr makes Neovim quit, asking about running terminal jobs and unsaved
// changes first. `:confirm qall` alone would end the jobs without a word.
//
// It is an expression rather than keys, because what keys do depends on the
// mode: in a prompt that is already open they would answer it, and the rest
// would edit the buffer. That prompt is mode "r", and is left alone. The quit
// is scheduled so that the reply does not wait for the user's answer.
const quitExpr = `luaeval('vim.schedule(function() ` +
	`if vim.api.nvim_get_mode().mode:sub(1, 1) == "r" then return end ` +
	`for _, buf in ipairs(vim.api.nvim_list_bufs()) do ` +
	`if vim.bo[buf].buftype == "terminal" and vim.fn.jobwait({ vim.bo[buf].channel }, 0)[1] == -1 then ` +
	`if vim.fn.confirm("A terminal job is still running. Quit anyway?", "&Yes\n&No", 2) ~= 1 then return end ` +
	`break end end ` +
	`vim.cmd("confirm qall") ` +
	`end)')`

// askToQuit asks the Neovim on the socket to quit. It does not wait for it to
// have done so.
func askToQuit(socket string) error {
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "nvim", "--server", socket, "--remote-expr", quitExpr).CombinedOutput()
	if err != nil {
		return fmt.Errorf("asking the editor to quit: %w: %s", err, strings.TrimSpace(string(out)))
	}
	return nil
}
