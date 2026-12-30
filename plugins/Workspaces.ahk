#Include Workspaces\WorkspaceSwitcher.ahk
#Include Workspaces\WorkspaceWindows.ahk
#Include Workspaces\WorkspaceOverview.ahk
#Include Workspaces\WorkspaceView.ahk
#Include Workspaces\WorkspaceDock.ahk
#Include Workspaces\WorkspaceTray.ahk
#Include Workspaces\WorkspaceQuick.ahk
#Include Workspaces\WorkspaceRules.ahk
#Include ..\lib\WindowShape.ahk

; Eight workspaces around the middle of a 3x3 map, and an overview of them.
class Workspaces extends AKPlugin {
  static DIRECTION_KEYS := Map("sc011", 1, "sc020", 2, "sc01F", 4, "sc01E", 8)
  ; Two direction keys name a corner. Wait this long for the second one.
  static CHORD_MS := 70
  ; The buttons on the window under the pointer, from left to right. Each one has a setting "WindowButton" name.
  static WINDOW_BUTTONS := ["Move", "Everywhere", "Pin", "Minimize", "Maximize", "Close"]
  static SAVE_DELAY_MS := 60000
  static SNAPSHOT_MS := 5000
  ; The page of the overview starts this long after Haribol!, so it does not slow down the start.
  static PREPARE_DELAY_MS := 3000
  ; The settings of WinDrag that also count in the overview and are useful there.
  static DRAG_SETTINGS := ["EnableSnapping", "SnappingDistance", "SnapToWindows", "SnapToWindowsDistance"]
  ; The window list (Window lists in the settings) of the programs that are on all workspaces: they never get a workspace, never go away and never ask in the dock.
  static EVERYWHERE_LIST := "AllWorkspaces"

