#Include ..\..\lib\LayeredPaint.ahk
; A second icon in the tray: an arrow from the middle towards the active workspace, in its color. A click opens and closes the overview, the right click has the workspaces. The main icon of Haribol stays as it is.
class WorkspaceTray {
  ; The callback message of the icon, to the hidden window of this class.
  static MESSAGE := 0x8051
  ; NOTIFYICONDATAW of Windows Vista and later, 64 bit.
  static DATA_SIZE := 976
  ; Column and row of each workspace on the map, as in WorkspaceOverview.CELLS.
  static CELLS := [[1, 0], [2, 0], [2, 1], [2, 2], [1, 2], [0, 2], [0, 1], [0, 0]]

  ; Called when the user clicks the icon.
  OnClick := 0
  ; Called with a workspace from the menu.
  OnSwitch := 0
  ; Called when the user hides the icon from its menu.
  OnHide := 0

  __New(switcher) {
    this._switcher := switcher
    this._gui := 0, this._icon := 0, this._shown := ""
    this._updateTimer := ObjBindMethod(this, "_update")
    this._onMessage := ObjBindMethod(this, "_onIconMessage")
    this._onTaskbar := ObjBindMethod(this, "_onTaskbarCreated")
    this._taskbarMessage := DllCall("RegisterWindowMessage", "Str", "TaskbarCreated", "UInt")
  }

  IsShown => !!this._gui

  Start() {
    if (this._gui)
      return
    this._gui := Gui("+ToolWindow -Caption")
    OnMessage(WorkspaceTray.MESSAGE, this._onMessage)
    OnMessage(this._taskbarMessage, this._onTaskbar)
    this._shown := ""
    this._update()
  }

  Stop() {
    if (!this._gui)
      return
    SetTimer(this._updateTimer, 0)
    OnMessage(WorkspaceTray.MESSAGE, this._onMessage, 0)
    OnMessage(this._taskbarMessage, this._onTaskbar, 0)
    this._notify(2, false)
    this._gui.Destroy(), this._gui := 0
    if (this._icon)
      DllCall("DestroyIcon", "Ptr", this._icon), this._icon := 0
  }

  ; After a change of the workspaces. The work runs after the switch, and only a new workspace, name or color draws the icon again.
  Refresh() {
    if (this._gui)
      SetTimer(this._updateTimer, -50)
  }

  _update() {
    if (!this._gui)
      return
    active := this._switcher.Active, look := this._switcher.LookOf(active)
    key := active "|" look.Color "|" look.Name "|" WorkspaceTray.IsLightTaskbar()
    if (key = this._shown)
      return
    isNew := this._shown = ""
    old := this._icon
    this._icon := WorkspaceTray.Draw(active, look.Color, DllCall("GetSystemMetrics", "Int", 49), WorkspaceTray.IsLightTaskbar())
    this._tip := "Workspace " active (look.Name != "" ? ": " look.Name : "")
    if (this._notify(isNew ? 0 : 1, true) || isNew)
      this._shown := key
    if (old)
      DllCall("DestroyIcon", "Ptr", old)
  }

  ; NIM_ADD 0, NIM_MODIFY 1, NIM_DELETE 2. A modify of an icon that Explorer lost adds it again.
  _notify(command, withIcon) {
    data := Buffer(WorkspaceTray.DATA_SIZE, 0)
    NumPut("UInt", WorkspaceTray.DATA_SIZE, data, 0)
    NumPut("Ptr", this._gui.Hwnd, data, 8)
    NumPut("UInt", 1, data, 16)
    if (withIcon) {
      ; NIF_MESSAGE | NIF_ICON | NIF_TIP
      NumPut("UInt", 7, "UInt", WorkspaceTray.MESSAGE, data, 20)
      NumPut("Ptr", this._icon, data, 32)
      StrPut(SubStr(this._tip, 1, 127), data.Ptr + 40, 128, "UTF-16")
    }
    isDone := DllCall("shell32\Shell_NotifyIconW", "UInt", command, "Ptr", data)
    if (!isDone && command = 1)
      isDone := DllCall("shell32\Shell_NotifyIconW", "UInt", 0, "Ptr", data)
    return isDone
  }

  ; Explorer started again: its tray has no icons of other programs any more.
  _onTaskbarCreated(*) {
    if (!this._gui)
      return
    this._shown := ""
    this._update()
  }

  _onIconMessage(wParam, lParam, message, windowHwnd) {
    if (!this._gui || windowHwnd != this._gui.Hwnd)
      return
    ; WM_LBUTTONUP: a click. WM_RBUTTONUP: the menu.
    if (lParam = 0x202 && this.OnClick)
      SetTimer(() => this.OnClick.Call(), -1)
    else if (lParam = 0x205)
      SetTimer(ObjBindMethod(this, "_showMenu"), -1)
    return 0
  }

  _showMenu() {
    commands := Menu()
    loop 8 {
      look := this._switcher.LookOf(A_Index)
      label := A_Index ". " (look.Name != "" ? StrReplace(look.Name, "&", "&&") : "Workspace " A_Index)
      commands.Add(label, ((workspace, *) => this.OnSwitch && this.OnSwitch.Call(workspace)).Bind(A_Index))
      if (A_Index = this._switcher.Active)
        commands.Check(label)
    }
    commands.Add()
    commands.Add("Overview", (*) => this.OnClick && this.OnClick.Call())
    commands.Add("Hide this icon", (*) => this.OnHide && this.OnHide.Call())
    commands.Show()
  }

  ; True when the taskbar of Windows is light.
  static IsLightTaskbar() {
    try return RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "SystemUsesLightTheme") = 1
    return false
  }

  ; The icon of a workspace: a dot in the middle and an arrow towards it, with a thin outline so it shows on a dark and a light taskbar. color: RRGGBB of the workspace or "". size: the small icon size of Windows. Returns an HICON.
  static Draw(workspace, color, size, isLight) {
    canvas := LayeredCanvas(size, size)
    cell := WorkspaceTray.CELLS[workspace]
    directionX := cell[1] - 1, directionY := cell[2] - 1
    length := Sqrt(directionX ** 2 + directionY ** 2)
    directionX /= length, directionY /= length
    ; The tip goes near the edge, or into the corner for a corner workspace.
    middle := size / 2, thickness := Max(1.6, size * 0.13), reach := size / 2 - thickness - 1
    tipX := middle + (cell[1] - 1) * reach, tipY := middle + (cell[2] - 1) * reach
    head := size * 0.26
    ; The two ends of the head: back from the tip and to each side.
    leftX := tipX - (directionX - directionY) * head, leftY := tipY - (directionY + directionX) * head
    rightX := tipX - (directionX + directionY) * head, rightY := tipY - (directionY - directionX) * head
    main := 0xFF000000 | (color != "" ? Integer("0x" color) : isLight ? 0x202020 : 0xFFFFFF)
    outline := isLight && color = "" ? 0x90FFFFFF : 0xA0000000
    dot := size * 0.13
    for pass in [[outline, thickness + 2, dot + 1], [main, thickness, dot]] {
      canvas.FillRound(middle - pass[3], middle - pass[3], 2 * pass[3], 2 * pass[3], pass[3], pass[1])
      canvas.Lines([middle, middle, tipX, tipY], pass[1], pass[2])
      canvas.Lines([leftX, leftY, tipX, tipY, rightX, rightY], pass[1], pass[2])
    }
    icon := canvas.Icon()
    canvas.Dispose()
    return icon
  }
}
