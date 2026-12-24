# The garden's units: they build a vault under their hardening, skip a build
# when nothing published changed, refuse to serve an unmarked note, and serve
# the result through Caddy.
#
# What a page says and how it looks is asserted in the garden repository, over
# the filter and renderer this module takes from it. Nothing here may depend on
# a template's markup: it would fail in the nightly lock update, which carries
# every flake input, and not in the change that caused it. The notes are
# therefore recognised by a marker word in their text.
#
# Every subtest starts from its own state (`fresh` and `fresh_remote`), so they
# can be reordered, or run one at a time.
{ pkgs, ... }:
let
  # One published note in a folder, a landing page, and one private note.
  vault = pkgs.runCommand "garden-vault-fixture" { } ''
    mkdir -p $out/essays $out/private

    cat > $out/index.md <<'NOTE'
    ---
    publish: true
    ---

    # Test Garden

    - [[On Gates]]
    NOTE

    cat > "$out/essays/On Gates.md" <<'NOTE'
    ---
    publish: true
    ---

    # On Gates

    MARKER-GATES
    NOTE

    cat > $out/private/rates.md <<'NOTE'
    ---
    publish: false
    ---

    # Rates

    MARKER-PRIVATE
    NOTE
  '';

  # The leak the module's second layer exists for: a filter that copies the
  # whole vault.
  leakyFilter = pkgs.writeText "publish-filter.py" ''
    import shutil
    import sys

    vault, staging = sys.argv[1:3]
    shutil.rmtree(staging, ignore_errors=True)
    shutil.copytree(vault, staging)
  '';

  garden =
    { lib, ... }:
    {
      imports = [ ../modules/services/digital-garden/digital-garden.nix ];

      # The module asserts the proxy is on, and only the option has to exist
      # for that: the real module builds Caddy with a Cloudflare plugin.
      options.cg.service.reverse-proxy.enable = lib.mkEnableOption "the reverse proxy";

      config = {
        cg.service.reverse-proxy.enable = true;
        # The fallback timer would otherwise start a build on the quarter hour,
        # in the middle of a subtest that counts them.
        cg.service.digital-garden.schedule = "yearly";
        # A site of its own, so Caddy answers on the disabled node too.
        services.caddy = {
          enable = true;
          virtualHosts.":8000".extraConfig = "respond up";
        };
      };
    };
