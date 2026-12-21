{
  config,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.modules.nixos.vr;
  nvidia = config.modules.nixos.hardware.nvidia.enable;

  # Monado main, not the 25.1.0 release nixpkgs ships. 25.1.0's steamvr_lh
  # segfaults on the first call into SteamVR's lighthouse driver (see
  # `lighthouse`), on 2.19.6 and again on 2.19.7, and main has months of
  # steamvr_lh fixes since. Main also drives the Bigscreen Beyond 2e at its
  # native 5088x2544@75 - plain SteamVR on Linux only gets 3840x1920@90.
  # Verified on epsilon 2026-12-17 with hello_xr: image, lens correction,
  # 6DoF tracking and frame pacing all good. nixpkgs' only patch touches
  # shaders/layer.comp, which no longer exists on main, so it is dropped.
  # This builds locally (a few minutes); bump rev and hash together.
  monado = pkgs.monado.overrideAttrs {
    version = "25.1.0-unstable-2026-12-17";
    src = pkgs.fetchFromGitLab {
      domain = "gitlab.freedesktop.org";
      owner = "monado";
      repo = "monado";
      rev = "f00d9558bf51ad70ca84664b0b48434ace83becf";
      hash = "sha256-rX+vAN+JUSxt50SUQyoxrw1GDPU6fL0t0nS48UwtgdE=";
    };
    patches = [];
  };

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

    # Bigscreen Beyond 2e, 2544x2544 per eye at 75 Hz under Monado. Still a
    # PLACEHOLDER: hello_xr at Monado's default 140 (3561x3561) looked good on
    # 2026-12-17 but says nothing about a real game's GPU load, so this stays
    # native until a lap of AC has been measured at a higher value.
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

        Monado itself is built from git (see the `monado` binding above), a
        few minutes locally. Its dependencies substitute cleanly from
        cache.nixos.org, but only because flake.nix no longer sets
        `cudaSupport` package-set-wide - with it on, this switch meant local
        builds of cudnn, nccl, openvino, onnxruntime, opencv and basalt-monado.
        If someone turns global CUDA back on, expect hours here.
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

        Required for the Bigscreen Beyond: libsurvive 1.01 (still the newest in
        nixpkgs) has no Bigscreen USB IDs and never sees it. libsurvive does
        drive the Vive and its base stations fine.

        Works only with the Monado main build above. Release 25.1.0 segfaults
        here: `Context::create` calls `Init` through an empty vtable slot on
        the provider SteamVR's driver returns (status 11/SEGV on epsilon,
        2026-12-08 against SteamVR 2.19.6 and 2026-12-17 against 2.19.7).

        The Steam *client* opens the lighthouse radios over HID whenever
        SteamVR is not running, which crashes monado-service from inside
        driver_lighthouse.so. Quit Steam before starting Monado, or set
        `power.autoLaunchSteamVROnButtonPress = false` in
        ~/.local/share/Steam/config/steamvr.vrsettings - done by hand on
        epsilon, since SteamVR rewrites that file.
      '';
    };

    headset = mkOption {
      type = types.enum (attrNames headsetScale);
      default = "generic";
      description = ''
        Which headset is plugged in. Selects this host's default
        `renderScale` and, for `beyond2e`, the default `beyondFanSpeed`.
        `generic` keeps Monado's own default scale.
      '';
    };

    beyondFanSpeed = mkOption {
      type = types.nullOr (types.ints.between 40 100);
      default =
        if cfg.headset == "beyond2e"
        then 60
        else null;
      defaultText = literalExpression ''60 when `headset = "beyond2e"`, else null'';
      description = ''
        Bigscreen Beyond fan speed in percent, applied by beyond-ctl
        (services.beyond-ctl) every time the headset connects. null leaves
        beyond-ctl off. 40 is the floor Bigscreen's own utility allows.

        The headset keeps no setting across a power cycle: every connect comes
        up with the fan OFF, the LED blue and brightness at 100% (verified on
        firmware 0.3.19, 2026-12-21). So this is applied on every connect by a
        udev-triggered oneshot, not once. Re-apply by hand with
        `systemctl start beyond-ctl-apply`; `beyond-ctl status` and
        `beyond-ctl fan N` work without root. A set command during a running
        Monado session was verified harmless.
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

    # Independent of the runtime: the fan is off at every connect either way.
    (mkIf (cfg.beyondFanSpeed != null) {
      services.beyond-ctl = {
        enable = true;
        fanSpeed = cfg.beyondFanSpeed;
      };
    })

    (mkIf (cfg.runtime == "monado") {
      services.monado = {
        enable = true;
        package = monado;

        # Writes /etc/xdg/openxr/1/active_runtime.json ...
        defaultRuntime = true;
        # ... which a leftover ~/.config/openxr/1/active_runtime.json silently
        # overrides, and SteamVR has almost certainly left one behind.
        # forceDefaultRuntime makes the service re-point that file at Monado's
        # manifest on every start, which is the only thing that reliably wins.
        forceDefaultRuntime = true;

        # cap_sys_nice on monado-service, for the compute compositor's
        # reprojection. Off on NVIDIA: async reprojection cannot work there at
        # all (that needs the AMD-only cap_sys_nice_begone kernel patch), and
        # with the capability Monado asks for a REALTIME-priority compute
        # queue, which has been reported to hang NVIDIA GPUs (Xid 51/154,
        # Vulkan dead until reboot). Without it Monado takes a MEDIUM queue,
        # which is what the working 2026-12-17 Beyond test ran on.
        highPriority = !nvidia;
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
          XRT_COMPOSITOR_SCALE_PERCENTAGE = toString cfg.renderScale;
        }
        # Idle exit only makes sense when something can start the service again.
        # Without socket activation it turns a hand-started session into a
        # one-minute fuse that any probe lights: on epsilon 2026-12-17 Steam's
        # launch probes connected at 19:01:53, Monado idle-exited at 19:02:43,
        # and AC launched at 19:03:36 to XR_ERROR_RUNTIME_UNAVAILABLE. A manual
        # session therefore runs until `systemctl --user stop monado.service`.
        // optionalAttrs cfg.socketActivation {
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
        }
        // optionalAttrs cfg.lighthouse {
          STEAMVR_LH_ENABLE = "1";

          # The default 3s device search ends before the base stations report
          # in ("Cannot add device after setup" twice on every start with the
          # Beyond); 5s caught both in the hand test. Controllers and trackers
          # must also be on before the service starts - there is no hotplug.
          LH_DISCOVER_WAIT_MS = "5000";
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
