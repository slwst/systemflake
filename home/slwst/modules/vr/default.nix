{
  config,
  osConfig,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.modules.vr;

  # The system half of the switch. home-manager is wired in as a NixOS module
  # (hosts/default.nix), so osConfig is the enclosing system configuration and
  # modules.nixos.vr is the single source of truth for which runtime is active.
  os = osConfig.modules.nixos.vr;

  steam = "${config.xdg.dataHome}/Steam";
in {
  options.modules.vr = {
    enable = mkOption {
      type = types.bool;
      default = os.enable;
      description = ''
        User-side OpenXR/OpenVR registration. Follows
        `modules.nixos.vr.enable` by default; there is no reason to split them.
      '';
    };
  };

  config = mkIf cfg.enable {
    # Nothing here touches monitors. The headset's pixel-clock budget belongs
    # to whichever compositor is running, and the only handling that exists is
    # Hyprland's: SUPER+SHIFT+V, and the vr-display-toggle script beside it in
    # modules/windowManager/hyprland.nix, drop the portrait panel to make room
    # for the Vive's 297 MHz mode. That script is `exec hyprctl eval`, so it is
    # on PATH under Plasma - epsilon's actual session - but cannot work there.
    # There is no KWin equivalent, and under `runtime = "monado"` that is a
    # real gap rather than a shrug. An earlier version of this comment said one
    # "has not been needed, because KWin leaves HDMI-A-1 connected-but-disabled
    # instead of lighting the Vive as a desktop output" - true under SteamVR,
    # FALSE under Monado, whose compositor makes KWin lease that connector away
    # during its own init.
    #
    # The severity differs with it. Under SteamVR an unsatisfiable display
    # configuration is contained to the application, which fails with -203 and
    # leaves the desktop alone. Under Monado the same handover lands on KWin's
    # own output commit: it fails with EINVAL and KWin retries the modeset
    # ~5x/second without backoff until the machine is reset. Three forced
    # resets on epsilon between 2026-12-08 and 2026-12-10, every one of them
    # triggered by a Steam runtime probe rather than a VR session. Note this is
    # NOT the pixel-clock budget above - the portrait panel was already off and
    # bandwidth was identical across the leases that froze and the ones that
    # did not. See systemflake-d6v for the unlock-timing discriminator.
    #
    # So the lever that matters here is not kscreen-doctor. It is keeping
    # monado-service from starting by accident at all - see `socketActivation`
    # in modules/nixos/vr/default.nix.

    # ~/.config/openxr/1/active_runtime.json is deliberately NOT managed here.
    #
    # Under `runtime = "steamvr"` SteamVR writes that file *and* its .i686
    # sibling on every launch and puts them back whenever something else wins,
    # so managing them means a permanent fight that ends in home-manager
    # refusing to activate ("would be clobbered"). Under `runtime = "monado"`
    # the system module registers Monado in /etc/xdg/openxr/1 and
    # services.monado.forceDefaultRuntime re-points the per-user file on every
    # service start, which beats SteamVR because it happens later.
    #
    # openvrpaths.vrpath is different: nothing re-points it on our behalf, and
    # SteamVR *will* reinstate itself as the OpenVR runtime there, which is
    # precisely what has to be prevented when the OpenXR runtime is Monado.
    xdg.configFile."openvr/openvrpaths.vrpath" = mkIf os.openvrCompat {
      # SteamVR rewrites this file if it can. force keeps activation from
      # aborting on the copy SteamVR left behind - the same trap that
      # hyprland.lua hits, where deleting the file by hand only works once.
      force = true;

      text = builtins.toJSON {
        version = 1;
        jsonid = "vrpathreg";
        external_drivers = null;
        config = ["${steam}/config"];
        log = ["${steam}/logs"];
        # xrizer rather than opencomposite: upstream now flags opencomposite as
        # unmaintained and points here instead. Full-body trackers need >= 0.4.
        runtime = ["${pkgs.xrizer}/lib/xrizer"];
      };
    };
  };
}
