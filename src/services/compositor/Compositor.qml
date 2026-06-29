pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "../../"

// ─────────────────────────────────────────────────────────────────────────────
//  Compositor — window-manager abstraction layer.
//
//  Brain Shell was originally welded to Hyprland (Quickshell.Hyprland + hyprctl).
//  This singleton is the ONE place that knows which compositor is running and
//  exposes a uniform, WM-neutral API to the rest of the shell. Two backends:
//
//    • "hyprland" — wraps Quickshell.Hyprland + hyprctl (original behaviour)
//    • "sway"     — speaks sway-ipc via `swaymsg` (subscribe stream + queries)
//
//  Detection is by environment at startup:
//    HYPRLAND_INSTANCE_SIGNATURE → hyprland     SWAYSOCK → sway
//  Hyprland wins ties and is the fallback so existing setups are unaffected.
//
//  Uniform state (reactive):
//    workspaces           [{ id, focused, occupied, urgent }]
//    focusedWorkspaceId   int
//    activeWindowTitle    string  ("Desktop" when none)
//    scratchpadActive     bool
//    layout / numWindows  string  (tiling layout indicator)
//
//  Uniform actions:
//    switchWorkspace(t)  toggleSpecial(t)  cycleLayout(step)
//    enterCaptureMode()  exitCaptureMode()         (keybind recording)
//    setBorderColor(hex) setGaps(in,out)  reload()
//
//  Capability flags let the UI hide features a backend can't do (e.g. shaders).
// ─────────────────────────────────────────────────────────────────────────────

