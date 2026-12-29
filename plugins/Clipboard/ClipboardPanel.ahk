#Include ..\..\lib\WebViewHost.ahk
#Include ..\..\lib\WindowLook.ahk
#Include ..\..\lib\WindowInfo.ahk
; The window of the clipboard panel with its web page (ui/src). The page gets no host function and talks through messages only (ui/src/host.ts has the list).
; The start of a web view takes about 0.6 s and its processes use memory, so the window is made at the first open and stays hidden for the rest of the run.
class ClipboardPanel {
  static PAGE := "plugins/Clipboard/ui/dist/index.html"
  ; Sizes for a screen at 100 %.
  static WIDTH := 380
  static WIDE_WIDTH := 960
  static MOUSE_HEIGHT := 620
  static ICON_SIZE := 32
  ; The background of the KoMandir theme (workbench.background). The window and the web view show it until the page has its own colors.
  static BACK_COLOR := "181818"
  ; A short loss of the focus does not close the panel.
  static LEAVE_MS := 120

  ; A page that does not say "ready" in this time loads once more, so the panel does not stay empty.
  static READY_MS := 10000

  ; messageHandler gets each message of the page as a Map. leaveHandler runs when another window gets the focus. warnHandler gets a text for the log.
  ; A parameter with the name onMessage would hide the function OnMessage in this method.
  __New(messageHandler, leaveHandler, warnHandler := "") {
    this._onMessage := messageHandler
    this._onLeave := leaveHandler
    this._onWarn := warnHandler
    this._isReady := false
    this._isReloaded := false
    this._waiting := []
    this._icons := Map()
    this._anchor := {X: 0, Y: 0}
    this.IsOpen := false
    ; True while the user keeps the panel open: it stays when another window gets the focus.
    this.KeepOpen := false
    ; The window that was active before the panel. A paste goes there.
    this.Target := 0
    rules := Map("functions", Map(), "allowsPage", WebViewHost.IsProjectPage.Bind(WebViewHost), "featuresOff", ["AreDefaultContextMenusEnabled", "IsStatusBarEnabled", "IsZoomControlEnabled", "AreBrowserAcceleratorKeysEnabled"], "projectFolder", true)
    this._gui := WebViewHost.Create("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Haribol clipboard", WebViewHost.LoaderSettings(ClipboardPanel.WIDTH, ClipboardPanel.MOUSE_HEIGHT), rules)
    ; Dark, not the light grey of Windows, while the page loads.
    this._gui.BackColor := ClipboardPanel.BACK_COLOR
    this._gui.Control.DefaultBackgroundColor := ClipboardPanel.BACK_COLOR
    this._gui.Control.wv.add_WebMessageReceived(ObjBindMethod(this, "_receive"))
    this._gui.Navigate(ClipboardPanel.PAGE)
    SetTimer(ObjBindMethod(this, "_checkReady"), -ClipboardPanel.READY_MS)
    this._leaveTimer := ObjBindMethod(this, "_leave")
    ; WM_ACTIVATE.
    OnMessage(0x6, ObjBindMethod(this, "_onActivate"))
  }

  Hwnd => this._gui.Hwnd

  ; Shows the panel at the right edge of the monitor with the pointer, or next to the pointer.
  ; The page selects the entry selectId, or the first one.
  Open(atMouse, isWide, selectId := "") {
    activeHwnd := WinExist("A")
    if (activeHwnd != this._gui.Hwnd)
      this.Target := activeHwnd
    previousMode := A_CoordModeMouse
    CoordMode("Mouse", "Screen")
    MouseGetPos(&pointerX, &pointerY)
    CoordMode("Mouse", previousMode)
    this._anchor := {X: pointerX, Y: pointerY}
    this.IsOpen := true
    this.Place(atMouse, isWide)
    this._gui.Control.wvc.MoveFocus(0)
    this.Post("show", "id", selectId)
  }

  ; Sets the place and the size again, for example after a change of the settings. The panel must be open.
  Place(atMouse, isWide) {
    if (!this.IsOpen)
      return
    place := ClipboardPanel.PlaceFor(this._anchor, ClipboardPanel._workAreaAt(this._anchor), A_ScreenDPI / 96, atMouse, isWide)
    this._gui.Show("x" place.Left " y" place.Top " w" place.Width " h" place.Height)
    ; The window gets its size while it is hidden, so the Size event of WebViewGui can be missing.
    WebViewHost.Fit(this._gui)
  }

