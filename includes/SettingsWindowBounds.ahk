class AKSettingsWindowBounds {
  static DefaultWidth := 820
  static DefaultHeight := 560
  static MinimumWidth := 640
  static MinimumHeight := 420

  __New(configPath) {
    this._path := configPath ".settings-window.ini"
  }

  Load() {
    try return AKSettingsWindowBounds.Parse(IniRead(this._path, "SettingsWindow", "Bounds", ""))
    return 0
  }

  Save(bounds) {
    if (!IsObject(bounds))
      return false
    value := bounds.left "," bounds.top "," bounds.width "," bounds.height
    if (!IsObject(AKSettingsWindowBounds.Parse(value)))
      return false
    try {
      if (IniRead(this._path, "SettingsWindow", "Bounds", "") != value)
        IniWrite(value, this._path, "SettingsWindow", "Bounds")
      return true
    }
    return false
  }

  static Parse(value) {
    if (!RegExMatch(value, "^(-?[0-9]{1,7}),(-?[0-9]{1,7}),([0-9]{1,7}),([0-9]{1,7})\z", &parts) || !Integer(parts[3]) || !Integer(parts[4]))
      return 0
    return {left: Integer(parts[1]), top: Integer(parts[2]), width: Integer(parts[3]), height: Integer(parts[4])}
  }

  static Fit(saved, workAreas, fallback, dpiScale:=1) {
    target := fallback
    bestOverlap := 0
    if (IsObject(saved)) {
      for area in workAreas {
        overlapWidth := Max(0, Min(area.right, saved.left + saved.width) - Max(area.left, saved.left))
        overlapHeight := Max(0, Min(area.bottom, saved.top + saved.height) - Max(area.top, saved.top))
        overlap := overlapWidth * overlapHeight
        if (overlap > bestOverlap) {
          bestOverlap := overlap
          target := area
        }
      }
    }
    if (!IsObject(target))
      return 0
    availableWidth := target.right - target.left
    availableHeight := target.bottom - target.top
    requestedWidth := IsObject(saved) ? saved.width : Round(this.DefaultWidth * dpiScale)
    requestedHeight := IsObject(saved) ? saved.height : Round(this.DefaultHeight * dpiScale)
    width := Min(availableWidth, Max(Round(this.MinimumWidth * dpiScale), requestedWidth))
    height := Min(availableHeight, Max(Round(this.MinimumHeight * dpiScale), requestedHeight))
    left := bestOverlap ? Max(target.left, Min(saved.left, target.right - width)) : target.left + Floor((availableWidth - width) / 2)
    top := bestOverlap ? Max(target.top, Min(saved.top, target.bottom - height)) : target.top + Floor((availableHeight - height) / 2)
    return {left: left, top: top, width: width, height: height}
  }
}
