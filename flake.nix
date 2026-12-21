{
  description = "slwst NixOS configuration";
  # https://dotfiles.slw.st

  inputs = {
    nixpkgs.url = "nixpkgs/nixos-unstable";
    helix.url = "github:helix-editor/helix";
    #llama-cpp.url = "github:ggerganov/llama.cpp";
    catppuccin.url = "github:catppuccin/nix";

    eve-preview-manager.url = "github:h0lylag/EVE-Preview-Manager";

    # Agentic devshell: herdr, beads, openspec, claude, opencode. The agent toolchain is pinned
    # by devflake's own lock, so its nixpkgs deliberately does not follow ours.
    devflake.url = "github:slwst/devflake/v0.2.0";

    # Bigscreen Beyond fan, brightness and LED control over its HID channel; see
    # modules/nixos/vr. Its devflake input only feeds its own devshell.
    beyond-ctl = {
      url = "github:slwst/beyond-ctl/v0.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.devflake.follows = "devflake";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nil = {
      url = "github:oxalica/nil";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    hyprland.url = "github:hyprwm/Hyprland";
    blender-bin.url = "https://flakehub.com/f/edolstra/blender-bin/1.0.21";
  };
  outputs = {
    self,
    nixpkgs,
    catppuccin,
    blender-bin,
    ...
  } @ inputs: let
    inherit (self) outputs;
    system = "x86_64-linux";
    lib = nixpkgs.lib;

    pkgs = import inputs.nixpkgs {
      inherit system;
      config = {
        allowBroken = true;
        allowUnfree = true;
        # cudaSupport is deliberately NOT set package-set-wide. It flips every
        # optional CUDA path in nixpkgs on, so nothing with such a path matches
        # cache.nixos.org and it compiles here instead: enabling Monado needed
        # local builds of cudnn, nccl, openvino, onnxruntime, opencv and more.
        # The consumers that genuinely need CUDA ask for it themselves -
        # services.ollama.acceleration = "cuda", pkgs.cudatoolkit and
        # hardware.nvidia-container-toolkit in modules/nixos/hardware/nvidia.nix.
        # Re-enable it per package (pkg.override { cudaSupport = true; }) rather
        # than here.
        #
        # cudaCapabilities and cudaForwardCompat stay: cudaPackages reads them
        # whatever sets cudaSupport, so they keep the packages that DO build
        # CUDA targeted at this GPU (8.9 = RTX 4080) instead of every arch.
        cudaCapabilities = ["8.9"];
        cudaForwardCompat = false;
        tarball-ttl = 0;
        permittedInsecurePackages = [
          "openssl-1.1.1w"
        ];
        nvidia.acceptLicense = true;
      };
      overlays = [
        blender-bin.overlays.default
      #(inputs.llama-cpp.overlays.default)
      (final: prev: {
        blender-bin = blender-bin.packages.${system}.default;
        openldap = prev.openldap.overrideAttrs {
          doCheck = !prev.stdenv.hostPlatform.isi686;
        };
      })
      ];
    }; 
    in rec
    {
      inherit lib pkgs;

      # modules
      nixosModules = import ./modules/nixos;
      # nixos configs
      nixosConfigurations = import ./hosts {inherit inputs outputs;};

      # dev shell for (direnv)
      devShells.${system}.default = inputs.devflake.lib.mkShell {
        inherit pkgs;
        # herdr workspace label, and the prefix this project's agents are named with
        name = "systemflake";
        packages = with pkgs; [
          alejandra
          git
          nix-prefetch-github
        ];
      };

      # use alejandra as formatter
      formatter.${system} = nixpkgs.legacyPackages.${system}.alejandra;
  };
}
