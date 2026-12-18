{
  config,
  lib,
  pkgs,

  ...
}: {
  imports = [
    ./hardware-configuration.nix

    # shared config
    ../shared
  ];

  boot = {
    # latest kernel
#      kernelPackages = pkgs.linuxPackages_latest;
#      kernelPackages = pkgs.linuxPackages_zen;
      #kernelPackages = pkgs.linuxPackages_xanmod_stable;
      kernelPackages = pkgs.linuxPackages_xanmod_latest;

    kernelParams = [
      "quiet"
    ];

    initrd = {
      supportedFilesystems = ["btrfs"];
    };
    extraModprobeConfig = ''
      options usbcore use_both_schemes=y
    '';
    binfmt.emulatedSystems = [ "aarch64-linux" ];
  };

  hardware = {
    bluetooth = {
      enable = true;
      package = pkgs.bluez;
    };
    i2c.enable = true;
    openrazer.enable = false;

  };

  services = {
    btrfs.autoScrub.enable = true;
    acpid.enable = true;
    #thermald.enable = true;
    upower.enable = true;
    hardware.openrgb = {
      enable = false;
      motherboard = "intel";
      package = pkgs.openrgb-with-all-plugins;
    };
    #[TODO] k3s move into module
    k3s = {
      enable = true;
      role = "server";
      extraFlags = toString [
        "--write-kubeconfig-mode 0644"
#        "--container-runtime-endpoint unix:///run/podman/podman.sock"
      ];
    };
    pulseaudio.enable = false;
  };

  systemd.services.k3s.wantedBy = lib.mkForce [ ];

  environment = {
    systemPackages = with pkgs; [
      acpi
      brightnessctl
      gcc
      k3s
      libva-utils
      ocl-icd
      vulkan-tools
    ];
  };

  modules.nixos = {
    bootloader.grub = {
      enable = true;
      efiSysMountPoint = "/boot";
      device = "nodev";
      # The NVIDIA driver and its GSP firmware live in the initrd for early
      # KMS (modules/nixos/hardware/nvidia.nix), making each ~123 MiB. The ESP
      # is 511 MiB, so 3 generations + 1 during a switch would overflow it.
      configurationLimit = 2;
    };

    hardware.nvidia.enable = true;
    steam.enable = true;
    simRig.enable = true;

    # Bigscreen Beyond 2e on DP-2, replacing the HTC Vive. Monado (built from
    # git) tracking through SteamVR's lighthouse driver, since libsurvive
    # cannot see the Beyond - see modules/nixos/vr. SteamVR also drove it, but
    # the Beyond has no system button, so without a controller nothing gets
    # past SteamVR's dashboard. Start a session by hand with
    # `systemctl --user start monado.service` (socket activation is off), with
    # Steam quit or its lighthouse watchdog disabled.
    vr = {
      enable = true;
      runtime = "monado";
      lighthouse = true;
      headset = "beyond2e";
    };

    #ai.enable = true;

    virtualization = {
      docker = {
        enable = true;
        enableNvidia = true;
      };

      libvirtd.enable = true;

      podman = {
        enable = true;
        enableNvidia = false;
      };
    };

    windowManager.sddm.enable = true;

    windowManager.hyprland = {
      enable = true;
    };
    windowManager.plasma6 = {
      enable = true;
    };

    windowManager.i3 = {
      enable = false;
      layout = "us";
    };
    windowManager.sway = {
      enable = false;
    };
  };

  system.stateVersion = lib.mkForce "22.11";
}
