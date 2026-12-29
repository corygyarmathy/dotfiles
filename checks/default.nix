# Behaviour tests - item 4 of docs/plans/deployment-hardening.md, and the
# primary pre-deploy gate per ADR 0002.
#
# The build gate proves that a host configuration evaluates and that its
# derivations realise. It proves nothing about whether the services that
# configuration ships actually start, or whether the config files they are
# handed are accepted by the programs that read them. Service configuration is
# the failure class this homelab actually experiences, so that gap is the
# whole point of this directory: these tests boot real VMs and assert against
# them.
#
# Exposed as flake `checks`, so `nix flake check` runs them locally. CI builds
# each one as its own shard of the `checks` job, which takes the names from
# ./matrix.json: a new check goes there too, and `lint` fails if it is missing.
#
# TEST MODULES, NOT HOSTS. A whole host configuration will not boot in a VM:
# disko expects real disks, ZFS expects a pool, sops expects host keys,
# homelab01 expects an NFS server on homelab02. Each test instantiates the
# service module under examination in an otherwise minimal machine, with
# secrets stubbed by ./lib.nix.
#
# NO NETWORK. The VMs run inside the Nix build sandbox, which has none. That
# is a constraint on what can be tested here rather than an inconvenience:
# anything whose behaviour depends on fetching something at runtime - every
# `virtualisation.oci-containers` service in modules/services, all of which
# pull `:latest` from a registry - cannot be started in this harness as
# written. See the `data-safety` discussion in the plan.
{
  pkgs,
  self,
  inputs,
}:
let
  testLib = import ./lib.nix { inherit pkgs self inputs; };
