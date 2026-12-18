{
  config,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.modules.nixos.hardware.nvidia;
in {
  options.modules.nixos.hardware.nvidia = {
    enable = mkEnableOption "Enable NVIDIA";
  };

  config = mkIf cfg.enable {

    # Load modules on boot
    boot.kernelModules = [
      "nvidia"
      "nvidia_modeset"
      "nvidia_uvm"
      "nvidia_drm"
    ];

    # Early KMS: load the driver in the initrd so Plymouth's LUKS prompt is
    # drawn by nvidia-drm on the real monitors. Without it the prompt goes
    # through the firmware framebuffer, and the GPU's GOP picks a single
    # output for that - with the Bigscreen Beyond on DP-2 at power-on it
    # picked the headset, and boot sat at an invisible passphrase prompt
    # (systemflake-toa). Plymouth skips non-desktop connectors, and the
    # kernel flags the Beyond as one. Costs initrd size: the open modules
    # pull their GSP firmware in with them.
    boot.initrd.kernelModules = [
      "nvidia"
      "nvidia_modeset"
      "nvidia_uvm"
      "nvidia_drm"
    ];
    /*
      "ibt=off"
      "CONFIG_DRM_SIMPLEDRM=y"
      "module_blacklist=i915"
      "processor.max_cstate=1"
      "pcie_aspm=off"
      */
    boot.kernelParams = [
    ];

    services.xserver = {
      videoDrivers = ["nvidia"];
    };
    /*
      __GL_MaxFramesAllowed = "1";
    */

    environment.variables = {
      # GBM_BACKEND is deliberately unset: libgbm derives the backend name from
      # the DRM driver and both nvidia-drm_gbm.so (64- and 32-bit) ship in
      # /run/opengl-driver*/lib/gbm, so forcing it only leaks into sandboxes
      # that lack the backend (seen as MESA-LOADER failures inside Steam's
      # pressure-vessel container).
      LIBVA_DRIVER_NAME = "nvidia";
      __GLX_VENDOR_LIBRARY_NAME = "nvidia";
      VKD3D_CONFIG = "dxr";
      PROTON_ENABLE_NGX_UPDATER = "1";
      PROTON_ENABLE_NVAPI = "1";
    };
    environment.systemPackages = with pkgs; [
      vulkan-validation-layers
      nvtopPackages.nvidia
      cudatoolkit
      ];

    hardware = {
    /*
      opengl = {
        enable = true;
        driSupport = true;
        driSupport32Bit = true;
        extraPackages = with pkgs; [
          nvidia-vaapi-driver
          vaapiVdpau
          libvdpau-va-gl
        ];
        #setLdLibraryPath = true;
      };
      */
      graphics.enable = true;
      nvidia-container-toolkit.enable = true;
      nvidia = {
        # Xorg-only: nixpkgs applies this purely as an X screen "metamodes"
        # option, so it does nothing in a Wayland session. On X it costs OpenGL
        # performance and delays clocking down, so leave it off.
        forceFullCompositionPipeline = false;
        modesetting.enable = true;
        powerManagement.enable = true;

        # should be one release behind latest or stable
        #package = config.boot.kernelPackages.nvidiaPackages.beta;
        #
        # The open modules carry the Bigscreen Beyond DSC fix
        # (patches/nvidia-bsb-dsc-fix.patch, from vronlinux.org /
        # github.com/triple-groove/nvidia-bsb-dsc-fix, MIT). NVIDIA's DSC
        # rate-control tables at 8bpc/8.0bpp deviate from VESA DSC 1.1, which
        # shows up as blocks of colourful static in the headset on detailed
        # content - seen on epsilon in AC under Monado, 2026-12-17. The second
        # half forces max DP link config for the Beyond's EDID. It applied
        # cleanly to 615.78.08, i.e. the stock driver still has the old
        # tables; drop it once a release fixes them (NVIDIA said "we'll
        # investigate" 2026-02-27). Only the open modules can be patched -
        # the closed ones are binary - so this is also why `open` is on.
        # Confirm it loaded with: journalctl -k | grep DP-WAR
        package = let
          base = config.boot.kernelPackages.nvidiaPackages.latest;
        in
          base
          // {
            open = base.open.overrideAttrs (old: {
              patches = (old.patches or []) ++ [./patches/nvidia-bsb-dsc-fix.patch];
            });

            # GSP firmware for Ampere and newer only. The *_tu10x blobs are
            # for Turing, which an RTX 4080 (Ada) never loads, and they are
            # ~30 MiB of incompressible data in every initrd now that the
            # driver loads there (see boot.initrd.kernelModules above) - on a
            # 511 MiB ESP holding three generations. The initrd builder only
            # warns about the missing Turing files.
            firmware = pkgs.runCommand "${base.firmware.name}-ga10x" {} ''
              cp -r ${base.firmware} $out
              chmod -R u+w $out
              rm $out/lib/firmware/nvidia/*/*_tu10x.bin
            '';
          };
        nvidiaSettings = true;

        open = true;
      };
    };
  };
}
