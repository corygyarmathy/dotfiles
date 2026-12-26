# modules/nixos/firmware-updates.nix
#
# Firmware updates on a server: every host says what is available, and a host
# with `installOn` set also installs the BIOS's, one night a week.
#
#   firmware-check    daily: announces each update once, over ntfy, and again
#                     if what will happen to it changes; fails if the last
#                     attempt at one failed
#   firmware-install  on the chosen night: installs, then reboots if needed
#
# WHAT INSTALLS BY ITSELF is a list, `automatic`: the BIOS, and the UEFI
# revocation list (dbx) that goes with it. Everything else is announced for a
# person to install, drives above all: disks of the same model get the same
# update on the same night, and homelab02's pool has no redundancy to survive a
# bad one. A list of what may install, rather than of what may not, means that a
# kind of device nobody thought of waits for a person too.
#
# The BIOS is known by its plugin and name together. Its protocol is no use,
# because fwupd updates other parts of the machine as UEFI capsules too. An
# update counts as automatic only if fwupd can install it now, and if its file
# holds nothing for another device off the list: fwupd writes one file to every
# part of a composite device that it fits.
#
# WHY INSTALLING HAS ITS OWN REBOOT. fwupd only stages a BIOS update; the
# firmware writes it during the next reboot. nixos-upgrade reboots only for a
# new kernel, so an update left for it could sit staged for days and then go in
# at the next power cut. It would also put a new BIOS and a new kernel into the
# same boot, with no telling which one broke it. So this runs at the start of
# the reboot window, before nixos-upgrade, and reboots by itself.
#
# WHY BOOT COUNTING DOES NOT MISREAD IT. The staged update starts through the
# firmware's one-shot BootNext entry, which runs fwupd's own EFI program and
# not systemd-boot, and systemd-boot is what spends a generation's tries. Only
# the ordinary boot that follows counts.
#
# WHY A FAILURE STOPS IT. After a failed update the old version is still
# installed, so fwupd offers the same update again and would retry it every
# week. Both units fail instead, which SystemdUnitFailed reports, until someone
# has looked and run `fwupdmgr clear-results <device-id>`. That includes a drive
# someone updated by hand: a disk in doubt is no time for an unattended reboot.
# It stops counting once the device is gone or has the new version after all,
# which fwupd does not notice by itself.
#
# What it cannot do is recover a machine whose BIOS update went wrong. That
# needs someone in front of it, so give two hosts different nights.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.firmware-updates;
  inherit (config.cg.service.monitoring.alertmanager) ntfy;

  host = config.networking.hostName;
  stateDir = "/var/lib/firmware-updates";
  installAt = "${cfg.installOn} ${config.system.autoUpgrade.rebootWindow.lower}";

  runtimeInputs = [
    config.services.fwupd.package
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.jq
  ];

  # The variables in single quotes are jq's.
  excludeShellChecks = [ "SC2016" ];

  # fwupdmgr exits 2 for "nothing to do" and 1 for everything from a bad
  # argument to a failed write, so 2 is the only code that is not an error.
  common = ''
    nothing_to_do=2
    automatic=${lib.escapeShellArg (builtins.toJSON cfg.automatic)}
    # Whether a device is on the list.
    listed='def listed: . as $d | any($automatic[]; to_entries | all(.value == $d[.key]));'

    # Prints the devices fwupdmgr answers with, which may be none.
    ask() {
      local answer status=0
      answer="$(fwupdmgr "$@" --json)" || status=$?
      case "$status" in
        0) echo "$answer" ;;
        "$nothing_to_do") echo '{ "Devices": [] }' ;;
        *) echo "$answer" >&2; return "$status" ;;
      esac
    }

    # Every update on offer, as {id, name, versions, automatic}. fwupd installs
    # the first release it lists.
    offered_updates() {
      local updates
      updates="$(ask get-updates)" || return
      jq --argjson automatic "$automatic" "$listed"'
        def composite: .CompositeId // .DeviceId;
        [.Devices[] | select((.Releases // []) != [])] as $offered
        | $offered
        | map(
            . as $device
            | {
                id: .DeviceId,
                name: .Name,
                versions: "\(.Version) -> \(.Releases[0].Version)",
                automatic: (
                  listed
                  and any(.Flags[]?; . == "updatable")
                  and (.Problems // []) == []
                  and all(
                    $offered[]
                    | select(composite == ($device | composite))
                    | select(any(
                        .Releases[].Checksum[]?;
                        IN($device.Releases[0].Checksum[]?)
                      ));
                    listed
                  )
                )
              }
          )
      ' <<< "$updates"
    }

    # UpdateState 3 is "failed". clear-results leaves the state alone and marks
    # the entry "notified".
    last_failures() {
      local history devices
      history="$(ask get-history)" || return
      devices="$(ask get-devices)" || return
      jq --raw-output --argjson devices "$devices" '
        .Devices[]
        | select(.UpdateState == 3 and ((.Flags // []) | index("notified") | not))
        | . as $failed
        | select(any(
            $devices.Devices[];
            .DeviceId == $failed.DeviceId and .Version != $failed.Releases[0].Version
          ))
        | "\(.Name) (\(.DeviceId)): \(.UpdateError // "no reason given")"
      ' <<< "$history"
    }

    stop_if_failed() {
      if [ -n "$1" ]; then
        echo "The last firmware update failed, so no more are installed:" >&2
        echo "$1" >&2
        echo "Once dealt with: fwupdmgr clear-results <device-id>" >&2
        exit 1
      fi
    }
  '';

  check = pkgs.writeShellApplication {
    name = "firmware-check";
    inherit excludeShellChecks;
    runtimeInputs = runtimeInputs ++ [ pkgs.curl ];
    text = ''
      ${common}

      announced=${stateDir}/announced
      touch "$announced"

      failures="$(last_failures)"
      updates="$(offered_updates)"

      # Said per update, because the answer differs. Nothing installs by itself
      # on a host that only announces, or while a failure is waiting.
      installs=${lib.boolToString (cfg.installOn != null)}
      [ -z "$failures" ] || installs=false
      available="$(jq --raw-output --argjson installs "$installs" '
        .[]
        | "\(.name): \(.versions), " + if $installs and .automatic then
            ${builtins.toJSON "installs by itself on ${
              if cfg.installOn == null then "" else installAt
            }, with a reboot if needed"}
          else
            "needs a person: sudo fwupdmgr update \(.id)"
          end
      ' <<< "$updates")"
      echo "Available: ''${available:-none}"

      new="$(grep -vxFf "$announced" <<< "$available" | grep . || true)"
      if [ -n "$new" ]; then
        token="$(<"$CREDENTIALS_DIRECTORY/token")"
        # The token goes through a file descriptor, which `ps` does not show.
        curl --silent --show-error --fail --max-time 20 --retry 3 --output /dev/null \
          --header @<(printf 'Authorization: Bearer %s\n' "$token") \
          --header ${lib.escapeShellArg "Title: Firmware update for ${host}"} \
          --data-binary "$new" \
          ${lib.escapeShellArg "${ntfy.baseUrl}/${ntfy.topic}"}
      fi
      # Replaced, not added to: if an answer changes and changes back, the
      # last message must still be the true one.
      echo "$available" > "$announced"

      stop_if_failed "$failures"
    '';
  };

  install = pkgs.writeShellApplication {
    name = "firmware-install";
    inherit excludeShellChecks;
    runtimeInputs = runtimeInputs ++ [ config.systemd.package ];
    text = ''
      ${common}

      failures="$(last_failures)"
      stop_if_failed "$failures"

      updates="$(offered_updates)"
      selected="$(jq --raw-output '.[] | select(.automatic).id' <<< "$updates")"
      # Without an ID, fwupdmgr would update everything.
      if [ -z "$selected" ]; then
        echo "Nothing to install. Waiting for a person: $(jq --raw-output '[.[].name] | join(", ")' <<< "$updates")"
      else
        mapfile -t ids <<< "$selected"
        status=0
        fwupdmgr update "''${ids[@]}" --assume-yes --no-reboot-check || status=$?
        [ "$status" -eq 0 ] || [ "$status" -eq "$nothing_to_do" ] || exit "$status"
      fi

      # Not for a drive someone has updated by hand: that reboot is theirs.
      devices="$(ask get-devices)"
      selected="$(jq --raw-output --argjson automatic "$automatic" "$listed"'
        .Devices[] | select(listed).DeviceId
      ' <<< "$devices")"
      if [ -z "$selected" ]; then
        exit
      fi
      mapfile -t ids <<< "$selected"
      status=0
      answer="$(fwupdmgr check-reboot-needed "''${ids[@]}" --json)" || status=$?
      case "$status" in
        0) shutdown -r +1 "Rebooting to finish a firmware update" ;;
        "$nothing_to_do") echo "No reboot needed" ;;
        *) echo "$answer" >&2; exit "$status" ;;
      esac
    '';
  };
in
{
  options.cg.firmware-updates = {
    enable = lib.mkEnableOption "announcing firmware updates, and optionally installing the BIOS's";

    automatic = lib.mkOption {
      internal = true;
      type = with lib.types; listOf (attrsOf str);
      description = ''
        What `installOn` installs, as fields of `fwupdmgr get-updates --json`
        that must all be equal. Everything else is only announced.
      '';
    };

    installOn = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [
          "Mon"
          "Tue"
          "Wed"
          "Thu"
          "Fri"
          "Sat"
          "Sun"
        ]
      );
      default = null;
      description = ''
        The night to install BIOS updates on, at the start of
        `system.autoUpgrade.rebootWindow`. `null` only announces them, as
        happens to every other device's updates in any case.

        Give each host its own night, so that a bad update cannot take two
        down together.
      '';
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        services.fwupd.enable = true;

        cg.firmware-updates.automatic = [
          {
            Plugin = "uefi_capsule";
            Name = "System Firmware";
          }
          { Plugin = "uefi_dbx"; }
        ];

        # Root-only; only PID 1 reads it, for LoadCredential.
        sops.secrets.${ntfy.tokenSecret} = { };

        systemd.services.firmware-check = {
          description = "Announce available firmware updates";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe check;
            StateDirectory = "firmware-updates";
            LoadCredential = [ "token:${config.sops.secrets.${ntfy.tokenSecret}.path}" ];
            TimeoutStartSec = "5min";
          };
        };

        # In the morning, when a message is read, and after a night's install.
        systemd.timers.firmware-check = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "09:00";
            Persistent = true;
          };
        };
      }

      (lib.mkIf (cfg.installOn != null) {
        assertions = [
          {
            assertion = config.system.autoUpgrade.rebootWindow != null;
            message = "cg.firmware-updates.installOn installs at the start of system.autoUpgrade.rebootWindow, which is not set.";
          }
        ];

        systemd.services.firmware-install = {
          description = "Install firmware updates";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          before = [ "nixos-upgrade.service" ];
          # A switch must not stop fwupdmgr part-way.
          restartIfChanged = false;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe install;
            TimeoutStartSec = "15min";
          };
        };

        # Not Persistent: a machine that was off that night would otherwise
        # install and reboot as soon as it came back, at any hour.
        systemd.timers.firmware-install = {
          wantedBy = [ "timers.target" ];
          timerConfig.OnCalendar = installAt;
        };
      })
    ]
  );
}
