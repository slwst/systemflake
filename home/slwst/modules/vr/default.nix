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
    # Nothing here touches monitors. The headset's pixel-clock budget is the
    # windowManager module's business: SUPER+SHIFT+V (vr-display-toggle in
    # modules/windowManager/hyprland.nix) drops the portrait panel to make
    # room for the Vive's 297 MHz mode.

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
