# ADR 0015: A lock update ships only what changes a host

- **Status:** Accepted
- **Date:** 2026-12-24
- **Related Artefacts:**
    - Supersedes: ADR 0001 §2, on when a lock update opens no pull request
    - Implemented by: `.github/workflows/flake-update.yml`, `.github/workflows/closure-changes.py`
    - Spec: #534

## Context

ADR 0001 opens no pull request when a lock update leaves every host's closure identical. That was implemented as `nix store diff-closures` printing nothing, which is a different question, and wrong in both directions:

- **It hid changes.** `diff-closures` lists only versions and sizes, so a changed config file, unit or script was skipped until some later update also moved a package.
- **It shipped nothing.** Moving nixpkgs changes the system's version label and nixpkgs' own source, and both are listed. Of the 30 lock updates merged up to 21 December, 10 listed only those, on `rpi01`. Of the three rebuilt to check, two had changed nothing and one hid a rebuilt `wpa_supplicant`.

Comparing store paths does not answer it either. The updated build comes from a modified checkout, so its recorded revision, and the hash of everything that depends on it, always differs.

## Decision

A lock update opens a pull request when the content of something a host runs or reads has changed, and not because an input moved. The files that differ between the two builds are compared with store hashes and revisions blanked out, ignoring documentation, caches derived from store paths, and the source of nixpkgs and of this repository.

Whatever is not known to be noise counts as a change. The list of noise is in `closure-changes.py`.

## Consequences

**Positive**

- A module fix reaches the hosts the night it lands, whether or not a package moves with it.
- A pull request and a deployment mean that something changed, and the commit says what: the packages that moved or, where none did, the files.

**Negative**

- `flake.lock` on `master` can trail upstream while nothing changes, and so can the nixpkgs revision a host reports and the one its flake registry gives `nix run nixpkgs#...`.
- When a package moves on a host, the commit does not list the configuration files that changed beside it.
- New kinds of noise will open needless pull requests until they are added to the list.

## Alternatives considered

- **Open one whenever `flake.lock` changes.** Simplest, and hides nothing. Rejected because inputs move almost daily, so the hosts would redeploy without anything on them having changed.
- **Keep the package diff and drop the label and source lines.** Stops the empty deployments, but skips every configuration change.
- **Build both sides from checkouts that record the same revision, and compare store paths.** No list of noise to keep. Rejected because it builds systems nobody deploys, and a rebuilt dependency still changes every path above it.