  __DescribePlugin() {
    middleActions := [Map("value", "none", "label", "Nothing"), Map("value", "close", "label", "Close the window"), Map("value", "minimize", "label", "Minimize or restore"), Map("value", "pin", "label", "Keep on top, or not")]
    ; The pins and the move to another workspace are in the menu of the window. A pin that is on always has its own button.
    button(name, label, isDefault := true) => Map("key", "WindowButton" name, "label", "Window button: " label, "description", isDefault ? "In the overview, on the window under the pointer" : "Else it is only in the ... menu of the window. A pin that is on always has its own button", "type", "boolean", "control", "checkbox", "default", isDefault, "section", "Window buttons")
    return Map(
      "plugin", Map("id", "Workspaces", "title", "Workspaces", "description", "Eight workspaces and an overview", "category", "Windows"),
      "page", Map("description", "Workspace switching and the overview", "icon", "icons10-copy"),
      "config", [
        Map("key", "SwitchModifier", "label", "Switch keys", "description", "Hold these keys and press W, A, S, D, or two of them for a corner", "type", "string", "keyKind", "modifiers", "default", "!+", "section", "Workspaces"),
        Map("key", "OverviewAnimationMs", "label", "Overview open and close time (ms)", "description", "How long the overview zooms in and out. Zero opens and closes it at once", "type", "integer", "control", "range", "default", 150, "validation", Map("min", 0, "max", 500, "step", 10), "section", "Workspaces"),
        Map("key", "OverviewGap", "label", "Overview gap (px)", "description", "The space between the workspaces of the overview and at the screen edges, the same in all directions. The toolbar of a workspace stands upright in the gap at its left and needs 40. From the next open", "type", "integer", "control", "range", "default", 40, "validation", Map("min", 4, "max", 80, "step", 2), "section", "Workspaces"),
        Map("key", "QuickPanel", "label", "Quick panel", "description", "In the overview, at the side away from the dock: shortcuts, Haribol actions, switches and a clock. auto: only where the map leaves room, so the workspaces stay as large. Right click on an item to move or remove it", "type", "string", "control", "select", "options", [Map("value", "auto", "label", "auto"), Map("value", "on", "label", "on"), Map("value", "off", "label", "off")], "default", "auto", "section", "Workspaces"),
        Map("key", "QuickItems", "label", "Quick panel items", "description", "A JSON list. Kinds: app, folder, file, link (target), action (an action as in the hotkeys), toggle (plugin and key of a boolean setting), settings, clock, separator", "type", "string", "default", WorkspaceQuick.DEFAULT, "section", "Workspaces"),
        Map("key", "OverviewMenuOpen", "label", "Open the ... menus", "description", "In the overview: the more menu of a window and the menus of the workspace toolbar. A click outside or Esc closes them", "type", "string", "control", "select", "options", [Map("value", "Click", "label", "On a click", "short", "click"), Map("value", "Hover", "label", "Under the pointer", "short", "hover")], "default", "Click", "section", "Workspaces"),
        Map("key", "TrayIcon", "label", "Workspace icon in the tray", "description", "A second tray icon: an arrow from the middle towards the current workspace, in its color. A click opens and closes the overview, the right click has the workspaces", "type", "boolean", "control", "checkbox", "default", true, "section", "Workspaces"),
        Map("key", "OutlineActiveWindow", "label", "Outline the active window", "description", "In the overview: a thin line around the last active window of each workspace, white under the pointer, grey on the others", "type", "boolean", "control", "checkbox", "default", false, "section", "Workspaces"),
        Map("key", "OverviewHoverAccent", "label", "Accent color on the workspace under the pointer", "description", "In the overview: its outline, its name and its toolbar take the accent color. Off: they keep the color of the workspace", "type", "boolean", "control", "checkbox", "default", true, "section", "Workspaces"),
        Map("key", "OverviewHoverFrame", "label", "Outline of the window under the pointer", "description", "In the overview", "type", "string", "control", "select", "options", [Map("value", "off", "label", "off"), Map("value", "accent", "label", "Accent color", "short", "accent"), Map("value", "white", "label", "White", "short", "white")], "default", "off", "section", "Workspaces"),
        Map("key", "OverviewShade", "label", "Darken the other windows (%)", "description", "In the overview: while the pointer is on a window, the other windows of its workspace get darker. Zero turns it off", "type", "integer", "control", "range", "default", 25, "validation", Map("min", 0, "max", 80, "step", 5), "section", "Workspaces"),
        Map("key", "OverviewDim", "label", "Darken the other workspaces (%)", "description", "In the overview: the workspaces that are neither the current one nor under the pointer", "type", "integer", "control", "range", "default", 38, "validation", Map("min", 0, "max", 80, "step", 2), "section", "Workspaces"),
        Map("key", "OverviewWindowFrames", "label", "Frame around every window", "description", "In the overview: a dark frame around each window picture", "type", "boolean", "control", "checkbox", "default", false, "section", "Workspaces"),
        Map("key", "OverviewPinnedOutline", "label", "Outline the windows kept on top", "description", "In the overview: a thin line in the color of the always on top border", "type", "boolean", "control", "checkbox", "default", false, "section", "Workspaces"),
        Map("key", "OverviewToolsDelay", "label", "Window buttons delay (ms)", "description", "In the overview: how long the pointer rests on a window before its buttons come", "type", "integer", "control", "range", "default", 300, "validation", Map("min", 0, "max", 1000, "step", 50), "section", "Workspaces"),
        Map("key", "OverviewMenuDelay", "label", "Hover menu delay (ms)", "description", "In the overview: how long the pointer rests on a button before a menu opens under it", "type", "integer", "control", "range", "default", 400, "validation", Map("min", 0, "max", 1500, "step", 50), "section", "Workspaces"),
        Map("key", "MiddleClickAction", "label", "Middle click on a window", "description", "In the overview", "type", "string", "control", "select", "options", middleActions, "default", "close", "section", "Workspaces"),
        Map("key", "ShiftMiddleClickAction", "label", "Shift and middle click on a window", "description", "In the overview", "type", "string", "control", "select", "options", middleActions, "default", "pin", "section", "Workspaces"),
        Map("key", "DockEnabled", "label", "Dock", "description", "A small bar at the edge of the screen with the windows of the current workspace", "type", "boolean", "control", "checkbox", "default", true, "section", "Dock"),
        Map("key", "DockInOverview", "label", "Dock in the overview", "description", "The dock stays open above the overview, and the map makes room for it. A click on a window there closes the overview and opens the window. From the next open", "type", "boolean", "control", "checkbox", "default", true, "section", "Dock"),
        Map("key", "DockEdge", "label", "Dock edge", "description", "The edge of the primary monitor. In the Rust version you can also drag the dock with the mouse to another edge or monitor; Esc puts it back", "type", "string", "control", "select", "options", [Map("value", "left", "label", "Left"), Map("value", "top", "label", "Top"), Map("value", "right", "label", "Right"), Map("value", "bottom", "label", "Bottom")], "default", "left", "section", "Dock"),
        Map("key", "DockPlace", "label", "Dock place along the edge (%)", "description", "Only in the Rust version. From the left or top end (0) to the other end (100). 50 is the middle. A drag of the dock changes it too", "type", "number", "control", "range", "default", 50, "validation", Map("min", 0, "max", 100, "step", 0.1), "section", "Dock"),
        Map("key", "DockView", "label", "Dock view", "description", "Icons, or Stage: live pictures of the windows, and the window under the pointer comes above the others for a moment, without the focus. A click keeps it in front", "type", "string", "control", "select", "options", [Map("value", "Icons", "label", "Icons"), Map("value", "Stage", "label", "Stage")], "default", "Icons", "section", "Dock"),
      Map("key", "DockStageSize", "label", "Dock picture width (px)", "description", "In the Stage view. With many windows the pictures get smaller", "type", "integer", "control", "range", "default", 160, "validation", Map("min", 80, "max", 320, "step", 10), "section", "Dock"),
      Map("key", "DockStageDelay", "label", "Dock window delay (ms)", "description", "In the Stage view: how long the pointer rests on a picture before its window comes forward", "type", "integer", "control", "range", "default", 200, "validation", Map("min", 0, "max", 1000, "step", 50), "section", "Dock"),
      Map("key", "DockIconSize", "label", "Dock icon size (px)", "type", "integer", "control", "range", "default", 40, "validation", Map("min", 16, "max", 64, "step", 4), "section", "Dock"),
        Map("key", "DockMagnify", "label", "Dock magnification (%)", "description", "The size of the icon under the pointer. 100 is off", "type", "integer", "control", "range", "default", 150, "validation", Map("min", 100, "max", 200, "step", 10), "section", "Dock"),
        Map("key", "DockOverviewButton", "label", "Dock overview button", "description", "The first button of the dock opens and closes the overview of the workspaces", "type", "boolean", "control", "checkbox", "default", true, "section", "Dock"),
        Map("key", "DockDeskColor", "label", "Dock workspace color", "description", "The color of the active workspace (Name and color in the overview): on its tile of the overview button, or as a light tint and rim of the dock. Without a color the accent color stays", "type", "string", "control", "select", "options", [Map("value", "Icon", "label", "Overview button", "short", "Button"), Map("value", "Dock", "label", "Dock"), Map("value", "Off", "label", "Off")], "default", "Icon", "section", "Dock"),
        Map("key", "DockGlass", "label", "Dock glass", "description", "Blur the windows behind the dock. Not in a remote session", "type", "boolean", "control", "checkbox", "default", true, "section", "Dock"),
        Map("key", "DockAutoHide", "label", "Hide the dock", "description", "It comes when the pointer rests at the edge", "type", "boolean", "control", "checkbox", "default", true, "section", "Dock"),
        Map("key", "FocusRequests", "label", "Ask in the dock before a switch", "description", "When a window of another workspace takes the focus by itself, stay here and show it in the dock. The taskbar, Alt+Tab, the tray and the overview still switch", "type", "boolean", "control", "checkbox", "default", true, "section", "Dock"),
        button("Move", "send to a workspace", false), button("Everywhere", "show on all workspaces", false), button("Pin", "keep on top", false), button("Minimize", "minimize"), button("Maximize", "maximize and places"), button("Close", "close")
      ],
      "actions", [
        Map("action", "ToggleWorkspaceOverview", "label", "Open or close the workspace overview", "description", "Click a window or a workspace to go there. Drag a window to move it, or with the right button to resize it. Snapping, the quick position key and the sticky key are the ones of WinDrag; with both keys the other windows make room. A right click opens the menu of the window and its workspace", "params", []),
        Map("action", "ToggleProgramEverywhere", "label", "Program on all workspaces, or not", "description", "Adds the program of the window to the window list AllWorkspaces, or takes it out. Its windows are then on all workspaces, also after a restart. It takes no focus, so a launcher such as Flow Launcher stays open", "params", [Map("name", "target", "label", "Window", "type", "string", "control", "select", "options", [Map("value", "active", "label", "Active window"), Map("value", "cursor", "label", "Window under the pointer")], "default", "active")]),
        Map("action", "MakeWindowRule", "label", "Make a window rule", "description", "Opens the overview with a card for a rule of the window: open on a workspace, on all workspaces, do not manage, or close at once. The windows that appeared lately are there too, also the ones that are gone. The rules are window lists: OnWorkspace1 to 8, AllWorkspaces, NotManaged, AutoClose", "params", [Map("name", "target", "label", "Window", "type", "string", "control", "select", "options", [Map("value", "active", "label", "Active window"), Map("value", "cursor", "label", "Window under the pointer")], "default", "active")]),
        Map("action", "SwitchWorkspace", "label", "Switch workspace", "description", "1 is the top one, then clockwise to 8", "params", [Map("name", "workspace", "label", "Workspace", "description", "1 to 8", "type", "integer", "default", 1, "validation", Map("min", 1, "max", 8, "step", 1))])
      ]
    )
  }

