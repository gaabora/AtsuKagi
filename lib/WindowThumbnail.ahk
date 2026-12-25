; Live pictures of windows (DWM thumbnails). Windows itself draws the picture of a window into a window of ours, so there is no capture and no copy. A window of another workspace that is away beyond the screen still has its picture; a minimized window has only a white card.
class WindowThumbnail {
  ; 0 when Windows gives no picture.
  static Register(targetHwnd, sourceHwnd) {
    DllCall("dwmapi\DwmRegisterThumbnail", "Ptr", targetHwnd, "Ptr", sourceHwnd, "Ptr*", &thumbnail := 0)
    return thumbnail
  }

  static Release(thumbnail) {
    if (thumbnail)
      DllCall("dwmapi\DwmUnregisterThumbnail", "Ptr", thumbnail)
  }

  ; The size of the window: {Width, Height}.
  static SourceSize(thumbnail) {
    DllCall("dwmapi\DwmQueryThumbnailSourceSize", "Ptr", thumbnail, "Int64*", &size := 0)
    return {Width: size & 0xFFFFFFFF, Height: size >> 32}
  }

  ; The place in the client area of the target window. source: the part of the window that the picture shows, 0 for all of it.
  static Show(thumbnail, left, top, right, bottom, isVisible:=true, source:=0, opacity:=1) {
    ; DWM_THUMBNAIL_PROPERTIES, packed. Flags: destination 1, source 2, opacity 4, visible 8.
    properties := Buffer(45, 0)
    NumPut("UInt", source ? 15 : 13, "Int", Round(left), "Int", Round(top), "Int", Round(right), "Int", Round(bottom), properties)
    if (source)
      NumPut("Int", source.Left, "Int", source.Top, "Int", source.Left + source.Width, "Int", source.Top + source.Height, properties, 20)
    NumPut("UChar", Round(255 * opacity), "Int", isVisible, properties, 36)
    DllCall("dwmapi\DwmUpdateThumbnailProperties", "Ptr", thumbnail, "Ptr", properties)
  }

  ; The largest box with the shape of the window in the middle of the given box: {Left, Top, Right, Bottom}. 0 when the window has no size.
  static Fit(thumbnail, left, top, width, height) {
    size := WindowThumbnail.SourceSize(thumbnail)
    if (!size.Width || !size.Height || width <= 0 || height <= 0)
      return 0
    scale := Min(width / size.Width, height / size.Height)
    fitWidth := size.Width * scale, fitHeight := size.Height * scale
    fitLeft := Round(left + (width - fitWidth) / 2), fitTop := Round(top + (height - fitHeight) / 2)
    return {Left: fitLeft, Top: fitTop, Right: fitLeft + Round(fitWidth), Bottom: fitTop + Round(fitHeight)}
  }
}
