# ADR 0014: `promote` moves `deploy` as a dedicated GitHub App

- **Status:** Proposed
- **Date:** 2026-12-24, amended 2026-12-26 (§5, the environment)
- **Related Artefacts:**
    - Answers: #215
    - Supersedes in part: [ADR 0005](0005-only-a-deploy-key-may-move-deploy.md) §1 and §3 (the deploy-key bypass and SSH credential) and §4 (what a workflow edit can still reach). §2 (two rulesets over one ref) carries forward unchanged.
    - Builds on: [ADR 0006](0006-the-runner-is-a-github-app.md), which proved a user-owned GitHub App is accepted as an `Integration` bypass actor on a user-owned repository and that the bypass is evaluated at push time
    - Constrains: `.github/workflows/ci.yml` (the `promote` job), `.github/workflows/README.md` (the `deploy` invariants and recovery)

## Context

ADR 0005 made a write deploy key, `ci-promote-deploy`, the only identity exempt from `restrict-deploy-updates`. That narrowed who could move the fleet's contract, but left four weaknesses. The ruleset names the `DeployKey` actor _type_ rather than one key, so any second write deploy key added later silently joins the bypass. The key itself is long-lived and sits in two separate places - the repository's deploy keys and the `PROMOTE_DEPLOY_KEY` Actions secret - which have to move together when rotated. `promote` carries SSH setup and a temporary key file for a job whose only write is one ref update. And the key is a repository secret, which any workflow in the repository can use, a workflow edited on an unreviewed branch included. ADR 0005 §4 accepted that last one as the limit of the design.

ADR 0005's alternative for a dedicated App was rejected before any App existed, then revisited after ADR 0006 created and installed one for the AFK runner. That ADR proved the mechanism works on this user-owned repository: an App installed here is accepted as an `Integration` bypass actor, and a controlled pair showed the same commit rejected for `corygyarmathy` and accepted for the App. It also explicitly left the remaining choice - whether `promote` depends on the runner's App or holds its own - to a separate ADR. This is that ADR.

## Decision

**1. A dedicated GitHub App is the only identity that may update `deploy`.** It is owned by this account, installed only on `corygyarmathy/dotfiles`, and granted no repository permission beyond reading metadata and writing contents. It is not the GitHub Actions integration and it is not the AFK runner's App.

**2. `promote` authenticates by minting a short-lived installation token in the job.** The workflow keeps `GITHUB_TOKEN` read-only and no job opts out. There is no repository deploy key and no SSH key on the runner. The minted token is scoped and downscoped to contents write for the time it takes the job to push, then expires or is revoked.

**3. The two-ruleset split from ADR 0005 stands, with the App as the bypass.** `restrict-deploy-updates` carries the `update` rule over `refs/heads/deploy` and lists this one App as its sole `Integration` bypass actor. `protect-deploy` keeps zero bypass actors, so the App still cannot force-push or delete the ref. Because `Integration` names one App rather than an actor type, adding another deploy key no longer widens the bypass.

**4. The promote App is separate from the AFK runner's App.** A ruleset bypass is evaluated for the App identity, not for the token's requested permissions, so sharing the runner's App would exempt the runner's own credential from `restrict-deploy-updates`. That is the property ADR 0005 and ADR 0006 went to some length to preserve. Separate Apps also keep their permission ceilings, private keys and rotation independent.

**5. The App's private key is held by a GitHub environment that admits only `master`.** It is a secret of the `deploy` environment, whose deployment branches are limited to the branch `master`, and `promote` is the only job that names that environment. GitHub matches the rule against the run's `GITHUB_REF` before it sends the job to a runner or gives it a secret, so a job in a workflow edited on a branch is refused. This closes what ADR 0005 §4 left open. Checked against GitHub's documentation on 2026-12-26:

| Run                                                                | `GITHUB_REF`                | Admitted |
| ------------------------------------------------------------------ | --------------------------- | -------- |
| push to `master`                                                   | `refs/heads/master`         | yes      |
| push to, or manual run on, another branch                          | that branch                 | no       |
| `pull_request` and its review events                               | `refs/pull/N/merge`         | no       |
| `pull_request_target`, `schedule`, `workflow_run`, `issue_comment` | `master`, as default branch | yes      |

The last row is safe only because those events run the workflow file from `master`. Until December 2025 the rule for pull request events was matched against the pull request's own head ([changelog](https://github.blog/changelog/2025-11-07-actions-pull_request_target-and-environment-branch-protections-changes/)); this decision relies on the current behaviour. Environments, their secrets and their branch rules are [available to every public repository](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments), on a personal account included. They would stop being enforced if this repository were made private on the Free plan.

