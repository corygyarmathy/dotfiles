# checks/unpackerr.nix
#
# Behaviour test for Unpackerr running as a user of its own on a host where it
# used to run as the media stack's user.
#
# The machine boots the way such a host was before (`before` below), gets
# downloads owned by the old user, and then switches to the module as it is.
# What has to hold afterwards:
#
#   - it can extract into directories that were made without group access;
#   - what it extracts can be read, linked and deleted by the old user, which
#     is still what Sonarr, Radarr and qBittorrent run as;
#   - nothing outside the completed downloads is changed;
#   - an automatic fallback to the old generation needs no manual step.
#
# Sonarr and Radarr do not exist here, so Unpackerr is driven through its watch
# folder, which extracts the same way.
{
  name = "unpackerr";

  nodes.machine =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        ../modules/services/nas-storage.nix
        ../modules/services/media-stack/media-stack.nix
        ../modules/services/media-stack/unpackerr.nix
        (import ./stub-secrets.nix {
          secrets."media-stack/sonarr/api" = "0123456789abcdef0123456789abcdef";
          secrets."media-stack/radarr/api" = "0123456789abcdef0123456789abcdef";
          private = [
            "media-stack/sonarr/api"
            "media-stack/radarr/api"
          ];
        })
      ];

      options.test.before = lib.mkOption {
        type = lib.types.bool;
        default = true;
      };

      config = lib.mkMerge [
        {
          networking.hostName = "unpackerr";
          system.stateVersion = "24.11";
          system.switch.enable = true;

          cg.service = {
            media-stack.enable = true;
            unpackerr.enable = true;
            nas-storage = {
              enable = true;
              poolPath = "/srv/media";
              nfs.enable = false;
            };
          };

          # Stands in for the ZFS pool.
          virtualisation.fileSystems."/srv/media".fsType = "tmpfs";
          systemd.targets.zfs = { };

          # As on the servers.
          users.users.coryg = {
            isNormalUser = true;
            uid = 1000;
            extraGroups = [ "media" ];
          };

          environment.systemPackages = [
            pkgs.acl
            pkgs.zip
          ];

          # Where Unpackerr's configuration expects sops-nix to put them.
          systemd.tmpfiles.rules = [ "L /run/secrets - - - - /run/stub-secrets" ];

          specialisation.after.configuration.test.before = lib.mkForce false;
        }

        # What the module generated when it ran as the stack's user.
        (lib.mkIf config.test.before {
          sops.secrets = {
            "media-stack/sonarr/api".owner = lib.mkForce "coryg";
            "media-stack/radarr/api".owner = lib.mkForce "coryg";
          };
          systemd = {
            tmpfiles.settings.before."/srv/arr/unpackerr".z.user = "coryg";
            services = {
              unpackerr.serviceConfig = {
                User = lib.mkForce "coryg";
                UMask = lib.mkForce "0022";
              };
              unpackerr-directory-access.enable = lib.mkForce false;
            };
          };
        })
      ];
    };

  testScript = ''
    MEDIA = "/srv/media"
    COMPLETE = f"{MEDIA}/downloads/complete"
    # Everything the switch must leave alone: owner, mode and ACLs of the tree
    # without the completed downloads.
    OUTSIDE = f"cd {MEDIA} && find . -path ./downloads/complete -prune -o -print | sort | getfacl -p -"


    def as_user(user, command):
        return f"runuser -u {user} -- sh -c 'umask 022; {command}'"


    def stat(path, fmt="%U:%G %a"):
        return machine.succeed(f"stat -c '{fmt}' '{path}'").strip()


    def unit_user(unit):
        pid = machine.succeed(f"systemctl show -P MainPID {unit}").strip()
        return machine.succeed(f"ps -o user:32= -p {pid}").strip()


    def without_acl(path):
        """What a directory from before the tree's default ACLs looks like."""
        machine.succeed(
            as_user("coryg", f"mkdir {path}"),
            f"setfacl -b {path}",
            f"chmod 2755 {path}",
        )


    def extract(release, user):
        """Drop the archive in as qBittorrent would, and wait for `user` to extract it."""
        machine.succeed(as_user("coryg", f"cp /tmp/pack/pack.zip {COMPLETE}/{release}/"))
        extracted = f"{COMPLETE}/{release}/private.mkv"
        machine.wait_until_succeeds(f"test -e {extracted}", timeout=300)
        machine.wait_until_succeeds(f"test -e {COMPLETE}/{release}/Extras/extra.mkv", timeout=30)
        assert stat(extracted, "%U:%G") == f"{user}:media", stat(extracted)
        return extracted


    machine.wait_for_unit("unpackerr.service")
    machine.wait_for_unit("nas-directory-setup.service")

    with subtest("before: it runs as the stack's user, in directories closed to the group"):
        assert unit_user("unpackerr.service") == "coryg"
        without_acl(f"{COMPLETE}/Old.Release")
        without_acl(f"{COMPLETE}/old-category")
        without_acl(f"{MEDIA}/movies/Old")
        machine.succeed(
            as_user("coryg", f"echo old > {MEDIA}/movies/Old/film.mkv"),
            as_user("coryg", f"echo old > {COMPLETE}/Old.Release/film.mkv"),
        )
        # Extraction keeps the modes an archive recorded, so these are ones
        # only the owner can use.
        machine.succeed(
            as_user(
                "coryg",
                "mkdir -p /tmp/pack/Extras && cd /tmp/pack && echo episode > private.mkv && echo extra > Extras/extra.mkv"
                " && chmod 600 private.mkv Extras/extra.mkv && chmod 700 Extras && zip -r pack.zip private.mkv Extras",
            )
        )
        outside = machine.succeed(OUTSIDE)

    machine.succeed("/run/booted-system/specialisation/after/bin/switch-to-configuration test 2>&1")
    machine.wait_for_unit("unpackerr.service")

    with subtest("it runs as its own user, with no way to administer the host"):
        assert unit_user("unpackerr.service") == "unpackerr"
        groups = machine.succeed("id -nG unpackerr").split()
        assert groups == ["media"], groups

    with subtest("only the directories of completed downloads are opened to the group"):
        machine.succeed("systemctl show -P Result unpackerr-directory-access.service | grep -x success")
        assert stat(f"{COMPLETE}/Old.Release") == "coryg:media 2775", stat(f"{COMPLETE}/Old.Release")
        assert stat(f"{COMPLETE}/Old.Release/film.mkv") == "coryg:media 644", stat(f"{COMPLETE}/Old.Release/film.mkv")
        assert machine.succeed(OUTSIDE) == outside

    with subtest("it extracts next to the old user's downloads"):
        machine.succeed(as_user("coryg", f"mkdir {COMPLETE}/New.Release {COMPLETE}/old-category/Release"))
        for path in ["New.Release", "old-category/Release"]:
            assert stat(f"{COMPLETE}/{path}") == "coryg:media 2775", stat(f"{COMPLETE}/{path}")
        for number, release in enumerate(["Old.Release", "New.Release"]):
            extracted = extract(release, "unpackerr")
            # The hook runs just after the files appear.
            machine.wait_until_succeeds(f"stat -c %A {extracted} | grep -x -- -rw-rw----", timeout=30)
            machine.succeed(
                as_user("coryg", f"cat {extracted}"),
                as_user("coryg", f"ln {extracted} {MEDIA}/tv/{number}.mkv"),
                as_user("coryg", f"rm {extracted}"),
            )

    with subtest("it reads its API keys"):
        journal = machine.succeed("journalctl -u unpackerr.service -o cat _UID=$(id -u unpackerr)")
        assert "sonarr" in journal.lower() and "permission denied" not in journal.lower(), journal

    with subtest("a restart copes with directories it made itself"):
        machine.succeed("systemctl restart unpackerr.service")
        machine.succeed("systemctl show -P Result unpackerr-directory-access.service | grep -x success")
        assert stat(f"{COMPLETE}/New.Release/Extras", "%U") == "unpackerr"

    with subtest("falling back needs no manual step"):
        machine.succeed("/run/booted-system/bin/switch-to-configuration test 2>&1")
        machine.wait_for_unit("unpackerr.service")
        assert unit_user("unpackerr.service") == "coryg"
        # What the new user left behind is still the old one's to use.
        machine.succeed(
            as_user("coryg", f"cat {COMPLETE}/New.Release/Extras/extra.mkv"),
            as_user("coryg", f"echo sub > {COMPLETE}/New.Release/Extras/extra.srt"),
            as_user("coryg", f"rm -r {COMPLETE}/New.Release {COMPLETE}/Old.Release/Extras"),
        )
        machine.succeed(as_user("coryg", f"mkdir {COMPLETE}/Next.Release"))
        extract("Next.Release", "coryg")
        journal = machine.succeed("journalctl -u unpackerr.service -o cat")
        assert "permission denied" not in journal.lower(), journal
  '';
}
