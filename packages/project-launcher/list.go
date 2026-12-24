package main

import (
	"encoding/json"
	"fmt"
	"os"
)

// listEntry is one line of `list`, which Quickshell's launcher reads.
type listEntry struct {
	Name string `json:"name"`
	Slug string `json:"slug"`
	Open bool   `json:"open"`
}

// runList prints every project, and whether it has a workspace.
func runList() error {
	projects, err := discoverProjects()
	if err != nil {
		return err
	}
	var workspaces []workspaceState
	if err := hyprctlJSON(&workspaces, "workspaces"); err != nil {
		return err
	}
	open := make(map[string]bool, len(workspaces))
	for _, w := range workspaces {
		open[w.Name] = true
	}

	enc := json.NewEncoder(os.Stdout)
	for _, p := range projects {
		if err := enc.Encode(listEntry{Name: p.Name, Slug: p.Slug, Open: open[p.Workspace()]}); err != nil {
			return err
		}
	}
	return nil
}

// runOpen switches to the project with the given slug.
func runOpen(slug string) error {
	projects, err := discoverProjects()
	if err != nil {
		return err
	}
	for _, p := range projects {
		if p.Slug == slug {
			return openProject(p)
		}
	}
	return fmt.Errorf("no project %q in %v", slug, projectDirs())
}