  ; The rectangle of the panel in screen pixels. workArea is {left, top, right, bottom}. No operating system call.
  static PlaceFor(anchor, workArea, scale, atMouse, isWide) {
    areaWidth := workArea.right - workArea.left, areaHeight := workArea.bottom - workArea.top
    width := Min(areaWidth, Round((isWide ? ClipboardPanel.WIDE_WIDTH : ClipboardPanel.WIDTH) * scale))
    if (!atMouse)
      return {Left: workArea.right - width, Top: workArea.top, Width: width, Height: areaHeight}
    height := Min(areaHeight, Round(ClipboardPanel.MOUSE_HEIGHT * scale))
    return {Left: Max(workArea.left, Min(anchor.X, workArea.right - width)), Top: Max(workArea.top, Min(anchor.Y, workArea.bottom - height)), Width: width, Height: height}
  }

  ; Hides the panel. With returnFocus the window that was active before gets the focus again.
  Close(returnFocus := true) {
    if (!this.IsOpen)
      return
    this.IsOpen := false
    wasActive := WinActive(this._gui.Hwnd)
    this._gui.Hide()
    this.Post("hide")
    if (returnFocus && wasActive && this.Target && WinExist(this.Target))
      try WinActivate(this.Target)
  }

  ; Keys go to the page.
  Focus() {
    try WinActivate(this._gui.Hwnd)
    this._gui.Control.wvc.MoveFocus(0)
  }

  ; The page starts after the window, so early messages wait.
  Post(type, fields*) {
    text := jsongo.Stringify(Map("type", type, fields*))
    if (this._isReady)
      this._gui.Control.wv.PostWebMessageAsJson(text)
    else
      this._waiting.Push(text)
  }

  ; The page keeps the icons, so each program costs time only once.
  PostIcons(programs) {
    for program in programs {
      if (program = "" || this._icons.Has(program))
        continue
      this._icons[program] := true
      try this.Post("icon", "program", program, "url", WindowIcons.Url(WindowIcons.OfProgram(program), ClipboardPanel.ICON_SIZE))
    }
  }

  static _workAreaAt(point) {
    monitors := WindowInfo.Monitors()
    for monitor in monitors {
      if (point.X >= monitor.left && point.X < monitor.right && point.Y >= monitor.top && point.Y < monitor.bottom)
        return monitor.workArea
    }
    return monitors[1].workArea
  }

  _onActivate(wParam, lParam, message, windowHwnd) {
    ; WA_INACTIVE.
    if (windowHwnd = this._gui.Hwnd && !(wParam & 0xFFFF) && this.IsOpen && !this.KeepOpen)
      SetTimer(this._leaveTimer, -ClipboardPanel.LEAVE_MS)
  }

  _checkReady() {
    if (this._isReady)
      return
    if (this._isReloaded) {
      this._warn("The page " ClipboardPanel.PAGE " is still not ready after a second load")
      return
    }
    this._warn("The page " ClipboardPanel.PAGE " did not say ready in " ClipboardPanel.READY_MS // 1000 " s, so it loads again")
    this._isReloaded := true
    try this._gui.Navigate(ClipboardPanel.PAGE)
    SetTimer(ObjBindMethod(this, "_checkReady"), -ClipboardPanel.READY_MS)
  }

  _warn(text) {
    if (this._onWarn)
      this._onWarn.Call(text)
  }

  _leave() {
    if (this.IsOpen && !this.KeepOpen && !WinActive(this._gui.Hwnd))
      this._onLeave.Call()
  }

  ; Leave the callback of the web view at once. The work runs in its own thread.
  _receive(core, args) {
    message := jsongo.Parse(args.WebMessageAsJson)
    if (!(message is Map) || !message.Has("type"))
      return
    if (message["type"] = "ready") {
      this._isReady := true
      for text in this._waiting
        core.PostWebMessageAsJson(text)
      this._waiting := []
    } else
      SetTimer(() => this._onMessage.Call(message), -1)
  }
}
