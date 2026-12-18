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

  wayvr = os.runtime == "monado";

  # WayVR without tracked controllers. `handsfree set-mode hmd` makes the head
  # the pointer; grab/click/scroll are then fed in over IPC. Measured against
  # WayVR 26.8.0's source (backend/input.rs, openxr/helpers.rs) on epsilon,
  # 2026-12-17:
  #   - grab only latches if the pointer is on a grabbable overlay at the frame
  #     it turns on; the overlay then follows the head until released
  #   - `scroll` is a STATE, not an event: the value is applied every frame
  #     until changed, so every step must be followed by `scroll 0` - left at
  #     a value, it scrolls the desktop under the pointer indefinitely
  #   - grabbed: scroll > 0 pushes away, < 0 pulls in; with click also held it
  #     scales, and the scale grows the distance in proportion, so a scale is
  #     usually followed by a pull
  #   - a negative value must be passed after `--`, or clap takes "-1" for a
  #     flag and the command fails without touching anything
  wayvrUi = pkgs.writeShellApplication {
    name = "wayvr-ui";
    runtimeInputs = [pkgs.wayvr];
    text = ''
      hf() { wayvrctl handsfree "$@" >/dev/null 2>&1; }
      step() { hf scroll -- "$1"; sleep "''${2:-0.15}"; hf scroll 0; }

      case "''${1:-}" in
        pointer) hf set-mode hmd ;;
        grab) hf toggle grab ;;
        drop) hf scroll 0; hf release click; hf release grab ;;
        click) hf press click; sleep 0.1; hf release click ;;
        farther) step 1 ;;
        closer) step -1 ;;
        bigger) hf press click; step 1; hf release click ;;
        smaller) hf press click; step -1; hf release click ;;
        recenter) wayvrctl show-hide >/dev/null 2>&1; sleep 0.8; wayvrctl show-hide >/dev/null 2>&1 ;;
        toggle) wayvrctl show-hide >/dev/null 2>&1 ;;
        *)
          echo "usage: wayvr-ui pointer|grab|drop|click|farther|closer|bigger|smaller|recenter|toggle" >&2
          exit 2
          ;;
      esac
    '';
  };

  # Plasma global shortcuts for the above. Meta+Alt+arrows are taken by KWin's
  # window switching, Meta+Alt+P cycles panels and Meta+Alt+R is Spectacle's
  # default "record screen" (defaults are not written to kglobalshortcutsrc,
  # so they do not show up in it), hence these letters.
  wayvrKeys = {
    pointer = "Meta+Alt+O";
    grab = "Meta+Alt+G";
    drop = "Meta+Alt+D";
    click = "Meta+Alt+C";
    farther = "Meta+Alt+W";
    closer = "Meta+Alt+S";
    bigger = "Meta+Alt+=";
    smaller = "Meta+Alt+-";
    recenter = "Meta+Alt+E";
    toggle = "Meta+Alt+H";
  };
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
    # WayVR: desktop monitors as floating screens in the headset, for playing
    # flat games in the Bigscreen Beyond. An OpenXR client, so it needs a
    # running Monado and is started by hand (`wayvr`), after it. Without
    # tracked controllers it is driven by wayvr-ui and the keys above: it
    # starts with its screens hidden, so Meta+Alt+O then Meta+Alt+H. A flat
    # image locked to the view means WayVR stopped submitting frames and
    # Monado is replaying the last one - restart WayVR; nothing it is sent
    # will show until then (seen once on epsilon, 2026-12-17, cause unknown).
    home.packages = optionals wayvr [pkgs.wayvr wayvrUi];

    # One hidden launcher per action; Plasma binds global shortcuts to
    # desktop files, not to bare commands.
    xdg.desktopEntries = mkIf wayvr (mapAttrs' (action: _:
      nameValuePair "wayvr-ui-${action}" {
        name = "WayVR: ${action}";
        exec = "${wayvrUi}/bin/wayvr-ui ${action}";
        noDisplay = true;
      })
    wayvrKeys);

    # kglobalshortcutsrc is Plasma's own mutable file, so it cannot be a
    # home-manager symlink; write just these keys into it on activation.
    # On Plasma 6 kglobalaccel runs inside KWin and reads it only at startup,
    # so new bindings take effect at the next login.
    #
    # Also unbinds the screen reader toggle, which owns Meta+Alt+S by default
    # (unused here). Defaults never appear in kglobalshortcutsrc, so check the
    # live registry for collisions instead: every component's
    # allShortcutInfos under /component/* on org.kde.kglobalaccel, keys as Qt
    # ints (Meta 0x10000000, Alt 0x08000000).
    home.activation.wayvrShortcuts = mkIf wayvr (hm.dag.entryAfter ["writeBoundary"] (
      concatStrings (mapAttrsToList (action: key: ''
          run ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 --file kglobalshortcutsrc \
            --group services --group wayvr-ui-${action}.desktop --key _launch ${escapeShellArg key}
        '')
        wayvrKeys)
      + ''
        run ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 --file kglobalshortcutsrc \
          --group services --group org.kde.screenreader.desktop --key toggleScreenReader none
      ''
    ));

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
