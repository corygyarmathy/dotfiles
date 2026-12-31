# Overlays for custom package modifications
{ inputs, ... }:
{
  # Custom packages from the packages/ directory
  additions = final: _prev: import ../packages final;

  # Modifications to existing packages
  modifications = final: prev: {
    # Example:
    # somePackage = prev.somePackage.overrideAttrs (oldAttrs: {
    #   ...
    # });
    #

    pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
      (pyFinal: pyPrev: {
        # The tinydtls bundled in DTLSSocket defaults to
        # force_renegotiation_info, aborting with handshake_failure when a
        # ServerHello lacks the RFC 5746 extension. IKEA TRÅDFRI gateway
        # firmware 1.21.0057 omits it, so Home Assistant's tradfri pairing
        # (homelab01) times out with a correct security code. DTLSSocket does
        # not expose the parameter, so this flips the compiled-in default.
        # The extension guards against renegotiation attacks, and tinydtls
        # never renegotiates (it supports only RFC 5746's initial-handshake
        # form), so nothing is lost. No guard: --replace-fail fails the build when a bump
        # changes the line, at which point check whether it is still needed.
        dtlssocket = pyPrev.dtlssocket.overridePythonAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace DTLSSocket/tinydtls/dtls.c \
              --replace-fail '.force_renegotiation_info = 1,' '.force_renegotiation_info = 0,'
          '';
        });
      })
    ];

    # TEMPORARY: on resume the kernel console can take the screens with a
    # different CRTC for each connector than Hyprland had. aquamarine 0.16.0
    # restores them one at a time on top of that, every commit fails with
    # EINVAL, and the lock screen is never drawn. The patch backports the
    # upstream fix, merged after 0.16.0. No guard: a release with the fix stops
    # the patch applying and the xps15 build fails; delete it then.
    # https://github.com/hyprwm/aquamarine/pull/522
    aquamarine = prev.aquamarine.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./aquamarine-reset-outputs-after-resume.patch ];
    });

    # TEMPORARY: when an MST output (DP-4 on xps15) comes up connected but
    # modeless, a blur-property refresh builds framebuffers for its 0x0 size
    # and Hyprland aborts in IFramebuffer::alloc; greetd restarts it into the
    # same abort. The patch skips modeless monitors in that refresh. No
    # upstream fix exists (both reports were closed without one), so there is
    # no guard: when a Hyprland bump stops the patch applying, the xps15 build
    # fails and someone must check whether upstream now handles it. Delete it
    # too once upstream guards the 0x0 case anywhere else (for example in
    # CMonitor::resources()), since the patch would still apply but be dead.
    # https://github.com/corygyarmathy/dotfiles/issues/406
    # https://github.com/hyprwm/Hyprland/issues/16370
    #
    # TEMPORARY: moving a finger on the touchscreen after the touched monitor
    # went away (lid closed while docked) most likely dereferences a null
    # monitor in CInputManager::onTouchMove and ends the session. The patch is
    # the Touch.cpp half of an upstream PR that was closed unmerged because its
    # author was not vouched. Delete it once upstream's onTouchMove checks the
    # monitor in all three branches. Again no guard: that fix, or any move of
    # the file (main already has it at src/input/Touch.cpp), stops the patch
    # applying and the xps15 build fails. If only the file moved, rebase it.
    # https://github.com/corygyarmathy/dotfiles/issues/570
    # https://github.com/hyprwm/Hyprland/pull/16488
    hyprland = prev.hyprland.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        ./hyprland-skip-modeless-monitor-blur-refresh.patch
        ./hyprland-touch-move-without-monitor.patch
      ];
    });
  };

  # Access stable packages via pkgs.stable
  stable-packages = _final: prev: {
    stable = import inputs.nixpkgs-stable {
      inherit (prev.stdenv.hostPlatform) system;
      config.allowUnfree = true;
    };
  };

  # matrix-display and matrix-display-sink, the renderer and the LED matrix's
  # frame sink (ADR 0011). Lazy, so hosts without the display never build
  # them.
  matrix-display = inputs.matrix-display.overlays.default;

  # Access unstable-small packages via pkgs.unstable-small
  unstable-small-packages = _final: prev: {
    small = import inputs.nixpkgs-unstable-small {
      inherit (prev.stdenv.hostPlatform) system;
      config.allowUnfree = true;
    };
  };
}
