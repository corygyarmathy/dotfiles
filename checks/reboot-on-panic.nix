# checks/reboot-on-panic.nix
#
# A server that panics comes back by itself, and a generation that panics on
# every boot is abandoned for the one before it.
#
# The second half is why the first matters: boot counting (boot-counting.nix)
# only moves on when the machine reboots, so without a panic timeout the first
# failed boot is also the last.
#
# This says nothing about a hang. A frozen kernel never reaches panic().
{
  pkgs,
  self,
  inputs,
}:
let
  inherit (pkgs) lib;

  # TEMPORARY: vmTools, which builds the bootable disk, copies kmod into its
  # initrd without the zlib kmod now links, so no module loads. Its modules are
  # xz-compressed and do not need it. Delete this, and use the shared mkTest,
  # once the disk image builds without it.
  testPkgs = pkgs.extend (
    _: prev: {
      vmTools = prev.vmTools.override {
        kmod = prev.kmod.overrideAttrs (old: {
          mesonFlags = old.mesonFlags ++ [ (lib.mesonEnable "zlib" false) ];
        });
      };
    }
  );
  testLib = import ./lib.nix {
    pkgs = testPkgs;
    inherit self inputs;
  };

  # The servers' own setting, read from the real hosts: profiles/server.nix
  # cannot be imported here, since it brings users and sops with it.
  panicParams =
    host: lib.filter (lib.hasPrefix "panic=") self.nixosConfigurations.${host}.config.boot.kernelParams;
in
testLib.mkTest {
  name = "reboot-on-panic";

  # Six boots through UEFI, four of them after a panic timeout.
  globalTimeout = 1200;

  nodes =
    let
      common =
        { pkgs, ... }:
        {
          imports = [
            ../modules/nixos/boot-counting.nix
            ../modules/nixos/systemd-boot.nix
          ];

          cg.systemd-boot.enable = true;
          cg.boot-counting.enable = true;

          virtualisation.useBootLoader = true;
          virtualisation.useEFIBoot = true;
          system.switch.enable = true;
          nix.enable = true;

          # Outlives the reboots, so the journal and dbus see one machine.
          environment.etc."machine-id".text = "1234567890abcdef1234567890abcdef\n";

          # The test harness sets `panic=1`, which would pass without the
          # servers setting anything. The kernel takes the last value given, so
          # put its default back and then apply theirs.
          boot.kernelParams = lib.mkAfter ([ "panic=0" ] ++ panicParams "homelab01");

          # QEMU's watchdog also resets a panicked VM, after a minute, which
          # would pass for the setting working.
          boot.blacklistedKernelModules = [ "iTCO_wdt" ];
        };
    in
    {
      machine =
        { nodes, ... }:
        {
          imports = [ common ];
          system.extraDependencies = [ nodes.panics.system.build.toplevel ];
        };

      # Never started: a second generation for `machine`. With no initrd init to
      # run, the kernel tries to mount the root disk itself, has no driver for
      # it yet, and panics.
      panics = {
        imports = [ common ];
        boot.kernelParams = [ "rdinit=/does-not-exist" ];
      };
    };

  testScript =
    { nodes, ... }:
    let
      good = nodes.machine.system.build.toplevel;
      bad = nodes.panics.system.build.toplevel;
      tries = toString nodes.machine.cg.boot-counting.tries;
    in
    ''
      import datetime as dt

      TRIES = ${tries}

      def boot_id():
          return machine.succeed("cat /proc/sys/kernel/random/boot_id").strip()

      def running():
          return machine.succeed("readlink -f /run/current-system").strip()

      def wait_for_console(text):
          # Bounded, so that a machine which stays down fails the test here.
          machine.wait_for_console_text(text, timeout=dt.timedelta(minutes=2))

      with subtest("both servers have the same setting"):
          assert ${builtins.toJSON (panicParams "homelab01")} == ${builtins.toJSON (panicParams "homelab02")}

      machine.start(allow_reboot=True)
      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("systemd-bless-boot.service")
      assert running() == "${good}"

      with subtest("a panic while running reboots the machine"):
          before = boot_id()
          machine.execute("sync; echo c > /proc/sysrq-trigger", check_return=False, check_output=False)
          machine.connected = False
          wait_for_console(r"\] Kernel panic - not syncing: sysrq triggered crash")
          wait_for_console("Linux version")
          machine.wait_for_unit("multi-user.target")
          assert boot_id() != before

      with subtest("a generation that always panics is given up on"):
          machine.succeed("nix-env -p /nix/var/nix/profiles/system --set ${bad}")
          machine.succeed("${bad}/bin/switch-to-configuration boot")
          machine.succeed(f"ls /boot/loader/entries | grep -F '+{TRIES}.conf'")
          machine.succeed("sync")
          machine.reboot()

          for attempt in range(TRIES):
              wait_for_console(r"\] Kernel panic - not syncing: VFS: Unable to mount root fs")

          machine.wait_for_unit("multi-user.target")
          assert running() == "${good}"
          entries = machine.succeed("ls /boot/loader/entries")
          assert f"+0-{TRIES}.conf" in entries, entries
    '';
}
