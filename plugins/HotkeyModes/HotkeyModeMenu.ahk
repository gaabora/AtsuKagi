#Include ..\..\lib\WebViewHost.ahk
; The menu window of a hotkey mode: no title, above the other windows, never active, so keys and focus stay with the program of the user.
; It loads at the start of the app (hidden), so the first mode shows it at once. Its page (ui/src/hotkeyMode.ts) gets the state of the mode
; with the room on the monitor, draws it, and answers with its size; only then the window shows, at the middle of the monitor of the active
; window, in the pixels of that monitor. So it never shows white or at a wrong size. The page is the same in the Rust version.
class HotkeyModeMenu {
  static PAGE := "ui/dist/hotkey-mode.html"
  ; Room around the menu on the monitor, at 96 DPI.
  static MARGIN := 24

  __New(App) {
    this.App := App
    this._isReady := false
    this._waiting := ""
    this._place := 0
    this.IsShown := false
    rules := Map("functions", Map(), "allowsPage", WebViewHost.IsProjectPage.Bind(WebViewHost), "projectFolder", true)
    ; WS_EX_NOACTIVATE: the menu never takes the focus.
    this._gui := WebViewHost.Create("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000000", "Haribol hotkey mode", WebViewHost.LoaderSettings(640, 300), rules)
    this.Hwnd := this._gui.Hwnd
    try this._gui.Control.wv.DefaultBackgroundColor := 0x00000000
    this._gui.Control.wv.add_WebMessageReceived(ObjBindMethod(this, "_receive"))
    this._gui.Navigate(HotkeyModeMenu.PAGE)
  }

  ; Sends the state of the mode. The window shows when the page tells its size.
  ShowState(state, activeHwnd) {
    this._place := HotkeyModeMenu.MonitorPlace(activeHwnd)
    scale := this._place["dpi"] / 96
    state["room"] := Map("width", Floor((this._place["width"] - 2 * HotkeyModeMenu.MARGIN * scale) / scale), "height", Floor((this._place["height"] - 2 * HotkeyModeMenu.MARGIN * scale) / scale))
    state["theme"] := HotkeyModeMenu.ThemeOf(this.App)
    this._post(jsongo.Stringify(state))
  }

  Hide() {
    this.IsShown := false
    this._gui.Hide()
    this._post('{"type":"hide"}')
  }

  _post(text) {
    if this._isReady
      this._gui.Control.wv.PostWebMessageAsJson(text)
    else
      this._waiting := text
  }

  ; Leave the callback of the web view at once.
  _receive(core, args) {
    message := jsongo.Parse(args.WebMessageAsJson)
    switch message.Get("type", "") {
      case "ready":
        this._isReady := true
        if (this._waiting != "")
          core.PostWebMessageAsJson(this._waiting)
        this._waiting := ""
      case "size":
        width := message.Get("width", 0), height := message.Get("height", 0)
        SetTimer(() => this._showAt(width, height), -1)
    }
  }

  _showAt(width, height) {
    place := this._place
    if (!place || width <= 0 || height <= 0)
      return
    scale := place["dpi"] / 96
    pixelWidth := Round(width * scale), pixelHeight := Round(height * scale)
    left := place["left"] + (place["width"] - pixelWidth) // 2
    top := place["top"] + (place["height"] - pixelHeight) // 2
    this._gui.Show("NA x" left " y" top " w" pixelWidth " h" pixelHeight)
    WebViewHost.Fit(this._gui)
    this.IsShown := true
  }

  ; The work area of the monitor of a window, with its DPI. The primary monitor when there is no window.
  static MonitorPlace(hwnd) {
    monitor := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    info := Buffer(40, 0)
    NumPut("UInt", 40, info)
    DllCall("GetMonitorInfoW", "Ptr", monitor, "Ptr", info)
    left := NumGet(info, 20, "Int"), top := NumGet(info, 24, "Int"), right := NumGet(info, 28, "Int"), bottom := NumGet(info, 32, "Int")
    dpiX := 96, dpiY := 96
    try DllCall("Shcore\GetDpiForMonitor", "Ptr", monitor, "Int", 0, "UInt*", &dpiX, "UInt*", &dpiY)
    return Map("left", left, "top", top, "width", right - left, "height", bottom - top, "dpi", dpiX ? dpiX : 96)
  }

  ; 0 light, 1 to 4 the dark palettes, as [GENERAL] DarkTheme. -1 (follow Windows) is answered here.
  static ThemeOf(App) {
    value := 1
    try value := Integer(App.Config["GENERAL"]["DarkTheme"])
    if (value = -1) {
      light := 0
      try light := RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme")
      value := light ? 0 : 1
    }
    return value
  }
}
