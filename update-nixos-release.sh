#!/usr/bin/env bash
#
# Updates the NixOS release version, since we can't have a single source with
# all the string literals in the flake inputs :(

set -euo pipefail

nixos_release=26.05
cd -- "$(dirname -- "$0")"

# Flake input URLs must be string literals, so update them together on disk.
sed -Ei \
  -e "s|(github:NixOS/nixpkgs/nixos-)[0-9]{2}\.[0-9]{2}\"|\1${nixos_release}\"|" \
  -e "s|(github:nix-community/home-manager/release-)[0-9]{2}\.[0-9]{2}\"|\1${nixos_release}\"|" \
  flake.nix
nix flake lock
