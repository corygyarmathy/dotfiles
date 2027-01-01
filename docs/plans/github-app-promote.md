# Plan: promote `deploy` with a dedicated GitHub App

Decision: [ADR 0014](../adr/0014-promote-moves-deploy-as-a-dedicated-github-app.md). Issue: #215.

One pull request changes the repository: the `promote` job, the workflows README and the ADRs. **Merging it runs the new `promote` at once**, so everything it needs has to exist first. The old deploy key, its secret and its bypass stay in place until the App has moved `deploy` once.

Run the commands from a checkout of this repository.

## Before merging

**1. Create the App.** GitHub -> Settings -> Developer settings -> GitHub Apps -> New GitHub App.

- Name `corygyarmathy-dotfiles-promote`, homepage `https://github.com/corygyarmathy/dotfiles`, Webhook -> Active unticked.
- Repository permissions: **Contents: Read and write**, nothing else. (Metadata: read-only is added by itself.)
- Where can this be installed: **Only on this account**.
- After creating it, note the **App ID** and the **Client ID**, then Private keys -> **Generate a private key**.
- Install App -> your account -> **Only select repositories** -> `dotfiles`.

_Verify:_ GitHub -> Settings -> Applications -> Installed GitHub Apps -> Configure shows one repository, and only code and metadata access.

**2. Create the environment, with its branch rule, before it holds anything.** Repository -> Settings -> Environments -> New environment -> `deploy`.

- Deployment branches and tags -> **Selected branches and tags** -> Add rule -> Ref type **Branch**, name `master`.
- Untick **Allow administrators to bypass configured protection rules**, and save. Leave reviewers and the wait timer off.

_Verify:_

```bash
gh api repos/{owner}/{repo}/environments/deploy --jq '.deployment_branch_policy, .can_admins_bypass'
# {"custom_branch_policies":true,"protected_branches":false}  and  false
gh api repos/{owner}/{repo}/environments/deploy/deployment-branch-policies --jq '.branch_policies[] | "\(.type) \(.name)"'
# branch master      (and nothing else)
```

**3. Prove that a branch is refused**, while there is still no key to lose:

```bash
git fetch origin
git worktree add -b probe-environment /tmp/probe-environment origin/master
cat > /tmp/probe-environment/.github/workflows/probe.yml <<'EOF'
on: push
jobs:
  probe:
    runs-on: ubuntu-latest
    environment: { name: deploy, deployment: false }
    steps:
      - run: echo "this branch was admitted"
EOF
git -C /tmp/probe-environment add .github/workflows/probe.yml
git -C /tmp/probe-environment commit -m "probe: the deploy environment refuses a branch"
git -C /tmp/probe-environment push origin probe-environment
```

_Verify:_ `gh run list --branch probe-environment` shows a failure, and the run's page says the branch is not allowed to deploy to `deploy`. If the job ran, stop: the rule in step 2 is wrong. Then clean up:

```bash
git push origin --delete probe-environment
git worktree remove --force /tmp/probe-environment && git branch -D probe-environment
```

**4. Store the key and the Client ID in the environment.** `--env deploy` is what protects the key; without it, it becomes a repository secret.

```bash
gh secret set PROMOTE_APP_PRIVATE_KEY --env deploy < ~/Downloads/<key-file>.pem
gh variable set PROMOTE_APP_CLIENT_ID --env deploy --body '<client-id>'
```

_Verify:_ then delete the downloaded file.

```bash
gh secret list --env deploy      # PROMOTE_APP_PRIVATE_KEY
gh variable list --env deploy    # PROMOTE_APP_CLIENT_ID
gh secret list                   # must NOT list PROMOTE_APP_PRIVATE_KEY
```

**5. Let the App past the ruleset, next to the deploy key.** Repository -> Settings -> Rules -> Rulesets -> `restrict-deploy-updates` -> Bypass list -> Add bypass -> the App, **Always allow** -> Save changes. Leave "Deploy keys" on the list, and leave `protect-deploy` alone.

_Verify:_

```bash
gh api repos/{owner}/{repo}/rulesets/22613803 --jq '.bypass_actors[] | "\(.actor_type) \(.actor_id)"'
# DeployKey null   and   Integration <App ID>
gh api repos/{owner}/{repo}/rulesets/20882477 --jq .bypass_actors   # protect-deploy: []
```

**6. Check the other tokens.** GitHub -> Settings -> Developer settings -> Fine-grained tokens: none used by automation has **Administration** or **Environments** access to this repository. Either one could undo step 2 or replace the key.

## Merge

**7. Merge when no other pull request is about to land**, so that a failure has one possible cause.

```bash
git fetch origin && git rev-parse origin/deploy      # note this
gh run list --workflow ci.yml --branch master --limit 1
gh run watch <run-id>
```

_Verify:_ `promote to deploy` is green, and

```bash
gh run view <run-id> --log | grep 'Bypassed rule violations'   # the App was the exemption
git fetch origin && git rev-parse origin/deploy origin/master  # the same commit twice
git merge-base --is-ancestor <noted-commit> origin/deploy && echo fast-forward
```

This merge changes a workflow file, so it also settles whether the App can promote one without the `Workflows` permission.

### If the first promote fails

`deploy` has not moved and the hosts stay on the revision they have. Nothing is urgent, but no alert follows either: `NixosDeployStale` watches whether a host ran its upgrade, not whether `deploy` moved.

- **A setting is wrong.** The README's "`promote` cannot authenticate" matches the error to the setting. Fix it, then `gh run rerun <run-id> --failed`.
- **It is refused `without workflows permission`.** Go back, as below, and decide with ADR 0014 open. Granting the permission would let the App write workflow files.
- **Go back to the deploy key.** Revert the pull request (its Revert button) and merge that. The old job runs from the reverted commit, and its key, secret and bypass are all still there.

## After the first promote succeeds

**8. Retire the deploy key**, which is what closes the old path. Ruleset `restrict-deploy-updates` -> Bypass list -> remove **Deploy keys** -> Save changes. Then:

```bash
gh api repos/{owner}/{repo}/keys --jq '.[] | "\(.id) \(.title)"'   # find ci-promote-deploy
gh api --method DELETE repos/{owner}/{repo}/keys/<id>
gh secret delete PROMOTE_DEPLOY_KEY
```

_Verify:_ step 5's first command lists only `Integration <App ID>`, the key list is empty, and `gh secret list` has no `PROMOTE_DEPLOY_KEY`.

From here the way back is a new deploy key, a new secret and a ruleset edit, which is why this waits for step 7.

**9. Finish with a small pull request:** ADR 0014 to Accepted, the sentence about the old deploy key out of the README, and this file deleted. Its own merge is the promote that proves the App works alone. Close #215 with that run's bypass line.
