#Include ..\..\lib\WebViewHost.ahk
#Include ..\..\lib\WindowLook.ahk
; The web page above the live pictures: names, icons, outlines, dimming, menus and the hint line (ui/src). Windows draws thumbnails above all controls of their own window, so the page has its own transparent window.
; The start of a web view takes about 0.6 s, so one hidden window stays for the whole run.
class WorkspaceView {
  static PAGE := "plugins/Workspaces/ui/dist/index.html"
  static ICON_SIZE := 32

  ; onMessage gets each message of the page as a Map.
  __New(onMessage) {
    this._onMessage := onMessage
    this._isReady := false
    this._waiting := []
    this._icons := Map()
    ; The page talks through messages only, so it gets no host function (WebViewHost.Limit).
    rules := Map("functions", Map(), "allowsPage", WebViewHost.IsProjectPage.Bind(WebViewHost), "featuresOff", ["AreDefaultContextMenusEnabled", "IsStatusBarEnabled", "IsZoomControlEnabled", "AreBrowserAcceleratorKeysEnabled"], "projectFolder", true)
    ; WS_EX_NOREDIRECTIONBITMAP: the window has no surface of its own, so it is transparent where the page is.
    this._gui := WebViewHost.Create("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x200000", "Haribol workspace map", WebViewHost.LoaderSettings(640, 480), rules)
    this._gui.Control.wvc.DefaultBackgroundColor := 0
    this._gui.Control.wv.add_WebMessageReceived(ObjBindMethod(this, "_receive"))
    this._gui.Navigate(WorkspaceView.PAGE)
  }

  Hwnd => this._gui.Hwnd

  ; Below the screen is a strip that nobody sees, unless a monitor is there. There the page draws the name and the frame of a dragged window (WorkspaceOverview._takeSprites).
  Show(screen) => this._gui.Show("NA x" screen.Left " y" screen.Top " w" screen.Width " h" screen.Height * 3 // 2)

  Hide() => this._gui.Hide()

  ; Keys go to the page. The window itself must be active before this.
  FocusPage() => this._gui.Control.wvc.MoveFocus(0)

  ; The page starts after the window, so early messages wait.
  Post(type, fields*) {
    text := jsongo.Stringify(Map("type", type, fields*))
    if (this._isReady)
      this._gui.Control.wv.PostWebMessageAsJson(text)
    else
      this._waiting.Push(text)
  }

  ; The page keeps the icons, so only a new window costs time. A slow program can take 30 ms for its answer.
  PostIcons(handles, readIcon) {
    for windowHwnd in handles {
      if (this._icons.Has(windowHwnd))
        continue
      this._icons[windowHwnd] := true
      this.Post("icon", "id", windowHwnd, "url", WindowIcons.Url(readIcon(windowHwnd), WorkspaceView.ICON_SIZE))
      Sleep(-1)
    }
  }

  ; Windows can use the handle of a closed window again.
  ForgetIcons(handles) {
    kept := Map()
    for windowHwnd in handles {
      if (this._icons.Has(windowHwnd))
        kept[windowHwnd] := true
    }
    this._icons := kept
  }

  ; Leave the callback of the web view at once. The work runs in its own thread.
  _receive(core, args) {
    message := jsongo.Parse(args.WebMessageAsJson)
    if (message["type"] = "ready") {
      this._isReady := true
      for text in this._waiting
        core.PostWebMessageAsJson(text)
      this._waiting := []
    } else
      SetTimer(() => this._onMessage.Call(message), -1)
  }
}
