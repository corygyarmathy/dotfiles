package main

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
)

// runPick is the entry point for the `pick` subcommand. It discovers
// projects, presents them via rofi, and switches to the chosen workspace
// (creating and seeding it on first open).
func runPick() error {
	projects, err := discoverProjects()
	if err != nil {
		return err
	}
	if len(projects) == 0 {
		return fmt.Errorf("no projects found in %v", projectDirs())
	}

	choice, err := rofiPick(projects)
	if err != nil {
		return err
	}
	if choice == nil {
		// User dismissed the picker; not an error.
		return nil
	}
	return openProject(*choice)
}

// openProject switches to a project's workspace, seeding it if it has no
// windows.
func openProject(p Project) error {
	// The workspace has no windows until the first one maps, so opening the
	// project again before then would seed it twice.
	unlock, err := lockProject(p)
	if err != nil {
		return err
	}
	defer unlock()

	windows, err := windowsOn(p.Workspace())
	if err != nil {
		return err
	}

	if err := switchToWorkspace(p.Workspace()); err != nil {
		return err
	}

	// Not when the workspace is new: an empty one stays for as long as it is
	// on screen.
	if len(windows) == 0 {
		if err := initWorkspace(p); err != nil {
			return fmt.Errorf("seeding workspace: %w", err)
		}
	}
	return nil
}

// lockProject waits for any other launcher that is opening the project.
func lockProject(p Project) (unlock func(), err error) {
	dir := filepath.Join(os.Getenv("XDG_RUNTIME_DIR"), "project-launcher")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, fmt.Errorf("locking the project: %w", err)
	}
	f, err := os.OpenFile(filepath.Join(dir, p.Slug+".lock"), os.O_WRONLY|os.O_CREATE, 0o600)
	if err != nil {
		return nil, fmt.Errorf("locking the project: %w", err)
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX); err != nil {
		f.Close()
		return nil, fmt.Errorf("locking the project: %w", err)
	}
	return func() { f.Close() }, nil
}

// rofiPick shows the picker with the given projects and returns the chosen
// project. A nil project (with nil error) signals the user dismissed the
// picker without selecting anything.
//
// It goes through `rofi-menu` rather than calling rofi directly: rofi is
// the menu system for every list this
// desktop asks the user to pick from, and a menu that sets its own flags is
// a second menu system. rofi-menu is also where the flags this picker used to
// need live now - it turns off history and sidebar-mode, which is what the
// note below about -format i was working around.
//
// We still match the returned string against the input list rather than using
// -format i, which gives actionable error messages when something genuinely
// goes wrong.
func rofiPick(projects []Project) (*Project, error) {
	// Build both the input list (one project name per line) and a reverse
	// lookup from name back to project. Project names come from directory
	// basenames, which we've already verified are unique by slug, so the
	// map cannot collide.
	var input bytes.Buffer
	byName := make(map[string]*Project, len(projects))
	for i := range projects {
		input.WriteString(projects[i].Name)
		input.WriteByte('\n')
		byName[projects[i].Name] = &projects[i]
	}

	cmd := exec.Command("rofi-menu", "Project")
	cmd.Stdin = &input

	// Capture stderr separately so we can surface any rofi diagnostics
	// rather than swallowing them.
	var stderr bytes.Buffer
	cmd.Stderr = &stderr

	out, err := cmd.Output()
	if err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok && exitErr.ExitCode() == 1 {
			// rofi-menu passes rofi's exit 1 through: dismissed without
			// selecting.
			return nil, nil
		}
		stderrMsg := strings.TrimSpace(stderr.String())
		if stderrMsg != "" {
			return nil, fmt.Errorf("running rofi-menu: %w (stderr: %s)", err, stderrMsg)
		}
		return nil, fmt.Errorf("running rofi-menu: %w", err)
	}

	selection := strings.TrimSpace(string(out))
	if selection == "" {
		return nil, nil
	}

	project, ok := byName[selection]
	if !ok {
		// This usually means rofi-menu returned a filter string that didn't
		// match any item (e.g. user typed a non-matching query and pressed
		// Enter). Surface it rather than silently exit so the user knows
		// why nothing happened.
		return nil, fmt.Errorf("rofi-menu returned %q which is not a known project", selection)
	}
	return project, nil
}
