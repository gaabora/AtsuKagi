#Include ClipboardPage.ahk
; The small preview after a screenshot with its page (ui/src/thumb): a window in a corner of the monitor, above the other windows, that never takes the focus.
; It goes away after a time. The time does not run while the pointer is over the window. The window is made at the first screenshot and then only hides.
class ScreenshotThumb {
  static PAGE := "plugins/Clipboard/ui/dist/thumb.html"
  ; Sizes for a screen at 100 %. They are the same as in ui/src/thumb/Thumb.svelte: the padding around the picture, the gap and the row of buttons.
  static WIDTH := 264
  static PICTURE_MIN := 60
  static PICTURE_MAX := 170
  static PADDING := 8
  static GAP := 6
  static BUTTONS := 28
  ; The room between the window and the edges of the work area.
  static MARGIN := 16
  static TICK_MS := 200
  ; After the pointer leaves the window, it stays at least this long.
  static LEAVE_MS := 1500
  static CORNERS := ["bottomRight", "bottomLeft", "topRight", "topLeft"]
  ; The command names of the setting ThumbnailCommands with their texts. "editor1", "editor2" and so on are the programs of the setting ImageEditors.
  static LABELS := Map("edit", "Edit", "copy", "Copy again", "saveAs", "Save as...", "panel", "Show in the clipboard panel", "delete", "Delete", "close", "Close")

  ; commandHandler gets the name of the command of a button. A click on the picture is "edit".
  __New(commandHandler, warnHandler := "") {
    this._onCommand := commandHandler
    this._remainingMs := 0
    this._tickTimer := ObjBindMethod(this, "_tick")
    this.IsShown := false
    ; WS_EX_NOACTIVATE: the preview never takes the focus.
    this._page := ClipboardPage("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000000", "Haribol screenshot preview", ScreenshotThumb.PAGE, ScreenshotThumb.WIDTH, ScreenshotThumb.PICTURE_MAX, ObjBindMethod(this, "_onPageMessage"),, warnHandler)
  }

  Hwnd => this._page.Hwnd

  ; Shows the preview at place (from PlaceFor) for the given time. url is the data address of a small PNG, commands comes from Commands. A preview that is open gets the new picture.
  Show(url, commands, place, seconds) {
    this._page.Post("show", "url", url, "commands", commands)
    this._page.Gui.Show("NA x" place.Left " y" place.Top " w" place.Width " h" place.Height)
    WebViewHost.Fit(this._page.Gui)
    this.IsShown := true
    this._remainingMs := seconds * 1000
    SetTimer(this._tickTimer, ScreenshotThumb.TICK_MS)
  }

  Hide() {
    if (!this.IsShown)
      return
    this.IsShown := false
    SetTimer(this._tickTimer, 0)
    this._page.Gui.Hide()
    this._page.Post("hide")
  }

  ; The commands of the setting, in its order, as Maps with "id" and "label". "edit, saveAs, editor1" with the editors of ImageExports.Editors.
  ; A name that is not known, a second copy of a name and an editor number without a program are left out. No operating system call.
  static Commands(setting, editors) {
    commands := [], seen := Map()
    seen.CaseSense := false
    for name in StrSplit(setting, ",", " `t") {
      if (name = "" || seen.Has(name))
        continue
      for id, label in ScreenshotThumb.LABELS {
        if (id = name) {
          seen[id] := true
          commands.Push(Map("id", id, "label", label))
        }
      }
      if (RegExMatch(name, "i)^editor(\d{1,3})$", &match) && match[1] >= 1 && match[1] <= editors.Length) {
        seen[name] := true
        commands.Push(Map("id", "editor" Integer(match[1]), "label", "Open in " editors[Integer(match[1])].Name))
      }
    }
    return commands
  }

  ; The number of the editor of a command name such as "editor2", or 0 for another name.
  static EditorNumber(id) => RegExMatch(id, "i)^editor(\d{1,3})$", &match) ? Integer(match[1]) : 0

  ; The rectangle of the preview in screen pixels, in a corner of the work area. workArea is {left, top, right, bottom}. The window is as high as the picture needs. No operating system call.
  static PlaceFor(workArea, scale, corner, pictureWidth, pictureHeight, commandCount) {
    boxWidth := ScreenshotThumb.WIDTH - 2 * ScreenshotThumb.PADDING
    boxHeight := Max(ScreenshotThumb.PICTURE_MIN, Min(ScreenshotThumb.PICTURE_MAX, Round(boxWidth * pictureHeight / Max(1, pictureWidth))))
    width := Round(ScreenshotThumb.WIDTH * scale)
    height := Round((boxHeight + 2 * ScreenshotThumb.PADDING + (commandCount ? ScreenshotThumb.GAP + ScreenshotThumb.BUTTONS : 0)) * scale)
    width := Min(width, workArea.right - workArea.left), height := Min(height, workArea.bottom - workArea.top)
    margin := Round(ScreenshotThumb.MARGIN * scale)
    left := InStr(corner, "Left") ? workArea.left + margin : workArea.right - margin - width
    top := InStr(corner, "top") = 1 ? workArea.top + margin : workArea.bottom - margin - height
    return {Left: Max(workArea.left, left), Top: Max(workArea.top, top), Width: width, Height: height}
  }

  ; The time that is left after one tick of the timer. It does not run while the pointer is over the preview, and the preview stays a moment after the pointer leaves.
  static Remaining(remainingMs, isPointerOver, tickMs) => isPointerOver ? Max(remainingMs, ScreenshotThumb.LEAVE_MS) : remainingMs - tickMs

  _tick() {
    previousMode := A_CoordModeMouse
    CoordMode("Mouse", "Screen")
    MouseGetPos(&pointerX, &pointerY)
    CoordMode("Mouse", previousMode)
    isOver := false
    try {
      WinGetPos(&left, &top, &width, &height, this._page.Hwnd)
      isOver := pointerX >= left && pointerX < left + width && pointerY >= top && pointerY < top + height
    }
    this._remainingMs := ScreenshotThumb.Remaining(this._remainingMs, isOver, ScreenshotThumb.TICK_MS)
    if (this._remainingMs <= 0)
      this.Hide()
  }

  _onPageMessage(message) {
    if (message["type"] = "command" && this.IsShown)
      this._onCommand.Call("" message.Get("id", ""))
  }
}
