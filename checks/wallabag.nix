# checks/wallabag.nix
#
# Behaviour test for what the Wallabag container can reach on its host: its
# database, and nothing else that happens to be listening.
#
# The VM has no registry to pull Wallabag from, so a local image takes its
# place. The network it runs on, the published port, the firewall and the
# PostgreSQL setup are the module's own.
{
  name = "wallabag";

  nodes.machine =
    { lib, pkgs, ... }:
    let
      image = pkgs.dockerTools.buildImage {
        name = "wallabag-stand-in";
        tag = "latest";
        copyToRoot = pkgs.buildEnv {
          name = "root";
          paths = [
            pkgs.busybox
            pkgs.postgresql
          ];
        };
        config.Cmd = [
          "sh"
          "-c"
          "mkdir -p /www && echo stand-in > /www/index.html && exec httpd -f -p 80 -h /www"
        ];
      };
    in
    {
      imports = [
        ../modules/nixos/firewall.nix
        ../modules/services/wallabag.nix
        (import ./stub-secrets.nix {
          secrets."wallabag/db-password" = "not-a-real-password";
          secrets."wallabag/app-secret" = "not-a-real-secret";
          templates."wallabag-env" = "POPULATE_DATABASE=true\n";
        })
      ];

      networking.hostName = "wallabag";
      system.stateVersion = "24.11";
      virtualisation.memorySize = 2048;

      cg.firewall.enable = true;
      cg.service.wallabag.enable = true;
      services.postgresql.enable = true;
      virtualisation.oci-containers = {
        backend = "podman";
        containers.wallabag = {
          image = lib.mkForce "localhost/wallabag-stand-in:latest";
          imageFile = image;
        };
      };

      # Something else on the host, listening on every address.
      systemd.services.other = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.python3} -m http.server 9090 --directory /etc/ssl";
      };
    };

  testScript = ''
    def in_container(command):
        return f"podman exec wallabag {command}"


    machine.wait_for_unit("podman-wallabag.service")
    machine.wait_for_unit("other.service")
    machine.wait_for_open_port(9090)

    with subtest("the published port answers"):
        machine.wait_until_succeeds("curl -sf http://127.0.0.1:8083/ | grep -x stand-in", timeout=60)

    with subtest("the container reaches its database"):
        machine.wait_until_succeeds(
            in_container(
                "psql 'postgresql://wallabag:not-a-real-password@10.88.0.1/wallabag' -tAc 'SELECT 1'"
            ),
            timeout=60,
        )

    with subtest("the container reaches nothing else on the host"):
        machine.succeed("curl -sf -o /dev/null http://10.88.0.1:9090/")
        machine.fail(in_container("wget -q -T 5 -O /dev/null http://10.88.0.1:9090/"))
  '';
}
