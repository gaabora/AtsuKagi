; The selection of a region of the screen for a screenshot, without its window: the rectangle of a drag and the place of the text with its size. No operating system call. The window is Windows/RegionWindow.ahk.
; bounds is the rectangle of all monitors together as {left, top, right, bottom}. A region is {Left, Top, Width, Height}. All in screen pixels.
class RegionSelect {
  ; A drag that is shorter than this in one direction is a click, and a click takes no picture.
  static MIN_SIZE := 3
  ; The room between the region and the text with its size.
  static LABEL_GAP := 6
  static HINT := "Drag to select a region. Esc or the right button cancels."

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
