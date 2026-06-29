#!/bin/bash
# Brain Shell power actions.
#
# Hyprland → hyprshutdown gives a graceful session teardown (closes apps first)
#            before running the post-command.
# Sway / other → no hyprshutdown; fall back to swaymsg exit (logout) and
#                systemctl / loginctl directly.

is_hyprland() { [ -n "$HYPRLAND_INSTANCE_SIGNATURE" ]; }

case "$1" in
    shutdown)
        if is_hyprland; then
            (setsid bash -c 'hyprshutdown --post-cmd "systemctl poweroff"' &>/dev/null &)
        else
            systemctl poweroff
        fi
        ;;
    reboot)
        if is_hyprland; then
            (setsid bash -c 'hyprshutdown --post-cmd "systemctl reboot"' &>/dev/null &)
        else
            systemctl reboot
        fi
        ;;
    logout)
        if is_hyprland; then
            (setsid bash -c 'hyprshutdown --post-cmd "loginctl terminate-user $USER"' &>/dev/null &)
        elif [ -n "$SWAYSOCK" ]; then
            swaymsg exit
        else
            loginctl terminate-user "$USER"
        fi
        ;;
    *)
        exit 1
        ;;
esac
