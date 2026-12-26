# The deployment pipeline

How a commit becomes a running machine, what runs on a schedule, and what to do when the pipeline jams.

This document describes _behaviour_. The reasoning - what was rejected, and why the design looks like this - is [ADR 0001](../../docs/adr/0001-gitops-deployment-with-a-promoted-ref.md); the gaps it does not yet close are in [the hardening plan](../../docs/plans/deployment-hardening.md). Each workflow file also carries a header comment explaining why _that file_ is shaped the way it is. Anything spanning more than one workflow belongs here instead.

## The refs

`master` is the integration branch and may be red. Nothing follows it.

**`deploy` is the fleet's contract, and the only promoted ref.** CI fast-forwards it to `master` only after every host configuration builds, so a host can never fetch a revision that fails to build for it.

| Ref      | Followed by                        | Takes a revision         |
| -------- | ---------------------------------- | ------------------------ |
| `deploy` | homelab01, homelab02, xps15, rpi01 | the night it is promoted |

There used to be a second ref, `deploy-stable`, which trailed `deploy` by 24 hours and which homelab02 followed so that the storage node soaked each revision on homelab01 first. [ADR 0002](../../docs/adr/0002-protect-at-activation-not-in-the-rollout.md) retires it: the lag measured elapsed time rather than health, nothing read the result, and it made the host holding the data the host least able to receive a considered change. Protection now happens at activation on each host instead.

`deploy` never holds a commit that is not already on `master`. It is a marker pointing into `master`'s history, and its position _is_ the deployment policy. The native operation on it is therefore `git push <sha>:refs/heads/deploy` - moving a pointer to a deliberately chosen commit - never a merge or a rebase.

The laptop follows `deploy` too, but never switches on its own: it builds in the background and waits to be told, via a waybar indicator.

## The workflows

| Workflow                    | When                                              | Does                                                                                                                    |
| --------------------------- | ------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| `ci.yml`                    | every PR and push to master                       | builds all four hosts, runs each check in `checks/` on its own runner, lints, fast-forwards `deploy`                    |
| `flake-update.yml`          | daily, 15:00 UTC                                  | `nix flake update`, rehash lock-dependent packages, per-host closure diff, PR, auto-merge on green                      |
| `package-update.yml`        | Mondays, 03:00 UTC                                | runs each package's own updater, one PR per package, auto-merged only when the package opts in via `passthru.autoMerge` |
| `dependabot-auto-merge.yml` | every Dependabot PR                               | schedules the merge; `nixos ci` is still the gate                                                                       |
| `automerge-nudge.yml`       | push to master, PR CI finishing, auto-merge armed | the merge queue: rebases the oldest armed PR onto `master`                                                              |

