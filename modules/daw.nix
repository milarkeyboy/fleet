{
  pkgs,
  inputs,
  ...
}:

# Module for running a DAW:
# - Reaper is the DAW of choice, and a user service configures it at session startup.
# - Musnix is used for configuring the kernel for low-latency audio production.
#   Most of the contents of that flake could be pasted inline here to avoid
#   external dependency, but it works for now so we can leave it. The RT kernel
#   may also be overkill, possibly check out undoing that later.
# - yabridge runs Windows plugins. Register their directories with
#   `yabridgectl add` and run `yabridgectl sync` after installing plugins.
#
# "Why not set powerManagement.cpuFreqGovernor to performance?" - Because
# it doesn't work. The powersave governor appears to work fine with an RT
# setup anywho.

let
  system = pkgs.stdenv.hostPlatform.system;

  # The stable package for this plugin is too old, and the unstable one uses a
  # glibc version that's too new for the stable Reaper package to load. So, we
  # grab the upstream binary.
  neuralAmpModeler = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "neural-amp-modeler-lv2-bin";
    version = "0.2.3";
    src = pkgs.fetchurl {
      url = "https://github.com/mikeoliphant/neural-amp-modeler-lv2/releases/download/v${finalAttrs.version}/neural_amp_modeler_lv2_linux_x64.tgz";
      hash = "sha256-uGbUT1Nbdw9CP5nRCDwD3br7B+Y+1jnRHn8Qx9/7L14=";
    };

    dontUnpack = true;
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/lv2"
      tar -xzf "$src" -C "$out/lib/lv2"
      runHook postInstall
    '';
  });

  helgobox = pkgs.callPackage ./daw/helgobox.nix { };

  yabridgePkgs = inputs.yabridge-flake.packages.${system};
  wineWithDxvk = pkgs.callPackage ./wine.nix {
    wine = inputs.yabridge-flake.inputs.nixpkgs.legacyPackages.${system}.wineWow64Packages.staging;
  };

  # The host embeds its Wine path at build time rather than searching PATH.
  yabridge = yabridgePkgs.yabridge.override {
    wineWow64Packages.staging = wineWithDxvk;
  };

  # The generated script resolves these paths against the user's environment.
  reaperConfigDir = "\${XDG_CONFIG_HOME:-$HOME/.config}/REAPER";
  reaperConfigFile = "${reaperConfigDir}/reaper.ini";
  reaperPluginsDir = "${reaperConfigDir}/UserPlugins";
  helgoboxPluginsDir = "${helgobox}/UserPlugins";
  pluginLinks = [
    {
      link = "$HOME/.lv2/neural_amp_modeler.lv2";
      target = "${neuralAmpModeler}/lib/lv2/neural_amp_modeler.lv2";
    }
    {
      link = "${reaperPluginsDir}/reaper_helgobox-x64.so";
      target = "${helgoboxPluginsDir}/reaper_helgobox-x64.so";
    }
    {
      link = "${reaperPluginsDir}/FX/helgobox-x64.so";
      target = "${helgoboxPluginsDir}/FX/helgobox-x64.so";
    }
  ];

  applyReaperSettings = pkgs.writeShellApplication {
    name = "apply-reaper-settings";
    runtimeInputs = with pkgs; [
      coreutils
      crudini
      procps
    ];
    text = ''
      # Let Bash expand link paths, but quote the store targets as literals.
      declare -A plugin_links=(
        ${pkgs.lib.concatMapStringsSep "\n  " (
          { link, target }: ''["${link}"]=${pkgs.lib.escapeShellArg target}''
        ) pluginLinks}
      )

      # Nix's wrapper runs the actual executable as .reaper-wrapped.
      if pgrep --uid "$(id --user)" --exact 'reaper|\.reaper-wrapped' >/dev/null; then
        echo "Reaper is running; settings were not changed" >&2
        exit 1
      fi

      # Check every destination before changing settings or replacing plugins.
      for plugin_link in "''${!plugin_links[@]}"; do
        if [[ -e $plugin_link && ! -L $plugin_link ]]; then
          echo "Refusing to replace $plugin_link: not a symlink" >&2
          exit 1
        fi
      done

      mkdir -p "${reaperConfigDir}"
      touch "${reaperConfigFile}"

      # Note: Reaper shall be configured to use ALSA directly, not through
      # pipewire or jack. Doing this has proven to give the lowest latency
      # without any buffer xruns (i.e. crackling noises).
      # Configure Reaper for:
      # - Setting the real-time priority to be below the USB IRQ (see musnix config below)
      # - Set the audio interface to use 3x128 buffers. This has the best latency without
      #   buffer xruns (crackling)
      # - Disable power management using the udev rules set by musnix. More info:
      #     - https://github.com/musnix/musnix/blob/8548782f0d1d0928daa3fffde8a008f72219a3f3/modules/base.nix#L139
      #     - https://wiki.linuxaudio.org/wiki/system_configuration#quality_of_service_interface
      crudini --set "${reaperConfigFile}" reaper alsa_rtprio 80
      crudini --set "${reaperConfigFile}" reaper linux_audio_bsize 128
      crudini --set "${reaperConfigFile}" reaper linux_audio_bufs 3
      crudini --set "${reaperConfigFile}" reaper linux_disable_pm 1

      # Link individual plugins so REAPER's resource directory stays writable.
      for plugin_link in "''${!plugin_links[@]}"; do
        mkdir -p -- "''${plugin_link%/*}"
        ln -sfnT -- "''${plugin_links[$plugin_link]}" "$plugin_link"
      done

      echo "Applied declarative Reaper settings"
    '';
  };
in
{
  # DXVK needs the host's Vulkan driver.
  hardware.graphics.enable = true;

  # Apply mutable Reaper settings before the user's normal session starts.
  # Run `apply-reaper-settings` manually after closing Reaper to reapply them
  # without logging out.
  systemd.user.services.apply-reaper-settings = {
    description = "Apply declarative Reaper settings";
    wantedBy = [ "default.target" ];
    before = [ "default.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${applyReaperSettings}/bin/apply-reaper-settings";
    };
  };

  # Use MusNix for real-time kernel configuration.
  musnix = {
    enable = true;
    rtcqs.enable = true;
    kernel.realtime = true;
    rtirq = {
      enable = true;
      resetAll = 1;
      # USB audio uses the shared xHCI controller IRQ rather than a dedicated
      # snd IRQ. Prioritise that controller and leave the unused PCI HDA and RTC
      # IRQ threads at their kernel defaults.
      nameList = "usb";
      # Set the thread priorty in the DAW to be just this below value.
      prioHigh = 90;
      prioDecr = 5;
    };
  };

  # This has shown to yield much better performance when running the plugins
  # under Wine. Without it, the DAW would momentarily lock-up during playback
  # or recording when I had a few Helix Native instances running.
  boot.kernelModules = [ "ntsync" ];

  environment.systemPackages = with pkgs; [
    # DAW
    alsa-utils
    applyReaperSettings
    qpwgraph
    reaper

    # Native plugins
    neuralAmpModeler

    # Bridging Windows plugins
    wineWithDxvk
    yabridge
    yabridgePkgs.yabridgectl
  ];
}
