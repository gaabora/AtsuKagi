#Include ..\..\lib\WebViewHost.ahk
; One window with one page of ui/dist, for the screenshot editor and the preview after a screenshot. The page gets no host function and talks through messages only.
; The page starts after the window, so early messages wait until it says "ready". A page that does not say "ready" loads once more.
class ClipboardPage {
  ; The background of the KoMandir theme (workbench.background). The window and the web view show it until the page has its own colors.
  static BACK_COLOR := "181818"
  static READY_MS := 10000

  ; messageHandler gets each JSON message of the page as a Map. textHandler gets a message that is one text. warnHandler gets a text for the log.
  __New(guiOptions, title, page, width, height, messageHandler, textHandler := "", warnHandler := "") {
    this._pagePath := page
    this._onMessage := messageHandler
    this._onText := textHandler
    this._onWarn := warnHandler
    this._isReady := false
    this._isReloaded := false
    this._waiting := []
    rules := Map("functions", Map(), "allowsPage", WebViewHost.IsProjectPage.Bind(WebViewHost), "projectFolder", true)
    this.Gui := WebViewHost.Create(guiOptions, title, WebViewHost.LoaderSettings(width, height), rules)
    this.Gui.BackColor := ClipboardPage.BACK_COLOR
    this.Gui.Control.DefaultBackgroundColor := ClipboardPage.BACK_COLOR
    this.Gui.Control.wv.add_WebMessageReceived(ObjBindMethod(this, "_receive"))
    this.Gui.Navigate(page)
    SetTimer(ObjBindMethod(this, "_checkReady"), -ClipboardPage.READY_MS)
  }

  Hwnd => this.Gui.Hwnd

  Post(type, fields*) {
    this.PostJson(jsongo.Stringify(Map("type", type, fields*)))
  }

  ; For a message that the caller wrote as JSON itself, because it has a large picture.
  PostJson(text) {
    if (this._isReady)
      this.Gui.Control.wv.PostWebMessageAsJson(text)
    else
      this._waiting.Push(text)
  }

  ; Keys go to the page.
  FocusPage() {
    try this.Gui.Control.wvc.MoveFocus(0)
  }

  _checkReady() {
    if (this._isReady)
      return
    if (this._isReloaded) {
      this._warn("The page " this._pagePath " is still not ready after a second load")
      return
    }
    this._warn("The page " this._pagePath " did not say ready in " ClipboardPage.READY_MS // 1000 " s, so it loads again")
    this._isReloaded := true
    try this.Gui.Navigate(this._pagePath)
    SetTimer(ObjBindMethod(this, "_checkReady"), -ClipboardPage.READY_MS)
  }

  _warn(text) {
    if (this._onWarn)
      this._onWarn.Call(text)
  }

  ; Leave the callback of the web view at once. The work runs in its own thread.
  _receive(core, args) {
    json := args.WebMessageAsJson
    ; A text message is one JSON string. The pages send only texts without characters that JSON changes (see ui/src/editor/host.ts), so the text is between the quotes as it is.
    if (SubStr(json, 1, 1) = '"') {
      if (this._onText) {
        text := SubStr(json, 2, -1)
        SetTimer(() => this._onText.Call(text), -1)
      }
      return
    }
    message := jsongo.Parse(json)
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
