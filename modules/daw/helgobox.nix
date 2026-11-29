{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  gtk3,
  systemd,
}:

stdenv.mkDerivation (
  finalAttrs:
  let
    # Keep the FX and its companion extension on the same upstream release.
    releaseUrl = "https://github.com/helgoboss/helgobox/releases/download/v${finalAttrs.version}";
    fx = fetchurl {
      url = "${releaseUrl}/helgobox-linux-x86_64.so";
      hash = "sha256-7Cy1ObXGsJesg6B+SC6vFqroCvYnXhxOshhTNbWwdTw=";
    };
    extension = fetchurl {
      url = "${releaseUrl}/reaper_helgobox-linux-x86_64.so";
      hash = "sha256-Mxm680pdpc99lSahAoe2DXYwHsdzXiCtNyxOd2wVVxM=";
    };
  in
  {
    pname = "helgobox-reaper";
    version = "2.21.1";

    nativeBuildInputs = [ autoPatchelfHook ];
    buildInputs = [
      gtk3
      systemd
      (lib.getLib stdenv.cc.cc)
    ];

    dontUnpack = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall

      # Match the paths and filenames used by the upstream ReaPack installation.
      install -Dm644 ${fx} "$out/UserPlugins/FX/helgobox-x64.so"
      install -Dm644 ${extension} "$out/UserPlugins/reaper_helgobox-x64.so"

      runHook postInstall
    '';

    meta.platforms = [ "x86_64-linux" ];
  }
)
