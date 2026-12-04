{
  description = "NixOS and Home Manager configurations for personal machines";

  inputs = {
    # Update the stable input URLs with update-nixos-release.sh.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    pi.url = "github:lukasl-dev/pi.nix";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Convenience flake that sets up all the real-time kernel stuff, and
    # provides nice utilities for getting a DAW up and running.
    musnix.url = "github:musnix/musnix";

    # Use a community flake for yabridge until the Nix package has a more
    # recent build that uses Wine 11+. This allows me to use NTSYNC as a
    # performance bonus:
    # - https://github.com/robbert-vdh/yabridge#performance-tuning
    # - https://github.com/robbert-vdh/yabridge/issues/469
    yabridge-flake.url = "github:noblepayne/yabridge-flake";

    # TUI Spotify player
    spotatui = {
      url = "github:LargeModGames/spotatui";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ home-manager, nixpkgs, ... }:
    let
      # Shared default for the current fleet. Change this when adding non-x86
      # machines.
      system = "x86_64-linux";
      pkgsUnstable = inputs.nixpkgs-unstable.legacyPackages.${system};

      # State version pins compatibility defaults. Do not bump this just because
      # the NixOS input changes; only change it after reading the release notes.
      stateVersion = "26.05";

      monospaceFont = {
        family = "JetBrainsMono Nerd Font Mono";
        package = pkgs: pkgs.nerd-fonts.jetbrains-mono;
      };
      monospaceFontSize = 10;

      # Builds one NixOS system from a top-level host selection file. Each host
      # file chooses its hardware module, users, and shared modules.
      mkHost =
        hostname:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit
              inputs
              pkgsUnstable
              monospaceFont
              monospaceFontSize
              ;
          };
          modules = [
            (./. + "/${hostname}.nix")
            home-manager.nixosModules.home-manager
            {
              system.stateVersion = stateVersion;
              home-manager = {
                useGlobalPkgs = true;
                useUserPackages = true;
                backupFileExtension = "backup";
                sharedModules = [ { home.stateVersion = stateVersion; } ];
                extraSpecialArgs = {
                  inherit inputs pkgsUnstable;
                };
              };
            }
            inputs.musnix.nixosModules.musnix
          ];
        };
    in
    {
      # Each machine has its own configuration for targeting on the
      # command-line.
      nixosConfigurations = {
        desktop = mkHost "desktop";
        laptop = mkHost "laptop";
        "work-laptop" = mkHost "work-laptop";
        server = mkHost "server";
      };

      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt-rfc-style;
    };
}
