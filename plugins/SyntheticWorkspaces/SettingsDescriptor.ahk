class SyntheticWorkspaceSettingsDescriptor {
  static Describe() {
    return Map(
      "plugin", Map(
        "id", "SyntheticWorkspaces",
        "title", "Synthetic Workspaces",
        "description", "Manage eight directional workspaces without changing Windows virtual desktops",
        "category", "Window Management"
      ),
      "page", Map(
        "description", "Configure synthetic workspace behavior",
        "icon", "icons10-grid-2"
      ),
      "config", [
        Map("key", "WorkspaceInputEnabled", "label", "Workspace keyboard input", "description", "Use physical WASD keys for workspaces and keep configured CapsLock actions", "type", "boolean", "control", "switch", "default", true, "section", "Keyboard"),
        Map("key", "WorkspaceSwitchModifier", "label", "Workspace WASD modifier", "description", "Hold the modifier before pressing WASD. Other CapsLock actions stay the same", "type", "string", "control", "select", "default", "capslock", "section", "Keyboard", "options", [Map("value", "capslock", "label", "CapsLock"), Map("value", "alt-shift", "label", "Alt + Shift"), Map("value", "ctrl-alt", "label", "Ctrl + Left Alt")]),
        Map("key", "WorkspaceSwitchMode", "label", "Workspace switch timing", "description", "Switch after a stable 100 ms chord or when the modifier is released", "type", "string", "control", "select", "default", "while-held", "section", "Keyboard", "options", [Map("value", "while-held", "label", "After 100 ms"), Map("value", "on-release", "label", "On modifier release")]),
        Map("key", "InactiveWindowHandling", "label", "Hide windows of other workspaces", "description", "Outside the screen moves the windows past the desktop edge and keeps their size. Maximized windows are minimized. Hidden windows still show in the taskbar and Alt+Tab. Color cover keeps them on screen below one cover per monitor. Reload Haribol to apply", "type", "string", "control", "select", "default", "offscreen", "section", "Windows", "options", [Map("value", "offscreen", "label", "Move outside the screen"), Map("value", "cover", "label", "Color cover")]),
        Map("key", "WorkspaceWindowBlocklist", "label", "Window blocklist", "description", "Separate exact rules with commas, for example exe:example.exe, class:ExampleWindow, or exe:example.exe + class:ExampleWindow. Reload Haribol to apply", "type", "string", "control", "text", "default", "", "section", "Window exclusions"),
        Map("key", "OverviewConfirmKeys", "label", "Extra overview confirm keys", "description", "Comma-separated single keys, for example e, f. Enter always confirms. Leave empty for Enter only", "type", "string", "control", "text", "default", "e", "section", "Overview"),
        Map("key", "OverviewBackKeys", "label", "Extra overview back keys", "description", "Comma-separated single keys, for example q, r. Escape always goes back. Do not use WASD or confirm keys", "type", "string", "control", "text", "default", "q", "section", "Overview"),
        Map("key", "OverviewOnAllMonitors", "label", "Show overview on all monitors", "description", "Open a separate map on each monitor. Turn off to open on the monitor under the pointer only. Applies the next time you open the overview", "type", "boolean", "control", "switch", "default", false, "section", "Overview"),
        Map("key", "DimOtherMonitorsInOverview", "label", "Dim other monitors in overview", "description", "Dim the other monitors when only one overview is open", "type", "boolean", "control", "switch", "default", true, "section", "Overview"),
        Map("key", "UseOverviewV2", "label", "Use the new workspace overview", "description", "Use the TypeScript and Svelte overview. Reload Haribol to apply this change", "type", "boolean", "control", "switch", "default", false, "section", "Overview"),
        Map("key", "OverviewInSeparateProcess", "label", "Overview in a separate process", "description", "Test. The new overview runs in its own process and closes on its own when Haribol does not answer. Reload Haribol to apply this change", "type", "boolean", "control", "switch", "default", false, "section", "Overview"),
        Map("key", "OverviewTransitionMode", "label", "Overview transition", "description", "Zoom uses the preview map, not a screen capture", "type", "string", "control", "select", "default", "zoom", "section", "Overview", "options", [Map("value", "fade", "label", "Fade through black"), Map("value", "zoom", "label", "Zoom workspace map")]),
        Map("key", "OverviewFadeToBlackMs", "label", "Cover or zoom (ms)", "description", "Time to fade or zoom before placing windows. Zero skips the animation", "type", "integer", "control", "range", "default", 150, "validation", Map("min", 0, "max", 500, "step", 10), "section", "Overview"),
        Map("key", "OverviewRevealDesktopMs", "label", "Reveal desktop (ms)", "description", "Time for the desktop to appear after leaving the new overview. Zero shows it at once", "type", "integer", "control", "range", "default", 150, "validation", Map("min", 0, "max", 500, "step", 10), "section", "Overview"),
        Map("key", "OverviewTilingEnabled", "label", "Enable window tiling in the new overview", "description", "Allow tile and floating layouts. Use the gear on each workspace to set its layout. Reload Haribol to apply this setting", "type", "boolean", "control", "switch", "default", false, "section", "Overview"),
        Map("key", "StrictTilesAutoArrange", "label", "Strict tiles arrange windows by themselves", "description", "On a workspace with strict tiles: a new window gets a tile, the others fill the space of a closed window, and a tile window moved by hand goes back. Off: windows change only when you arrange them. Reload Haribol to apply this setting", "type", "boolean", "control", "switch", "default", false, "section", "Overview"),
        Map("key", "PanelEnabled", "label", "Show the Haribol panel", "description", "A bar with the windows of the active workspace, the other workspaces, a workspace map and a clock. It does not hide the Windows taskbar. Reload Haribol to apply the panel settings", "type", "boolean", "control", "switch", "default", false, "section", "Panel"),
        Map("key", "PanelEdge", "label", "Panel edge", "description", "The screen edge of the panel", "type", "string", "control", "select", "default", "bottom", "section", "Panel", "options", [Map("value", "bottom", "label", "Bottom"), Map("value", "top", "label", "Top"), Map("value", "left", "label", "Left"), Map("value", "right", "label", "Right")]),
        Map("key", "PanelSize", "label", "Panel size (px)", "description", "Height of a horizontal panel or width of a vertical panel, at 100% scale", "type", "integer", "control", "range", "default", 40, "validation", Map("min", 24, "max", 120, "step", 2), "section", "Panel"),
        Map("key", "PanelMonitors", "label", "Panel monitors", "description", "Show the panel on the primary monitor or on every monitor", "type", "string", "control", "select", "default", "primary", "section", "Panel", "options", [Map("value", "primary", "label", "Primary monitor"), Map("value", "all", "label", "All monitors")]),
        Map("key", "PanelReserveSpace", "label", "Keep space for the panel", "description", "Maximized windows stop at the panel, as at the Windows taskbar", "type", "boolean", "control", "switch", "default", true, "section", "Panel"),
        Map("key", "PanelAutoHide", "label", "Hide the panel automatically", "description", "The panel slides away. Move the pointer to the screen edge to show it", "type", "boolean", "control", "switch", "default", false, "section", "Panel"),
        Map("key", "PanelShowTitles", "label", "Window titles on the panel", "description", "Show the title next to the icon. A vertical panel shows icons only", "type", "boolean", "control", "switch", "default", true, "section", "Panel"),
        Map("key", "PanelButtonWidth", "label", "Largest window button (px)", "description", "The largest width of a window button with a title", "type", "integer", "control", "range", "default", 200, "validation", Map("min", 80, "max", 400, "step", 10), "section", "Panel"),
        Map("key", "PanelTrayIcons", "label", "Notification icons on the panel (test)", "description", "Show the notification icons of programs on the panel. Haribol gets the icons first and sends them on to the Explorer taskbar, which keeps them too. Off by default: while Haribol does not answer, programs can wait up to a few seconds to change an icon. Reload Haribol to apply", "type", "boolean", "control", "switch", "default", false, "section", "Panel"),
        Map("key", "PanelOtherWorkspaces", "label", "Windows of other workspaces", "description", "Groups: one button for each workspace, a click opens a list of its windows. Windows: a button for each window. Hidden: only the workspace map", "type", "string", "control", "select", "default", "groups", "section", "Panel", "options", [Map("value", "groups", "label", "Groups"), Map("value", "windows", "label", "Windows"), Map("value", "hidden", "label", "Hidden")]),
        Map("key", "OverviewSnapEnabled", "label", "Snap while dragging in the new overview", "description", "Align to the work area or a nearby window. Does not change WinDrag", "type", "boolean", "control", "switch", "default", false, "section", "Overview"),
        Map("key", "OverviewSnapThreshold", "label", "Overview snap distance (px)", "description", "Distance in desktop pixels. Zero turns snapping off", "type", "integer", "control", "range", "default", 8, "validation", Map("min", 0, "max", 60, "step", 1), "section", "Overview"),
        Map("key", "OverviewResizeGesture", "label", "Resize a window in the new overview", "description", "Drag with the selected mouse shortcut on a window card. This does not change desktop shortcuts", "type", "string", "control", "select", "default", "right", "section", "Overview",
          "options", [Map("value", "right", "label", "Right mouse button"), Map("value", "alt-right", "label", "Alt + right mouse button"), Map("value", "ctrl-right", "label", "Ctrl + right mouse button"), Map("value", "shift-right", "label", "Shift + right mouse button"), Map("value", "off", "label", "Off")])
      ],
      "actions", [
        Map("action", "SwitchSyntheticWorkspace", "label", "Switch synthetic workspace", "description", "Switch to a direction slot. If the new overview is open, apply its draft to that workspace first", "params", ["slot"], "category", "Workspace Navigation"),
        Map("action", "MoveWindowToSyntheticWorkspace", "label", "Move window to synthetic workspace", "description", "Move a specific or active window to the workspace mapped to a direction slot", "params", [Map("name", "slot"), Map("name", "hwnd", "default", 0)], "category", "Window Management"),
        Map("action", "MoveWindowAndSwitchSyntheticWorkspace", "label", "Move window and switch synthetic workspace", "description", "Move a specific or active window to a direction slot and switch to its workspace", "params", [Map("name", "slot"), Map("name", "hwnd", "default", 0)], "category", "Window Management"),
        Map("action", "ShowSyntheticWorkspaceOverview", "label", "Show synthetic workspace overview", "description", "Open the synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "HideSyntheticWorkspaceOverview", "label", "Hide synthetic workspace overview", "description", "Close the overview. The new overview applies its draft to the current workspace if switching is on. A refused apply leaves it open", "params", [], "category", "Workspace Overview"),
        Map("action", "ToggleSyntheticWorkspaceOverview", "label", "Toggle synthetic workspace overview", "description", "Open the overview, or close it with the same draft rules as Hide synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "NavigateSyntheticWorkspaceOverview", "label", "Navigate workspace overview", "description", "Navigate inside an open overview. To open or close it, use Toggle synthetic workspace overview.",
          "params", [Map("name", "action"), Map("name", "keyId", "default", "")], "firstArgChoices", ["north", "south", "west", "east", "confirm", "back"], "category", "Workspace Overview"),
        Map("action", "DisableSyntheticWorkspaces", "label", "Disable synthetic workspaces", "description", "Stop workspace services and restore window access for this run. This does not turn off the plugin in Settings", "params", [], "category", "Recovery"),
        Map("action", "RestoreAllSyntheticWorkspaceWindows", "label", "Restore all synthetic workspace windows", "description", "Discard any open draft, restore window access, and stop workspace switching. Also available in the tray", "params", [], "category", "Recovery", "trayLabel", "Restore synthetic workspace windows")
      ],
      "hooks", []
    )
  }

  static GetSlotInfo() {
    return Map("n", Map("badge", "⬆️", "label", "Top", "color", "#49A84A"), "ne", Map("badge", "↗️", "label", "Top Right", "color", "#8DA63E"),
      "e", Map("badge", "➡️", "label", "Right", "color", "#D48A33"), "se", Map("badge", "↘️", "label", "Bottom Right", "color", "#D25B42"),
      "s", Map("badge", "⬇️", "label", "Bottom", "color", "#C84C61"), "sw", Map("badge", "↙️", "label", "Bottom Left", "color", "#8556B4"),
      "w", Map("badge", "⬅️", "label", "Left", "color", "#3D70C4"), "nw", Map("badge", "↖️", "label", "Top Left", "color", "#3F97A2"))
  }
}
