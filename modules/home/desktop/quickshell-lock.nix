# The Quickshell lock screen, with hyprlock behind it
#
# hypridle runs `lock-screen` whenever the session is asked to lock. What must
# never happen is a locked session that nothing can unlock, so:
#
#   - a lock screen that crashes or is killed starts again, and takes over the
#     session;
#   - one that keeps crashing, does not lock in time or cannot check passwords is
#     replaced by hyprlock, also when the session is already locked;
#   - a rebuild leaves a running one alone.
#
# checks/lock-screen.nix breaks it in each of those ways.
{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.quickshell-lock;

  lock-screen = pkgs.writeShellApplication {
    name = "lock-screen";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      # Hyprland lets a second lock screen replace one that works, so do not
      # put the first choice in front of the fallback.
      if systemctl --user --quiet is-active hyprlock.service; then
        exit 0
      fi
      # A failed start may still be on its way to being tried again.
      systemctl --user start quickshell-lock.service ||
        { systemctl --user --quiet is-failed quickshell-lock.service &&
          systemctl --user start hyprlock.service; }
    '';
  };

  # Until a new lock screen has drawn itself, Hyprland shows the windows for up
  # to this delay. That is right when locking, and shows the desktop to anyone
  # when taking over a locked session. Always 0 is no answer: every lock would
  # start with a flash of Hyprland's page about a lock screen that died.
  hide-windows = pkgs.writeShellApplication {
    name = "hide-windows";
    runtimeInputs = [ osConfig.programs.hyprland.package ];
    text = ''
      delay=1000
      if [ "$(timeout 1 hyprctl locked)" = true ]; then
        delay=0
      fi
      timeout 1 hyprctl eval "hl.config({ misc = { lockdead_screen_delay = $delay } })"
    '';
  };
  # Locking matters more than this does, so a failure is ignored.
  ExecStartPre = "-${lib.getExe hide-windows}";
in
{
  options.cg.home.quickshell-lock.enable = lib.mkEnableOption "Quickshell lock screen";

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.programs.hyprlock.enable && config.services.hypridle.enable;
        message = "The Quickshell lock screen needs hypridle to start it and hyprlock to fall back on (cg.home.hyprlock).";
      }
      {
        # Without its own PAM service every password would be wrong.
        assertion = osConfig.security.pam.services ? quickshell-lock;
        message = "The Quickshell lock screen needs security.pam.services.quickshell-lock (modules/nixos/hyprland.nix).";
      }
    ];

    services.hypridle.settings.general = {
      lock_cmd = lib.mkForce (lib.getExe lock-screen);
      # Hold up a suspend until the session is locked. hypridle does this by
      # itself only when it sees hyprlock in the command.
      inhibit_sleep = 3;
    };

    systemd.user.services = {
      quickshell-lock = {
        Unit = {
          Description = "Quickshell lock screen";
          PartOf = [ "graphical-session.target" ];
          OnFailure = [ "hyprlock.service" ];
          StartLimitIntervalSec = 60;
          StartLimitBurst = 3;
          # Restarting it would drop the lock screen while the session is locked.
          X-SwitchMethod = "keep-old";
        };
        Service = {
          Type = "notify";
          # lock.qml sends the message through systemd-notify.
          NotifyAccess = "all";
          inherit ExecStartPre;
          ExecStart = "${lib.getExe config.programs.quickshell.package} --path ${config.programs.quickshell.configs.desktop}/lock.qml";
          # Hyprland itself gives up waiting for the first picture after 5.
          TimeoutStartSec = 8;
          # Only after a crash. Whatever else goes wrong would go wrong again,
          # and until the fallback starts the session may be open.
          Restart = "on-abort";
          # Quickshell catches its own crashes, fails to start itself again
          # because it forgets the --path, and exits with this. lock.qml does
          # too, to be started again.
          RestartForceExitStatus = 255;
          RestartSec = 0;
        };
      };

      hyprlock = {
        Unit = {
          Description = "Fallback lock screen";
          Conflicts = [ "quickshell-lock.service" ];
          PartOf = [ "graphical-session.target" ];
          StartLimitIntervalSec = 0;
          X-SwitchMethod = "keep-old";
        };
        Service = {
          inherit ExecStartPre;
          ExecStart = lib.getExe config.programs.hyprlock.package;
          Restart = "on-failure";
          RestartSec = 1;
        };
      };
    };
  };
}
