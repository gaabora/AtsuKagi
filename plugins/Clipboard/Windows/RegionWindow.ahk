#Include ..\RegionSelect.ahk
#Include ScreenFrame.ahk
; The Windows part of the region selection: the picture of all monitors (a ScreenFrame), a little dark, in one window over all of them. A click takes the window or the monitor under the pointer, a drag takes a free rectangle. The answer is the region on the screen.
; The picture of the screen is made before the window, so the window is never in the answer. Windows 10 LTSC has no program for "ms-screenclip:"; that is why Haribol has its own selection.
class RegionWindow {
  ; How dark the screen is outside the selection: 0 is not at all, 255 is black.
  static SHADE := 110
  static FRAME_COLOR := 0xFFFFFF
  static LABEL_BACK := 0x202020
  static LABEL_TEXT := 0xFFFFFF
  ; The room around the text of the label, and the size of the text in points.
  static LABEL_PADDING_X := 8
  static LABEL_PADDING_Y := 4
  static LABEL_POINTS := 10
  ; The label goes this far from the pointer while no drag runs.
  static HINT_OFFSET := 18
  ; The window looks at the Esc key this often: it gets no key while another window has the focus.
  static TICK_MS := 50

  ; Opens the selection on the picture of the screen (a ScreenFrame; the caller keeps and frees it). doneHandler gets the region on the screen ({Left, Top, Width, Height}), or 0 when the user gave up. It runs one time, after the window is closed.
  ; IsOpen is false after the call when the frame has no picture; doneHandler does not run then. isShown is false only in a test: the window gets its messages but is not on the screen.
  __New(frame, doneHandler, isShown := true) {
    this._onDone := doneHandler
    this._frame := frame
    this._start := 0, this._chosen := 0, this._handlers := Map()
    this.IsOpen := false, this.Hwnd := 0
    if (!frame.IsValid)
      return
    previousContext := DllCall("SetThreadDpiAwarenessContext", "Ptr", ScreenFrame.REAL_PIXELS, "Ptr")
    try {
      this._bounds := frame.Bounds
      width := this._bounds.right - this._bounds.left, height := this._bounds.bottom - this._bounds.top
      screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
      this._dark := ScreenFrame.Memory(screenDc, width, height)
      shade := ScreenFrame.Memory(screenDc, 1, 1)
      DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDc)
      DllCall("BitBlt", "Ptr", this._dark.Dc, "Int", 0, "Int", 0, "Int", width, "Int", height, "Ptr", frame.Dc, "Int", 0, "Int", 0, "UInt", 0xCC0020)
      ; BLACKNESS. The last value of GdiAlphaBlend is a BLENDFUNCTION: its third byte is how strong the source is.
      DllCall("PatBlt", "Ptr", shade.Dc, "Int", 0, "Int", 0, "Int", 1, "Int", 1, "UInt", 0x42)
      DllCall("GdiAlphaBlend", "Ptr", this._dark.Dc, "Int", 0, "Int", 0, "Int", width, "Int", height, "Ptr", shade.Dc, "Int", 0, "Int", 0, "Int", 1, "Int", 1, "UInt", RegionWindow.SHADE << 16)
      ScreenFrame.FreeMemory(shade)
      this._gui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Haribol region selection")
      this.Hwnd := this._gui.Hwnd
      scale := Max(DllCall("GetDpiForWindow", "Ptr", this.Hwnd, "UInt"), 96)
      this._font := DllCall("CreateFontW", "Int", -(RegionWindow.LABEL_POINTS * scale // 72), "Int", 0, "Int", 0, "Int", 0, "Int", 400, "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0, "WStr", "Segoe UI", "Ptr")
      this._pointer := frame.Pointer
      ; The window or the monitor under the pointer. A click takes it.
      this._hovered := RegionSelect.PartAt(frame.Parts, this._pointer.X, this._pointer.Y)
      ; WM_PAINT, WM_ERASEBKGND, WM_SETCURSOR, WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_LBUTTONUP, WM_RBUTTONUP, WM_ACTIVATE.
      for message, method in Map(0x0F, "_onPaint", 0x14, "_onErase", 0x20, "_onCursor", 0x200, "_onMove", 0x201, "_onDown", 0x202, "_onUp", 0x205, "_onRightUp", 0x06, "_onActivate") {
        this._handlers[message] := ObjBindMethod(this, method)
        OnMessage(message, this._handlers[message])
      }
      this._tickTimer := ObjBindMethod(this, "_tick")
      this.IsOpen := true
      if (isShown) {
        this._gui.Show("x" this._bounds.left " y" this._bounds.top " w" width " h" height)
        SetTimer(this._tickTimer, RegionWindow.TICK_MS)
      }
    } finally
      DllCall("SetThreadDpiAwarenessContext", "Ptr", previousContext, "Ptr")
  }

  ; Closes the selection without an answer.
  Cancel() => this._close()

  ; The place of a mouse message on the screen. The message has the place in the window, and the two numbers have a sign.
  _placeOf(lParam) {
    x := lParam & 0xFFFF, y := (lParam >> 16) & 0xFFFF
    return {X: (x > 0x7FFF ? x - 0x10000 : x) + this._bounds.left, Y: (y > 0x7FFF ? y - 0x10000 : y) + this._bounds.top}
  }

  _region() => this._start ? RegionSelect.Between(this._start.X, this._start.Y, this._pointer.X, this._pointer.Y, this._bounds) : 0

  _redraw() => DllCall("InvalidateRect", "Ptr", this.Hwnd, "Ptr", 0, "Int", 0)

  ; A RECT for Windows from a rectangle on the screen, in the places of the window.
  _rect(left, top, width, height) {
    rect := Buffer(16)
    NumPut("Int", left - this._bounds.left, "Int", top - this._bounds.top, "Int", left - this._bounds.left + width, "Int", top - this._bounds.top + height, rect)
    return rect
  }

  _exclude(context, rect) => DllCall("ExcludeClipRect", "Ptr", context, "Int", NumGet(rect, 0, "Int"), "Int", NumGet(rect, 4, "Int"), "Int", NumGet(rect, 8, "Int"), "Int", NumGet(rect, 12, "Int"))

  _onPaint(wParam, lParam, message, hwnd) {
    if (hwnd != this.Hwnd)
      return
    context := DllCall("BeginPaint", "Ptr", hwnd, "Ptr", paint := Buffer(72, 0), "Ptr")
    ; The rectangle of the drag, else the window or the monitor under the pointer.
    dragged := this._region()
    region := dragged ? dragged : this._hovered
    text := dragged ? RegionSelect.Label(dragged) : this._hovered ? RegionSelect.Label(this._hovered) ". " RegionSelect.CLICK_HINT : RegionSelect.HINT
    fontBefore := DllCall("SelectObject", "Ptr", context, "Ptr", this._font, "Ptr")
    ; DT_CALCRECT | DT_SINGLELINE | DT_NOPREFIX: only measure.
    DllCall("DrawTextW", "Ptr", context, "WStr", text, "Int", -1, "Ptr", measured := Buffer(16, 0), "UInt", 0xC20)
    labelWidth := NumGet(measured, 8, "Int") - NumGet(measured, 0, "Int") + 2 * RegionWindow.LABEL_PADDING_X
    labelHeight := NumGet(measured, 12, "Int") - NumGet(measured, 4, "Int") + 2 * RegionWindow.LABEL_PADDING_Y
    ; The text of a window under the pointer stays at the pointer: under a window as high as the monitor it has no room.
    near := dragged ? dragged : {Left: this._pointer.X + RegionWindow.HINT_OFFSET, Top: this._pointer.Y + RegionWindow.HINT_OFFSET, Width: 0, Height: 0}
    corner := RegionSelect.LabelPlace(near, labelWidth, labelHeight, this._bounds)
    label := this._rect(corner.Left, corner.Top, labelWidth, labelHeight)
    ; The frame is one pixel around the region, so the region shows the picture as it will be.
    frame := region ? this._rect(region.Left - 1, region.Top - 1, region.Width + 2, region.Height + 2) : 0

    ; Each pixel is drawn one time, so nothing flickers: the dark screen does not go under the region and the label.
    if (frame)
      this._exclude(context, frame)
    this._exclude(context, label)
    DllCall("BitBlt", "Ptr", context, "Int", 0, "Int", 0, "Int", this._bounds.right - this._bounds.left, "Int", this._bounds.bottom - this._bounds.top, "Ptr", this._dark.Dc, "Int", 0, "Int", 0, "UInt", 0xCC0020)
    DllCall("SelectClipRgn", "Ptr", context, "Ptr", 0)
    if (region) {
      left := region.Left - this._bounds.left, top := region.Top - this._bounds.top
      DllCall("BitBlt", "Ptr", context, "Int", left, "Int", top, "Int", region.Width, "Int", region.Height, "Ptr", this._frame.Dc, "Int", left, "Int", top, "UInt", 0xCC0020)
      this._exclude(context, label)
      brush := DllCall("CreateSolidBrush", "UInt", RegionWindow.FRAME_COLOR, "Ptr")
      DllCall("FrameRect", "Ptr", context, "Ptr", frame, "Ptr", brush)
      DllCall("DeleteObject", "Ptr", brush)
      DllCall("SelectClipRgn", "Ptr", context, "Ptr", 0)
    }
    brush := DllCall("CreateSolidBrush", "UInt", RegionWindow.LABEL_BACK, "Ptr")
    DllCall("FillRect", "Ptr", context, "Ptr", label, "Ptr", brush)
    DllCall("DeleteObject", "Ptr", brush)
    ; TRANSPARENT. Then DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX.
    DllCall("SetBkMode", "Ptr", context, "Int", 1)
    DllCall("SetTextColor", "Ptr", context, "UInt", RegionWindow.LABEL_TEXT)
    DllCall("DrawTextW", "Ptr", context, "WStr", text, "Int", -1, "Ptr", label, "UInt", 0x825)
    DllCall("SelectObject", "Ptr", context, "Ptr", fontBefore)
    DllCall("EndPaint", "Ptr", hwnd, "Ptr", paint)
    return 0
  }

  _onErase(wParam, lParam, message, hwnd) {
    if (hwnd = this.Hwnd)
      return 1
  }

  _onCursor(wParam, lParam, message, hwnd) {
    if (hwnd != this.Hwnd)
      return
    ; IDC_CROSS.
    DllCall("SetCursor", "Ptr", DllCall("LoadCursorW", "Ptr", 0, "Ptr", 32515, "Ptr"))
    return 1
  }

  _onDown(wParam, lParam, message, hwnd) {
    if (hwnd != this.Hwnd)
      return
    DllCall("SetCapture", "Ptr", hwnd)
    this._start := this._placeOf(lParam), this._pointer := this._start
    this._redraw()
    return 0
  }

  _onMove(wParam, lParam, message, hwnd) {
    if (hwnd != this.Hwnd)
      return
    place := this._placeOf(lParam)
    if (place.X != this._pointer.X || place.Y != this._pointer.Y) {
      this._pointer := place
      this._hovered := RegionSelect.PartAt(this._frame.Parts, place.X, place.Y)
      this._redraw()
    }
    return 0
  }

  _onUp(wParam, lParam, message, hwnd) {
    if (hwnd != this.Hwnd)
      return
    if (this._start) {
      this._pointer := this._placeOf(lParam)
      ; A click without a drag takes the window or the monitor under the pointer. With nothing there the selection goes on.
      this._chosen := (dragged := this._region()) ? dragged : RegionSelect.PartAt(this._frame.Parts, this._pointer.X, this._pointer.Y)
      if (this._chosen)
        this._close()
      else {
        this._start := 0
        DllCall("ReleaseCapture")
        this._redraw()
      }
    }
    return 0
  }

  ; The release, not the press: the window below must not get the release and open its menu.
  _onRightUp(wParam, lParam, message, hwnd) {
    if (hwnd != this.Hwnd)
      return
    this._close()
    return 0
  }

  ; The user went to another window.
  _onActivate(wParam, lParam, message, hwnd) {
    if (hwnd = this.Hwnd && !(wParam & 0xFFFF))
      this._close()
  }

  _tick() {
    if (this.IsOpen && GetKeyState("Escape", "P"))
      this._close()
  }

  _close() {
    if (!this.IsOpen)
      return
    this.IsOpen := false
    SetTimer(this._tickTimer, 0)
    for message, handler in this._handlers
      OnMessage(message, handler, 0)
    this._handlers := Map()
    DllCall("ReleaseCapture")
    this._gui.Destroy()
    ScreenFrame.FreeMemory(this._dark)
    DllCall("DeleteObject", "Ptr", this._font)
    ; The handler runs after this message of the window is done.
    doneHandler := this._onDone, this._onDone := 0, chosen := this._chosen, this._frame := 0
    SetTimer(() => doneHandler(chosen), -1)
  }
}
