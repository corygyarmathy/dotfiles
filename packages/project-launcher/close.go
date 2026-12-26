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

// runClose closes every window in the current project workspace, and then
// leaves it, or focuses a window that stays open. If the active workspace
// isn't a project workspace, runClose is a no-op rather than an error — making
// the keybind safe to press from anywhere.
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
	if err := focusLeftOpen(ws.Name, windows); err != nil {
		errs = append(errs, err)
	}
	if err := leaveIfEmpty(ws.Name); err != nil {
		errs = append(errs, fmt.Errorf("leaving %s: %w", ws.Name, err))
	}
	return errors.Join(errs...)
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

// leaveLua goes back to the workspace that was on the project's monitor
// before it, or failing that to the lowest-numbered one there with windows.
//
// It is one function, run inside Hyprland, so that the user cannot switch
// workspace between the check that they are still here and the move.
const leaveLua = `function()
	local here = hl.get_active_workspace()
	if not here or here.name ~= %q or not here.is_empty then return end

	local to = hl.get_last_workspace(here.monitor)
	if not to or to.is_empty or to.special or to.name == here.name
		or not to.monitor or to.monitor.name ~= here.monitor.name then
		to = nil
		for _, ws in ipairs(hl.get_workspaces()) do
			if ws.id and ws.id > 0 and not ws.is_empty and ws.monitor and ws.monitor.name == here.monitor.name
				and (not to or ws.id < to.id) then
				to = ws
			end
		end
	end
	if to then hl.dispatch(hl.dsp.focus({ workspace = to.addressable_name })) end
end`

// leaveIfEmpty leaves the named workspace, if it is focused and has no
// windows.
func leaveIfEmpty(workspace string) error {
	return hyprDispatch(fmt.Sprintf(leaveLua, workspace))
}
