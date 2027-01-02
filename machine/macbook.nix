{
  config,
  pkgs,
  lib,
  outputs,
  inputs,
  ...
}: {
  nixpkgs.hostPlatform = "aarch64-darwin";

  # TEMPORARY: gitstatus' bundled libgit2 fork (romkatv_libgit2, pulled in by
  # zsh-powerlevel10k) fails to build with current clang, which makes
  # -Wincompatible-pointer-types an error (src/config_file.c __atomic_store).
  # Downgrade it to a warning for that one derivation. Remove once fixed
  # upstream in nixpkgs.
  nixpkgs.overlays = [
    (final: prev: {
      gitstatus = prev.gitstatus.override {
        callPackage = fn: args:
          final.callPackage fn (args
            // {
              libgit2 = prev.libgit2.overrideAttrs (old: {
                env =
                  (old.env or {})
                  // {
                    NIX_CFLAGS_COMPILE = toString [
                      (old.env.NIX_CFLAGS_COMPILE or "")
                      "-Wno-error=incompatible-pointer-types"
                    ];
                  };
              });
            });
      };

      # TEMPORARY: geos 3.14.1's unit-geom-Envelope test fails on darwin
      # (1/508), breaking harlequin via shapely -> psycopg. Skip its tests.
      geos = prev.geos.overrideAttrs {doCheck = false;};
    })
  ];

  imports = [
    ../configs/common.nix
    ../configs/develop.nix
  ];

  system = {
    primaryUser = "alex";
    defaults = {
      dock = {
        autohide = true;
        expose-animation-duration = 0.0;
        mru-spaces = false;
        orientation = "left";
        show-recents = false;
      };
      finder = {
        _FXSortFoldersFirst = true;
        AppleShowAllExtensions = true;
        FXPreferredViewStyle = "Nlsv";
        ShowPathbar = true;
        ShowStatusBar = true;
      };
      screencapture.location = "~/Pictures/screenshots";
      # iTerm2 reads/writes its settings from the plist checked into this repo
      CustomUserPreferences."com.googlecode.iterm2" = {
        PrefsCustomFolder = "/Users/alex/nixos-config/home/iterm2";
        LoadPrefsFromCustomFolder = true;
      };
      #   screensaver.askForPasswordDelay = 10;

      # AutoFillCreditCardData = false;  # Enable AutoFill for credit cards
      # AutoFillPasswords = false; # Enable AutoFill for passwords
    };

    stateVersion = 5;
  };

  # services = {
  #   nix-daemon.enable = true;
  # };

  nix.settings.experimental-features = "nix-command flakes";

  nix = {
    enable = true;
  };

  security.pam.services.sudo_local.touchIdAuth = true;

  environment = {
    systemPackages = with pkgs; [
      # mactop
      nh
      mas
    ];
  };

  # programs = {
  #   nh = {
  #     enable = true;
  # clean = {
  #   enable = true;
  #   extraArgs = "--keep-since 14d";
  # };
  # flake = "/User/alex/nixos-config";
  #   };
  # };

  homebrew = {
    enable = true;
    enableZshIntegration = true;
    brews = [
      "asitop"
      "borgbackup"
      # BBS agent (installed with the server's /get-agent script, see README).
      "python"
      # "hermes-agent"
      # "hf"
      # "llama.cpp"
      "mactop"
      "node"
      # "nohajc/anylinuxfs/anylinuxfs"
      "oven-sh/bun/bun"
      # "opencode"
      "pnpm"
      # "qwen-code"
      "rclone"
      # "rom-tools"
      "westpoint-io/dustoff/dustoff"
      # "youssofal/mtplx/mtplx"
    ];
    casks = [
      "android-file-transfer"
      "appcleaner"
      "betterdisplay"
      "bit-slicer"
      "brave-browser"
      "claude-code"
      "claude"
      # "cog-app"
      # "comfy"
      # "crossover"
      # "deskflow/tap/deskflow"
      "discord"
      "docker-desktop"
      # "fenio/tap/anylinuxfs-gui"
      "firefox"
      "font-meslo-lg-nerd-font"
      "font-roboto-mono-nerd-font"
      "font-sauce-code-pro-nerd-font"
      "font-sf-mono-nerd-font-ligaturized"
      "handbrake-app"
      # "heroic"
      "iina"
      "iterm2"
      "keepassxc"
      "keepingyouawake"
      # "lulu"
      "macpacker"
      # "open-tap/casks/tomatobar"
      # "microsoft-auto-update"
      # "microsoft-teams"
      # "monero-wallet"
      "moonlight"
      "nextcloud"
      "signal"
      "sol"
      # "sozercan/repo/kaset"
      # "steam"
      "tailscale-app"
      "telegram-desktop"
      "tor-browser"
      "visual-studio-code"
      "vorta"
    ];
    onActivation = {
      # cleanup = "zap";
      # cleanup = "check";
      autoUpdate = true;
      upgrade = true;
      extraFlags = [
        "--verbose"
      ];
    };
  };
}
