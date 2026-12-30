#Include ClipboardPage.ahk
; The window of the screenshot editor with its page (ui/src/editor). A normal window: it has a title bar, the user can resize and maximize it, and it stays open when another window gets the focus.
; The window is made at the first use and then only hides. Haribol! sends one picture; the page sends the result back as "png|<what>|<Base64 of the PNG file>".
class ClipboardEditor {
  static PAGE := "plugins/Clipboard/ui/dist/editor.html"
  ; The first size for a screen at 100 %, and the part of the work area that it can take.
  static WIDTH := 1200
  static HEIGHT := 800
  static AREA_PART := 0.9
  static RESULT_USES := ["done", "copy", "saveAs"]

  ; resultHandler gets the use ("done", "copy" or "saveAs") and the text with the Base64 of the PNG. closeHandler runs after the window hides.
  __New(resultHandler, closeHandler, warnHandler := "") {
    this._onResult := resultHandler
    this._onClose := closeHandler
    this._isPlaced := false
    scale := A_ScreenDPI / 96
    this._page := ClipboardPage("+Resize +MinSize480x320 -DPIScale", "Haribol screenshot editor", ClipboardEditor.PAGE, Round(ClipboardEditor.WIDTH * scale), Round(ClipboardEditor.HEIGHT * scale), ObjBindMethod(this, "_onPageMessage"), ObjBindMethod(this, "_onPageText"), warnHandler)
    this._page.Gui.OnEvent("Close", (*) => this._onClose.Call())
  }

  Hwnd => this._page.Hwnd

  ; True while the window is on the screen.
  IsShown => DllCall("IsWindowVisible", "Ptr", this._page.Hwnd) != 0

  ; Shows the picture of the entry. The page keeps its shapes when the same entry comes again. url is the data address of its PNG file. workArea is the room for the first place of the window.
  ; With frameJson (RegionSelect.FrameJson) the picture is all monitors, and the page shows the screenshot as a part of it that the user can change.
  Open(entryId, url, workArea, frameJson := "") {
    this._page.PostJson(ClipboardEditor.PictureMessage(entryId, url, frameJson))
    if (this._isPlaced)
      this._page.Gui.Show()
    else {
      place := ClipboardEditor.PlaceFor(workArea, A_ScreenDPI / 96)
      this._page.Gui.Show("x" place.Left " y" place.Top " w" place.Width " h" place.Height)
      WebViewHost.Fit(this._page.Gui)
      this._isPlaced := true
    }
    this._page.FocusPage()
  }

  ; Hides the window as the close button does.
  Close() {
    this._page.Gui.Hide()
    this._onClose.Call()
  }

  ; The page forgets its picture.
  Clear() {
    this._page.Post("clear")
  }

  ; A short text in the status line of the page.
  Notice(text) {
    this._page.Post("notice", "text", text)
  }

  ; File dialogs of the editor belong to its window.
  OwnDialogs() {
    this._page.Gui.Opt("+OwnDialogs")
  }

  ; The message "picture" for the page. No operating system call.
  static PictureMessage(entryId, url, frameJson := "") => '{"type":"picture","id":' jsongo.Stringify(entryId) ',"url":"' url '"' (frameJson = "" ? "" : ',"frame":' frameJson) '}'

  ; The first rectangle of the window: in the middle of the work area, not larger than a part of it. The size is the client area. No operating system call.
  static PlaceFor(workArea, scale) {
    areaWidth := workArea.right - workArea.left, areaHeight := workArea.bottom - workArea.top
    width := Min(Round(ClipboardEditor.WIDTH * scale), Round(areaWidth * ClipboardEditor.AREA_PART))
    height := Min(Round(ClipboardEditor.HEIGHT * scale), Round(areaHeight * ClipboardEditor.AREA_PART))
    return {Left: workArea.left + (areaWidth - width) // 2, Top: workArea.top + (areaHeight - height) // 2, Width: width, Height: height}
  }

  ; The parts of a result text of the page as {Use, Base64}, or 0 for another text. No operating system call.
  static Result(text) {
    ; No RegExMatch here: the text of a large picture has millions of characters.
    first := InStr(text, "|"), second := first ? InStr(text, "|",, first + 1) : 0
    if (!second || SubStr(text, 1, first - 1) !== "png" || second = StrLen(text))
      return 0
    use := SubStr(text, first + 1, second - first - 1)
    for known in ClipboardEditor.RESULT_USES {
      if (use == known)
        return {Use: use, Base64: SubStr(text, second + 1)}
    }
    return 0
  }

  _onPageMessage(message) {
    if (message["type"] = "close")
      this.Close()
  }

  _onPageText(text) {
    if (result := ClipboardEditor.Result(text))
      this._onResult.Call(result.Use, result.Base64)
  }
}
