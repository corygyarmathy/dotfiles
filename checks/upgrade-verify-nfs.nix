# checks/upgrade-verify-nfs.nix
#
# An NFS server that is away must not be blamed on the generation that happened
# to be activated meanwhile (#573), and must not hide anything else either.
#
# The client runs the real media stack and the real verification, wired
# together as on homelab01, against a real NFS server. checks/upgrade-verify.nix
# covers verification on its own, with stand-ins for the units.
#
# Rollback is armed and has a generation to go back to, so "no rollback" is a
# decision here rather than the lack of an opportunity. Subtests that expect a
# failure write a recent rollback stamp, which stops at the cooldown.
{
  name = "upgrade-verify-nfs";

  nodes = {
    server =
      { pkgs, ... }:
      {
        imports = [ ../modules/nixos/nfsdcld.nix ];

        networking.hostName = "server";
        system.stateVersion = "24.11";
        services.nfs.server = {
          enable = true;
          exports = ''
            /srv/media *(rw,no_subtree_check,no_root_squash)
          '';
        };
        networking.firewall.allowedTCPPorts = [ 2049 ];
        systemd.tmpfiles.rules = [ "d /srv/media 0777 root root -" ];

        # Accepts connections on the NFS port and never serves anything.
        systemd.services.fake-nfs = {
          conflicts = [ "nfs-server.service" ];
          serviceConfig.ExecStart = "${pkgs.socat}/bin/socat TCP-LISTEN:2049,fork,reuseaddr EXEC:'${pkgs.coreutils}/bin/sleep infinity'";
        };
      };

    client =
      {
        config,
        lib,
        nodes,
        pkgs,
        ...
      }:
      let
        image =
          name: cmd:
          pkgs.dockerTools.buildImage {
            inherit name;
            tag = "latest";
            copyToRoot = [ pkgs.busybox ];
            config.Cmd = cmd;
          };
        inherit (config.cg.service.media-stack) storage;
      in
      {
        imports = [
          ../modules/nixos/upgrade-verify.nix
          ../modules/services/media-stack/media-stack.nix
          ../modules/services/nas-storage.nix
        ];

        networking.hostName = "client";
        system.stateVersion = "24.11";
        virtualisation.memorySize = 2048;

        cg.service.media-stack = {
          enable = true;
          storage = {
            type = "nfs";
            nfsServer = "server";
            mountWaitSeconds = 10;
          };
        };
        virtualisation.fileSystems."/srv/media" = storage.nfsFileSystem;

        virtualisation.oci-containers.containers = {
          probe = {
            image = "probe:latest";
            imageFile = image "probe" [
              "sleep"
              "infinity"
            ];
            volumes = [ "/srv/media:/data" ];
            autoStart = false;
          };
          # Gets past its guard, then dies every time.
          broken = {
            image = "broken:latest";
            imageFile = image "broken" [ "false" ];
            volumes = [ "/srv/media:/data" ];
            autoStart = false;
          };
        };

        system.autoUpgrade = {
          enable = true;
          flake = "/dev/null#nothing";
        };
        systemd.timers.nixos-upgrade.wantedBy = lib.mkForce [ ];
        systemd.timers.nixos-upgrade-verify.wantedBy = lib.mkForce [ ];
        boot.loader.grub.enable = lib.mkForce false;

        cg.upgrade-verify = {
          enable = true;
          rollback.enable = true;
          settleSeconds = 5;
          settleTimeoutSeconds = 5;
          restartWatchSeconds = 8;
          recheckSchedule = null;
          nfs = { inherit (storage.nfsClients) server units; };
        };

        systemd.services.cg-verify-canary = {
          description = "Broken, and nothing to do with NFS";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.coreutils}/bin/false";
          };
        };

        specialisation.alt.configuration.environment.etc."cg-alt-generation".text = "older generation";
      };
  };

  testScript =
    { nodes, ... }:
    ''
      STATE = "/var/lib/nixos-deploy"
      METRICS = "/var/lib/prometheus-node-exporter/nixos_verify.prom"
      server_ip = "${nodes.server.networking.primaryIPAddress}"
      server_ip6 = "${nodes.server.networking.primaryIPv6Address}"


      def prepare():
          """A generation staged by nixos-upgrade, on a host that was healthy before it."""
          client.succeed(f"mkdir -p {STATE}")
          client.succeed(f"rm -f {STATE}/verified-system {STATE}/last-rollback {METRICS}")
          client.succeed(f": > {STATE}/failed-units-baseline")
          client.succeed(f"echo {current} > {STATE}/automation-staged")
          client.succeed("journalctl --rotate && journalctl --vacuum-time=1s")


      def journal():
          return client.succeed("journalctl -u nixos-upgrade-verify.service --no-pager")


      def assert_not_judged():
          log = journal()
          assert "podman-probe.service" in log, log
          assert "Rolling back" not in log, log
          client.succeed(f"test ! -e {STATE}/verified-system")
          client.succeed(f"test ! -e {STATE}/last-rollback")
          # No verdict in either direction.
          client.succeed(f"test ! -e {METRICS}")
          assert client.succeed("readlink -f /run/current-system").strip() == current
          assert client.succeed("readlink -f /nix/var/nix/profiles/system").strip() == current


      def verify_not_judged():
          prepare()
          client.succeed("systemctl start nixos-upgrade-verify.service")
          assert_not_judged()


      def verify_fails():
          """Returns the units the verdict names."""
          prepare()
          client.succeed(f"date +%s > {STATE}/last-rollback")
          client.fail("systemctl start nixos-upgrade-verify.service")
          log = journal()
          assert "cooldown" in log, log
          client.succeed(f"grep -E '^nixos_verify_result.* 0$' {METRICS}")
          client.succeed(f"test ! -e {STATE}/verified-system")
          verdict = [line for line in log.splitlines() if "Verification FAILED" in line]
          assert len(verdict) == 1, log
          return verdict[0]


      def wait_until_waiting():
          client.wait_until_succeeds(
              "test $(systemctl show podman-probe -p NRestarts --value) -ge 1", timeout=90
          )


      start_all()
      server.wait_for_unit("nfs-server.service", timeout=120)
      client.wait_for_unit("multi-user.target", timeout=180)
      current = client.succeed("readlink -f /run/current-system").strip()
      alt = client.succeed("readlink -f /run/current-system/specialisation/alt").strip()
      client.succeed(f"nix-env -p /nix/var/nix/profiles/system --set {alt}")
      client.succeed(f"nix-env -p /nix/var/nix/profiles/system --set {current}")

      with subtest("server away: no verdict, no rollback, not recorded as good"):
          server.succeed("systemctl stop nfs-server.service")
          client.succeed("systemctl start --no-block podman-probe.service")
          wait_until_waiting()
          verify_not_judged()

      with subtest("server away and an unrelated unit broken: only that unit is blamed"):
          client.fail("systemctl start cg-verify-canary.service")
          verdict = verify_fails()
          assert "cg-verify-canary.service" in verdict, verdict
          assert "podman-probe.service" not in verdict, verdict
          assert "srv-media.mount" not in verdict, verdict
          client.succeed("systemctl reset-failed cg-verify-canary.service")

      with subtest("a probe that cannot tell excuses nothing"):
          # The server's name does not resolve.
          client.succeed("touch /run/no-hosts && mount --bind /run/no-hosts /etc/hosts")
          verdict = verify_fails()
          assert "podman-probe.service" in verdict, verdict
          client.succeed("umount /etc/hosts")

          # This host has no route at all, which is its own fault.
          client.succeed(f"ip rule add to {server_ip} unreachable priority 100")
          client.succeed(f"ip -6 rule add to {server_ip6} unreachable priority 100")
          verdict = verify_fails()
          assert "podman-probe.service" in verdict, verdict
          client.succeed(f"ip rule del to {server_ip} unreachable priority 100")
          client.succeed(f"ip -6 rule del to {server_ip6} unreachable priority 100")

      with subtest("a server that never replies is away too"):
          # Packets vanish, as when the machine is off: a timeout, not a refusal.
          server.succeed("iptables -I INPUT -p tcp --dport 2049 -j DROP")
          server.succeed("ip6tables -I INPUT -p tcp --dport 2049 -j DROP")
          verify_not_judged()
          server.succeed("iptables -D INPUT -p tcp --dport 2049 -j DROP")
          server.succeed("ip6tables -D INPUT -p tcp --dport 2049 -j DROP")

      with subtest("a server that returns while verification settles still excuses the wait"):
          prepare()
          client.succeed("systemctl start --no-block nixos-upgrade-verify.service")
          client.wait_until_succeeds(
              "journalctl -u nixos-upgrade-verify.service | grep -q 'does not answer'", timeout=30
          )
          # Answers, but cannot be mounted, so the container is certain to be
          # still waiting when it is looked at.
          server.succeed("systemctl start fake-nfs.service")
          client.wait_until_succeeds(
              "systemctl show nixos-upgrade-verify -p ActiveState --value | grep -qx inactive",
              timeout=60,
          )
          assert_not_judged()

      with subtest("a server that answers all along excuses nothing"):
          verdict = verify_fails()
          assert "podman-probe.service" in verdict, verdict

      with subtest("server back: the generation is judged, and passes"):
          server.succeed("systemctl stop fake-nfs.service")
          server.succeed("systemctl start nfs-server.service")
          client.wait_for_unit("podman-probe.service", timeout=180)
          prepare()
          client.succeed("systemctl start nixos-upgrade-verify.service")
          client.succeed(f"grep -E '^nixos_verify_result.* 1$' {METRICS}")
          assert client.succeed(f"cat {STATE}/verified-system").strip() == current

      with subtest("server up and a guarded container broken: the generation fails"):
          client.succeed("systemctl start --no-block podman-broken.service")
          client.wait_until_succeeds(
              "test $(systemctl show podman-broken -p NRestarts --value) -ge 1", timeout=60
          )
          verdict = verify_fails()
          assert "podman-broken.service" in verdict, verdict
          client.succeed("systemctl stop podman-broken.service")
          client.execute("systemctl reset-failed podman-broken.service")

      with subtest("server gone from under a live mount: a container hung on it is not a pass"):
          # The mount stays in the table, so the guard lets the container
          # through and podman hangs on it. It has not been restarted, so
          # nothing reads as failing.
          server.succeed("systemctl stop nfs-server.service")
          client.succeed("systemctl restart --no-block podman-probe.service")
          client.wait_until_succeeds(
              "systemctl show podman-probe -p ActiveState --value | grep -qx activating", timeout=60
          )
          verify_not_judged()
          client.succeed("findmnt --types nfs,nfs4 --mountpoint /srv/media")

          server.succeed("systemctl start nfs-server.service")
          client.wait_for_unit("podman-probe.service", timeout=180)
    '';
}
