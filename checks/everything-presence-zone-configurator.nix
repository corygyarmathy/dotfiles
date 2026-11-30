# checks/everything-presence-zone-configurator.nix
#
# Behaviour test for the Zone Configurator as
# cg.service.everything-presence-zone-configurator ships it, against a real
# Home Assistant:
#
# - The service waits for Home Assistant rather than failing its first start,
#   which would fail the nightly switch.
# - It authenticates with the token from sops, root-only as the module
#   declares it, under the module's confinement. The token is written at
#   runtime, since one can only be minted then.
# - The UI, which has no login, is not reachable from the LAN. The firmware
#   port is, and names the configured address rather than a detected one.
# - Saved rooms survive a restart, and are where the host's backup looks.
{
  name = "everything-presence-zone-configurator";

  nodes = {
    machine = {
      imports = [
        ../modules/services/everything-presence-zone-configurator.nix
        (import ./stub-secrets.nix {
          secrets."home-assistant/zone-configurator-token" = "replaced-at-runtime";
          private = [ "home-assistant/zone-configurator-token" ];
        })
      ];

      system.stateVersion = "24.11";
      virtualisation.memorySize = 2048; # as in ./home-assistant.nix

      cg.service.home-assistant.enable = true;
      cg.service.everything-presence-zone-configurator = {
        enable = true;
        firmwareAddress = "192.0.2.10";
      };
    };

    lan = { };
  };

  testScript =
    { nodes, ... }:
    let
      ha = toString nodes.machine.cg.service.home-assistant.port;
      cfg = nodes.machine.cg.service.everything-presence-zone-configurator;
      unit = "everything-presence-zone-configurator.service";
    in
    ''
      import json

      ha = "http://127.0.0.1:${ha}"
      client = "http://127.0.0.1/"
      app = "http://127.0.0.1:${toString cfg.port}"

      start_all()
      machine.wait_until_succeeds(f"curl -sf {ha}/manifest.json", timeout=300)

      with subtest("the service waited for Home Assistant"):
          # It has only the stub token, so it starts and then exits - but it
          # must not have got that far before Home Assistant answered.
          machine.wait_until_succeeds(
              "journalctl -u ${unit} | grep -q 'Auth invalid'", timeout=120
          )
          journal = machine.succeed("journalctl -u ${unit} -o cat")
          assert "ECONNREFUSED" not in journal, journal

      with subtest("it connects with the token from sops"):
          auth_code = json.loads(machine.succeed(
              f"curl -sf -X POST {ha}/api/onboarding/users "
              "-H 'Content-Type: application/json' "
              f"""-d '{{"client_id": "{client}", "name": "Test", "username": "test", """
              """"password": "test-password", "language": "en"}' """
          ))["auth_code"]
          token = json.loads(machine.succeed(
              f"curl -sf -X POST {ha}/auth/token "
              f"-d grant_type=authorization_code -d code={auth_code} -d client_id={client}"
          ))["access_token"]
          token_file = "/run/stub-secrets/home-assistant/zone-configurator-token"
          mode = machine.succeed(f"stat -c '%U %a' {token_file}").strip()
          assert mode == "root 400", f"token file is {mode}"
          machine.succeed(f"printf %s '{token}' > {token_file}")
          machine.succeed("systemctl restart ${unit}")
          machine.wait_until_succeeds(f"curl -sf {app}/api/health", timeout=60)

          meta = json.loads(machine.succeed(f"curl -sf {app}/api/meta/config"))
          assert meta["transportStatus"] == {"websocket": "available", "rest": "available"}, meta
          devices = json.loads(machine.succeed(f"curl -sf {app}/api/devices"))
          assert devices is not None

      with subtest("the UI and the device profiles are served"):
          assert "<div id=\"root\">" in machine.succeed(f"curl -sf {app}/")
          profiles = machine.succeed(f"curl -sf {app}/api/devices/profiles")
          assert "everything_presence_lite" in profiles, profiles

      with subtest("only the firmware port is reachable from the LAN"):
          for line in machine.succeed("ss -Htln 'sport = :${toString cfg.port}'").splitlines():
              local = line.split()[3]
              assert local.startswith("127.0.0.1:"), f"UI listening on {local}"
          lan.wait_until_succeeds("curl -sf http://machine:${toString cfg.firmwarePort}/health", timeout=60)
          lan.fail("curl -sf --max-time 5 http://machine:${toString cfg.port}/api/health")

      with subtest("sensors are given the configured address"):
          machine.succeed(f"curl -sf {app}/api/firmware/settings | grep -q '192.0.2.10'")

      with subtest("it reconnects after Home Assistant restarts"):
          pid = machine.succeed("systemctl show -p MainPID --value ${unit}").strip()
          machine.succeed("systemctl restart home-assistant.service")
          machine.wait_until_succeeds(f"curl -sf {ha}/manifest.json", timeout=300)
          machine.wait_until_succeeds(
              f"journalctl _PID={pid} -o cat | grep -c 'WsReadTransport: Authenticated' | grep -qx 2",
              timeout=60,
          )
          machine.succeed(f"curl -sf {app}/api/devices")

      with subtest("rooms survive a restart, in the directory that is backed up"):
          machine.succeed(
              f"curl -sf -X POST {app}/api/rooms -H 'Content-Type: application/json' "
              """-d '{"id": "study", "name": "Study", "units": "metric", "zones": []}' """
          )
          machine.succeed("systemctl restart ${unit}")
          machine.wait_until_succeeds(f"curl -sf {app}/api/rooms | grep -q Study", timeout=60)
          machine.succeed(
              "test -f /var/lib/private/everything-presence-zone-configurator/rooms.json"
          )
    '';
}
