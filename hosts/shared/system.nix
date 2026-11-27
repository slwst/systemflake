{
  config,
  pkgs,
  ...
}: {
  services = {
    dbus = {
      packages = with pkgs; [dconf udisks2];
      enable = true;
    };
    journald.settings.Journal = {
      MaxRetentionSec = 3456000;
      };
    udev.packages = with pkgs; [
      gnome-settings-daemon
      keychron-udev-rules
      yubikey-personalization
      game-devices-udev-rules
    ];

    # The DualSense (and DualSense Edge) exposes its touchpad as a second,
    # independent libinput device tagged ID_INPUT_TOUCHPAD=1. That makes touchegg
    # claim it for gestures and the compositor drive the pointer from it, so
    # resting a thumb on the pad jumps the cursor mid-game. touchegg has no
    # device filter of its own -- its config vocabulary is gestures and actions
    # only -- but it builds its context with libinput_udev_create_context, so
    # LIBINPUT_IGNORE_DEVICE is the one lever that works, and it takes the pad
    # away from the compositor in the same stroke.
    # Only the touchpad node matches: the gamepad and motion-sensor nodes carry
    # no "Touchpad" in their name, over USB or Bluetooth. Steam reads the pad
    # over hidraw, not evdev, so in-game touchpad use is unaffected.
    udev.extraRules = ''
      ACTION!="remove", SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="*DualSense*Touchpad*", ENV{LIBINPUT_IGNORE_DEVICE}="1"
    '';
  };

  environment.variables = {
    EDITOR = "hx";
    BROWSER = "firefox";
  };
  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  console.keyMap = "us";
  console.earlySetup = true;
}
