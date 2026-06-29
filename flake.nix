{
  description = "Brain Shell — Modular Quickshell/QML desktop shell for Hyprland & Sway";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        # ── Runtime dependencies (required at launch) ──────────────────────
        # The wrapped `brain-shell` gets all of these on PATH, so it can drive
        # either Hyprland (hyprctl) or Sway (swaymsg) from the same build.
        runtimeDeps = with pkgs; [
          # Core shell runtime
          quickshell
          # qt6.full was removed from nixpkgs — list the modules the QML uses.
          qt6.qtbase
          qt6.qtdeclarative   # QtQuick, QtQml, Controls, Layouts, Shapes
          qt6.qt5compat       # Qt5Compat.GraphicalEffects
          qt6.qtsvg
          qt6.qtimageformats
          qt6.qtmultimedia
          qt6.qtwayland
          qt6ct

          # Audio (PipeWire's PulseAudio server ships inside `pipewire`)
          pipewire
          wireplumber
          playerctl
          mpv-mpris
          mpd-mpris

          # Network / Bluetooth (bluetoothctl ships inside `bluez`)
          networkmanager
          bluez

          # Display / input utilities
          brightnessctl
          wl-clipboard
          slurp
          xdg-user-dirs

          # System info
          upower
          libnotify
          polkit
          lm_sensors
          rfkill

          # Media & visualiser
          cava
          python3

          # Screen recording
          wf-recorder

          # Wallpaper & theming (swww works on any wlroots compositor)
          imagemagick
          swww
          matugen

          # Clipboard integration
          wtype
          cliphist

          # Power & hardware management
          envycontrol
          auto-cpufreq

          # Hyprland stack
          hyprland
          hyprsunset
          hyprlock
          hypridle
          xdg-desktop-portal-hyprland

          # Sway stack (provides swaymsg + idle / lock / night-light)
          sway
          swayidle
          swaylock
          wlsunset
          xdg-desktop-portal-wlr
        ];

        # ── Development extras (not needed at runtime) ─────────────────────
        devDeps = with pkgs; [
          git
          bash
          shellcheck
          python3Packages.python-lsp-server
        ];

        # ── Fonts ──────────────────────────────────────────────────────────
        fonts = with pkgs; [
          nerd-fonts.jetbrains-mono
        ];

        # ── The Brain Shell package ────────────────────────────────────────
        brain-shell = pkgs.stdenv.mkDerivation {
          pname   = "brain-shell";
          version = "0.1.0";

          src = ./.;

          nativeBuildInputs = [ pkgs.makeWrapper ];
          buildInputs = runtimeDeps ++ fonts;

          installPhase = ''
            runHook preInstall

            mkdir -p $out/share/brain-shell
            cp -r . $out/share/brain-shell/

            mkdir -p $out/bin
            makeWrapper ${pkgs.quickshell}/bin/quickshell $out/bin/brain-shell \
              --add-flags "-c $out/share/brain-shell" \
              --set  QT_QPA_PLATFORMTHEME qt6ct \
              --prefix PATH : ${pkgs.lib.makeBinPath runtimeDeps}

            runHook postInstall
          '';

          meta = with pkgs.lib; {
            description  = "A modular Quickshell/QML desktop shell for Hyprland & Sway";
            homepage     = "https://github.com/Brainitech/Brain_Shell";
            license      = licenses.mit;
            platforms    = platforms.linux;
            mainProgram  = "brain-shell";
          };
        };

      in
      {
        # ── Packages ───────────────────────────────────────────────────────
        packages = {
          default     = brain-shell;
          brain-shell = brain-shell;
        };

        # ── Dev shell (nix develop) ────────────────────────────────────────
        devShells.default = pkgs.mkShell {
          name = "brain-shell-dev";

          buildInputs = runtimeDeps ++ devDeps ++ fonts;

          shellHook = ''
            export QT_QPA_PLATFORMTHEME=qt6ct
            export BRAIN_SHELL_ROOT="$(pwd)"

            echo ""
            echo "  Brain Shell dev environment"
            echo "  Run:  quickshell -c \$BRAIN_SHELL_ROOT"
            echo "  Lint: shellcheck install.sh dots-extra/install-arch.sh"
            echo ""
          '';
        };

        # ── Checks (run by `nix flake check`) ─────────────────────────────
        checks = {
          build = brain-shell;
        };
      }
    )
    # ── System-agnostic outputs ──────────────────────────────────────────────
    # These must live OUTSIDE eachDefaultSystem so they resolve as
    # `homeManagerModules.default` / `nixosModules.default` (not nested per
    # system). Each module pulls the right per-system package from `self`.
    // {
      # Home-Manager module — wires Brain Shell into Hyprland *or* Sway.
      homeManagerModules.default = { config, lib, pkgs, ... }:
        let
          cfg = config.programs.brain-shell;
          pkg = self.packages.${pkgs.system}.default;
        in {
          options.programs.brain-shell = {
            enable = lib.mkEnableOption "Brain Shell desktop shell";

            compositor = lib.mkOption {
              type    = lib.types.enum [ "sway" "hyprland" ];
              default = "sway";
              description = "Which compositor Brain Shell is wired into.";
            };

            autostart = lib.mkOption {
              type    = lib.types.bool;
              default = true;
              description = "Add Brain Shell and its helper daemons to the compositor autostart.";
            };
          };

          config = lib.mkIf cfg.enable (lib.mkMerge [
            { home.packages = [ pkg ]; }

            (lib.mkIf (cfg.autostart && cfg.compositor == "hyprland") {
              wayland.windowManager.hyprland.settings.exec-once = [
                "${lib.getExe pkg}"
                "${pkgs.hypridle}/bin/hypridle"
                "${pkgs.swww}/bin/swww-daemon"
                "systemctl --user start hyprpolkitagent"
                "${pkgs.wl-clipboard}/bin/wl-paste --type text  --watch ${pkgs.cliphist}/bin/cliphist store"
                "${pkgs.wl-clipboard}/bin/wl-paste --type image --watch ${pkgs.cliphist}/bin/cliphist store"
              ];
            })

            (lib.mkIf (cfg.autostart && cfg.compositor == "sway") {
              wayland.windowManager.sway.config.startup = [
                { command = "${lib.getExe pkg}"; }
                { command = "${pkgs.swww}/bin/swww-daemon"; }
                { command = "${pkgs.swayidle}/bin/swayidle -w timeout 300 '${pkgs.swaylock}/bin/swaylock -f' before-sleep '${pkgs.swaylock}/bin/swaylock -f'"; }
                { command = "systemctl --user start hyprpolkitagent"; }
                { command = "${pkgs.wl-clipboard}/bin/wl-paste --type text  --watch ${pkgs.cliphist}/bin/cliphist store"; }
                { command = "${pkgs.wl-clipboard}/bin/wl-paste --type image --watch ${pkgs.cliphist}/bin/cliphist store"; }
              ];

              # The in-shell keybind editor rewrites this file at runtime, so it
              # must live in $HOME (writable), not the read-only Nix store.
              wayland.windowManager.sway.extraConfig = ''
                include ${config.home.homeDirectory}/.config/Brain_Shell/Brain_ShellKeybinds.sway
              '';
            })
          ]);
        };

      # NixOS module — system-wide package install only. Autostart / keybind
      # wiring is per-user and lives in the Home-Manager module above.
      nixosModules.default = { config, lib, pkgs, ... }:
        let cfg = config.programs.brain-shell;
        in {
          options.programs.brain-shell.enable =
            lib.mkEnableOption "Brain Shell desktop shell (installs the package system-wide)";

          config = lib.mkIf cfg.enable {
            environment.systemPackages = [ self.packages.${pkgs.system}.default ];
          };
        };
    };
}