CI builds are pushed to a [Cachix](https://cachix.org) cache that the hosts substitute from, so a closure is built once rather than once per machine.

Lock updates auto-merge when green. Package updates do not by default - they cross an upstream release boundary, where "it built" is the weakest form of evidence. The exception is a package that opts in with `passthru.autoMerge` (currently only `caddy-with-plugins`): its diff is a version string plus a SHA no review can validate, and a stale hash keeps the whole gate red, so holding it for a human buys nothing and the `nixos ci` check remains the gate.

### Dependabot

`.github/dependabot.yml` covers the actions pinned inside these workflows - the one dependency surface the two Nix updaters cannot reach. It has no Nix ecosystem, so it never touches `flake.lock` and cannot compete with `flake-update.yml`. A second, dormant entry watches `packages/project-launcher`, which is stdlib-only today.

Action bumps auto-merge without being read, which is a deliberate trade rather than laziness: the diff is a SHA, so review conveys nothing, and the safety comes from a 7-day `cooldown` instead - long enough that the ecosystem finds a compromised release before this repo consumes it, and short enough that nothing rots. Security updates bypass the cooldown by design. Majors are split into their own PR so a break is attributable to one action rather than a batch of six.

That last point matters more here than it looks. A pull request only ever runs three of the seven pinned actions, so a bump to `create-github-app-token`, `upload-artifact`, `download-artifact` or `create-pull-request` goes green from a workflow that never executed it - see the invariant below.

### Code scanning

CodeQL runs on every PR and weekly, over `actions`, `go` and `python`. It is **not** in this directory: it uses GitHub's _default setup_, so the workflow is generated and versioned server-side rather than committed here. Reading `.github/workflows/` therefore does not tell you the whole CI story. The config is still inspectable from the CLI, which is the intended way to audit it:

```
gh api repos/{owner}/{repo}/code-scanning/default-setup
```

Default setup rather than advanced is deliberate. Advanced setup would put a generated `codeql.yml` here - satisfying the same config-as-code instinct as the rest of the repo - at the cost of three more SHA-pinned actions for Dependabot to bump and ownership of keeping the CodeQL bundle current. It buys custom queries, `paths-ignore` and custom build steps, none of which this repo needs. The two settings that actually matter, `query_suite` and `threat_model`, are configurable in default setup anyway.

**`query_suite` is `extended`, `threat_model` is `remote`.** The threat model is the interesting one, and it is set that way from evidence rather than by default. `remote_and_local` was tried on 2026-08-17: it marks local files, argv and environment variables as tainted, which sounds right for a repo whose Python is almost entirely local-input CLI tools. It produced 54 alerts, all of them false positives:

- two `py/command-line-injection` rated _critical_, both at a `subprocess.run` taking an argv **list** with no `shell=True`. There is no shell to inject into. (A real but much smaller nit does live there: no `--` separator, so a filename starting with `-` would be read as an `ffprobe` flag.)
- around fifty `py/path-injection`, mostly in `publish-filter.py`, where every write goes through `Path.name`. That discards all directory components, so traversal is structurally impossible - CodeQL simply cannot see `.name` as a sanitizer.

The reason it is all noise is that `remote_and_local` assumes an attacker who controls local files, argv or env, and for these tools the operator supplying those paths is a systemd unit with fixed arguments. There is no privilege boundary for the taint to cross. Reverting to `remote` returns the repo to zero alerts while `extended` keeps the broader non-taint queries. A permanently noisy Security tab is worse than a quiet one, because it is the one you stop reading.

**Do not expect CodeQL to protect `publish-filter.py`**, which now lives in the [garden repository](https://github.com/corygyarmathy/digital-garden) and is outside this scan entirely. Its failure mode is publishing a note that was never marked for publication, which is a logic property, not a taint path. Its real controls are tests: the garden repository's `filter` check, which its `master` ruleset requires through the `garden ci` status check before anything merges, and the VM test in `checks/` here, which exercises the publish boundary end to end at the locked revision. The `remote_and_local` experiment above is evidence for leaning on tests rather than against it.

### How a night runs

All times Perth (UTC+8), which is what the hosts are set to. Each host adds up to 10 minutes of jitter.

| Perth | UTC   | Event                                                                                                                                                 |
| ----- | ----- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| 23:00 | 15:00 | `flake-update` opens its PR; on green it auto-merges, and that push to `master` triggers `ci.yml`, which promotes `deploy`                            |
| 04:00 | 20:00 | homelab01 fetches `deploy` and rebuilds                                                                                                               |
| 04:15 | 20:15 | homelab02 fetches `deploy` and rebuilds                                                                                                               |
| 04:30 | 20:30 | rpi01 fetches `deploy`, rebuilds and reboots, with no activation protection ([ADR 0009](../../docs/adr/0009-an-appliance-runs-its-boards-release.md)) |

Both servers land on the same revision the same night. The 15 minute offset is not a soak and is not load-bearing - homelab01 mounts NFS from homelab02, and two servers rebooting into a new kernel simultaneously is worth avoiding for its own sake.

## Invariants that will bite you

**The gate job name is a required status check.** `nixos ci` in `ci.yml` is the context named by the `protect-main` ruleset. Rename the job and every merge blocks, with no bypass, until the ruleset is updated to match. Treat the two as a pair.

**A PR must be up to date with `master` before it can merge.** `protect-main` sets `strict_required_status_checks_policy`, so GitHub will not merge a branch whose base has moved since its last green run. This costs an "Update branch" click whenever two PRs are in flight at once, and it buys the thing the gate is supposed to guarantee: a PR builds `refs/pull/N/merge`, its head merged into `master` _as of that run_, so without the strict policy two independently-green PRs can merge minutes apart and produce a `master` tree that nothing ever built. That happened on 2026-08-16 - #24 and #25 landed 33 seconds apart, and #24's CI run started before #25 existed. For a PR with auto-merge armed, `automerge-nudge` (below) does that click.

**The master build is not the PR build run twice.** `self.rev` is baked into `system.configurationRevision`, so the toplevel store path is a function of the commit SHA, and a squash merge always mints a new one. Master's toplevel has never been built at PR time even when the tree is identical - the run substitutes the closure and builds the rev-dependent tail on top. It is what puts the promoted closure in Cachix, so it stays even though the strict policy above already settled which _tree_ lands.

**Arming auto-merge puts a PR in the merge queue, and the queue force-pushes its branch.** `gh pr merge --auto --rebase` is the whole interface. `automerge-nudge` rebases the armed PRs onto `master` one at a time, oldest armed first, and each merge brings up the next; one that conflicts or fails `nixos ci` is skipped until that is fixed. After a rebase your local branch is stale, so `git pull --rebase` before adding to it. PRs that are not armed are never touched, and Dependabot maintains its own. GitHub's own queue is only offered on organization-owned repositories. [`automerge-nudge.sh`](automerge-nudge.sh) has the rules.

**`automerge-nudge.yml` may only be started by the events its Actions policy lists.** GitHub [blocks `pull_request_target` on public repositories](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target#default-policy-for-pull_request_target) unless a policy allows it, so `automerge-nudge-events` (Settings -> Actions -> Policies) does, for that workflow alone. It is an allowlist, so a trigger added to the workflow has to be added there too; a blocked run shows as `startup_failure` with no jobs, and only its page on github.com gives the reason. The exception is safe because the job checks out only `master` and never runs a pull request's code. Keep it that way: it holds a token that can push, and the default block no longer covers it. `gh api repos/{owner}/{repo}/actions/policies` lists the policies.

**A check runs only when something it depends on changed.** Each check's result is pushed to Cachix, so a later run whose inputs are identical downloads the pass. A flaky check that passed once therefore stays green until its inputs change; to run it again, use `nix build --rebuild .#checks.x86_64-linux.<name>`. On master, `lint` and the checks are skipped altogether when [`already-tested.sh`](already-tested.sh) finds that the pull request passed on exactly the files that landed; otherwise everything runs.

**The checks are one job per check, and the matrix naming them is audited.** `checks` is a matrix over the names in `checks/matrix.json`, each shard running `nix build .#checks.x86_64-linux.<name>`. It replaced a single `flake-check` job running `nix flake check --max-jobs 5`, which was as slow as the sum of its tests and had twice grown past the host build it is meant to fit inside. Sharded, the gate is bounded by the _slowest_ check (`upgrade-verify`, ~2.5m) rather than by their total, at the cost of runner-minutes that are free on a public repository.

Naming the shards rather than discovering them is what keeps that saving: discovery costs a serialised nix evaluation ahead of every shard, which is most of what sharding just bought back. The names live in `checks/matrix.json` rather than in `ci.yml`, so adding a check does not edit a workflow; `ci.yml`'s `plan` job validates them before any shard runs. The price of naming is that a check added to `checks/default.nix` and not to `checks/matrix.json` silently stops running, so the `lint` job asserts the two lists are identical and fails if they are not. If you add a check, add it in both places - CI will tell you if you forget, which is the point.

**`lint` covers what sharding stopped doing.** Building checks by attribute path no longer evaluates the flake as a whole, and that side effect was worth keeping. Only `devShells`, `packages` and `apps` actually lost coverage - `checks` has the matrix, `nixosConfigurations` has the build matrix, `overlays` is applied by every host build, and `formatter` is exercised by `nix fmt -- --ci` in the same job - so `lint` evaluates those three by attribute and nothing else.

**It is deliberately not `nix flake check --no-build`.** That is what it started as, and it cannot work here: stylix reads a base16 scheme through import-from-derivation, so evaluating any host needs that derivation _built_, and `--no-build` forbids exactly that. It fails with `path '...-base16-schemes-....drv' is not valid`. The trap is that it passes on a developer's machine, where the path is already in the store from the last host build - the failure appears only on a clean runner.

**VM runtime still depends on KVM.** With `/dev/kvm` the behaviour tests are around a minute each; without it QEMU falls back to TCG emulation and the same tests take long enough to matter for a gate that also has to promote. Each shard logs which case it is in rather than failing either way, so a gate that suddenly got slow says why in its own output. Adding a test that needs several minutes is now a decision about that one shard rather than about the whole job, but it is still a decision about the nightly lock PR's auto-merge latency. The `monitoring` test shortens the warning route's production `group_wait` via `warningGroupWait` rather than waiting out five minutes; the `5m` value itself is pinned structurally by the `amtool` check.

**Never create a branch under `deploy/`.** Git stores refs as paths, so `deploy/my-branch` turns `refs/heads/deploy` into a directory and promotion fails with `directory file conflict` for as long as that branch exists. The `reserve-deploy-namespace` ruleset blocks this at the server; the failure is obscure enough to be worth naming twice.

**`deploy` rejects non-fast-forward pushes, with zero bypass actors.** Not even an admin, `GITHUB_TOKEN`, or the promote App in the next invariant can force-push or delete it. This is deliberate, and it means the recovery below requires temporarily relaxing a ruleset - there is no way around it from the client side.

**`deploy` accepts a push from exactly one identity, and it is not `GITHUB_TOKEN`.** The only bypass actor on the `restrict-deploy-updates` ruleset is the promote App, a GitHub App that exists for this one push. `promote` mints a token for it that is revoked when the job ends. Every PAT is refused, yours included, and so is the AFK runner's App: never put another App on that list, because a bypass covers everything that App does. It is a second ruleset because a bypass applies to a whole ruleset, and the invariant above has to stay true. [ADR 0014](../../docs/adr/0014-promote-moves-deploy-as-a-dedicated-github-app.md) has the reasoning. Until #215 closes, the deploy key this replaced is also still accepted, as the way back.

**The promote App's key lives in the `deploy` environment, never in the repository's secrets.** The environment admits only runs whose ref is `master`, so a workflow edited on a branch cannot read the key: a `pull_request` run has the ref `refs/pull/N/merge`. A repository secret has no such limit. Runs that execute `master`'s own workflows are admitted, `pull_request_target` and schedules included, so no job but `promote` may name this environment.

**That does not make workflow edits safe.** A workflow on a branch still runs with the repository's other secrets before anyone reviews it, and one that reaches `master` can use the App. That is why `.github/workflows/` stays on the AFK path denylist (`docs/agents/triage-labels.md`).

**Promotion is deliberately not a force push.** `ci.yml` pushes without `--force`, so a `deploy` that has diverged, or a re-run of an older commit, fails the job loudly rather than discarding what is there or moving the fleet backwards. A red promote step is the pipeline working.

**A build that failed on a download is retried once; nothing else is.** Every `nix build` in these workflows goes through [`.github/workflows/nix-build.sh`](nix-build.sh), which runs it a second time when Nix reports a failed cache download or an unreadable source archive, and leaves a warning on the run naming the error. A red job carrying that warning failed after a retry, so suspect the network before the tree. Any other failure, a flaky test included, is red the first time. The script says why it does not use `--fallback`.

**A `flake-update` run that opens no PR is usually correct.** It opens one only when something on a host really changed, not whenever an input moved: [ADR 0015](../../docs/adr/0015-a-lock-update-ships-only-what-changes-a-host.md).

**`flake.lock` is CI's to move.** Running `nix flake update` by hand only creates a conflict with the nightly PR.

**`flake-update.yml` checks out and opens its PR with `FLAKE_UPDATE_TOKEN`, not `GITHUB_TOKEN`.** GitHub suppresses workflow events on PRs opened by `GITHUB_TOKEN`, so `ci.yml` would never run, the required check would never arrive, and the PR would be unmergeable forever.

**`dependabot-auto-merge.yml` needs `FLAKE_UPDATE_TOKEN` in _Dependabot_ secrets, not Actions secrets.** Workflow runs triggered by Dependabot read from a separate secret store and get a read-only `GITHUB_TOKEN`; the same name set under Actions resolves to empty there. The workflow fails with an explicit message rather than an opaque `gh` auth error, and it is not a required check, so the PR just sits unmerged. Note this is also why Dependabot PRs run without `CACHIX_AUTH_TOKEN` - harmless, because both `cachix-action` steps are `skipPush` against a public cache and the one real push is `continue-on-error`. They build slower, not wrong.

**Auto-merge must be enabled by the PAT, for the same reason the PR is opened by it.** An auto-merge inherits the actor that enabled it, so a `GITHUB_TOKEN` merge lands on `master` without triggering `ci.yml` - `promote` never runs and `deploy` silently stops tracking `master`. An actions-only bump changes no host's closure, so nothing would look broken until an unrelated merge fast-forwarded past it.

**Not every check on a PR comes from this directory.** CodeQL runs as GitHub default setup, configured server-side, so `Analyze (actions|go|python)` and `CodeQL` appear on every PR with no corresponding file here. They are not required checks and cannot block a merge; `nixos ci` is still the only gate. See "Code scanning" above for how to read the config.

**`nixos ci` passing does not mean a bumped action works.** On a pull request `ci.yml` runs only `checkout`, `nix-installer-action` and `cachix-action`. `create-github-app-token` first runs in `promote`, after the merge, so a bad bump there is a red `promote` and a fleet that stays where it is until it is reverted. `upload-artifact`, `download-artifact` and `create-pull-request` appear exclusively in `flake-update.yml` and `package-update.yml`, which are `schedule` + `workflow_dispatch` and never fire on a pull request. A green gate on any of the four is a check that tested something else. Expect a failure in the last three at 15:00 UTC the next day, and revert rather than debug forward.

## Knowing whether it worked

Hosts export deployment state as node_exporter textfile metrics from `nixos-upgrade.service`'s `ExecStopPost` (see `modules/services/monitoring/deploy-metrics.nix`), alerted through the Prometheus and Alertmanager stack that already runs on both servers.

| Alert                | Catches                                                    |
| -------------------- | ---------------------------------------------------------- |
| `NixosDeployFailed`  | the upgrade ran and failed                                 |
| `NixosDeployStale`   | **no upgrade has run in 48 hours**                         |
| `NixosRebootPending` | a generation is staged but never activated                 |
| `NixosVerifyFailed`  | the upgrade succeeded and the generation came up broken    |
| `NixosRolledBack`    | a host reverted itself, and is no longer tracking `deploy` |

The middle one is the point of the exercise. A host that stops upgrading raises nothing else - no unit fails, no probe drops, it simply falls behind in silence.

The last one exists because `nixos-upgrade` runs `nixos-rebuild boot` and then reboots _only_ if the kernel changed and the clock is still inside the reboot window. A build that runs long pushes it past that window, and the unit reports success while the new kernel never activates.

The last two come from `modules/nixos/upgrade-verify.nix`, which checks a newly activated generation against the set of units that were already failing before the upgrade started, so it reports on the new generation specifically rather than on the host's general health. Rollback is currently off — it reports and alerts, and reverting is a one-line change once there is evidence about how often it would fire on a host that is actually fine.

Services that fail to come back and endpoints that stop responding are already covered by the existing `node_systemd_unit_state` and `probe_success` rules; those describe the host, these describe the deployment.

## Recovery

### `deploy` has diverged from `master`

**Symptom.** The `promote to deploy` job fails with a non-fast-forward rejection.

**Cause.** Almost always a force-push to `master`. Rewriting history does not edit commits, it creates new ones with new SHAs; `deploy` still points at the old objects. The changes are identical, but Git only reasons about ancestry, and the old tip is no longer an ancestor of the new one, so a fast-forward is impossible by definition.

**First, confirm nothing is being thrown away.** `deploy` should hold only commits that already exist on `master` under a different SHA:

```bash
git fetch origin --prune
git cherry origin/master origin/deploy | grep '^+'   # expect no output
```

Any `+` line is a commit that exists _only_ on the deployment ref - stop and work out where it came from, because realigning would discard it.

**Relax the rulesets - both of them.** GitHub → Settings → Rules → Rulesets → `protect-deploy` → Enforcement status → Disabled, and the same for `restrict-deploy-updates`. `protect-deploy` is what rejects the non-fast-forward; `restrict-deploy-updates` is what rejects _you_, since the push below comes from your own credential rather than from the promote App. Prefer the UI: the API equivalent is a `PUT`, which replaces the whole ruleset, so a mistyped call is a rewrite rather than a toggle. `gh api repos/corygyarmathy/dotfiles/rulesets` lists them if you want the IDs.

**Push the ref, with an explicit lease** so the push aborts if the remote is not where you think it is. The target is `origin/master`, since that is what it would have been fast-forwarded to anyway:

```bash
git push --force-with-lease=deploy:<old-deploy-sha> origin origin/master:refs/heads/deploy
```

**Re-enable both rulesets immediately.** An unprotected `deploy` is the real risk in this procedure, and it is the step easiest to forget once the pipeline goes green. Two rulesets means two chances to forget one; `gh api repos/corygyarmathy/dotfiles/rulesets --jq '.[] | "\(.name)\t\(.enforcement)"'` reads back all of them at once. Then check that the bypass lists are unchanged:

```bash
gh api repos/corygyarmathy/dotfiles/rulesets/20882477 --jq .bypass_actors   # protect-deploy: []
gh api repos/corygyarmathy/dotfiles/rulesets/22613803 --jq .bypass_actors   # restrict-deploy-updates: the promote App
```

**Verify:**

```bash
git fetch origin --prune
git merge-base --is-ancestor origin/deploy origin/master && echo "deploy fast-forwards"
```

**Prevention.** Don't force-push `master`. `protect-main` blocks it directly, so this only happens when the ruleset is deliberately relaxed.

### `promote` cannot authenticate

**Symptom.** `promote to deploy` is red, and not with a non-fast-forward rejection. `deploy` has not moved and the hosts stay on their current revision, so there is time: `NixosDeployStale` does not fire for this, because the hosts still upgrade, to the same revision.

| The job says                                                  | Look at                                                                                                         |
| ------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- |
| the branch is not allowed to deploy to `deploy`               | the environment's branch rule, which must be the branch `master`                                                |
| `PROMOTE_APP_CLIENT_ID` or `PROMOTE_APP_PRIVATE_KEY` is empty | `gh variable list --env deploy`, `gh secret list --env deploy`                                                  |
| the token step fails                                          | the App is still installed on this repository, and the key has not been deleted from it                         |
| `Cannot update this protected ref`                            | the App is on the bypass list of `restrict-deploy-updates`                                                      |
| refused `without workflows permission`                        | [ADR 0014](../../docs/adr/0014-promote-moves-deploy-as-a-dedicated-github-app.md) on why that should not happen |

Then re-run the newest `master` run: `gh run rerun <run-id> --failed`. It picks up the corrected settings.

### Rotating the promote App's key

An App can hold several keys, so the old one keeps working until the new one is proven. Nothing in the ruleset changes, because it names the App and not a key.

1. App settings (GitHub -> Settings -> Developer settings -> GitHub Apps -> the promote App) -> Private keys -> Generate a private key.
2. `gh secret set PROMOTE_APP_PRIVATE_KEY --env deploy < <file>.pem`, then delete the file. `--env` matters: without it the key becomes a repository secret that any branch's workflow can read.
3. Re-run `promote` on the newest `master` run: `gh run rerun --job <job-id>`. It pushes the commit `deploy` is already at, which proves the key without moving anything.
4. Delete the old key in the App's settings.

If the key may have leaked, delete the old one before step 3. The cost is a red `promote` until the new one works.

### A host has stopped upgrading

`NixosDeployStale` fires after 48 hours. Pull the promoted revision immediately rather than waiting for the next window:

```bash
ssh homelab01 sudo systemctl start nixos-upgrade.service
journalctl -u nixos-upgrade.service -n 50   # on the host
```

If it fails to build, the same revision will fail identically in CI - reproduce it locally with `nixos-rebuild build --flake .#homelab01` rather than debugging on the host.

## Changing the pipeline

**Adding a host** means adding it to the `build` matrix in `ci.yml`. A host that CI does not build is a host the gate does not protect.

**Adding a check** means adding it to `checks/default.nix` _and_ its name to `checks/matrix.json`; nothing under `.github/workflows/` changes. A check that CI does not run is a check that protects nothing. The `lint` job compares the two lists and fails if they disagree, so forgetting is a red gate rather than a silent gap.

**Adding an auto-updating package** means editing the package, not `package-update.yml`, which discovers anything declaring `passthru.autoUpdate`. The updater contract is in that workflow's header comment. A package whose update diff no review can validate (a version string plus a SHA) may additionally set `passthru.autoMerge` so the PR merges on green; anything crossing an upstream release boundary on "it built" evidence stays manual. A package whose fixed-output hash depends on the lock itself - `caddy-with-plugins`, whose Go modules are resolved by nixpkgs' toolchain - also declares `passthru.rehashScript`, which `flake-update.yml` runs against the new lock so the hash lands in the lock's own commit; package-update cannot do this, because it only ever sees master's lock (#348).