QtObject {
    id: root

    // ── Backend detection ──────────────────────────────────────────────────────
    readonly property string backend: {
        const h = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
        if (h && h.length > 0) return "hyprland"
        const s = Quickshell.env("SWAYSOCK")
        if (s && s.length > 0) return "sway"
        return "hyprland"   // default keeps original behaviour
    }
    readonly property bool isHyprland: backend === "hyprland"
    readonly property bool isSway:     backend === "sway"

    // ── Capabilities ────────────────────────────────────────────────────────────
    // wlroots/Sway has no screen-shader pipeline → the Filter tile is hidden.
    readonly property bool supportsShaders: isHyprland
    readonly property var  layoutOptions:   isHyprland
        ? ["dwindle", "master", "monocle", "scrolling"]
        : ["splith", "splitv", "tabbed", "stacking"]

    // Night-light daemon differs per stack (hyprsunset vs wlsunset).
    readonly property string nightLightProc: isHyprland ? "hyprsunset" : "wlsunset"
    // wlsunset needs a sun schedule; force "always night" so the toggle behaves
    // like hyprsunset's constant warm temperature without requiring a location.
    readonly property var nightLightArgs: isHyprland
        ? ["-t", "5600"]
        : ["-S", "00:00", "-s", "00:01", "-t", "4500", "-T", "6500"]

    // ── Uniform reactive state ───────────────────────────────────────────────────
    // Hyprland branches read the live Quickshell.Hyprland model (reactive);
    // Sway branches read state maintained from the swaymsg subscribe stream.
    readonly property var workspaces: isHyprland ? _hyprWorkspaces() : _swayWorkspaces
    readonly property int focusedWorkspaceId: isHyprland
        ? (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1)
        : _swayFocusedWs
    readonly property string activeWindowTitle: isHyprland ? _hyprTitle : _swayTitle

    property bool   scratchpadActive: false
    property string layout:     ""
    property string numWindows: "  "

    // Fired on workspace / window / scratchpad focus changes — popups dismiss on it.
    signal viewChanged()

    // ── Private state backing the Sway branches ──────────────────────────────────
    property var    _swayWorkspaces: []
    property int    _swayFocusedWs:  -1
    property string _swayTitle:      "Desktop"
    property string _hyprTitle:      "Desktop"

    function _hyprWorkspaces() {
        var out = []
        var vals = Hyprland.workspaces.values
        var fid  = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1
        for (var i = 0; i < vals.length; i++) {
            var w = vals[i]
            out.push({ id: w.id, urgent: w.urgent === true, occupied: true,
                       focused: w.id === fid })
        }
        return out
    }

    // ── Shared one-shot helper ───────────────────────────────────────────────────
    function _runOnce(p) { p.running = false; p.running = true }

    // Dedicated procs so concurrent actions never clobber each other's command.
    property Process _dispatchProc: Process { running: false }
    property Process _modeProc:     Process { running: false }
    property Process _borderProc:   Process { running: false }
    property Process _gapsProc:     Process { running: false }
    property Process _reloadProc:   Process { running: false }

    // ════════════════════════════════════════════════════════════════════════════
    //  Actions
    // ════════════════════════════════════════════════════════════════════════════

    function switchWorkspace(target) {
        if (isHyprland) {
            if (ShellState.configProvider === "lua")
                Hyprland.dispatch(`hl.dsp.focus({ workspace = "${target}" })`)
            else
                Hyprland.dispatch(`workspace ${target}`)
        } else {
            _dispatchProc.command = ["swaymsg", "workspace", "number", String(target)]
            _runOnce(_dispatchProc)
        }
    }

    function toggleSpecial(target) {
        if (isHyprland) {
            if (ShellState.configProvider === "lua")
                Hyprland.dispatch(`hl.dsp.workspace.toggle_special("${target}")`)
            else
                Hyprland.dispatch(`togglespecialworkspace ${target}`)
        } else {
            // Sway's nearest analogue to a special workspace is the scratchpad.
            _dispatchProc.command = ["swaymsg", "scratchpad", "show"]
            _runOnce(_dispatchProc)
        }
    }

    function cycleLayout(step) {
        var opts = layoutOptions
        var idx  = opts.indexOf(root.layout)
        if (idx === -1) idx = 0
        idx = (idx + step + opts.length) % opts.length
        var next = opts[idx]

        if (isHyprland) {
            if (ShellState.configProvider === "lua")
                _dispatchProc.command = ["hyprctl", "eval", `hl.config({ general = { layout = "${next}" } })`]
            else
                _dispatchProc.command = ["hyprctl", "keyword", "general:layout", next]
        } else {
            _dispatchProc.command = ["swaymsg", "layout", next]
        }
        _runOnce(_dispatchProc)
        root.layout = next   // optimistic; refreshed by the next event
    }

    // Keybind capture: disable all normal binds while recording a combo.
    function enterCaptureMode() {
        if (isHyprland) {
            _modeProc.command = (ShellState.configProvider === "lua")
                ? ["hyprctl", "dispatch", "hl.dsp.submap('BrainShell_clean')"]
                : ["hyprctl", "dispatch", "submap", "BrainShell_clean"]
        } else {
            _modeProc.command = ["swaymsg", "mode", "BrainShell_clean"]
        }
        _runOnce(_modeProc)
    }

    function exitCaptureMode() {
        if (isHyprland) {
            _modeProc.command = (ShellState.configProvider === "lua")
                ? ["hyprctl", "dispatch", "hl.dsp.submap('reset')"]
                : ["hyprctl", "dispatch", "submap", "reset"]
        } else {
            _modeProc.command = ["swaymsg", "mode", "default"]
        }
        _runOnce(_modeProc)
    }

    // Active-window border colour (hex with or without leading '#').
    function setBorderColor(hex) {
        var clean = String(hex).replace("#", "")
        if (isHyprland) {
            _borderProc.command = (ShellState.configProvider === "lua")
                ? ["bash", "-c", "hyprctl eval 'hl.config({ general = { [\"col.active_border\"] = { colors = { \"rgb(" + clean + ")\" } } } })'"]
                : ["bash", "-c", "hyprctl keyword general:col.active_border \"rgb(" + clean + ")\""]
        } else {
            // client.focused <border> <background> <text> <indicator> <child_border>
            var c = "#" + clean
            _borderProc.command = ["swaymsg", "client.focused", c, c, "#ffffff", c, c]
        }
        _runOnce(_borderProc)
    }

    // Set inner/outer gaps (used by Focus Mode).
    function setGaps(inner, outer) {
        if (isHyprland) {
            _gapsProc.command = ["bash", "-c",
                "hyprctl keyword general:gaps_in " + inner +
                " && hyprctl keyword general:gaps_out " + outer]
        } else {
            _gapsProc.command = ["bash", "-c",
                "swaymsg gaps inner all set " + inner +
                " && swaymsg gaps outer all set " + outer]
        }
        _runOnce(_gapsProc)
    }

    function reload() {
        _reloadProc.command = isHyprland ? ["hyprctl", "reload"] : ["swaymsg", "reload"]
        _runOnce(_reloadProc)
    }

    // ── Screen-recorder geometry feeds (piped into `slurp`) ──────────────────────
    // Returns a shell command that prints "<x>,<y> <w>x<h>" lines for slurp.
    function windowGeometriesCmd() {
        if (isHyprland) {
            return "hyprctl clients -j | python3 -c \"" +
                "import sys,json; ws=json.load(sys.stdin); " +
                "[print(str(w['at'][0])+','+str(w['at'][1])+' '+str(w['size'][0])+'x'+str(w['size'][1])) " +
                "for w in ws if w['mapped']]\""
        }
        return "swaymsg -r -t get_tree | python3 -c \"" +
            "import sys,json\n" +
            "def walk(n):\n" +
            "  if n.get('pid') and n.get('visible',True) and n.get('rect'):\n" +
            "    r=n['rect']; print(str(r['x'])+','+str(r['y'])+' '+str(r['width'])+'x'+str(r['height']))\n" +
            "  for c in n.get('nodes',[])+n.get('floating_nodes',[]): walk(c)\n" +
            "walk(json.load(sys.stdin))\""
    }

    function regionGeometriesCmd() {
        if (isHyprland) {
            return "hyprctl monitors -j | python3 -c \"" +
                "import sys,json; ms=json.load(sys.stdin); " +
                "[print(str(m['x'])+','+str(m['y'])+' '+str(m['width'])+'x'+str(m['height'])) for m in ms]\""
        }
        return "swaymsg -r -t get_outputs | python3 -c \"" +
            "import sys,json; ms=json.load(sys.stdin); " +
            "[print(str(m['rect']['x'])+','+str(m['rect']['y'])+' '+str(m['rect']['width'])+'x'+str(m['rect']['height'])) " +
            "for m in ms if m.get('active')]\""
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  Hyprland backend
    // ════════════════════════════════════════════════════════════════════════════

    property Process _hyprTitleProc: Process {
        command: ["hyprctl", "activewindow", "-j"]
        running: false
        stdout: StdioCollector { id: hyprTitleOut }
        onExited: function(code, status) {
            var out = hyprTitleOut.text.trim()
            if (code !== 0 || out === "" || out === "Invalid" || out === "{}") {
                root._hyprTitle = "Desktop"; return
            }
            try {
                var d = JSON.parse(out)
                var t = d.initialTitle || ""
                root._hyprTitle = (t !== "")
                    ? (t.charAt(0).toUpperCase() + t.slice(1)) : "Desktop"
            } catch (e) { root._hyprTitle = "Desktop" }
        }
    }

    property Process _hyprLayoutProc: Process {
        command: ["hyprctl", "-j", "activeworkspace"]
        running: false
        stdout: StdioCollector { id: hyprLayoutOut }
        onExited: function(code, status) {
            try {
                var o = JSON.parse(hyprLayoutOut.text)
                if (o && o.tiledLayout) {
                    root.layout     = String(o.tiledLayout).toLowerCase()
                    root.numWindows = o.windows > 0 ? String(o.windows) : "  "
                }
            } catch (e) {}
        }
    }

    property Connections _hyprEvents: Connections {
        target: Hyprland
        enabled: root.isHyprland

        function onRawEvent(event) {
            var titleTriggers = ["workspace", "activewindow", "activespecial",
                                 "destroyworkspace", "closewindow", "changefloatingmode", "openwindow"]
            if (titleTriggers.indexOf(event.name) >= 0) root._runOnce(root._hyprTitleProc)
            root._runOnce(root._hyprLayoutProc)

            if (event.name === "activespecial" || event.name === "activespecialv2") {
                var wsName = (event.data || "").split(",")[0]
                root.scratchpadActive = wsName !== ""
            }
            if (event.name === "destroyworkspace") root.scratchpadActive = false

            var dismissTriggers = ["workspace", "activemonitor", "activespecial", "openwindow"]
            if (dismissTriggers.indexOf(event.name) >= 0) root.viewChanged()
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  Sway backend (sway-ipc via swaymsg)
    // ════════════════════════════════════════════════════════════════════════════

    // Long-lived subscribe stream — one compact JSON object per line (-r).
    property Process _swaySub: Process {
        running: root.isSway
        command: ["swaymsg", "-r", "-t", "subscribe", "-m",
                  '["workspace","window","mode","shutdown"]']
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root._onSwayEvent(line) }
        }
    }

    property Process _swayWsProc: Process {
        command: ["swaymsg", "-r", "-t", "get_workspaces"]
        running: false
        stdout: StdioCollector { id: swayWsOut }
        onExited: function(code, status) {
            try {
                var arr = JSON.parse(swayWsOut.text)
                var out = []; var foc = root._swayFocusedWs
                for (var i = 0; i < arr.length; i++) {
                    var w = arr[i]
                    out.push({ id: w.num, urgent: w.urgent === true,
                               occupied: true, focused: w.focused === true })
                    if (w.focused) foc = w.num
                }
                root._swayWorkspaces = out
                root._swayFocusedWs  = foc
            } catch (e) {}
        }
    }

    property Process _swayTreeProc: Process {
        command: ["swaymsg", "-r", "-t", "get_tree"]
        running: false
        stdout: StdioCollector { id: swayTreeOut }
        onExited: function(code, status) {
            try {
                var tree = JSON.parse(swayTreeOut.text)
                var f = root._findFocused(tree)
                root._swayTitle = root._swayTitleFromContainer(f)
                root.layout     = root._swayFocusedLayout(tree, "")
            } catch (e) {}
        }
    }

    function _swayTitleFromContainer(c) {
        if (!c) return "Desktop"
        var t = c.app_id
            || (c.window_properties ? c.window_properties.class : "")
            || c.name || ""
        if (!t || t === "") return "Desktop"
        return t.charAt(0).toUpperCase() + t.slice(1)
    }

    function _findFocused(node) {
        if (!node) return null
        if (node.focused === true && (node.app_id || node.pid || node.window || node.name))
            return node
        var kids = (node.nodes || []).concat(node.floating_nodes || [])
        for (var i = 0; i < kids.length; i++) {
            var r = _findFocused(kids[i])
            if (r) return r
        }
        return null
    }

    // Layout of the workspace that currently contains focus.
    function _swayFocusedLayout(node, wsLayout) {
        if (!node) return ""
        var cur = (node.type === "workspace") ? (node.layout || wsLayout) : wsLayout
        if (node.focused === true) return cur || ""
        var kids = (node.nodes || []).concat(node.floating_nodes || [])
        for (var i = 0; i < kids.length; i++) {
            var r = _swayFocusedLayout(kids[i], cur)
            if (r !== "") return r
        }
        return ""
    }

    function _onSwayEvent(line) {
        if (!line || line.trim() === "") return
        var ev
        try { ev = JSON.parse(line) } catch (e) { return }

        if (ev.container !== undefined) {
            // window event
            if (["focus", "title", "new"].indexOf(ev.change) >= 0)
                root._swayTitle = root._swayTitleFromContainer(ev.container)
            root._runOnce(root._swayTreeProc)   // refresh layout
            if (ev.change === "new" || ev.change === "close") root.viewChanged()
            return
        }
        if (ev.current !== undefined) {
            // workspace event
            root._runOnce(root._swayWsProc)
            root._runOnce(root._swayTreeProc)
            root.viewChanged()
            return
        }
        // mode events ({change, pango_markup}) and shutdown — nothing to track.
    }

    // ── Startup ──────────────────────────────────────────────────────────────────
    Component.onCompleted: {
        if (isHyprland) {
            _runOnce(_hyprTitleProc)
            _runOnce(_hyprLayoutProc)
        } else {
            _runOnce(_swayWsProc)
            _runOnce(_swayTreeProc)
        }
    }
}