  _init() {
    this.__ApplyDefaultConfig()
    this._statePath := A_ScriptDir "\workspaces.state"
    this._windows := WorkspaceWindows()
    this._switcher := WorkspaceSwitcher(this._windows)
    this._overview := WorkspaceOverview(this._switcher, this._windows)
    this._overview.OnDirection := ObjBindMethod(this, "_onDirection")
    this._overview.ReadSettings := ObjBindMethod(this, "_readOverviewSettings")
    this._overview.OnSetting := (pluginId, key, value) => this.App.SavePluginSetting(pluginId, key, jsongo.Stringify(value))
    this._overview.OnAllSettings := () => this.App.GUI.ShowSettings("plugin-Workspaces")
    this._overview.AnimationMs := this.Config["OverviewAnimationMs"]
    quick := this._overview.Quick := WorkspaceQuick()
    quick.OnSave := (text) => this.App.SavePluginSetting("Workspaces", "QuickItems", jsongo.Stringify(text))
    quick.RunAction := (action) => this.App.RunAction(action)
    quick.ReadSetting := (pluginId, key) => this.App._findPluginInstanceById(pluginId).Config[key]
    quick.SaveSetting := (pluginId, key, value) => this.App.SavePluginSetting(pluginId, key, jsongo.Stringify(value))
    quick.ShowSettings := () => this.App.GUI.ShowSettings()
    this._directions := 0
    this._goTimer := ObjBindMethod(this, "_go")
    this._saveTimer := ObjBindMethod(this, "_save")
    this._tray := WorkspaceTray(this._switcher)
    this._tray.OnClick := ObjBindMethod(this, "ToggleWorkspaceOverview")
    this._tray.OnSwitch := ObjBindMethod(this, "SwitchWorkspace")
    this._tray.OnHide := () => this.App.SavePluginSetting("Workspaces", "TrayIcon", "false")
    this._switcher.OnChanged := () => (SetTimer(this._saveTimer, -Workspaces.SAVE_DELAY_MS), this._tray.Refresh())
    this._switcher.OnLog := (text) => this.outputDebugLine(AKPlugin.LOG_INFO, text)
    this._everywhereText := "", this._everywhereFound := Map()
    this._switcher.IsEverywhere := ObjBindMethod(this, "_isProgramEverywhere")
    this._rulesText := "", this._rulesFound := Map(), this._rules := []
    this._switcher.RuleOf := ObjBindMethod(this, "_workspaceRuleOf")
    this._watch := WorkspaceRules()
    this._watch.ReadList := ObjBindMethod(this, "_listText")
    this._watch.OnLog := (text) => this.outputDebugLine(AKPlugin.LOG_INFO, text, Map("source", "Workspaces"))
    this._watch.OnClosed := ObjBindMethod(this, "_onRuleClosed")
    this._windows.IsIgnored := ObjBindMethod(this._watch, "IsIgnored")
    this._watch.Start()
    if (FileExist(this._statePath))
      this._switcher.Restore(FileRead(this._statePath, "UTF-8"))
    ; The monitors can differ from the last run.
    this._switcher.Relayout()
    this._eventCallback := CallbackCreate(ObjBindMethod(this, "_onForegroundEvent"), , 7)
    ; Only the change of the active window. No other event is needed. Windows of Haribol count too (no WINEVENT_SKIPOWNPROCESS): its tray menu and settings window take the focus, and the window that Windows picks after them is not a choice of the user.
    this._eventHook := DllCall("SetWinEventHook", "UInt", 3, "UInt", 3, "Ptr", 0, "Ptr", this._eventCallback, "UInt", 0, "UInt", 0, "UInt", 0, "Ptr")
    ; Windows moves windows when a monitor changes. Put them back when it is done, in the layout of the new monitors.
    this._relayoutTimer := ObjBindMethod(this._switcher, "Relayout")
    OnMessage(0x7E, (*) => SetTimer(this._relayoutTimer, -1500))
    ; Windows can move in many ways (WinDrag, the overview, the programs), and only the place before a change of the monitors counts. So look now and then.
    SetTimer(ObjBindMethod(this._switcher, "Snapshot"), Workspaces.SNAPSHOT_MS)
    OnExit(ObjBindMethod(this, "_onExit"))
    this._bindKeys("On")
    this._dock := WorkspaceDock(this._switcher, this._windows)
    ; With DockInOverview the dock stays above the overview, and a click on a window there closes the overview and opens the window.
    this._dock.IsBlocked := () => this._overview.IsOpen && !this.Config["DockInOverview"]
    this._dock.IsHeld := () => this._overview.IsOpen && this.Config["DockInOverview"]
    this._dock.OnPick := (windowHwnd, workspace) => this._overview.IsOpen && (this._overview.Close(Max(this._switcher.WorkspaceOf(windowHwnd), 0) || workspace, windowHwnd), true)
    this._dock.OnOpen := ObjBindMethod(this, "_openRequest")
    this._dock.OnOverview := ObjBindMethod(this, "ToggleWorkspaceOverview")
    this._dock.OnProgramEverywhere := this._overview.OnProgramEverywhere := ObjBindMethod(this, "_toggleProgram")
    this._dock.IsProgramEverywhere := this._overview.IsProgramEverywhere := ObjBindMethod(this, "_isProgramEverywhere")
    this._dock.OnProgramWorkspace := this._overview.OnProgramWorkspace := ObjBindMethod(this, "_toggleProgramWorkspace")
    this._dock.ProgramWorkspaceOf := this._overview.ProgramWorkspaceOf := ObjBindMethod(this, "_workspaceRuleOf")
    this._overview.RuleWindows := ObjBindMethod(this, "_ruleWindows")
    this._overview.RulePreview := ObjBindMethod(this, "_rulePreview")
    this._overview.RuleSave := ObjBindMethod(this, "_ruleSave")
    this._dock.OnMakeRule := (windowHwnd) => this._overview.OpenRule(windowHwnd)
    this._applyDock()
    if (this.Config["TrayIcon"])
      this._tray.Start()
    ; A window that flashes on the taskbar wants the user (HSHELL_FLASH).
    DllCall("RegisterShellHookWindow", "Ptr", A_ScriptHwnd)
    OnMessage(DllCall("RegisterWindowMessage", "Str", "SHELLHOOK", "UInt"), ObjBindMethod(this, "_onShellMessage"))
    SetTimer(ObjBindMethod(this._overview, "Prepare"), -Workspaces.PREPARE_DELAY_MS)
    ; The helper for windows of admin programs is ready before the first switch.
    WorkspaceWindows.StartAdminMover()
  }