in
{
  # Static validation. Cheap, and worth keeping separate from the VM test
  # below: when both fail, which one failed says whether the rule file is
  # malformed or merely rejected in context.
  #
  # promtool lives in the `cli` output, not `out`.
  alert-rules =
    pkgs.runCommand "check-alert-rules" { nativeBuildInputs = [ pkgs.prometheus.cli ]; }
      ''
        promtool check rules ${../modules/services/monitoring/alert-rules.yml}
        touch $out
      '';

  # Unit tests for the rules' logic against synthetic series - the two-branch
  # join behind the journal-tail enrichment and the templates that render it.
  # Static validity cannot catch a join that silently drops its fallback
  # branch, which would turn every enrichment gap into a missed page, and
  # waiting out SystemdUnitFailed's 5m hold-down in a VM just to read one
  # annotation would be the slow way to learn the same thing.
  #
  # The @RULES@ placeholder becomes the rule file's store path, realised as a
  # writeText input rather than passAsFile: promtool resolves rule_files
  # relative to its working directory, which here is an empty build
  # directory, so the test file needs the absolute path baked in either way.
  alert-rules-unit =
    let
      testYml =
        file:
        pkgs.writeText (baseNameOf file) (
          builtins.replaceStrings [ "@RULES@" ] [ "${../modules/services/monitoring/alert-rules.yml}" ] (
            builtins.readFile file
          )
        );
    in
    pkgs.runCommand "check-alert-rules-unit" { nativeBuildInputs = [ pkgs.prometheus.cli ]; } ''
      promtool test rules ${testYml ./alert-rules.test.yml} ${testYml ./alert-rules-weeks.test.yml}
      touch $out
    '';

  # Same idea for the Alertmanager side: routing, inhibition and muting are
  # assembled by monitoring.nix from options, and a structural mistake there
  # surfaces only when alertmanager refuses to start - on the machines whose
  # job is to notice that everything else stopped. This evaluates the
  # configuration exactly as a production host would receive it (every
  # routing feature switched on) and hands it to amtool. JSON is valid YAML,
  # which saves generating YAML by hand; the sops secret *paths* embedded in
  # the config are checked structurally, never read.
  alertmanager-config =
    let
      eval = testLib.evalService [
        ../modules/services/monitoring/monitoring.nix
        (
          { ... }:
          {
            cg.service.monitoring = {
              enable = true;
              alertmanager = {
                enable = true;
                ntfy.enable = true;
                heartbeat.enable = true;
                email = {
                  to = "root@example.com";
                  from = "alerts@example.com";
                  authUsername = "alerts";
                };
              };
              scrapeTargets = [ "localhost:9100" ];
              cloudflaredTarget = "localhost:20241";
            };
          }
        )
      ];
    in
    pkgs.runCommand "check-alertmanager-config"
      {
        nativeBuildInputs = [
          pkgs.prometheus-alertmanager
          pkgs.jq
        ];
        passAsFile = [ "amConfig" ];
        amConfig = builtins.toJSON eval.config.services.prometheus.alertmanager.configuration;
      }
      ''
        amtool check-config "$amConfigPath" | tee amtool.out
        grep -q SUCCESS amtool.out

        # The nightly auto-upgrade reboots the tunnel host inside the 04:00-05:00
        # maintenance window, so CloudflareTunnel criticals fire there by design
        # (see monitoring.nix). They must be muted - but only during that window,
        # only on the push lane, and only for tunnel alerts: a mute that covered
        # the wrong window, every critical, or no longer existed would either
        # page for planned maintenance or swallow a real outage at 04:30.
        jq -e '
          any(.mute_time_intervals[]?;
              .name == "maintenance-window" and
              any(.time_intervals[]?;
                  any(.times[]?;
                      .start_time == "04:00" and .end_time == "05:00")))
          and
          any(.route.routes[]?;
              any(.matchers[]?; contains("CloudflareTunnel"))
              and (.mute_time_intervals? | index("maintenance-window") != null))
        ' "$amConfigPath" >/dev/null

        # Email receives every severity; the routing design comment in
        # monitoring.nix says why that takes a child route.
        route() {
          got=$(amtool config routes test --config.file="$amConfigPath" "$@")
          echo "$* -> $got"
          [ "$got" = "$want" ] || { echo "expected: $want"; exit 1; }
        }
        want=email,push route severity=critical alertname=ZfsPoolFaulted
        want=email,push route severity=warning alertname=NixosUpgradeFailed
        want=email route severity=info alertname=NixosRebootPending
        # ...and "push is failing" goes to email only, whatever its severity.
        want=email route severity=warning alertname=AlertPushFailing
        want=heartbeat route severity=none alertname=Watchdog

        mkdir $out
      '';

  # Boot counting wraps systemd-bless-boot in a guard so that a redundant
  # mid-session re-bless - a nixpkgs bump restarts the packaged unit, and the
  # boot decision was already made - cannot leave the unit failed and turn
  # every switch into an exit-4 apply failure. The whole decision is a
  # case-statement over bless-boot's output, so the risk is a branch
  # misclassified: a benign re-bless going red, or a real ESP error swallowed.
  # Neither shows up in a build, and both would take a failing night to
  # notice, so this pins the mapping the way the VM checks pin services.
  #
  # It is a unit test rather than a VM for the same reason the benign failure
  # is rare: bless-boot produces it only under EFI against a consumed boot
  # counter, which the QEMU harness does not model. What is testable is the
  # string -> exit-code function itself, so the script under test is taken
  # from the module's own evaluated ExecStart (never a copy) with only the
  # bless-boot binary swapped for a stand-in emitting each branch. The
  # stand-in fails with distinct exit codes so the "propagate everything not
  # recognised" fall-through is asserted exactly, not just as non-zero.
  bless-boot-guard =
    let
      eval = testLib.evalService [
        ../modules/nixos/boot-counting.nix
        {
          boot.loader.systemd-boot.enable = true;
          boot.loader.efi.canTouchEfiVariables = true;
          cg.boot-counting.enable = true;
        }
      ];
      execStart = builtins.filter (
        s: s != ""
      ) eval.config.systemd.services."systemd-bless-boot".serviceConfig.ExecStart;
      guardScript = builtins.elemAt execStart 0;

      # Messages and exit codes follow the real tool's paths in
      # <systemd>/src/bless-boot/bless-boot.c: a successful or already
      # performed blessing (0), and failures that are either the three benign
      # "nothing left to bless" states (exit 1) or genuine ESP/rename errors
      # (distinct codes, so propagation is asserted exact).
      fakeBlessBoot = pkgs.writeShellScript "fake-systemd-bless-boot" ''
        case "$CASE" in
          blessed)          echo "Marked boot as 'good'. (Boot attempt counter is at 1.)" ; exit 0 ;;
          already-blessed)  echo "Operation already executed before, not doing anything." ; exit 0 ;;
          no-counting)      echo "Not booted with boot counting in effect." >&2 ; exit 1 ;;
          stale-counter)    echo "Path read from LoaderBootCountPath does not contain a counter, refusing: /loader/entries/nixos+0.conf" >&2 ; exit 1 ;;
          pruned)           echo "Can't find boot counter source file for '/loader/entries/nixos-b6320f7.conf'." >&2 ; exit 1 ;;
          esp-missing)      echo "Couldn't find $BOOT partition. It is recommended to mount it to /boot." >&2 ; exit 3 ;;
          esp-open)         echo "Failed to open $BOOT partition '/boot': No such file or directory" >&2 ; exit 5 ;;
          rename-fail)      echo "Failed to rename '/loader/entries/x+3-1.conf' to '/loader/entries/x.conf': Input/output error" >&2 ; exit 7 ;;
          *)                echo "unexpected CASE=$CASE" >&2 ; exit 9 ;;
        esac
      '';
    in
    pkgs.runCommand "check-bless-boot-guard" { guard = builtins.toString guardScript; } ''
      mkdir -p fakebin
      ln -s ${fakeBlessBoot} fakebin/systemd-bless-boot

      # Swap only the binary the guard invokes; everything else in the unit
      # is shipped verbatim.
      sed 's|^bless=".*"$|bless="'"$PWD"'/fakebin/systemd-bless-boot"|' "$guard" > guard
      chmod +x guard

      assert_rc() {
        name=$1
        want=$2
        export CASE="$name"
        set +e
        got=$(./guard 2>&1)
        rc=$?
        set -e
        if [ "$rc" -ne "$want" ]; then
          echo "FAIL: bless-boot-guard: $name exited $rc, expected $want" >&2
          printf '%s\n' "$got" >&2
          exit 1
        fi
        echo "ok: $name -> $rc"
      }

      assert_rc blessed 0
      assert_rc already-blessed 0
      assert_rc no-counting 0
      assert_rc stale-counter 0
      assert_rc pruned 0
      assert_rc esp-missing 3
      assert_rc esp-open 5
      assert_rc rename-fail 7

      touch $out
    '';

  # The build gate and its self-heal hook, together.
  #
  # A laptop's `nixos-upgrade-build` can be asked to run before the network
  # works: network-online.target only means a default route exists, and the
  # Persistent timer fires the catch-up at the first opportunity after the
  # 04:00 slot, which is usually just after boot. The module's defence is
  # three things that only exist as text in the generated unit, dispatcher and
  # NetworkManager.conf - a wait-for-connectivity gate in the build's script,
  # a marker that turns a deferral into a retryable event rather than a
  # genuine failure, and a dispatcher hook that clears the marker and restarts
  # the build on `up` / `connectivity-change` when the network returns. All
  # default to silently doing nothing if they evaluate, so this reads the
  # evaluated outputs (never a copy) and asserts the behaviour markers that a
  # refactor could fold away without breaking the build: the gate becoming a
  # bare `nix build`, the deferral losing its marker, the hook forgetting to
  # handicap by CONNECTIVITY_STATE, or NetworkManager's connectivity check
  # being dropped so the `connectivity-change` branch never fires.
  auto-upgrade-build-gate =
    let
      eval = testLib.evalService [
        ../modules/nixos/auto-upgrade.nix
        {
          networking.hostName = "check-md";
          networking.networkmanager.enable = true;
          cg.auto-upgrade = {
            enable = true;
            flake = "github:corygyarmathy/dotfiles/deploy";
            schedule.onlineWait = 1;
          };
        }
      ];
      buildScript = eval.config.systemd.services.nixos-upgrade-build.script;
      dispatchers = eval.config.networking.networkmanager.dispatcherScripts;
      retryScript = builtins.concatStringsSep "\n" (
        builtins.map (d: builtins.readFile d.source) dispatchers
      );
    in
    pkgs.runCommand "check-auto-upgrade-build-gate"
      {
        passAsFile = [
          "build"
          "retry"
          "nmsettings"
        ];
        build = buildScript;
        retry = retryScript;
        nmsettings = builtins.toJSON eval.config.networking.networkmanager.settings;
      }
      ''
        fail() { echo "FAIL: $*" >&2; exit 1; }

        # The gate itself, run with stand-ins for `curl` and `nix`.
        mkdir bin state
        cat >bin/curl <<'EOF'
        #!${pkgs.runtimeShell}
        [ "$ONLINE" = 1 ] && [[ "$*" == *https://github.com/* ]]
        EOF
        cat >bin/nix <<'EOF'
        #!${pkgs.runtimeShell}
        echo "$*" >>nix-calls
        exit 1
        EOF
        chmod +x bin/*
        sed -e "s|/nix/store/[^ ]*/bin/curl|curl|" \
          -e "s|/var/lib/nixos-upgrade|$PWD/state|g" "$buildPath" >build
        run_build() { ONLINE="$1" PATH="$PWD/bin:$PATH" ${pkgs.runtimeShell} -e build; }

        if run_build 0; then fail "an offline build did not fail, so nothing will retry it"; fi
        [ -e state/offline-defers ] || fail "an offline build left no marker for the retry"
        [ ! -e nix-calls ] || fail "an offline build did not wait for connectivity"

        # Online but broken: the build runs, and must not look like a deferral.
        if run_build 1; then fail "a failed build was reported as a success"; fi
        [ -e nix-calls ] || fail "an online build never ran"
        [ ! -e state/offline-defers ] || fail "a genuinely failed build would be retried forever"

        # The self-heal hook: scoped to network-return events, throttled by
        # the marker, and only ever a retry of a failed unit.
        grep -qF 'up)' "$retryPath" \
          || fail "dispatcher no longer reacts to connection-up events"
        grep -qF 'connectivity-change' "$retryPath" \
          || fail "dispatcher no longer reacts to connectivity-change"
        grep -qF 'CONNECTIVITY_STATE' "$retryPath" \
          || fail "connectivity-change is no longer gated on the assessed state"
        grep -qF 'offline-defers' "$retryPath" \
          || fail "retry is no longer limited to deferred (offline) builds"
        grep -qF 'is-failed --quiet' "$retryPath" \
          || fail "dispatcher no longer checks the unit is failed before retrying"
        grep -qF 'start --no-block' "$retryPath" \
          || fail "retry no longer starts the build asynchronously"
        grep -qF '"$systemctl" reset-failed' "$retryPath" \
          || fail "retry no longer clears the failed result first"

        # Without NetworkManager actually assessing connectivity, the
        # connectivity-change branch above can never fire.
        grep -q '"connectivity"' "$nmsettingsPath" \
          || fail "NetworkManager connectivity checking is no longer enabled"
        grep -q '"uri"' "$nmsettingsPath" \
          || fail "NetworkManager connectivity check has no probe URI"

        touch $out
      '';

  # deploy-rs's own `deployChecks` would run the same two validations, but
  # against the *realised* profiles: both of its checks build the activatable
  # profiles, and an activatable profile's `activate-rs` script embeds the
  # deploy-rs binary - built from source by deploy-rs's own overlay, and in no
  # cache this CI substitutes from - so each run paid a full Rust compile for
  # a check that only reads file names and JSON. These two assert the same
  # properties of `self.deploy` at evaluation level, realising nothing the
  # host build matrix has not already built; see the individual notes.
  deploy-schema =
    pkgs.runCommand "check-deploy-schema"
      {
        nativeBuildInputs = [ pkgs.check-jsonschema ];
        passAsFile = [ "deployJson" ];
        # The deploy's profile paths carry the activatable profiles in their
        # string context; realising them here would build every host closure
        # (and, through `activate-rs`, deploy-rs itself) just to schema-check
        # the JSON text.
        deployJson = builtins.unsafeDiscardStringContext (builtins.toJSON self.deploy);
      }
      ''
        check-jsonschema --schemafile ${inputs.deploy-rs}/interface.json "$deployJsonPath"
        touch $out
      '';

  # What deploy-rs's own deploy-activate check proves about a realised
  # profile, asserted here against the derivations instead of the store:
  #   - every node profile is an activatable profile produced by
  #     `deploy-rs.lib.activate.*` (a bare toplevel wired straight into
  #     `path` would have neither script and fail the first deploy);
  #   - the two scripts deploy-rs looks for are actually generated: the
  #     `activate-rs` helper it invokes on the target, and, because these
  #     are nixos profiles, the `switch-to-configuration` activation that
  #     `deploy-rs-activate` runs.
  deploy-activate =
    let
      lib = pkgs.lib;

      profiles = lib.concatLists (
        lib.mapAttrsToList (
          node: n: lib.mapAttrsToList (profile: { path, ... }: { inherit node profile path; }) n.profiles
        ) self.deploy.nodes
      );

      failures = lib.concatMap (
        {
          node,
          profile,
          path,
        }:
        # `?` is false for anything that is not an activatable wrapper, so
        # the deeper assertions below never throw on a mis-wired profile -
        # they are skipped, and the name assertion above reports it.
        lib.optional (!(path ? name && lib.hasPrefix "activatable-" path.name))
          "${node}.${profile} is not an activatable profile - deploy-rs would find no deploy-rs-activate in it"
        ++ lib.optionals (path ? paths) (
          lib.optional (
            !lib.any (p: p ? text && lib.hasInfix "switch-to-configuration switch" p.text) path.paths
          ) "${node}.${profile} does not activate with switch-to-configuration"
          ++ lib.optional (
            !lib.any (p: p ? text && lib.hasInfix "/bin/activate" p.text) path.paths
          ) "${node}.${profile} is missing the activate-rs helper deploy-rs invokes"
        )
      ) profiles;
    in
    pkgs.runCommand "check-deploy-activate"
      {
        passAsFile = [ "failures" ];
        failures = lib.concatStringsSep "\n" failures;
        # Reported so a passing run says what it covered rather than only
        # that it passed.
        counts = toString (lib.length profiles) + " deploy profiles checked";
      }
      ''
        if [ -s "$failuresPath" ]; then
          echo "deploy profile invariants violated:" >&2
          cat "$failuresPath" >&2
          exit 1
        fi
        printf '%s\n' "$counts"
        touch $out
      '';

  adguard-home = testLib.mkTest ./adguard-home.nix;
  afk-agent = testLib.mkTest ./afk-agent.nix;
  # Not a VM: whether each assertion fires is a question about evaluation.
  afk-agent-assertions = import ./afk-agent-assertions.nix {
    inherit pkgs self;
    lib = pkgs.lib;
  };
  # Also not a VM: which transitions hold a token is a question about the
  # pinned source's registry, which the file says no running binary answers.
  afk-agent-tokens = import ./afk-agent-tokens.nix { inherit self; };
  # Not a VM: the merge queue is a script, run against a stand-in `gh`.
  automerge-nudge = import ./automerge-nudge.nix { inherit pkgs; };
  # Not a VM: restic can judge the patterns on any tree.
  backup-excludes = import ./backup-excludes.nix { inherit pkgs self; };
  backup-postgresql = testLib.mkTest ./backup-postgresql.nix;
  backup-restore-test = testLib.mkTest ./backup-restore-test.nix;
  backup-service-databases = testLib.mkTest ./backup-service-databases.nix;
  backup-sqlite = testLib.mkTest ./backup-sqlite.nix;
  # Not a VM: a script, run against a stand-in `gh`.
  ci-already-tested = import ./ci-already-tested.nix { inherit pkgs; };
  # Not a VM: a script, run against a stand-in `cloudflared`.
  cloudflared-route-dns = import ./cloudflared-route-dns.nix { inherit pkgs testLib; };
  # Not a VM: a script, run against closures made up for it.
  ci-closure-changes = import ./ci-closure-changes.nix { inherit pkgs; };
  # Not a VM: the workflows' build wrapper is a script, and the file says why it
  # runs against a stand-in `nix`.
  ci-nix-build = import ./ci-nix-build.nix { inherit pkgs; };
  digital-garden = testLib.mkTest ./digital-garden.nix;
  # Not a VM: whether a serving host serves the site the garden repository's
  # preview renders is a question about evaluation.
  digital-garden-site = import ./digital-garden-site.nix { inherit pkgs self inputs; };
  digital-garden-sync-health = import ./digital-garden-sync-health.nix {
    inherit pkgs;
    lib = pkgs.lib;
  };
  deploy-sudo = testLib.mkTest ./deploy-sudo.nix;
  download-root-canary = testLib.mkTest ./download-root-canary.nix;
  download-root-canary-script = import ./download-root-canary-script.nix {
    inherit pkgs testLib;
  };
  download-root-safety = import ./download-root-safety.nix {
    inherit pkgs testLib;
    lib = pkgs.lib;
  };
  # Not a VM: a VM has no BCM registers to map; the file says what evaluation
  # can still catch.
  led-matrix = import ./led-matrix.nix {
    inherit pkgs self;
    lib = pkgs.lib;
  };
  # Also not a VM: the formatter gate is exit behaviour of the wrapper the
  # `nix fmt` hop execs, and the file says why the clean expectations are
  # generated inside the check rather than checked in.
  fmt-gate = import ./fmt-gate.nix { inherit pkgs self; };

  # When the editor formats and what it writes; fmt-gate covers the formatting.
  nvim-project-fmt = pkgs.callPackage ./nvim-project-fmt { };
  firmware-updates = testLib.mkTest ./firmware-updates.nix;
  grafana = testLib.mkTest ./grafana.nix;
  greeter = testLib.mkTest ./greeter.nix;
  everything-presence-zone-configurator = testLib.mkTest ./everything-presence-zone-configurator.nix;
  home-assistant = testLib.mkTest ./home-assistant.nix;
  host-alive = testLib.mkTest ./host-alive.nix;
  lock-screen = testLib.mkTest ./lock-screen.nix;
  matrix-display = testLib.mkTest (import ./matrix-display.nix { inherit pkgs; });
  media-nfs-recovery = testLib.mkTest ./media-nfs-recovery.nix;
  monitoring = testLib.mkTest ./monitoring.nix;
  clipboard-history = testLib.mkTest ./clipboard-history.nix;
  night-light = testLib.mkTest ./night-light.nix;
  ntfy = testLib.mkTest ./ntfy.nix;
  # Not a VM: the client can be asked in the sandbox, as the file says.
  onedrive = import ./onedrive.nix { inherit pkgs self; };
  push-canary = testLib.mkTest ./push-canary.nix;
  # Not a VM: the plugin is a script, run against a stand-in for OpenCode.
  opencode-hold-pushes = import ./opencode-hold-pushes { inherit pkgs self; };

  # Not a VM: what it asserts is a shape in the generated configuration, and
  # the file says why that shape is worth a check of its own.
  publish = import ./publish.nix { inherit pkgs self testLib; };

  # Not a VM either; the file says why a headless compositor is enough.
  quickshell-loads = import ./quickshell-loads.nix { inherit pkgs self; };
  reboot-on-panic = import ./reboot-on-panic.nix { inherit pkgs self inputs; };
  # Not a VM: whether recyclarr can read its configuration needs no server.
  recyclarr-config = import ./recyclarr-config.nix { inherit pkgs self; };
  reverse-proxy = testLib.mkTest ./reverse-proxy.nix;

  # Also not a VM: sops leaves the key structure and the recipient list
  # readable without decrypting, so "does this secret exist, and can the host
  # that wants it open the file" is answerable in the sandbox.
  secrets = import ./secrets.nix { inherit pkgs self; };

  unpackerr = testLib.mkTest ./unpackerr.nix;
  upgrade-verify = testLib.mkTest ./upgrade-verify.nix;
  upgrade-verify-nfs = testLib.mkTest ./upgrade-verify-nfs.nix;
  wait-online = testLib.mkTest ./wait-online.nix;
  wallabag = testLib.mkTest ./wallabag.nix;
  # Not a VM: the exporter is a script, run against a stand-in `zpool`.
  zfs-health-exporter = import ./zfs-health-exporter.nix { inherit pkgs testLib; };
}
