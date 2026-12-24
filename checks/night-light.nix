# The night light follows the sun, and switching it by hand does not end that.
#
# Both would fail without a word: a schedule that never moves looks like a
# setting, and an override that never ends looks like one evening without it.
#
# A real Hyprland session, because sunsetr only starts on Hyprland's own colour
# protocol. The days pass by setting the clock. Not covered: the colour on the
# screen, which a screenshot of the VM is taken before.
{
  name = "night-light";

  nodes.machine =
    {
      inputs,
      pkgs,
      lib,
      self,
      ...
    }:
    {
      imports = [
        inputs.stylix.nixosModules.stylix
        inputs.home-manager.nixosModules.home-manager
        ../modules/nixos/ddc.nix
        ../modules/nixos/hyprland.nix
        ../modules/nixos/stylix.nix
      ];
      system.stateVersion = "26.05";
      time.timeZone = "Australia/Perth";
      services.timesyncd.enable = false;
      cg.hyprland.enable = true;
      cg.stylix.enable = true;
      cg.ddc.location = {
        latitude = -31.98;
        longitude = 115.87;
      };
      # The test hands every machine a finished nixpkgs.
      stylix.overlays.enable = false;

      users.users.alice = {
        isNormalUser = true;
        uid = 1000;
      };
      services.greetd.settings.initial_session = {
        command = "uwsm start hyprland-uwsm.desktop";
        user = "alice";
      };

      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        extraSpecialArgs = { inherit inputs self; };
        sharedModules = [ inputs.sops-nix.homeManagerModules.sops ];
        users.alice = {
          imports = [ ../modules/home ];
          home.stateVersion = "26.05";
          cg.home = {
            hyprland.enable = true;
            hyprlock.enable = true;
            stylix.enable = true;
            sunsetr.enable = true;
            desktop.shell = "quickshell";
          };
          xdg.configFile = {
            # NVIDIA's drivers, which this machine does not have.
            "hypr/env.lua".source = lib.mkForce (pkgs.writeText "env.lua" "");
            # Without the check that every application it opens is installed.
            "hypr/binds.lua".source = lib.mkForce ../configs/hypr/binds.lua;
          };
        };
      };

      environment.systemPackages = [ pkgs.sudo ];
      virtualisation = {
        memorySize = 3072;
        cores = 4;
        qemu.options = [ "-vga none -device virtio-gpu-pci" ];
      };
    };

  testScript = ''
    import json

    DAY = 6600
    NIGHT = 3800


    def user(command: str) -> str:
        return (
            "sudo -u alice env XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1 "
            "PATH=/etc/profiles/per-user/alice/bin:/run/current-system/sw/bin "
            f"DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus {command}"
        )


    def status() -> dict:
        return json.loads(machine.succeed(user("sunsetr status --json")))


    def expect(preset: str, temperature: int) -> None:
        def settled(last: bool) -> bool:
            now = status()
            if last:
                machine.log(f"expected {preset} at {temperature}K, got {now}")
            return (now["active_preset"], now["current_temp"]) == (preset, temperature)

        retry(settled, timeout_seconds=30)


    def clock(time: str) -> None:
        machine.succeed(f"date -s '{time}'")
        machine.sleep(2)


    def toggle() -> None:
        assert "ok" in machine.succeed(user("qs ipc -c desktop call shortcuts press night-light"))


    machine.wait_for_file("/run/user/1000/wayland-1", 120)
    for unit in ("quickshell", "sunsetr"):
        machine.wait_until_succeeds(user(f"systemctl --user is-active {unit}.service"), timeout=60)
    # The shell looks for it again every 10 seconds.
    machine.wait_until_succeeds("pgrep -f 'sunsetr status --json --follow'", timeout=60)

    with subtest("it is gradual"):
        clock("2026-12-24 12:00")
        expect("default", DAY)
        temperatures = []
        for time in ("18:40", "18:50", "19:00", "19:10", "19:20"):
            clock(f"2026-12-24 {time}")
            temperatures.append(status()["current_temp"])
        assert all(a > b for a, b in zip([DAY, *temperatures], [*temperatures, NIGHT])), temperatures
        clock("2026-12-24 21:00")
        expect("default", NIGHT)

    with subtest("it follows the season"):
        clock("2027-06-21 18:00")
        expect("default", NIGHT)
        clock("2027-12-21 18:00")
        expect("default", DAY)

    with subtest("switched off at night, it is back the next evening"):
        clock("2027-12-21 21:00")
        expect("default", NIGHT)
        toggle()
        expect("neutral", DAY)
        clock("2027-12-22 02:00")
        expect("neutral", DAY)
        clock("2027-12-22 12:00")
        expect("default", DAY)
        clock("2027-12-22 21:00")
        expect("default", NIGHT)

    with subtest("switched on by day, it is off the next day"):
        clock("2027-12-23 12:00")
        expect("default", DAY)
        toggle()
        expect("warm", NIGHT)
        clock("2027-12-23 21:00")
        expect("default", NIGHT)
        clock("2027-12-24 12:00")
        expect("default", DAY)

    with subtest("the shell finds it again after a restart"):
        machine.succeed(user("systemctl --user restart sunsetr"))
        machine.sleep(15)
        toggle()
        expect("warm", NIGHT)
        toggle()
        expect("default", DAY)

    errors = machine.execute("journalctl -b -o cat | grep -E 'WARN scene|ReferenceError|TypeError'")[1]
    assert errors == "", errors
  '';
}
