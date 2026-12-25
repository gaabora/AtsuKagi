#Include ..\..\lib\WebViewHost.ahk
; The window of the on-screen control surface. Its page (ui/src) talks through messages only: {type, ...fields} as JSON in both directions.
class ControlSurfaceView {
  static PAGE := "plugins/ControlSurface/ui/dist/index.html"

  ; onMessage gets each message of the page as a Map. onClose runs when the user closes the window.
  __New(onMessage, onClose) {
    this._onMessage := onMessage
    this._isReady := false
    this._waiting := []
    ; The page gets no host function (WebViewHost.Limit).
    rules := Map("functions", Map(), "allowsPage", WebViewHost.IsProjectPage.Bind(WebViewHost), "projectFolder", true)
    ; WS_EX_NOACTIVATE: a click on the picture must not take the focus from the window the user works in, so sent keys reach that window.
    this._gui := WebViewHost.Create("+AlwaysOnTop +Resize +ToolWindow +E0x08000000", "Haribol control surface", WebViewHost.LoaderSettings(760, 420), rules)
    this._gui.OnEvent("Close", (*) => onClose.Call())
    this._gui.Control.wv.add_WebMessageReceived(ObjBindMethod(this, "_receive"))
    this._gui.Navigate(ControlSurfaceView.PAGE)
  }

  Show() => this._gui.Show("NA")

  Destroy() => this._gui.Destroy()

  ; The page starts after the window, so early messages wait.
  Post(type, fields*) {
    text := jsongo.Stringify(Map("type", type, fields*))
    if (this._isReady)
      this._gui.Control.wv.PostWebMessageAsJson(text)
    else
      this._waiting.Push(text)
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
