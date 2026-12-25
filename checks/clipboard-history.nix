# The clipboard history stays out of the home directory, and ends with the session.
#
# It would fail without a word: a history written to the home directory lists
# and pastes exactly like one held in memory.
#
# No compositor: what is under test is where cliphist keeps what it is given.
{
  name = "clipboard-history";

  nodes.machine =
    {
      inputs,
      lib,
      ...
    }:
    {
      imports = [ inputs.home-manager.nixosModules.home-manager ];
      system.stateVersion = "26.05";

      users.users.alice = {
        isNormalUser = true;
        uid = 1000;
      };
      services.getty.autologinUser = "alice";

      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        users.alice = {
          imports = [ ../modules/home/desktop/clipboard.nix ];
          # Read by the module, and declared by one this test does without.
          options.cg.home.rofi.enable = lib.mkEnableOption "rofi";
          config = {
            home.stateVersion = "26.05";
            cg.home.clipboard.enable = true;
          };
        };
      };
    };

  testScript = ''
    SECRET = "copied-from-a-password-manager"
    DISK = "/home/alice/.cache/cliphist"
    MEMORY = "/run/user/1000/cliphist"


    def user(command: str) -> str:
        return (
            "runuser -u alice -- env XDG_RUNTIME_DIR=/run/user/1000 HOME=/home/alice "
            f"PATH=/etc/profiles/per-user/alice/bin:/run/current-system/sw/bin sh -c '{command}'"
        )


    def logged_in() -> None:
        machine.wait_for_unit("home-manager-alice.service")
        machine.wait_until_succeeds(f"test -L {DISK} -a -d {MEMORY}", timeout=60)


    logged_in()

    with subtest("a history already on disk is deleted"):
        machine.succeed(user(f"rm {DISK} && mkdir {DISK} && echo {SECRET} > {DISK}/db"))
        machine.succeed(user("systemd-tmpfiles --user --create"))
        machine.succeed(f"test -L {DISK}")
        machine.fail(f"grep -r {SECRET} /home/alice")

    with subtest("a copy is listed, and held only in memory"):
        machine.succeed(user(f"echo {SECRET} | cliphist store"))
        assert SECRET in machine.succeed(user("cliphist list"))
        machine.succeed(f"grep -q {SECRET} {MEMORY}/db")
        assert machine.succeed(f"stat -f -c %T {MEMORY}").strip() == "tmpfs"
        machine.fail(f"grep -r {SECRET} /home/alice")

    with subtest("nothing is left after a restart, and copying still works"):
        machine.shutdown()
        machine.start()
        logged_in()
        machine.fail(user(f"cliphist list | grep {SECRET}"))
        machine.succeed(user("echo after-restart | cliphist store"))
        assert "after-restart" in machine.succeed(user("cliphist list"))
  '';
}
