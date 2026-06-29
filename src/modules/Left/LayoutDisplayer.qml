import QtQuick
import Quickshell
import "../../"

// ─── LayoutDisplayer ────────────────────────────────────────────────────────
// Small icon button beside the Workspaces module.
// Shows the active tiling layout for the focused workspace.
//
// Layout → symbol map:
//   dwindle  →       (nf-md-view_quilt)
//   master   →       (nf-md-view_split_vertical)
//   monocle  → 󰊓     (nf-md-fullscreen)
//   scroller → 󰔧     (nf-md-scroll_horizontal)
//
// Update triggers (event-driven, no forever-loop):
//   • Component.onCompleted     — initial read
//   • focusedWorkspaceChanged   — workspace switch
//   • focusedToplevelChanged    — window focus change (covers most layout shifts)
//   • 4 s safety timer          — catches layout change with no following event
// ────────────────────────────────────────────────────────────────────────────

Item {
    id: root

    implicitWidth:  26
    implicitHeight: 26

    // ── State ────────────────────────────────────────────────────────────────
    // Layout state + actions come from the Compositor abstraction so the same
    // module works on Hyprland (dwindle/master/…) and Sway (splith/splitv/…).

    property string currentLayout:   Compositor.layout
    property string numWindows:      Compositor.numWindows
    property var    availableLayouts: Compositor.layoutOptions

    // ── Symbol map ───────────────────────────────────────────────────────────

    function layoutSymbol(name) {
        switch (name.toLowerCase()) {
            // Hyprland layouts
            case "dwindle":   return "><"
            case "master":    return "M"
            case "monocle":   return "|"+root.numWindows+"|"
            case "scrolling": return "<"+root.numWindows+">"
            // Sway layouts
            case "splith":    return "▦"
            case "splitv":    return "▤"
            case "tabbed":    return "T"
            case "stacking":  return "S"
            default:          return "…"
        }
    }

    // ── Triggers ─────────────────────────────────────────────────────────────

    // ── Layout Changer ───────────────────────────────────────────────────────
    function cycleLayout(step) {
        Compositor.cycleLayout(step)
    }

    // ── Visual ───────────────────────────────────────────────────────────────

    Rectangle {
        id: bg
        anchors.fill: parent
        radius: 6
        color: mouseArea.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent"

        Behavior on color {
            ColorAnimation { duration: 120 }
        }

        MouseArea {
            id: mouseArea
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            
            onClicked: (mouse) => {
                if (mouse.button === Qt.LeftButton) {
                    cycleLayout(1)  // Forward
                } else if (mouse.button === Qt.RightButton) {
                    cycleLayout(-1) // Backward
                }
            }
        }

        Text {
            id: icon
            anchors.centerIn: parent
            text: root.currentLayout !== "" ? layoutSymbol(root.currentLayout) : "…"
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 14
            color: "#cdd6f4"

            // Brief scale-pop on symbol change
            Behavior on text {
                SequentialAnimation {
                    NumberAnimation {
                        target: icon; property: "scale"
                        to: 0.6; duration: 80
                        easing.type: Easing.InQuad
                    }
                    NumberAnimation {
                        target: icon; property: "scale"
                        to: 1.0; duration: 120
                        easing.type: Easing.OutBack
                    }
                }
            }
        }
    }
}
