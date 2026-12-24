# The desktop's lock screen, broken in every way it can end up broken.
#
# Two things must hold whatever happens to it: nobody sees the desktop, and the
# password gets it back. A lock screen that dies keeps the session locked, so
# without a replacement the only way out is another terminal.
#
# A real Hyprland session, because the answers come from Hyprland, logind,
# systemd and PAM together. The window under the lock screen is one bright
# colour, and screenshots are searched for it.
#
# Not covered: the VM cannot suspend, so this only shows that suspending waits
# for the lock.
{
  name = "lock-screen";
  extraPythonPackages = p: [ p.pillow ];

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
        ../modules/nixos/hyprland.nix
        ../modules/nixos/stylix.nix
      ];
      system.stateVersion = "26.05";
      cg.hyprland.enable = true;
      cg.stylix.enable = true;
      # The test hands every machine a finished nixpkgs.
      stylix.overlays.enable = false;

      users.users.alice = {
        isNormalUser = true;
        uid = 1000;
        password = "correct";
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

      # What a rebuild that changes the lock screen does to a running one.
      specialisation.rebuilt.configuration = {
        home-manager.users.alice.systemd.user.services.quickshell-lock.Unit.Description =
          lib.mkForce "Changed lock screen";
      };

      environment.systemPackages = [
        pkgs.foot
        pkgs.sudo
      ];
      virtualisation = {
        memorySize = 3072;
        cores = 4;
        qemu.options = [ "-vga none -device virtio-gpu-pci" ];
      };
    };

  testScript = ''
    import time

    from PIL import Image

    DROPIN = "/run/user/1000/systemd/user/quickshell-lock.service.d"
    FALSE = "ExecStart=\nExecStart=/run/current-system/sw/bin/false"
    CRASH = "ExecStart=\nExecStart=/run/current-system/sw/bin/bash -c 'kill -SEGV $$$$'"
    HANG = "ExecStart=\nExecStart=/run/current-system/sw/bin/sleep infinity"


    def user(command: str) -> str:
        return (
            "sudo -u alice env XDG_RUNTIME_DIR=/run/user/1000 "
            "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "
            f"HYPRLAND_INSTANCE_SIGNATURE=$(ls /run/user/1000/hypr | head -1) {command}"
        )


    def show(unit: str, prop: str) -> str:
        return machine.succeed(user(f"systemctl --user show -P {prop} {unit}.service")).strip()


    def wait_active(unit: str) -> None:
        machine.wait_until_succeeds(user(f"systemctl --user is-active {unit}.service"), timeout=60)


    def desktop_visible() -> bool:
        machine.send_monitor_command("screendump /tmp/screen.ppm")
        for _ in range(50):
            try:
                image = Image.open("/tmp/screen.ppm").convert("RGB").resize((160, 100), 0)
            except OSError:  # not written in full yet
                time.sleep(0.02)
                continue
            data = image.tobytes()
            pixels = zip(data[0::3], data[1::3], data[2::3])
            return sum(r > 200 and g < 60 and b > 200 for r, g, b in pixels) > 50
        raise Exception("no screenshot")


    def stays_hidden(seconds: float) -> None:
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            assert not desktop_visible(), "the desktop could be seen"
        assert machine.succeed(user("hyprctl locked")).strip() == "true"


    def lock(unit: str = "quickshell-lock") -> None:
        machine.succeed("loginctl lock-sessions")
        wait_active(unit)
        machine.sleep(3)
        stays_hidden(1)


    def unlock() -> None:
        machine.send_chars("correct\n")
        machine.wait_until_succeeds(user("hyprctl locked") + " | grep -q false", timeout=30)
        machine.sleep(1)
        assert desktop_visible(), "the desktop did not come back"
        for unit in ("quickshell-lock", "hyprlock"):
            assert show(unit, "ActiveState") != "active", f"{unit} is still running"


    def break_lock(service: str) -> None:
        machine.succeed(f"sudo -u alice mkdir -p {DROPIN}")
        machine.succeed(f"cat > {DROPIN}/test.conf <<'END'\n[Service]\n{service}\nEND")
        machine.succeed(user("systemctl --user daemon-reload"))


    def repair_lock() -> None:
        machine.succeed(f"rm -rf {DROPIN}")
        machine.succeed(user("systemctl --user daemon-reload"))
        machine.succeed(user("systemctl --user reset-failed"))


    def dpms(action: str) -> None:
        machine.succeed(user(f"hyprctl dispatch 'hl.dsp.dpms({{ action = \"{action}\" }})'"))


    machine.wait_for_file("/run/user/1000/wayland-1", 120)
    wait_active("quickshell")
    wait_active("hypridle")
    machine.succeed(
        user("hyprctl dispatch 'hl.dsp.exec_cmd(\"foot -o colors-dark.background=ff00ff sleep infinity\")'")
    )
    for _ in range(60):
        if desktop_visible():
            break
        machine.sleep(1)
    assert desktop_visible(), "the window to hide never appeared"

    with subtest("only the right password unlocks"):
        lock()
        machine.screenshot("locked")
        machine.send_key("caps_lock")
        machine.sleep(1)
        machine.screenshot("caps-lock")
        machine.send_key("caps_lock")
        machine.send_chars("wrong\n")
        machine.sleep(5)
        machine.screenshot("wrong")
        stays_hidden(1)
        unlock()

    with subtest("locking again changes nothing"):
        lock()
        before = show("quickshell-lock", "MainPID")
        lock()
        assert show("quickshell-lock", "MainPID") == before
        unlock()

    # More than once, because Hyprland showing the windows during the change
    # depends on timing. See hide-windows in quickshell-lock.nix.
    for signal in ("KILL", "KILL", "KILL", "SEGV"):
        with subtest(f"it dies of SIG{signal}, and another takes over"):
            lock()
            before = show("quickshell-lock", "MainPID")
            machine.succeed(f"kill -{signal} {before}")
            stays_hidden(4)
            wait_active("quickshell-lock")
            assert show("quickshell-lock", "MainPID") != before
            unlock()
            repair_lock()

    for name, service in (("never starts", FALSE), ("keeps crashing", CRASH), ("never locks", HANG)):
        with subtest(f"it {name}, and hyprlock takes over"):
            break_lock(service)
            lock("hyprlock")
            before = show("hyprlock", "MainPID")
            lock("hyprlock")
            assert show("hyprlock", "MainPID") == before
            unlock()
            repair_lock()

    with subtest("it dies and cannot start again, and hyprlock takes over"):
        lock()
        break_lock(FALSE)
        machine.succeed("kill -KILL " + show("quickshell-lock", "MainPID"))
        stays_hidden(3)
        wait_active("hyprlock")
        machine.sleep(3)
        unlock()
        repair_lock()

    with subtest("it cannot check passwords, and hyprlock takes over"):
        lock()
        machine.succeed("mv /etc/pam.d/quickshell-lock /root/pam")
        machine.succeed("echo 'auth required /nonexistent.so' > /etc/pam.d/quickshell-lock")
        machine.send_chars("correct\n")
        wait_active("hyprlock")
        machine.succeed("mv /root/pam /etc/pam.d/quickshell-lock")
        machine.sleep(3)
        stays_hidden(1)
        unlock()
        repair_lock()

    with subtest("the displays go off and on"):
        lock()
        dpms("disable")
        machine.sleep(2)
        dpms("enable")
        stays_hidden(2)
        unlock()

    with subtest("it locks while the displays are off"):
        dpms("disable")
        machine.succeed("loginctl lock-sessions")
        wait_active("quickshell-lock")
        dpms("enable")
        stays_hidden(2)
        unlock()

    # What a resume does too: every keyboard goes away and comes back.
    def switch_terminal() -> None:
        machine.succeed("chvt 3")
        machine.sleep(3)
        machine.succeed("chvt 1")
        machine.sleep(5)
        stays_hidden(1)


    for unit in ("quickshell-lock", "hyprlock"):
        with subtest(f"{unit} takes the password after the keyboards were gone"):
            if unit == "hyprlock":
                break_lock(FALSE)
            lock(unit)
            switch_terminal()
            switch_terminal()
            wait_active(unit)
            unlock()
            repair_lock()

    with subtest("a rebuild leaves it alone"):
        lock()
        before = show("quickshell-lock", "MainPID")
        machine.succeed("/run/booted-system/specialisation/rebuilt/bin/switch-to-configuration test")
        assert show("quickshell-lock", "Description") == "Changed lock screen"
        assert show("quickshell-lock", "MainPID") == before
        stays_hidden(1)
        unlock()

    errors = machine.execute("journalctl -b -o cat | grep -E 'WARN scene|ReferenceError|TypeError'")[1]
    assert errors == "", errors

    # Last, because the display does not come back after the VM fails to suspend.
    with subtest("suspending waits for the lock"):
        machine.succeed("systemctl suspend --no-block")
        machine.wait_until_succeeds("journalctl -b -k | grep -q 'PM: suspend entry'", timeout=60)
        order = machine.succeed(
            "journalctl -b -o cat | grep -oE 'Wayland session got (un)?locked|PM: suspend entry'"
        ).splitlines()
        first = order.index("PM: suspend entry")
        assert order[first - 1] == "Wayland session got locked", order
  '';
}
