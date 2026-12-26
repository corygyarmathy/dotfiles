package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"time"
)

// closeWait is how long windows get to close before one that is still open is
// taken to be asking the user something.
const closeWait = time.Second

// clientRef is the minimal shape we need from hyprctl clients.
type clientRef struct {
	Address   string         `json:"address"`
	Workspace workspaceState `json:"workspace"`
}

// windowsOn returns the addresses of the windows on the named workspace.
func windowsOn(workspace string) ([]string, error) {
	var clients []clientRef
	if err := hyprctlJSON(&clients, "clients"); err != nil {
		return nil, err
	}
	var addresses []string
	for _, c := range clients {
		if c.Workspace.Name == workspace {
			addresses = append(addresses, c.Address)
		}
	}
	return addresses, nil
}

// runClose closes every window in the current project workspace, and focuses
// one that stays open. If the active workspace isn't a project workspace,
// runClose is a no-op rather than an error — making the keybind safe to press
// from anywhere.
func runClose() error {
	ws, err := activeWorkspace()
	if err != nil {
		return err
	}
	if projectFromWorkspace(ws.Name) == nil {
		return nil
	}
	windows, err := windowsOn(ws.Name)
	if err != nil {
		return err
	}

	var errs []error
	for _, address := range windows {
		// Closing the editor's window instead would bring up Ghostty's own
		// confirmation, which knows nothing of unsaved changes.
		if socket := editorIn(address); socket != "" {
			err := askToQuit(socket)
			if err == nil {
				continue
			}
			fmt.Fprintf(os.Stderr, "project-launcher: %v\n", err)
		}
		if err := hyprDispatch(fmt.Sprintf(`hl.dsp.window.close({ window = %q })`, "address:"+address)); err != nil {
			errs = append(errs, fmt.Errorf("closing %s: %w", address, err))
		}
	}
	return errors.Join(append(errs, focusLeftOpen(ws.Name, windows))...)
}

// focusLeftOpen waits for the given windows to close, and focuses the first
// that does not, so that whatever it asks is seen. If the user has gone to
// another workspace it notifies them instead: what they type there must not
// answer a prompt here.
func focusLeftOpen(workspace string, windows []string) error {
	asked := make(map[string]bool, len(windows))
	for _, address := range windows {
		asked[address] = true
	}

	for deadline := time.Now().Add(closeWait); ; time.Sleep(50 * time.Millisecond) {
		open, err := windowsOn(workspace)
		if err != nil {
			return err
		}
		left := ""
		for _, address := range open {
			if asked[address] {
				left = address
				break
			}
		}
		if left == "" {
			return nil
		}
		if time.Now().After(deadline) {
			ws, err := activeWorkspace()
			if err != nil {
				return err
			}
			if ws.Name != workspace {
				if err := exec.Command("notify-send", "--app-name=Projects", workspace+" still has a window open").Run(); err != nil {
					return fmt.Errorf("notifying that %s still has a window open: %w", workspace, err)
				}
				return nil
			}
			if err := hyprDispatch(fmt.Sprintf(`hl.dsp.focus({ window = %q })`, "address:"+left)); err != nil {
				return fmt.Errorf("focusing %s: %w", left, err)
			}
			return nil
		}
	}
}
