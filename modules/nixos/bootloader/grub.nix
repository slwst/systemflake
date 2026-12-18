{
  config,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.modules.nixos.bootloader.grub;
in {
  options.modules.nixos.bootloader.grub = {
    enable = mkEnableOption "Enable The Grub Bootloader";

    efiSysMountPoint = mkOption {
      type = types.str;
      default = "/boot";
      description = "The mount point of the EFI System Partition";
    };

    device = mkOption {
      type = types.str;
      default = "nodev";
      description = "The device to install grub to";
    };

    useOSProber = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to use os-prober to detect other operating systems";
    };

    configurationLimit = mkOption {
      type = types.ints.positive;
      default = 3;
      description = ''
        Generations kept in the boot menu, and so kernels and initrds kept on
        the ESP. The installer copies a new initrd before deleting the oldest,
        so the ESP must hold limit + 1 of them at peak.
      '';
    };
  };

  config = mkIf cfg.enable {
    boot.loader = {
      efi = {
        canTouchEfiVariables = true;
        efiSysMountPoint = "${cfg.efiSysMountPoint}";
      };

      systemd-boot.enable = false;

      grub = {
        enable = true;
        device = "${cfg.device}";
        efiSupport = true;
        useOSProber = cfg.useOSProber;
        enableCryptodisk = true;
        configurationLimit = cfg.configurationLimit;
        gfxmodeEfi = "2560x1440";
      };
    };
  };
}
