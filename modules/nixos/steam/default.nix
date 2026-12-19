{
  config,
  pkgs,
  lib,
  ...
}:
with lib; let
  cfg = config.modules.nixos.steam;
in {
  options.modules.nixos.steam = {
    enable = mkEnableOption "Enable Steam";
  };

  config = mkIf cfg.enable {
    programs.gamescope = {
      enable = true;
      #capSysNice = true;
    };
    programs.steam = {
      enable = true;
      remotePlay.openFirewall = true;
      dedicatedServer.openFirewall = false;
      protontricks.enable = true;
      gamescopeSession.enable = true;
      package = pkgs.steam.override {
        extraPkgs = pkgs': with pkgs'; [
          libxcursor
          libxi
          libxinerama
          libxscrnsaver
          libpng
          libpulseaudio
          libvorbis
          stdenv.cc.cc.lib # Provides libstdc++.so.6
          libkrb5
          keyutils
          # Add other libraries as needed
        ];
      };
    };
    programs.gamemode = {
      enable = true;
      # Without renice gamemode leaves a game's priority alone - it stayed at
      # nice 0 under `gamemoderun` on epsilon, 2026-12-19. This puts the
      # game's threads at nice -4 while gamemode is active; it needs the user
      # in the gamemode group (hosts/shared/users.nix). Opt-in per game with
      # `gamemoderun %command%` in its Steam launch options.
      settings.general.renice = 4;
    };
    hardware = {
      steam-hardware.enable = true;
      graphics.enable = true;
      graphics.enable32Bit = true;
    };
    # work around for issue with capSysNice not working in gamescope.  even though it still
    # complains that it doesn't have cap nice ability to set it its own nice value.  ananicy
    # sets it to nice -12 instead.
    services.ananicy = {
      enable = true;
      package = pkgs.ananicy-cpp;
      # Only the rules wanted here, not ananicy-rules-cachyos's thousands. That
      # set made the Steam client a "Launcher" - nice 16 and idle I/O - and
      # every game Steam starts inherits that: Dawn of War IV hitched on
      # epsilon, 2026-12-18, with all its threads at nice 16 and idle I/O
      # while steamwebhelper ran at -4. It also pushed dbus-broker, udisksd
      # and friends to nice 10 and sddm to 16. What is kept is its
      # LowLatency_RT boost for gamescope (the reason ananicy is here) and for
      # the audio stack and Xwayland, which Proton games draw through.
      rulesProvider = pkgs.runCommandLocal "ananicy-rules" {} ''
        mkdir $out
        echo '${builtins.toJSON {
          type = "LowLatency_RT";
          nice = -12;
          ioclass = "best-effort";
        }}' > $out/00-types.types
        ${concatMapStrings (name: ''
            echo '${builtins.toJSON {
              inherit name;
              type = "LowLatency_RT";
            }}' >> $out/00-default.rules
          '') [
            "gamescope"
            "gamescope-wl"
            "gamescopereaper"
            "Xwayland"
            "pipewire"
            "pipewire-pulse"
            "wireplumber"
          ]}
      '';
    };

    boot.kernelParams = [
      "split_lock_detect=off"
      "clearcpuid=514"
    ];

    environment = {
      sessionVariables = rec {
        STEAM_EXTRA_COMPAT_TOOLS_PATHS = "\${HOME}/.steam/root/compatibilitytools.d";
        PATH = [
          "\${XDG_BIN_HOME}"
        ];
        __GL_SHADER_DISK_CACHE_SKIP_CLEANUP = 1;
      };

      systemPackages = with pkgs; [
        protonup-rs
        game-devices-udev-rules
        gamescope-wsi
        steamcmd
        SDL2
        mangohud
        steamtinkerlaunch
        wine
        wine64
        wmctrl
        python3
      ];
    };
  };
}
