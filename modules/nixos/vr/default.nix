{
  config,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.modules.nixos.vr;
  nvidia = config.modules.nixos.hardware.nvidia.enable;

  # XRT_COMPOSITOR_SCALE_PERCENTAGE per headset, as a percentage of the panel's
  # own per-eye resolution. Monado's own default is 140, which is low for a
  # panel as coarse as the Vive's: SteamVR asks AC for 1852x2056 on the same
  # hardware, and 140 gives 1512x1680 - 33% fewer pixels, enough to make Monado
  # look faster for the wrong reason. Measured on epsilon 2026-12-08: a lap at
  # 171 (1846x2052, within 0.3% of SteamVR's target) was visibly sharper at the
  # same frame rate, so the headroom was real.
  headsetScale = {
    # Monado's upstream default. For a headset not listed here.
    generic = 140;

    # HTC Vive, 1080x1200 per eye. 171 gives 1847x2052, which is what SteamVR
    # recommended for the same panel, and 1.5x Monado's own default. Safe for
    # the display side: the render target is downscaled into the panel's
    # 2160x1200@89.53 mode, so this never touches the pixel clock that the
    # SteamVR -203 chain hangs on - it is purely GPU load.
    vive = 171;

    # Bigscreen Beyond 2e. PLACEHOLDER - deliberately native until measured on
    # the hardware, because over-scaling an unknown panel is the worse error
    # and this one is nothing like the Vive. Set it from a real session.
    beyond2e = 100;
  };
in {
  options.modules.nixos.vr = {
    enable = mkEnableOption "OpenXR runtime support (SteamVR or Monado)";

    runtime = mkOption {
      type = types.enum ["steamvr" "monado"];
      default = "steamvr";
      description = ''
        Which OpenXR runtime an application gets when it asks for "the" runtime.

        `steamvr` leaves SteamVR to register itself: it writes both
        `~/.config/openxr/1/active_runtime.json` and the `.i686` variant on
        every run and puts them back whenever something else wins, so this
        module only makes sure applications can *reach* that registration from
        inside Steam's sandbox. This is the confirmed-working path on epsilon's
        Vive, which needs SteamVR's direct-mode DRM lease.

        `monado` runs the FOSS runtime as a user service and registers it
        system-wide in `/etc/xdg/openxr/1`, overriding SteamVR's per-user
        registration on service start. Lighthouse tracking still wants SteamVR
        *installed* (see `lighthouse`), just not running as the runtime.

        Monado's closure substitutes cleanly from cache.nixos.org (measured
        2026-12-07: 7 paths, 144 MiB, nothing built locally). That is only true
        because flake.nix no longer sets `cudaSupport` package-set-wide - with
        it on, this switch meant local builds of cudnn, nccl, openvino,
        onnxruntime, opencv, monado and basalt-monado. If someone turns global
        CUDA back on, expect hours here.
      '';
    };

    lighthouse = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Use SteamVR's closed-source lighthouse driver for base-station tracking
        instead of Monado's libsurvive, which upstream still describes as not
        giving the best results on all hardware. Needs SteamVR installed. Only
        consulted when `runtime = "monado"`.

        Defaults to false because true SEGFAULTS here. Monado 25.1.0 against
        SteamVR 2.19.6 dies on a null call in
        `Context::create(..., vector<vr::IServerTrackedDeviceProvider*>)` from
        steamvr_lh_create_devices, taking monado-service with it (status
        11/SEGV, measured on epsilon 2026-12-08) - an OpenVR driver interface
        mismatch Monado does not guard against. libsurvive drives the same
        hardware fine: it found the Vive and both base stations, solved their
        geometry, and the compositor leased HDMI-A-1 from KWin at
        2160x1200@89.53. Try true again after a Monado or SteamVR bump.
      '';
    };

    headset = mkOption {
      type = types.enum (attrNames headsetScale);
      default = "generic";
      description = ''
        Which headset is plugged in. Only selects this host's default
        `renderScale`; nothing else reads it. `generic` keeps Monado's own
        default scale.
      '';
    };

    renderScale = mkOption {
      type = types.ints.between 50 400;
      default = headsetScale.${cfg.headset};
      defaultText = literalExpression "140, or the value for `headset`";
      description = ''
        Per-eye render target as a percentage of the headset's native panel
        resolution, passed to Monado as XRT_COMPOSITOR_SCALE_PERCENTAGE. Only
        consulted when `runtime = "monado"`; under SteamVR the per-application
        resolution override in SteamVR's own settings owns this.

        Read by monado-service, NOT by the application, because the compositor
        is what computes the recommended target and reports it through
        xrEnumerateViewConfigurationViews. Setting it in a game's launch
        options or Steam environment therefore does nothing.
      '';
    };

    socketActivation = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Let monado.socket start monado-service on the first OpenXR connection.
        Only consulted when `runtime = "monado"`.

        Defaults to FALSE, which is a deliberate break from upstream, because
        with it on this host hard-freezes. monado-service takes a Wayland DRM
        lease on the headset connector during compositor init, before any
        client attaches. KWin hands the connector over, fails to re-commit its
        remaining outputs with EINVAL, and then retries the modeset ~5x/second
        with no backoff for as long as the machine is left running. Only the
        display pipeline wedges - input and audio keep working - so it presents
        as a total freeze with a live keyboard and an uninterrupted voice call,
        and the only way out is the reset button. Three forced resets on
        epsilon between 2026-12-08 and 2026-12-10. See systemflake-d6v.

        The point of turning this off is WHAT was holding the trigger. Not one
        of those freezes came from a VR session: the clients waking the service
        were `d3ddriverquery64` and `wineopenxr test instance`, Steam and wine
        probing for a runtime on launch. Socket activation exists so a title can
        bring the runtime up on demand, but on this host it mostly lets
        unrelated software take a DRM lease behind the user's back. Starting a
        VR session by hand costs one command; the probes get nothing to wake.

            systemctl --user start monado.service

        monado.service `requires` monado.socket, so that pulls the socket up
        with it and the listener is there for the real client that follows.

        Set it back to true once KWin can survive the lease handover - the
        missing backoff is arguably the actual defect, and the lease itself is
        legitimate.
      '';
    };

    openvrCompat = mkOption {
      type = types.bool;
      default = cfg.runtime == "monado";
      description = ''
        Install xrizer, which implements OpenVR on top of OpenXR. Monado speaks
        only OpenXR, so genuinely OpenVR titles (VRChat, Resonite) and anything
        under Proton - which checks for OpenVR before it will expose OpenXR -
        need this. Pointless under `runtime = "steamvr"`, which ships the real
        OpenVR. The user-side half is `modules.vr` in home-manager, which owns
        `~/.config/openvr/openvrpaths.vrpath`.
      '';
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      # Access rules for headsets, base stations and controllers that
      # hardware.steam-hardware does not cover.
      services.udev.packages = [pkgs.xr-hardware];

      # Makes a system-installed runtime manifest discoverable at
      # /run/current-system/sw/share/openxr, which is on the default
      # XDG_DATA_DIRS. services.monado sets this too; it is idempotent.
      environment.pathsToLink = ["/share/openxr"];

      environment.systemPackages = with pkgs;
        [
          # hello_xr, openxr_runtime_list and openxr_runtime_list_json: the
          # first things to run when a title claims there is no runtime. Note
          # that openxr_runtime_list from a terminal reads a *different* config
          # than the same call inside pressure-vessel, which is the problem the
          # session variable below exists to solve.
          openxr-loader
        ]
        ++ optional cfg.openvrCompat xrizer;

      # PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES is set in the Monado block
      # below, not here. It is actively harmful under SteamVR - see the note
      # there, which records what it did on this host.
    }

    (mkIf (cfg.runtime == "monado") {
      services.monado = {
        enable = true;

        # Writes /etc/xdg/openxr/1/active_runtime.json ...
        defaultRuntime = true;
        # ... which a leftover ~/.config/openxr/1/active_runtime.json silently
        # overrides, and SteamVR has almost certainly left one behind.
        # forceDefaultRuntime makes the service re-point that file at Monado's
        # manifest on every start, which is the only thing that reliably wins.
        forceDefaultRuntime = true;

        # cap_sys_nice on monado-service, for the compute compositor's
        # reprojection. Inert on NVIDIA, where async reprojection cannot work
        # at all - that needs the AMD-only cap_sys_nice_begone kernel patch.
        highPriority = true;
      };

      # Keep monado.socket out of sockets.target so nothing starts the
      # runtime - and so nothing takes the headset's DRM lease - until asked.
      # mkForce because the upstream module sets wantedBy unconditionally.
      systemd.user.sockets.monado.wantedBy = mkIf (!cfg.socketActivation) (mkForce []);

      # ...and take it down with the service, or the first manual start arms
      # socket activation for the rest of the login. monado.service requires
      # the socket, so `systemctl --user start monado.service` brings it up,
      # and nothing stopped it again when the service idle-exited: on epsilon
      # 2026-12-15 the socket was still listening after IPC_EXIT_WHEN_IDLE,
      # and Monado came back one second after an idle exit, just before AC's
      # wineopenxr probe connected - the unattended DRM lease this option
      # exists to prevent. BindsTo, not PartOf: PartOf only propagates an
      # explicit stop job, and an idle exit is the service going inactive on
      # its own. Checked with throwaway units: PartOf left the socket active
      # after a clean self-exit, BindsTo stopped it.
      systemd.user.sockets.monado.unitConfig.BindsTo = mkIf (!cfg.socketActivation) ["monado.service"];

      # pressure-vessel does not bind the OpenXR config into the container, so
      # a Steam title cannot see a host runtime without this. It is scoped to
      # Monado because of what it does: pressure-vessel mounts a fresh tmpfs
      # over ~/.config/openxr/1 inside every SLR container and writes the
      # converted manifests into it.
      #
      # Measured on epsilon 2026-12-08 with runtime = "steamvr" and this set
      # package-wide: that tmpfs came up EMPTY (mount 1745, tmpfs over
      # /home/slwst/.config/openxr/1 in vrmonitor's namespace), so SteamVR's
      # own UI - which runs under SLR sniper too - read its own config dir,
      # found nothing, and raised
      # DismissableWarning_OpenXRDefaultRuntimePrompt "The OpenXR runtime is
      # not currently set." The host symlink was correct throughout. Under
      # SteamVR the variable therefore hides the runtime instead of exposing
      # it, and SteamVR does not need it: wineopenxr reaches vrclient directly.
      #
      # Upstream sets it through `pkgs.steam.override { extraProfile = ...; }`,
      # but modules/nixos/steam/default.nix already owns programs.steam.package
      # and two definitions of that option would collide, so it goes in the
      # session environment instead - only pressure-vessel reads it.
      environment.sessionVariables.PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES = "1";

      # Expanded by the shell that sources /etc/set-environment, not by Nix.
      # Without the compositor socket bound read-write into the container, a
      # Steam title finds the Monado manifest and then fails to connect to the
      # service behind it.
      environment.sessionVariables.PRESSURE_VESSEL_FILESYSTEMS_RW = "\${XDG_RUNTIME_DIR}/monado_comp_ipc";

      systemd.user.services.monado.environment =
        {
          # Stop the service once the last OpenXR client disconnects.
          # monado.socket starts it again on the next connection, so a VR
          # session begins and ends with the application rather than with a
          # login.
          IPC_EXIT_WHEN_IDLE = "1";

          # ...but not for a full minute, because the teardown is expensive
          # off-headset. monado-service takes its Wayland DRM lease during
          # compositor init, before any client attaches, so KWin loses the
          # headset connector on every start and regains it on every stop. Both
          # transitions make KWin recommit the output set on that DRM device,
          # and on this host the primary monitor shares card1 with the headset:
          # each one modesets the desktop black for about a second - or wedges
          # it permanently, which is the same bug landing badly. If the lease
          # arrives within ~2.5 minutes of a screen unlock, KWin's recommit
          # fails with EINVAL and it retries ~5x/second forever; three forced
          # resets on epsilon, 2026-12-08 through 2026-12-10. `socketActivation
          # = false` is the actual guard against that and this delay is now
          # only a comfort measure behind it. See systemflake-d6v.
          #
          # That would be a fair price for starting a VR session, except that
          # the clients waking the service are usually not VR sessions at all.
          # Launching Steam with no title running is enough - Proton probes for
          # a runtime with `d3ddriverquery64` and wine's `wineopenxr test
          # instance`, each of which calls xrCreateInstance and exits about a
          # second later. Measured on epsilon 2026-12-08: one Steam launch drove
          # five start/stop cycles in 84 seconds, so ten modesets, for zero VR.
          #
          # Upstream's 5000 is far shorter than the gaps between those probes
          # (max 40s observed), so each one paid the full cost. 60s outlasts the
          # whole burst and collapses it into a single lease transition. The
          # headset stays lit for up to a minute afterwards, which is the trade.
          #
          # Monado has no knob to defer the lease itself:
          # XRT_COMPOSITOR_DISABLE_DEFERRED already defaults off and
          # comp_window_direct_wayland_init leases regardless. The real bug is
          # KWin's on both counts: leasing a non-desktop connector should not
          # disturb unrelated outputs, and a modeset that returns EINVAL should
          # not be retried without backoff until the machine is reset.
          IPC_EXIT_WHEN_IDLE_DELAY_MS = "60000";

          XRT_COMPOSITOR_SCALE_PERCENTAGE = toString cfg.renderScale;
        }
        // optionalAttrs cfg.lighthouse {
          STEAMVR_LH_ENABLE = "1";
        }
        // optionalAttrs nvidia {
          # Monado's Wayland direct mode. Without it the compositor takes the
          # X11 path and dies in vkAcquireXlibDisplayEXT under a Wayland
          # session.
          XRT_COMPOSITOR_FORCE_WAYLAND_DIRECT = "1";

          # Deliberately NOT set, though upstream recommends both for NVIDIA
          # head-movement latency:
          #   XRT_COMPOSITOR_USE_PRESENT_WAIT = "1";
          #   U_PACING_COMP_TIME_FRACTION_PERCENT = "90";
          # vkWaitForPresent is exactly what times out on this host when the
          # display pixel-clock budget is oversubscribed (the SteamVR -203
          # chain), so turning present-wait on in Monado only buys a second way
          # to hit the same wall. Try them with the desktop refresh rates
          # already dropped, if at all.
        };
    })
  ]);
}
