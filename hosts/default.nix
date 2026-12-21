{
  inputs,
  outputs,
  ...
}: let
  sharedModules =
    [
      inputs.catppuccin.nixosModules.catppuccin
      inputs.home-manager.nixosModules.home-manager
      # inert until services.beyond-ctl.enable; modules/nixos/vr turns it on
      inputs.beyond-ctl.nixosModules.default
      {
        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          extraSpecialArgs = {inherit inputs outputs;};
          users.slwst = ../home/slwst;
        };
      }
    ]
    ++ (builtins.attrValues outputs.nixosModules);
in {
  # desktop
  epsilon = outputs.lib.nixosSystem {
    system = "x86_64-linux";
    modules =
      [
        {networking.hostName = "epsilon";}
        ./epsilon
      ]
      ++ sharedModules;
    specialArgs = {inherit inputs;};
  };

  # vm
  nixie = outputs.lib.nixosSystem {
    system = "x86_64-linux";
    modules =
      [
        {networking.hostName = "nixie";}
        ./nixie
      ]
      ++ sharedModules;
    specialArgs = {inherit inputs;};
  };
}
