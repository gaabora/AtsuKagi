; A small notice in the corner of the primary monitor: "A new window opened on workspace ...", with buttons.
; It does not take the focus, so the user can go on typing. One notice shows at a time; a new one replaces it.
class WindowsSyntheticWorkspaceNoticeHost {
  static WIDTH := 380
  static MARGIN := 12
  static TIMEOUT_MS := 20000

  __New() {
    this._gui := 0
    this._closeTimer := this.Close.Bind(this)
    this.LastError := ""
  }

  IsOpen() => IsObject(this._gui)

  Hwnd => IsObject(this._gui) ? this._gui.Hwnd : 0

  ; actions: [{label, callback}]. A click runs the callback and closes the notice.
  Show(title, message, actions, accentColor:="") {
    this.Close()
    width := WindowsSyntheticWorkspaceNoticeHost.WIDTH
    ; WS_EX_NOACTIVATE: the notice must not take the focus from the window the user works in.
    noticeGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 +Border", "Haribol! - Notice")
    noticeGui.BackColor := "202124"
    noticeGui.MarginX := 14
    noticeGui.MarginY := 10
    if (RegExMatch(accentColor, "i)^#?([0-9a-f]{6})$", &color))
      noticeGui.AddProgress("x0 y0 w" width " h4 Background" color[1])
    noticeGui.SetFont("s10 w600 cF1F3F4", "Segoe UI")
    noticeGui.AddText("x14 y14 w" (width - 50) " -Wrap", title)
    closeButton := noticeGui.AddText("x" (width - 30) " y10 w20 h20 Center c9AA0A6", "✕")
    closeButton.OnEvent("Click", (*) => this.Close())
    noticeGui.SetFont("s9 w400 cBDC1C6")
    noticeGui.AddText("x14 y+6 w" (width - 28), message)
    noticeGui.SetFont("s9 w600 c8AB4F8")
    for action in actions {
      link := noticeGui.AddText((A_Index = 1 ? "x14 y+12" : "x+18 yp") " h20", action.label)
      link.OnEvent("Click", this._run.Bind(this, action.callback))
    }
    noticeGui.AddText("x0 y+4 w1 h1")
    noticeGui.Show("Hide AutoSize")
    noticeGui.GetPos(,, &guiWidth, &guiHeight)
    MonitorGetWorkArea(MonitorGetPrimary(), &left, &top, &right, &bottom)
    margin := WindowsSyntheticWorkspaceNoticeHost.MARGIN
    noticeGui.Show("NoActivate x" (right - guiWidth - margin) " y" (bottom - guiHeight - margin))
    this._gui := noticeGui
    SetTimer(this._closeTimer, -WindowsSyntheticWorkspaceNoticeHost.TIMEOUT_MS)
    return true
  }

  _run(callback, *) {
    this.Close()
    try callback.Call()
    catch Error as actionError
      this.LastError := actionError.Message
  }

  Close(*) {
    SetTimer(this._closeTimer, 0)
    if (IsObject(this._gui))
      try this._gui.Destroy()
    this._gui := 0
  }
}