  OnConfigChanged(key, value) {
    if (key = "OverviewAnimationMs")
      this._overview.AnimationMs := value
    else if (key = "SwitchModifier") {
      this._bindKeys("Off")
      this._bindKeys("On")
    }
    else if (InStr(key, "Dock") = 1 || key = "FocusRequests") {
      this._applyDock()
      ; A switch of the quick panel can change the dock while the overview is open: the new dock windows must come above it again.
      if (this._overview.IsOpen && this._isDockInOverview())
        this._dock.Refresh(), this._dock.Raise()
    }
    else if (key = "TrayIcon")
      value ? this._tray.Start() : this._tray.Stop()
  }

  ; Requests need the dock: without it a window that takes the focus brings the user to its workspace.
  _applyDock() {
    this._dock.Stop()
    this._switcher.OnRequest := 0
    if (!this.Config["DockEnabled"])
      return
    this._dock.Settings := {Edge: this.Config["DockEdge"], Size: this.Config["DockIconSize"], AutoHide: this.Config["DockAutoHide"], Magnify: this.Config["DockMagnify"], Glass: this.Config["DockGlass"], OverviewButton: this.Config["DockOverviewButton"], View: this.Config["DockView"], StageSize: this.Config["DockStageSize"], StageDelay: this.Config["DockStageDelay"], DeskColor: this.Config["DockDeskColor"]}
    if (this.Config["FocusRequests"])
      this._switcher.OnRequest := ObjBindMethod(this._dock, "Request")
    this._dock.Start()
  }

