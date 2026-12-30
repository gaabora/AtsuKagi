; The selection of a region of the screen for a screenshot, without its window: the rectangle of a drag, the window or the monitor under the pointer, and the place of the text with its size. No operating system call. The window is Windows/RegionWindow.ahk.
; bounds is the rectangle of all monitors together as {left, top, right, bottom}. A region is {Left, Top, Width, Height}. All in screen pixels.
; A part of the screen is a region with Kind: "window" or "monitor". A list of parts has the windows from the top one down, then the monitors.
class RegionSelect {
  ; A drag that is shorter than this in one direction is a click. A click takes the window or the monitor under the pointer.
  static MIN_SIZE := 3
  ; The room between the region and the text with its size.
  static LABEL_GAP := 6
  static HINT := "Drag to select a region. Esc or the right button cancels."
  ; After the size of the window or the monitor under the pointer.
  static CLICK_HINT := "A click takes it, a drag takes a region. Esc cancels."

  ; The part of a region that is inside bounds, or 0 when nothing of it is inside.
  static Inside(region, bounds) {
    left := Max(region.Left, bounds.left), top := Max(region.Top, bounds.top)
    right := Min(region.Left + region.Width, bounds.right), bottom := Min(region.Top + region.Height, bounds.bottom)
    return (right > left && bottom > top) ? {Left: left, Top: top, Width: right - left, Height: bottom - top} : 0
  }

  ; The window under the point, else the monitor: the first part of the list that has the point, as a region. 0 when no part has it.
  ; kind "monitor" looks only at the monitors.
  static PartAt(parts, pointX, pointY, kind := "") {
    for part in parts {
      if ((kind = "" || part.Kind = kind) && pointX >= part.Left && pointX < part.Left + part.Width && pointY >= part.Top && pointY < part.Top + part.Height)
        return {Left: part.Left, Top: part.Top, Width: part.Width, Height: part.Height}
    }
    return 0
  }

  ; The text of "frame" in the message "picture" for the page of the editor: the part of the screenshot, the windows and the monitors, in the pixels of the picture of all monitors.
  static FrameJson(bounds, chosen, parts) {
    numbers(region) => '"x":' (region.Left - bounds.left) ',"y":' (region.Top - bounds.top) ',"width":' region.Width ',"height":' region.Height
    areas := ""
    for part in parts
      areas .= (areas = "" ? "" : ",") '{"kind":"' part.Kind '",' numbers(part) '}'
    return '{"chosen":{' numbers(chosen) '},"areas":[' areas ']}'
  }

  ; The rectangle between the two ends of a drag, inside bounds. 0 for a drag that is too short.
  static Between(startX, startY, endX, endY, bounds) {
    startX := Min(Max(startX, bounds.left), bounds.right), endX := Min(Max(endX, bounds.left), bounds.right)
    startY := Min(Max(startY, bounds.top), bounds.bottom), endY := Min(Max(endY, bounds.top), bounds.bottom)
    width := Abs(startX - endX), height := Abs(startY - endY)
    if (width < RegionSelect.MIN_SIZE || height < RegionSelect.MIN_SIZE)
      return 0
    return {Left: Min(startX, endX), Top: Min(startY, endY), Width: width, Height: height}
  }

  ; The size of the region as the user reads it.
  static Label(region) => region.Width " x " region.Height

  ; The corner of the text with the size as {Left, Top}: under the region, else above it, else inside it at the top.
  static LabelPlace(region, labelWidth, labelHeight, bounds) {
    bottom := region.Top + region.Height
    if (bottom + RegionSelect.LABEL_GAP + labelHeight <= bounds.bottom)
      top := bottom + RegionSelect.LABEL_GAP
    else if (region.Top - RegionSelect.LABEL_GAP - labelHeight >= bounds.top)
      top := region.Top - RegionSelect.LABEL_GAP - labelHeight
    else
      top := region.Top + RegionSelect.LABEL_GAP
    return {Left: Max(Min(region.Left, bounds.right - labelWidth), bounds.left), Top: top}
  }
}
