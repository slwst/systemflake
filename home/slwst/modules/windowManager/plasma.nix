{
  config,
  osConfig,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.modules.windowManager.plasma;
in {
  options.modules.windowManager.plasma = {
    enable = mkOption {
      type = types.bool;
      default = osConfig.modules.nixos.windowManager.plasma6.enable;
      description = ''
        User-side Plasma tweaks. Follows
        `modules.nixos.windowManager.plasma6.enable` by default.
      '';
    };
  };

  config = mkIf cfg.enable {
    # Unbind Meta+B from PowerDevil's "Switch Power Profile". A stray press on
    # 2026-12-17 put epsilon in power-saver, which power-profiles-daemon then
    # restored on every boot: CPU at ~800 MHz, Dawn of War IV CPU-bound with
    # the GPU at ~55%. Only the Battery key, absent on a desktop keyboard,
    # stays bound. Same mechanism as the WayVR keys in modules/vr: written into
    # Plasma's mutable kglobalshortcutsrc, read at the next login. Entries are
    # "active,default,friendly name", tab-separated within a field.
    home.activation.plasmaShortcuts = hm.dag.entryAfter ["writeBoundary"] ''
      run ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 --file kglobalshortcutsrc \
        --group org_kde_powerdevil --key powerProfile $'Battery,Battery\tMeta+B,Switch Power Profile'
    '';
  };
}
