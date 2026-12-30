#Include ..\..\..\lib\WindowInfo.ahk
#Include ..\RegionSelect.ahk
#Include ClipboardImage.ahk
; The picture of all monitors at one moment, in memory only, with the windows and the monitors that are on it. A screenshot is a part of it.
; The picture is never in a file. Free gives the memory back; after it Part gives 0.
class ScreenFrame {
  ; DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2: each place is in real pixels, also with monitors of different scales.
  static REAL_PIXELS := -4
  ; WS_EX_TRANSPARENT: the mouse goes through such a window, so it is no part of the screen for the user.
  static MOUSE_GOES_THROUGH := 0x20
  ; The windows of the desktop itself. Under the pointer they are the monitor.
  static DESKTOP_CLASSES := ["Progman", "WorkerW"]

  ; Takes the picture now. IsValid is false when Windows gave none.
  ; Bounds is all monitors together as {left, top, right, bottom}. Parts is the list of RegionSelect: the windows from the top one down, then the monitors. Active is the region of the active window or 0. Pointer is {X, Y}.
  __New() {
    this.IsValid := false, this.Parts := [], this.Active := 0, this.Pointer := {X: 0, Y: 0}, this._memory := 0
    previousContext := DllCall("SetThreadDpiAwarenessContext", "Ptr", ScreenFrame.REAL_PIXELS, "Ptr")
    try {
      ; SM_XVIRTUALSCREEN and the three after it.
      width := SysGet(78), height := SysGet(79)
      this.Bounds := {left: SysGet(76), top: SysGet(77), right: SysGet(76) + width, bottom: SysGet(77) + height}
      if (width < 1 || height < 1)
        return
      ; The picture first: the list of the windows needs more time, and the moment of the hotkey counts.
      screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
      this._memory := ScreenFrame.Memory(screenDc, width, height)
      ; SRCCOPY | CAPTUREBLT.
      isCopied := DllCall("BitBlt", "Ptr", this._memory.Dc, "Int", 0, "Int", 0, "Int", width, "Int", height, "Ptr", screenDc, "Int", this.Bounds.left, "Int", this.Bounds.top, "UInt", 0x40CC0020)
      DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDc)
      if (!isCopied) {
        this.Free()
        return
      }
      this.IsValid := true
      DllCall("GetCursorPos", "Ptr", point := Buffer(8, 0))
      this.Pointer := {X: NumGet(point, 0, "Int"), Y: NumGet(point, 4, "Int")}
      this._readParts()
    } finally
      DllCall("SetThreadDpiAwarenessContext", "Ptr", previousContext, "Ptr")
  }

  __Delete() => this.Free()

  ; The drawing context of the picture. Its corner is the corner of Bounds.
  Dc => this._memory ? this._memory.Dc : 0

  ; All monitors together as a region.
  Whole => {Left: this.Bounds.left, Top: this.Bounds.top, Width: this.Bounds.right - this.Bounds.left, Height: this.Bounds.bottom - this.Bounds.top}

  ; The picture of a region of the screen ({Bytes, Width, Height, Hash}), without the part outside of the monitors. 0 when there is none.
  Part(region) {
    inside := this._memory ? RegionSelect.Inside(region, this.Bounds) : 0
    return inside ? ClipboardImage.FromContext(this._memory.Dc, inside.Left - this.Bounds.left, inside.Top - this.Bounds.top, inside.Width, inside.Height) : 0
  }

  Free() {
    if (this._memory)
      ScreenFrame.FreeMemory(this._memory)
    this._memory := 0, this.IsValid := false
  }

  ; A picture in memory with its drawing context.
  static Memory(screenDc, width, height) {
    memoryDc := DllCall("CreateCompatibleDC", "Ptr", screenDc, "Ptr")
    picture := DllCall("CreateCompatibleBitmap", "Ptr", screenDc, "Int", width, "Int", height, "Ptr")
    return {Dc: memoryDc, Picture: picture, Before: DllCall("SelectObject", "Ptr", memoryDc, "Ptr", picture, "Ptr")}
  }

  static FreeMemory(memory) {
    DllCall("SelectObject", "Ptr", memory.Dc, "Ptr", memory.Before)
    DllCall("DeleteObject", "Ptr", memory.Picture)
    DllCall("DeleteDC", "Ptr", memory.Dc)
  }

  ; Reads the windows and the monitors. The call must run with REAL_PIXELS.
  _readParts() {
    previousHidden := A_DetectHiddenWindows
    DetectHiddenWindows(false)
    try {
      ; Windows gives the windows in their order on the screen, the top one first.
      for windowHwnd in WinGetList() {
        ; A window can close at each moment.
        try {
          if (WinGetMinMax(windowHwnd) = -1 || WindowInfo.IsCloaked(windowHwnd) || (WinGetExStyle(windowHwnd) & ScreenFrame.MOUSE_GOES_THROUGH) || ScreenFrame._isDesktop(WinGetClass(windowHwnd)))
            continue
          if (region := this._frameOf(windowHwnd))
            this.Parts.Push({Kind: "window", Left: region.Left, Top: region.Top, Width: region.Width, Height: region.Height})
        }
      }
      this.Active := (activeHwnd := WinExist("A")) ? this._frameOf(activeHwnd) : 0
    } finally
      DetectHiddenWindows(previousHidden)
    loop MonitorGetCount() {
      MonitorGet(A_Index, &left, &top, &right, &bottom)
      if (region := RegionSelect.Inside({Left: left, Top: top, Width: right - left, Height: bottom - top}, this.Bounds))
        this.Parts.Push({Kind: "monitor", Left: region.Left, Top: region.Top, Width: region.Width, Height: region.Height})
    }
  }

  ; The visible frame of a window, without the invisible border for the resize, inside the monitors. 0 when there is none.
  _frameOf(windowHwnd) {
    frame := WindowInfo.ReadDwmFrame(windowHwnd)
    return frame ? RegionSelect.Inside({Left: frame.left, Top: frame.top, Width: frame.right - frame.left, Height: frame.bottom - frame.top}, this.Bounds) : 0
  }

  static _isDesktop(className) {
    for known in ScreenFrame.DESKTOP_CLASSES {
      if (className == known)
        return true
    }
    return false
  }
}