  _openRequest(windowHwnd, workspace) {
    if (this._overview.IsOpen)
      return
    ; The window can be on another workspace now.
    current := this._switcher.WorkspaceOf(windowHwnd)
    this._switcher.Switch(current > 0 ? current : workspace, windowHwnd)
    this._dock.Refresh()
  }

  _onShellMessage(wParam, lParam, *) {
    ; HSHELL_REDRAW: the title of a window on the taskbar changed.
    if (wParam = 6)
      return (this._watch.OnTitleChanged(lParam), this._switcher.OnTitleChanged(lParam))
    if (wParam != 0x8006 || !this._switcher.OnRequest)
      return
    workspace := this._switcher.WorkspaceOf(lParam)
    if (workspace > 0 && workspace != this._switcher.Active)
      this._dock.Request(lParam, workspace)
  }

  ToggleWorkspaceOverview() {
    if (this._overview.IsOpen)
      this._overview.Close()
    else {
      this._overview.Open()
      if (this._overview.IsOpen && this._isDockInOverview())
        this._dock.Refresh(), this._dock.Raise()
    }
  }

  _isDockInOverview() => this.Config["DockEnabled"] && this.Config["DockInOverview"]

  SwitchWorkspace(workspace:=1) {
    workspace := Min(8, Max(1, Integer(workspace)))
    if (this._overview.IsOpen) {
      this._overview.Close(workspace)
      return
    }
    if (workspace = this._switcher.Active)
      return
    startedAt := A_TickCount
    this._switcher.Switch(workspace)
    this.App.outputDebugLine(AKApp.LOG_DEBUG, "Switch to workspace " workspace ": " A_TickCount - startedAt " ms", Map("source", "Workspaces"))
    this._dock.Refresh()
  }

  ToggleProgramEverywhere(target:="active") {
    if (target = "cursor")
      MouseGetPos(, , &windowHwnd)
    else
      windowHwnd := WinExist("A")
    this._toggleProgram(windowHwnd, true)
  }

  ; True for a window of the list AllWorkspaces. The answer for each window is kept until the list changes, so a switch reads no program names.
  _isProgramEverywhere(windowHwnd) {
    lists := this.App.Config.Has("BLOCKLISTS") ? this.App.Config["BLOCKLISTS"] : Map()
    listText := lists.Has(Workspaces.EVERYWHERE_LIST) ? "" lists[Workspaces.EVERYWHERE_LIST] : ""
    if (listText != this._everywhereText || this._everywhereFound.Count > 1000)
      this._everywhereText := listText, this._everywhereFound := Map()
    if (listText = "")
      return false
    if (!this._everywhereFound.Has(windowHwnd))
      this._everywhereFound[windowHwnd] := this.App.IsInBlocklist(Workspaces.EVERYWHERE_LIST, windowHwnd)
    return this._everywhereFound[windowHwnd]
  }

  ; The workspace of the window lists OnWorkspace1 to OnWorkspace8, or 0. The narrowest entry wins, at the same narrowness the lower number. The answer for a window is kept until a list changes; fresh reads it again (its title changed).
  _workspaceRuleOf(windowHwnd, fresh:=false) {
    lists := this.App.Config.Has("BLOCKLISTS") ? this.App.Config["BLOCKLISTS"] : Map()
    text := ""
    loop 8
      text .= (lists.Has("OnWorkspace" A_Index) ? "" lists["OnWorkspace" A_Index] : "") "`n"
    if (text != this._rulesText || this._rulesFound.Count > 1000) {
      this._rulesText := text, this._rulesFound := Map(), this._rules := []
      loop 8
        this._rules.Push(WindowPatterns.ParseList(StrSplit(text, "`n")[A_Index]))
    }
    if (Trim(text, "`n") = "" || !windowHwnd)
      return 0
    if (fresh || !this._rulesFound.Has(windowHwnd)) {
      found := 0, best := 0
      for workspace, patterns in this._rules {
        if ((pattern := WindowPatterns.Best(patterns, windowHwnd, WindowReader)) && (!best || WindowPatterns.Narrowness(pattern) > WindowPatterns.Narrowness(best)))
          found := workspace, best := pattern
      }
      this._rulesFound[windowHwnd] := found
    }
    return this._rulesFound[windowHwnd]
  }