**6. The job uses the environment without creating deployment records.** `deployment: false` keeps the branch rule and the secret and skips the record. A record would say "deployed" when a ref moved, while each host decides that for itself hours later. The environment has no required reviewer and no wait timer, so promotion stays unattended.

### What remains possible

- **Whatever reaches `master` can move the fleet.** It always could: that is what `promote` is for. The key is now exactly as well protected as `master`, whose ruleset requires a pull request and a green `nixos ci` but no human approval.
- **A workflow edit is still privileged.** A workflow on a branch runs with the repository's other secrets before review. `.github/workflows/` therefore stays on the AFK path denylist.
- **An administrator can change the environment, the ruleset or the App.** No token used by automation should hold the `Administration` or `Environments` permission.
- **The actions in the `promote` job are trusted.** The token action receives the key itself. It is pinned by SHA and its updates wait out Dependabot's cooldown, but nobody reads them.

## Consequences

**Positive**

- The bypass names one specific App rather than the `DeployKey` type, so a stray write deploy key cannot join it.
- No standing SSH credential exists for the repository, and none is written to a runner's temporary filesystem.
- A workflow edited on a branch can no longer read the credential that moves `deploy`.
- A leaked installation token is useful for at most an hour and carries only the permissions requested by the job, where a deploy key stands until it is rotated by hand.
- Rotating the App's private key touches the environment secret alone. The ruleset names the App identity, not the key, and a second private key can overlap rotation without touching repository configuration or waiting for a promote gap.
- `GITHUB_TOKEN` remains read-only everywhere in `ci.yml`. The repository uses the same integration mechanism already proven for the AFK runner, rather than a second kind of machine credential.
- The permission ceiling is the App's installation permission, not the repository owner's role.

**Negative**

- There is one more GitHub App to create, own, audit and eventually revoke.
- Its private key is still long-lived. Unlike an installation token it does not expire, and it must be rotated by hand.
- The protection is configuration that this repository does not hold. Deleting the environment deletes the key with it, and a workflow naming a missing environment silently creates one with no rules. So the branch rule has to exist before the key is stored, and storing the key as a repository secret by mistake would undo §5 without anything failing.
- `promote` gains a token-minting action that must be SHA-pinned and kept current by Dependabot, and a missing or misconfigured App credential fails the job. The failure mode is loud rather than silent, because the push is refused rather than going somewhere wrong. A bad update of that action passes the gate, which never runs it, and shows up as a red `promote`.
- The App has no `Workflows` permission, which GitHub requires of an App that adds or changes a workflow file. Promotion should not need it, because `master` already holds the same files. `promote` pushed with `GITHUB_TOKEN`, which can never hold that permission, until ADR 0005, and promoted workflow changes that way (for example 776315f). A custom App has not been tried.
- The App bypass is useful here only because `deploy` is moved by a direct ref update, not by a pull request merge. ADR 0006 found that `update` rules block pull-request merges for bypass actors too; that limitation does not change anything for this ref.

## Alternatives considered

- **Keep the deploy key, but move it into the environment.** This would close the workflow path without an App, and is the smallest change that does. Rejected because the bypass stays type-wide, the credential on the runner is the long-lived one, and rotating it requires coordinating repository configuration and an Actions secret. It remains the fallback for the length of the cutover.
- **Reuse the AFK runner's App.** Rejected because a bypass actor named `Integration` exempts that App's every installation token. The runner's credential would become able to move `deploy`, reversing the restriction ADR 0005 established, and the two trust boundaries would be coupled.
- **Use `GITHUB_TOKEN` or the `github-actions` App as the bypass actor.** Already refused by GitHub on a user-owned repository (`422`), as ADR 0005 records; moving the repository to an organization to qualify is a larger change than the problem warrants.
- **Scope the existing `DeployKey` bypass to one key.** Not available: the ruleset API names the actor type, not an individual key, which is the weakness this decision removes.
- **Let the App trust the workflow's own identity (OIDC) instead of a private key.** This would leave no stored key at all. Not available: the [preview of 2026-12-18](https://github.blog/changelog/2026-12-18-github-apps-now-trust-actions-workflows-as-credentials) covers only Apps owned by an organization. Worth revisiting if it reaches personal accounts.
- **Require a reviewer on the environment.** It would put a person in front of every promotion. Rejected because the nightly update is meant to reach the hosts unattended (ADR 0001).

## Verification

Before the private key is stored, a job on a throwaway branch that names the `deploy` environment must be refused. Before `restrict-deploy-updates` is narrowed to the App alone, a real promote using the App installation token must pass the active `update` rule and record GitHub's `Bypassed rule violations for refs/heads/deploy` line in the job log. `protect-deploy` must still report zero bypass actors and refuse force-pushes and deletion, and the AFK runner's App must remain off the bypass list. The detail lives in the implementing PRs and #215 rather than here.
