# Brain Shell on Sway

Brain Shell was built for Hyprland, but every compositor-specific call now goes
through a single abstraction layer, so it runs on **Sway** too. This document
covers how the port works, how to launch it, and what differs from Hyprland.

## How it works

All window-manager interaction is funnelled through one singleton:

```
src/services/compositor/Compositor.qml
```

It detects the running compositor at startup from the environment
(`HYPRLAND_INSTANCE_SIGNATURE` → Hyprland, `SWAYSOCK` → Sway; Hyprland wins ties
and is the fallback) and exposes a WM-neutral API:

| Concept            | Hyprland backend                     | Sway backend                          |
| ------------------ | ------------------------------------ | ------------------------------------- |
| Workspaces + focus | `Quickshell.Hyprland` model          | `swaymsg -t get_workspaces` + subscribe |
| Events             | `Hyprland.rawEvent`                  | `swaymsg -t subscribe -m`             |
| Active window      | `hyprctl activewindow`               | `window` events / `get_tree`          |
| Switch workspace   | `dispatch workspace N`               | `swaymsg workspace number N`          |
| Scratchpad         | `togglespecialworkspace`             | `swaymsg scratchpad show`             |
| Layout indicator   | dwindle/master/monocle/scrolling     | splith/splitv/tabbed/stacking         |
| Keybind capture    | submap `BrainShell_clean`            | mode `BrainShell_clean`               |
| Border colour      | `general:col.active_border`          | `client.focused …`                    |
| Focus-mode gaps    | `general:gaps_in/out`                | `gaps inner/outer all set …`          |
| Reload             | `hyprctl reload`                     | `swaymsg reload`                      |
| Screen-rec geometry| `hyprctl clients` / `monitors`       | `get_tree` / `get_outputs`            |

Nothing else in the shell talks to the compositor directly. The popup-toggle
keybinds use Quickshell's own IPC (`qs ipc … call <target> toggle`), which is
compositor-agnostic.

## Dependencies (Sway stack)

Everything from the main [README](../README.md) **except** the `hypr*` tools,
which are replaced by:

| Hyprland tool        | Sway replacement      | Purpose                |
| -------------------- | --------------------- | ---------------------- |
| `hyprlock`           | `swaylock`            | Lock screen            |
| `hypridle`           | `swayidle`            | Idle management        |
| `hyprsunset`         | `wlsunset`            | Night light            |
| `hyprshutdown`       | `swaymsg exit` / `systemctl` | Power menu actions |
| `awww`               | `swww`                | Wallpaper daemon       |
| `xdg-desktop-portal-hyprland` | `xdg-desktop-portal-wlr` | Portal backend |

`matugen`, `pipewire`, `networkmanager`, `cliphist`, `cava`, `wf-recorder`,
`slurp`, `brightnessctl`, `upower`, `lm_sensors`, etc. are unchanged.

## Launching (manual / Arch)

1. Clone to `~/.local/src/Brain_Shell` and install the dependencies above.
2. Add the integration snippet to your Sway config:

   ```
   include ~/.local/src/Brain_Shell/src/config/sway/brain-shell.conf
   ```

   (Or copy the lines from that file into `~/.config/sway/config`.)
3. Reload Sway (`swaymsg reload`) or restart the session.

The shell generates `~/.config/Brain_Shell/Brain_ShellKeybinds.sway` on first
run and appends an `include` for it to `~/.config/sway/config` automatically.

## Launching (NixOS / Home Manager)

```nix
# flake.nix
inputs.brain-shell.url = "github:Brainitech/Brain_Shell";

# home-manager module
imports = [ inputs.brain-shell.homeManagerModules.default ];
programs.brain-shell = {
  enable     = true;
  compositor = "sway";   # or "hyprland"
};
```

The module adds the package + Sway-stack runtime deps and wires the autostart
`exec` lines into `wayland.windowManager.sway`. Because the in-shell keybind
editor needs to rewrite its include file at runtime, it is seeded into
`~/.config/Brain_Shell/` (writable) rather than the read-only Nix store — add
the `include` line to your Sway `extraConfig` as shown in the module.

## What differs from Hyprland

- **Screen shaders / "Filter" tile** — Hyprland-only (wlroots has no shader
  pipeline). The tile is hidden on Sway (`Compositor.supportsShaders`).
- **Layout switcher** — shows Sway container layouts (splith/splitv/tabbed/
  stacking) and cycles them with `swaymsg layout`, instead of Hyprland's
  dwindle/master/etc.
- **Keybind conflict detection** — Sway has no JSON bind dump, so the editor
  only checks for conflicts *within* Brain Shell's own binds, not against your
  other Sway binds.
- **Night light** — uses `wlsunset` forced to a constant warm temperature.
  Tune the temperature/schedule in `Compositor.nightLightArgs` if you prefer a
  location-based day/night cycle.
- **Scratchpad overlay** — maps to Sway's scratchpad; the bar's special-
  workspace overlay animation is Hyprland-only and stays inert on Sway.

## Troubleshooting

- **Bar is blank / no workspaces** — confirm `echo $SWAYSOCK` is set in the
  shell's environment and `swaymsg -t get_workspaces` works.
- **Keybinds do nothing** — check the `include` line is present in
  `~/.config/sway/config` and run `swaymsg reload`. Verify
  `qs ipc -c <shellDir> call dashboard-home toggle` works from a terminal.
- **Wallpaper not applied** — ensure `swww-daemon` is running; Brain Shell calls
  the wallpaper backend, and the command name must be `swww` (not `awww`).