in
{
  name = "digital-garden";

  nodes = {
    # What homelab01 runs.
    synced =
      { lib, ... }:
      {
        imports = [
          garden
          (import ./stub-secrets.nix {
            secrets."digital-garden/obsidian-token" = "not-a-real-obsidian-token";
            templates."digital-garden-obsidian-env" = "OBSIDIAN_AUTH_TOKEN=not-a-real-obsidian-token\n";
          })
        ];

        cg.service.digital-garden = {
          enable = true;
          source = "obsidian-sync";
        };

        # The client needs the network. The test writes the vault instead.
        systemd.services.digital-garden-sync.enable = false;

        # The same host after a change to the site that touches no note.
        specialisation.retitled.configuration = {
          cg.service.digital-garden.siteTitle = lib.mkForce "MARKER-RETITLED";
        };
      };

    # The module's default source, cloning over SSH from an account on the same
    # machine that accepts the deploy key and nothing else.
    cloned =
      { pkgs, ... }:
      {
        imports = [
          garden
          (import ./stub-secrets.nix {
            # The test overwrites the content with a key it generates. The file
            # keeps the owner and mode the module declares.
            secrets."digital-garden/deploy-key" = "replaced by the test";
            private = [ "digital-garden/deploy-key" ];
          })
        ];

        cg.service.digital-garden = {
          enable = true;
          vaultRepo = "git@localhost:vault.git";
        };

        services.openssh = {
          enable = true;
          settings.PasswordAuthentication = false;
        };
        users.users.git = {
          isSystemUser = true;
          group = "git";
          home = "/srv/git";
          createHome = true;
          shell = "${pkgs.git}/bin/git-shell";
        };
        users.groups.git = { };
        programs.git = {
          enable = true;
          config = {
            init.defaultBranch = "main";
            user.name = "Test";
            user.email = "test@example.invalid";
          };
        };
      };

    # No stub secrets: declaring none when disabled is part of what is asserted.
    disabled.imports = [ garden ];
  };

  testScript = ''
    import datetime as dt
    import shlex

    STATE = "/var/lib/digital-garden"
    VAULT = f"{STATE}/vault"
    UNIT = "digital-garden-build.service"
    BUILT = ["content", "public"]


    def wipe(machine):
        """Forget every earlier build, and stop anything that would start one."""
        machine.execute("systemctl stop digital-garden-watch.service")
        machine.succeed(f"systemctl stop {UNIT}")
        # The path unit watches `trigger`, so that file stays.
        machine.succeed(
            f"find {STATE} -mindepth 1 -maxdepth 1 ! -name trigger -exec rm -rf {{}} +"
        )


    def fresh():
        """An unbuilt garden, holding the fixture vault."""
        wipe(synced)
        synced.succeed(
            f"cp -r --no-preserve=mode ${vault} {VAULT}",
            f"chown -R digital-garden:digital-garden {VAULT}",
        )


    def build(machine):
        """Run the builder, and say which trees it replaced.

        The filter replaces `content` and the renderer replaces `public`, so a
        file left in each shows how far the run got.
        """
        for tree in BUILT:
            machine.succeed(f"! test -d {STATE}/{tree} || touch {STATE}/{tree}/canary")
        # Clears the start limit, which these runs would otherwise reach.
        machine.succeed(f"systemctl reset-failed {UNIT}")
        machine.succeed(f"systemctl start {UNIT}")
        return [
            tree
            for tree in BUILT
            if machine.execute(
                f"test -d {STATE}/{tree} && ! test -e {STATE}/{tree}/canary"
            )[0]
            == 0
        ]


    def note(marker, publish="true"):
        return shlex.quote(f"---\npublish: {publish}\n---\n\n{marker}\n")


    def get(machine, path):
        """The status and body of a request, with redirects not followed."""
        body, _, status = machine.succeed(
            f"curl -s -w '\\n%{{http_code}}' http://localhost:8086{path}"
        ).rpartition("\n")
        return status, body


    start_all()
    for machine in [synced, cloned, disabled]:
        machine.wait_for_unit("multi-user.target")
        machine.wait_for_unit("caddy.service")

    with subtest("the hardened builder builds the vault, and Caddy serves it"):
        fresh()
        assert build(synced) == BUILT
        # Both forms answer directly. Without the index in try_files, Caddy
        # redirects the first to the second.
        for path in ["/on-gates", "/on-gates/"]:
            status, body = get(synced, path)
            assert status == "200", f"{path}: {status}"
            assert "MARKER-GATES" in body, body
        # The filter's own refusals are tested with it. This is that the
        # renderer is pointed at what the filter staged, and not at the vault.
        synced.fail(f"grep -rq MARKER-PRIVATE {STATE}/public")

    with subtest("Caddy serves the maths stylesheet and the search bundle"):
        fresh()
        build(synced)
        for path in [
            "/katex/katex.min.css",
            "/pagefind/pagefind-entry.json",
            "/pagefind/pagefind-component-ui.js",
            "/pagefind/pagefind-component-ui.css",
        ]:
            status, body = get(synced, path)
            assert status == "200" and body, f"{path}: {status}"

    with subtest("Caddy serves the generated 404 page, as a 404"):
        fresh()
        build(synced)
        status, body = get(synced, "/no-such-note")
        assert status == "404", status
        assert body and body == synced.succeed(f"cat {STATE}/public/404.html"), body

    with subtest("an unchanged vault is not read"):
        fresh()
        build(synced)
        assert build(synced) == []
        # Nor is one where only Obsidian's own files moved.
        synced.succeed(f"mkdir {VAULT}/.obsidian && echo x > {VAULT}/.obsidian/x")
        assert build(synced) == []

    with subtest("a private edit is filtered and not rendered"):
        fresh()
        build(synced)
        synced.succeed(f"echo more >> {VAULT}/private/rates.md")
        assert build(synced) == ["content"]
        # Recorded, so the next run stops at the first gate again.
        assert build(synced) == []

    with subtest("a published edit is rendered"):
        fresh()
        build(synced)
        synced.succeed(f"echo MARKER-EDIT >> '{VAULT}/essays/On Gates.md'")
        assert build(synced) == BUILT
        assert "MARKER-EDIT" in get(synced, "/on-gates/")[1]

    with subtest("a changed option rebuilds an untouched vault"):
        fresh()
        build(synced)
        assert "MARKER-RETITLED" not in get(synced, "/")[1]
        synced.succeed(
            "/run/booted-system/specialisation/retitled/bin/switch-to-configuration test"
        )
        assert build(synced) == BUILT
        assert "MARKER-RETITLED" in get(synced, "/")[1]
        synced.succeed("/run/booted-system/bin/switch-to-configuration test")

    with subtest("a staged note without its marker stops the build"):
        fresh()
        build(synced)
        # Put in place of the filter the unit really runs, for the unit alone.
        script = synced.succeed(
            f"systemctl cat {UNIT} | sed -n 's/^ExecStart=//p'"
        ).strip()
        target = synced.succeed(
            f"grep -o '/nix/store/[^ ]*/publish-filter.py' {script}"
        ).strip()
        dropin = f"/run/systemd/system/{UNIT}.d"
        synced.succeed(
            f"mkdir -p {dropin}",
            f"printf '[Service]\\nBindReadOnlyPaths=${leakyFilter}:{target}\\n' > {dropin}/leaky.conf",
            "systemctl daemon-reload",
            # Past the first gate.
            f"echo more >> {VAULT}/private/rates.md",
            f"touch {STATE}/public/canary",
        )
        synced.fail(f"systemctl start {UNIT}")
        journal = synced.succeed(
            f"journalctl --no-pager _SYSTEMD_INVOCATION_ID=$(systemctl show -P InvocationID {UNIT})"
        )
        assert "refusing to build" in journal, journal
        assert f"{STATE}/content/private/rates.md" in journal, journal
        # The last good site is still the one served.
        synced.succeed(f"test -e {STATE}/public/canary")
        assert "MARKER-GATES" in get(synced, "/on-gates/")[1]

        # And the refusal was not recorded as a finished build.
        synced.succeed(f"rm -r {dropin}", "systemctl daemon-reload")
        assert build(synced) == ["content"]

    with subtest("a burst of changes to the vault triggers one build"):
        fresh()
        build(synced)
        synced.succeed("systemctl start digital-garden-watch.service")
        # Until every folder is watched, a write to one is not an event.
        synced.wait_until_succeeds(
            "test $(cat /proc/$(pgrep -x inotifywait)/fdinfo/* | grep -c '^inotify')"
            f" -ge $(find {VAULT} -type d | wc -l)",
            timeout=dt.timedelta(seconds=30),
        )
        starts = f"journalctl --no-pager -u {UNIT} | grep -c 'Starting Build'"
        before = int(synced.succeed(starts))
        # Further apart than a build takes to start, closer than the watcher's
        # five seconds of quiet.
        synced.succeed(
            f"printf %s {note('MARKER-FIRST')} > {VAULT}/essays/first.md; sleep 2; "
            f"printf %s {note('MARKER-SECOND')} > {VAULT}/essays/second.md"
        )
        synced.wait_until_succeeds(
            "curl -sf http://localhost:8086/second/ | grep -q MARKER-SECOND",
            timeout=dt.timedelta(seconds=60),
        )
        assert "MARKER-FIRST" in get(synced, "/first/")[1]
        assert int(synced.succeed(starts)) == before + 1

    # ---- source = "git" ------------------------------------------------------

    cloned.wait_for_unit("sshd.service")
    cloned.succeed(
        "ssh-keygen -q -t ed25519 -N ''' -f /root/deploy-key",
        # Written into the installed file, which keeps its owner and mode.
        "cat /root/deploy-key > /run/stub-secrets/digital-garden/deploy-key",
        "install -d -o git -g git -m 0700 /srv/git/.ssh",
        "install -o git -g git -m 0600 /root/deploy-key.pub /srv/git/.ssh/authorized_keys",
    )


    def remote(command):
        """Run a command as the remote's owner, in a checkout that pushes to it."""
        return cloned.succeed(
            "cd /srv/git/work && runuser -u git -- env HOME=/srv/git "
            f"sh -ec {shlex.quote(command)}"
        )


    def fresh_remote():
        """A garden with no clone yet, and a remote with two commits."""
        wipe(cloned)
        cloned.succeed(
            "rm -rf /srv/git/work /srv/git/vault.git",
            "install -d -o git -g git /srv/git/work",
        )
        remote(
            "git init -q --bare ../vault.git; git init -q; "
            "git remote add origin ../vault.git; "
            "cp -r --no-preserve=mode ${vault}/. .; "
            "git add .; git commit -qm one; "
            f"printf %s {note('MARKER-SECOND')} > essays/second.md; "
            "git add .; git commit -qm two; git push -q origin main"
        )


    def in_clone(command):
        return cloned.succeed(
            f"runuser -u digital-garden -- git -C {VAULT} {command}"
        ).strip()


    with subtest("the vault is cloned with the deploy key, history and all"):
        fresh_remote()
        assert build(cloned) == BUILT
        assert "MARKER-SECOND" in get(cloned, "/second/")[1]
        assert in_clone("rev-list --count HEAD") == "2"

    with subtest("fetching an unchanged remote does not rebuild"):
        fresh_remote()
        build(cloned)
        assert build(cloned) == []

    with subtest("the clone follows the remote, whatever happened to either"):
        fresh_remote()
        build(cloned)
        # The remote's history is rewritten, and the clone has gained an edit,
        # an untracked note and an ignored one, all of which would publish.
        remote(
            f"printf %s {note('MARKER-REWRITTEN')} > essays/second.md; "
            "echo ignored.md > .gitignore; git add .; "
            "git commit -q --amend -m rewritten; git push -q --force origin main"
        )
        cloned.succeed(
            f"echo MARKER-STRAY >> '{VAULT}/essays/On Gates.md'",
            f"printf %s {note('MARKER-STRAY')} > {VAULT}/untracked.md",
            f"printf %s {note('MARKER-STRAY')} > {VAULT}/ignored.md",
        )
        assert build(cloned) == BUILT
        assert "MARKER-REWRITTEN" in get(cloned, "/second/")[1]
        cloned.fail(f"grep -rq MARKER-STRAY {VAULT} {STATE}/content {STATE}/public")

    with subtest("a shallow clone is deepened"):
        fresh_remote()
        build(cloned)
        # What an older version of the module left behind, made with the key and
        # known host the build above installed.
        cloned.succeed(
            f"rm -rf {VAULT}",
            f"runuser -u digital-garden -- env GIT_SSH_COMMAND='ssh -i {STATE}/deploy-key' "
            f"git clone -q --depth 1 --branch main git@localhost:vault.git {VAULT}",
        )
        assert in_clone("rev-list --count HEAD") == "1"
        build(cloned)
        assert in_clone("rev-parse --is-shallow-repository") == "false"
        assert in_clone("rev-list --count HEAD") == "2"

    # ---- enable = false ------------------------------------------------------

    with subtest("a disabled garden leaves nothing behind"):
        units = "systemctl list-unit-files --no-legend 'digital-garden*'"
        assert "digital-garden-build.service" in synced.succeed(units)
        # list-unit-files fails when nothing matches.
        assert disabled.execute(units)[1].strip() == ""
        disabled.fail("id digital-garden")
        disabled.fail(f"test -e {STATE}")
        # Caddy is up, and has no site for the garden.
        assert disabled.succeed("curl -sf http://localhost:8000") == "up"
        disabled.fail("curl -s http://localhost:8086")
  '';
}