  ; The entry of a window for a rule: the program, and for a program that runs many different programs (a script host, a runtime, a web view) also the title.
  static SHARED_PROGRAMS := ["AutoHotkey.exe", "AutoHotkey32.exe", "AutoHotkey64.exe", "AutoHotkeyUX.exe", "python.exe", "pythonw.exe", "node.exe", "bun.exe", "deno.exe", "java.exe", "javaw.exe", "electron.exe", "msedgewebview2.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "wscript.exe", "cscript.exe", "rundll32.exe", "dllhost.exe", "ApplicationFrameHost.exe"]
  static RuleEntry(program, title) {
    for shared in Workspaces.SHARED_PROGRAMS {
      if (shared = program && Trim(title) != "")
        return "exe:" program " +title:" StrReplace(Trim(title), ",", " ")
    }
    return "exe:" program
  }

  ; The entries of a list without the given ones, and if the entry was there.
  _listWithout(listName, entry, &had) {
    lists := this.App.Config.Has("BLOCKLISTS") ? this.App.Config["BLOCKLISTS"] : Map()
    entries := [], had := false
    if (!lists.Has(listName))
      return 0
    for pattern in WindowPatterns.ParseList("" lists[listName]) {
      if (WindowPatterns.Text(pattern) = entry)
        had := true
      else
        entries.Push(WindowPatterns.Text(pattern))
    }
    return entries
  }

  ; "Make a rule": the card in the overview, for the active window or the window under the pointer.
  MakeWindowRule(target:="active") {
    if (target = "cursor")
      MouseGetPos(, , &windowHwnd)
    else
      windowHwnd := WinExist("A")
    this._overview.OpenRule(windowHwnd ? this._windows.RootOf(windowHwnd) : 0)
  }

  ; The windows that appeared lately, the newest first and the given window at the top, one entry for each window.
  _ruleWindows(windowHwnd) {
    list := [], seen := Map()
    if (windowHwnd && WinExist(windowHwnd) && this._windows.ProcessOf(windowHwnd) != ProcessExist()) {
      try list.Push(Map("id", windowHwnd, "time", FormatTime(, "HH:mm:ss"), "program", WinGetProcessName(windowHwnd), "className", WinGetClass(windowHwnd), "title", WinGetTitle(windowHwnd), "open", 1))
      seen[windowHwnd] := true
    }
    loop this._watch.Recent.Length {
      entry := this._watch.Recent[this._watch.Recent.Length - A_Index + 1]
      if (seen.Has(entry.Hwnd))
        continue
      seen[entry.Hwnd] := true
      list.Push(Map("id", entry.Hwnd, "time", FormatTime(entry.Time, "HH:mm:ss"), "program", entry.Program, "className", entry.Class, "title", entry.Title, "open", WinExist(entry.Hwnd) ? 1 : 0))
    }
    return list
  }

  ; The open windows of other programs that fit the entry, and why it cannot be saved.
  _rulePreview(entryText) {
    matches := [], problem := ""
    patterns := WindowPatterns.Parse([entryText])
    if (patterns.Length && patterns[1].HasOwnProp("problem"))
      problem := patterns[1].problem
    else if (patterns.Length) {
      for window in WindowReader.OpenWindows() {
        if (WindowPatterns.Matches(patterns, window.hwnd, WindowReader) && matches.Length < 50)
          matches.Push(window.title)
      }
    }
    return {matches: matches, problem: problem}
  }

  ; Saves the rule of the card. One rule for each entry: it leaves the other lists of the workspaces, AllWorkspaces, NotManaged and AutoClose first. Gives "" or why not.
  _ruleSave(json) {
    try request := jsongo.Parse(json)
    catch
      return "The rule could not be read."
    if !(request is Map)
      return "The rule could not be read."
    entry := Trim(request.Get("entry", "")), action := request.Get("action", ""), workspace := Integer(request.Get("workspace", 0))
    patterns := WindowPatterns.Parse([entry])
    if (patterns.Length != 1)
      return "Choose at least one part of the window."
    if (patterns[1].HasOwnProp("problem"))
      return patterns[1].problem
    entry := WindowPatterns.Text(patterns[1])
    listName := action = "workspace" && workspace >= 1 && workspace <= 8 ? "OnWorkspace" workspace : action = "everywhere" ? Workspaces.EVERYWHERE_LIST : action = "ignore" ? WorkspaceRules.IGNORE_LIST : action = "close" ? WorkspaceRules.CLOSE_LIST : ""
    if (listName = "")
      return "Choose what the rule does."
    if (action = "close" && (problem := WindowLists.CloseProblem(patterns[1])) != "")
      return problem
    for other in ["OnWorkspace1", "OnWorkspace2", "OnWorkspace3", "OnWorkspace4", "OnWorkspace5", "OnWorkspace6", "OnWorkspace7", "OnWorkspace8", Workspaces.EVERYWHERE_LIST, WorkspaceRules.IGNORE_LIST, WorkspaceRules.CLOSE_LIST] {
      if (other != listName && (entries := this._listWithout(other, entry, &had)) && had)
        this._saveList(other, entries)
    }
    entries := this._listWithout(listName, entry, &had)
    entries := entries ? entries : []
    entries.Push(entry)
    result := this._saveList(listName, entries)
    try {
      answer := result is String ? jsongo.Parse(result) : result
      if (answer is Map && answer.Has("ok") && !answer["ok"])
        return answer.Get("error", "The rule could not be saved.")
    }
    this.outputDebugLine(AKPlugin.LOG_INFO, "Window rule " entry " in the list " listName, Map("source", "Workspaces"))
    this.ToolTip("Rule saved: " entry, , , 1500)
    this._dock.Refresh()
    return ""
  }

  _listText(listName) {
    lists := this.App.Config.Has("BLOCKLISTS") ? this.App.Config["BLOCKLISTS"] : Map()
    return lists.Has(listName) ? "" lists[listName] : ""
  }

  ; A rule closed a window: a short note. A click on it takes the entry out of AutoClose.
  _onRuleClosed(entryText, program, title) {
    this.App.ShowInfo(program ": " title "`nClick here to turn this rule off: " entryText, "Closed by a window rule", 6000, "info", (*) => this._dropRule(WorkspaceRules.CLOSE_LIST, entryText))
  }

  _dropRule(listName, entryText) {
    if ((entries := this._listWithout(listName, entryText, &had)) && had) {
      this._saveList(listName, entries)
      this.outputDebugLine(AKPlugin.LOG_INFO, "The user turned off the window rule " entryText " of " listName, Map("source", "Workspaces"))
      this.ToolTip("Rule off: " entryText, , , 1500)
    }
  }

  _saveList(listName, entries) {
    lists := this.App.Config.Has("BLOCKLISTS") ? this.App.Config["BLOCKLISTS"] : Map()
    return this.App.SaveWindowList(lists.Has(listName) ? listName : "", listName, jsongo.Stringify(entries))
  }

  ; One rule for each program: on all workspaces, on one workspace or none. This takes the entry out of the workspace lists, except keep.
  _dropWorkspaceRules(entry, keep:=0) {
    loop 8 {
      if (A_Index != keep && (entries := this._listWithout("OnWorkspace" A_Index, entry, &had)) && had)
        this._saveList("OnWorkspace" A_Index, entries)
    }
  }

  ; "Always open on this workspace": the program of the window goes into the list of its workspace, or out of it.
  _toggleProgramWorkspace(windowHwnd) {
    root := windowHwnd ? this._windows.RootOf(windowHwnd) : 0
    program := "", title := ""
    try program := WinGetProcessName(root), title := WinGetTitle(root)
    workspace := this._switcher.WorkspaceOf(root)
    if (program = "" || workspace < 1 || this._windows.ProcessOf(root) = ProcessExist())
      return
    entry := Workspaces.RuleEntry(program, title), listName := "OnWorkspace" workspace
    entries := this._listWithout(listName, entry, &had)
    if (!had && (entries := this._listWithout(listName, "exe:" program, &hadProgram)) && hadProgram)
      entry := "exe:" program, had := true
    if (had)
      this._saveList(listName, entries)
    else {
      this._dropWorkspaceRules(entry, workspace)
      if ((everywhere := this._listWithout(Workspaces.EVERYWHERE_LIST, entry, &wasEverywhere)) && wasEverywhere)
        this._saveList(Workspaces.EVERYWHERE_LIST, everywhere), this._switcher.SetEverywhere(root, false)
      entries := entries ? entries : []
      entries.Push(entry)
      this._saveList(listName, entries)
    }
    this._dock.Refresh()
    this.outputDebugLine(AKPlugin.LOG_INFO, entry (had ? " opens on any workspace again" : " opens on workspace " workspace), Map("source", "Workspaces"))
  }

  ; The program of the window goes into the list AllWorkspaces, or out of it. Its windows follow at once: a window that is away comes back. withTip: a short note near the pointer, without the focus.
  _toggleProgram(windowHwnd, withTip:=false) {
    root := windowHwnd ? this._windows.RootOf(windowHwnd) : 0
    program := ""
    try program := WinGetProcessName(root)
    if (program = "" || this._windows.ProcessOf(root) = ProcessExist())
      return withTip ? this.ToolTip("No window of a program here", , , 1500) : 0
    ; This also reads the text of the list.
    this._isProgramEverywhere(root)
    entries := [], isRemoved := false
    for entry in StrSplit(this._everywhereText, ",") {
      if (Trim(entry) = "")
        continue
      if (Trim(entry) = "exe:" program)
        isRemoved := true
      else
        entries.Push(Trim(entry))
    }
    if (!isRemoved)
      entries.Push("exe:" program), this._dropWorkspaceRules("exe:" program)
    this.App.SaveWindowList(Workspaces.EVERYWHERE_LIST, Workspaces.EVERYWHERE_LIST, jsongo.Stringify(entries))
    isStill := this._isProgramEverywhere(root)
    for window in this._switcher.Read() {
      if (isRemoved && !isStill && this._windows.ProcessOf(window.Root) = this._windows.ProcessOf(root))
        this._switcher.SetEverywhere(window.Hwnd, false)
    }
    this._switcher.Arrange()
    this._dock.Refresh()
    this.outputDebugLine(AKPlugin.LOG_INFO, program (isStill ? " is on all workspaces" : " is on one workspace again"), Map("source", "Workspaces"))
    if (withTip)
      this.ToolTip(isStill ? program ": on all workspaces" (isRemoved ? " (another entry of the list " Workspaces.EVERYWHERE_LIST ")" : "") : program ": on one workspace again", , , 1500)
  }

  ; The settings in the middle of the overview, from the descriptors: the ones of this plugin that have a control there, and the snapping of WinDrag when it runs.
  _readOptions() {
    options := []
    for pluginId in ["Workspaces", "WinDrag"] {
      plugin := this.App._findPluginInstanceById(pluginId)
      if (!plugin)
        continue
      for field in plugin.__DescribePlugin()["config"] {
        if (plugin = this ? !field.Has("control") : !ArrayContains(Workspaces.DRAG_SETTINGS, field["key"]))
          continue
        option := field.Clone()
        option["plugin"] := pluginId, option["value"] := plugin.Config[field["key"]]
        options.Push(option)
      }
    }
    return options
  }

  ; The overview drags windows with the settings of WinDrag. When that plugin never ran, its defaults count.
  _readOverviewSettings() {
    section := this.App.Config.Has("WinDrag") ? this.App.Config["WinDrag"] : Map()
    read(key, fallback) => section.Has(key) ? section[key] : fallback
    ; Windows that are always on top have the border color of WindowManager.
    borders := this.App.Config.Has("WindowManager") ? this.App.Config["WindowManager"] : Map()
    buttons := []
    for name in Workspaces.WINDOW_BUTTONS {
      if (this.Config["WindowButton" name])
        buttons.Push(StrLower(name))
    }
    return {
      Screen: read("EnableSnapping", 1) ? read("SnappingDistance", 10) : 0,
      Windows: read("SnapToWindows", 1) ? read("SnapToWindowsDistance", 20) : 0,
      Resistance: read("ResizeAxisThreshold", 50),
      QuickKey: ResolveHotkeyStateKeyName(read("QuickPositionHotkey", "LCtrl")),
      StickyKey: ResolveHotkeyStateKeyName(read("StickyResizeModifier", "LShift")),
      Color: read("OverlayColor", "2080DD"),
      Pinned: Format("{:06X}", Integer(StrReplace(borders.Has("WindowOnTopBorderColor") ? borders["WindowOnTopBorderColor"] : "0xAACCFF", "#", "0x")) & 0xFFFFFF),
      Outline: this.Config["OutlineActiveWindow"],
      Buttons: buttons,
      Options: this._readOptions(),
      Middle: this.Config["MiddleClickAction"],
      ShiftMiddle: this.Config["ShiftMiddleClickAction"],
      Gap: this.Config["OverviewGap"],
      DockRoom: this._isDockInOverview() ? this._dock.Room() : 0,
      QuickPanel: this.Config["QuickPanel"],
      QuickItems: this.Config["QuickItems"],
      MenuOpen: this.Config["OverviewMenuOpen"]
    }
  }

  _bindKeys(state) {
    if (state = "On")
      this._boundModifier := this.Config["SwitchModifier"]
    HotIf()
    for keyName, direction in Workspaces.DIRECTION_KEYS
      Hotkey(this._boundModifier keyName, ObjBindMethod(this, "_onDirection", direction), state)
  }

  ; Keys that are still down count too: hold W and press D for the top right corner.
  _onDirection(direction, *) {
    this._directions |= direction
    for keyName, heldDirection in Workspaces.DIRECTION_KEYS {
      if (GetKeyState(keyName, "P"))
        this._directions |= heldDirection
    }
    SetTimer(this._goTimer, -Workspaces.CHORD_MS)
  }

  _go() {
    workspace := WorkspaceSwitcher.BY_DIRECTION.Get(this._directions, 0)
    this._directions := 0
    if (workspace)
      this.SwitchWorkspace(workspace)
  }

  ; Leave the callback of Windows at once. The work runs in its own thread.
  _onForegroundEvent(hookHandle, eventId, windowHwnd, *) {
    if (windowHwnd)
      SetTimer(() => this._followForeground(windowHwnd), -1)
  }

  _followForeground(windowHwnd) {
    if (!this._overview.IsOpen) {
      before := this._switcher.Active
      this._switcher.OnForeground(windowHwnd)
      ; For the log file: which window made the switch.
      if (this._switcher.Active != before)
        this.outputDebugLine(AKPlugin.LOG_INFO, "Workspace " before " -> " this._switcher.Active " after the focus on " windowHwnd " " WindowReader.ClassName(windowHwnd) " " WindowReader.Program(windowHwnd), Map("source", "Workspaces"))
      this._dock.Refresh()
    }
    ; Another program took the focus, for example the task manager. The overview is above all windows, so it goes away, and that program keeps the focus.
    else if (this._windows.Foreground() = windowHwnd && this._windows.ProcessOf(windowHwnd) != ProcessExist())
      this._overview.Close(0, 0, true)
  }

  _save() {
    try {
      stateFile := FileOpen(this._statePath, "w", "UTF-8-RAW")
      stateFile.Write(this._switcher.Serialize())
      stateFile.Close()
    }
  }

  ; A reload starts this plugin again at once, so the windows stay where they are. Every other exit brings them back.
  _onExit(reason, *) {
    DllCall("UnhookWinEvent", "Ptr", this._eventHook)
    this._watch.Stop()
    this._dock.Stop()
    this._tray.Stop()
    if ((reason != "Reload" && reason != "Single") || ArrayContains(this.App._getDisabledPlugins(), "Workspaces"))
      this._switcher.ShowAll()
    this._save()
  }
}
