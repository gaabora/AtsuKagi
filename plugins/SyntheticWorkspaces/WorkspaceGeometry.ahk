class SyntheticWorkspaceGeometry {
  static Capture(geometry, monitor) {
    this._validateRect(geometry)
    this._validateMonitor(monitor)
    workWidth := monitor["workRight"] - monitor["workLeft"]
    workHeight := monitor["workBottom"] - monitor["workTop"]
    placement := Map("monitorKey", monitor["key"], "normalized", Map(
      "left", (geometry["left"] - monitor["workLeft"]) / workWidth,
      "top", (geometry["top"] - monitor["workTop"]) / workHeight,
      "width", geometry["width"] / workWidth,
      "height", geometry["height"] / workHeight
    ))
    if (this._hasBounds(monitor))
      placement["frame"] := Map("left", geometry["left"] - monitor["left"], "top", geometry["top"] - monitor["top"], "width", geometry["width"], "height", geometry["height"],
        "monitorWidth", monitor["right"] - monitor["left"], "monitorHeight", monitor["bottom"] - monitor["top"])
    return placement
  }

  static _hasBounds(monitor) {
    for propertyName in ["left", "top", "right", "bottom"] {
      if (!IsNumber(monitor.Get(propertyName, "")))
        return false
    }
    return true
  }

  ; The exact frame, if the monitor still has the size it had at the capture. A panel or a taskbar changes only the work area, and then a window must not move or change its size. Without it, a start of Haribol made every window a little larger: the work area changes while the panel takes its space. 0: use the normalized frame.
  static _exactFrame(placement, monitor) {
    frame := placement.Get("frame", 0)
    if (!(frame is Map) || !this._hasBounds(monitor))
      return 0
    for propertyName in ["left", "top", "width", "height"] {
      if (!IsNumber(frame.Get(propertyName, "")))
        return 0
    }
    if (frame.Get("monitorWidth", 0) != monitor["right"] - monitor["left"] || frame.Get("monitorHeight", 0) != monitor["bottom"] - monitor["top"])
      return 0
    return Map("left", monitor["left"] + frame["left"], "top", monitor["top"] + frame["top"], "width", frame["width"], "height", frame["height"])
  }

  static Resolve(placement, monitors, fallbackMonitorKey:="") {
    if (!(placement is Map) || placement.Get("monitorKey", "") = "" || !(placement.Get("normalized", 0) is Map))
      throw ValueError("Saved freeform placement is invalid")
    normalized := placement["normalized"]
    this._validateRect(normalized)
    if (!(monitors is Array) || !monitors.Length)
      throw ValueError("No monitor is available for freeform placement")
    savedMonitor := 0
    fallbackMonitor := 0
    primaryMonitor := 0
    for monitor in monitors {
      this._validateMonitor(monitor)
      if (monitor["key"] = placement["monitorKey"])
        savedMonitor := monitor
      if (monitor["key"] = fallbackMonitorKey)
        fallbackMonitor := monitor
      if (monitor.Get("primary", false))
        primaryMonitor := monitor
    }
    if (IsObject(savedMonitor))
      targetMonitor := savedMonitor
    else if (IsObject(fallbackMonitor))
      targetMonitor := fallbackMonitor
    else
      targetMonitor := IsObject(primaryMonitor) ? primaryMonitor : monitors[1]
    workWidth := targetMonitor["workRight"] - targetMonitor["workLeft"]
    workHeight := targetMonitor["workBottom"] - targetMonitor["workTop"]
    geometry := IsObject(savedMonitor) ? this._exactFrame(placement, savedMonitor) : 0
    if (!IsObject(geometry))
      geometry := Map(
      "left", Round(targetMonitor["workLeft"] + normalized["left"] * workWidth),
      "top", Round(targetMonitor["workTop"] + normalized["top"] * workHeight),
      "width", Max(1, Round(normalized["width"] * workWidth)),
      "height", Max(1, Round(normalized["height"] * workHeight))
    )
    return Map("geometry", this.ClampReachable(geometry, targetMonitor), "monitorKey", targetMonitor["key"], "isFallback", !IsObject(savedMonitor))
  }

  static Clamp(geometry, monitor) {
    this._validateRect(geometry)
    this._validateMonitor(monitor)
    workWidth := monitor["workRight"] - monitor["workLeft"]
    workHeight := monitor["workBottom"] - monitor["workTop"]
    width := Min(workWidth, Max(Min(160, workWidth), Round(geometry["width"])))
    height := Min(workHeight, Max(Min(64, workHeight), Round(geometry["height"])))
    left := Max(monitor["workLeft"], Min(Round(geometry["left"]), monitor["workRight"] - width))
    top := Max(monitor["workTop"], Min(Round(geometry["top"]), monitor["workBottom"] - height))
    return Map("left", left, "top", top, "width", width, "height", height)
  }

  ; A window may hang partly outside the work area, if the user can still reach it: its top edge stays in the work area, at least ReachableHeight pixels of it are above the work area bottom, and at least ReachableWidth pixels of it are inside horizontally. It is never larger than the work area.
  static ReachableWidth := 64
  static ReachableHeight := 40

  static IsReachable(geometry, monitor) {
    workWidth := monitor["workRight"] - monitor["workLeft"]
    workHeight := monitor["workBottom"] - monitor["workTop"]
    return geometry["width"] <= workWidth && geometry["height"] <= workHeight
      && geometry["top"] >= monitor["workTop"] && geometry["top"] <= monitor["workBottom"] - Min(geometry["height"], this.ReachableHeight)
      && geometry["left"] + geometry["width"] >= monitor["workLeft"] + Min(geometry["width"], this.ReachableWidth)
      && geometry["left"] <= monitor["workRight"] - Min(geometry["width"], this.ReachableWidth)
  }

  ; A move may shrink a resizable window that is larger than the work area, to the work area size on that axis. Each other size stays the same.
  static IsFitToWorkArea(prior, target, monitor, resizable) {
    if (!resizable)
      return false
    workWidth := monitor["workRight"] - monitor["workLeft"]
    workHeight := monitor["workBottom"] - monitor["workTop"]
    return target["width"] = Min(prior["width"], workWidth) && target["height"] = Min(prior["height"], workHeight)
      && (prior["width"] > workWidth || prior["height"] > workHeight)
  }

  ; Like Clamp, but keep a reachable position that hangs partly outside the work area.
  static ClampReachable(geometry, monitor) {
    clamped := this.Clamp(geometry, monitor)
    moved := Map("left", Round(geometry["left"]), "top", Round(geometry["top"]), "width", clamped["width"], "height", clamped["height"])
    return this.IsReachable(moved, monitor) ? moved : clamped
  }

  static FindMonitorForRect(geometry, monitors) {
    this._validateRect(geometry)
    if (!(monitors is Array) || !monitors.Length)
      throw ValueError("No monitor is available for freeform placement")
    bestMonitor := 0
    largestIntersection := -1
    nearestDistance := 0
    centerLeft := geometry["left"] + geometry["width"] / 2
    centerTop := geometry["top"] + geometry["height"] / 2
    for monitor in monitors {
      this._validateMonitor(monitor)
      overlapWidth := Max(0, Min(geometry["left"] + geometry["width"], monitor["workRight"]) - Max(geometry["left"], monitor["workLeft"]))
      overlapHeight := Max(0, Min(geometry["top"] + geometry["height"], monitor["workBottom"]) - Max(geometry["top"], monitor["workTop"]))
      intersection := overlapWidth * overlapHeight
      nearestLeft := Max(monitor["workLeft"], Min(centerLeft, monitor["workRight"]))
      nearestTop := Max(monitor["workTop"], Min(centerTop, monitor["workBottom"]))
      distance := (centerLeft - nearestLeft) ** 2 + (centerTop - nearestTop) ** 2
      if (!IsObject(bestMonitor) || intersection > largestIntersection || (intersection = largestIntersection && distance < nearestDistance)) {
        bestMonitor := monitor
        largestIntersection := intersection
        nearestDistance := distance
      }
    }
    return bestMonitor
  }

  ; A frame that touches no monitor is hidden, for example a window parked outside the desktop. Without monitors the answer is unknown, so return false.
  static IsOutsideMonitors(geometry, monitors) {
    if (!(geometry is Map) || !(monitors is Array) || !monitors.Length)
      return false
    for propertyName in ["left", "top", "width", "height"] {
      if (!IsNumber(geometry.Get(propertyName, "")))
        return false
    }
    if (geometry["width"] <= 0 || geometry["height"] <= 0)
      return false
    for monitor in monitors {
      left := monitor.Get("left", monitor.Get("workLeft", 0))
      top := monitor.Get("top", monitor.Get("workTop", 0))
      right := monitor.Get("right", monitor.Get("workRight", 0))
      bottom := monitor.Get("bottom", monitor.Get("workBottom", 0))
      if (geometry["left"] < right && geometry["left"] + geometry["width"] > left && geometry["top"] < bottom && geometry["top"] + geometry["height"] > top)
        return false
    }
    return true
  }

  static _validateRect(geometry) {
    if (!(geometry is Map))
      throw TypeError("Freeform geometry must be a Map")
    for propertyName in ["left", "top", "width", "height"] {
      propertyValue := geometry.Get(propertyName, "")
      if (!IsNumber(propertyValue) || Abs(propertyValue) > 1000000 || propertyValue != propertyValue)
        throw ValueError("Freeform geometry requires finite safe numbers", -1, propertyName)
    }
    if (geometry["width"] <= 0 || geometry["height"] <= 0)
      throw ValueError("Freeform geometry size must be positive")
  }

  static _validateMonitor(monitor) {
    if (!(monitor is Map) || monitor.Get("key", "") = "")
      throw ValueError("Monitor requires a stable key")
    for propertyName in ["workLeft", "workTop", "workRight", "workBottom"] {
      propertyValue := monitor.Get(propertyName, "")
      if (!IsNumber(propertyValue) || Abs(propertyValue) > 1000000 || propertyValue != propertyValue)
        throw ValueError("Monitor work area is invalid", -1, propertyName)
    }
    if (monitor["workRight"] <= monitor["workLeft"] || monitor["workBottom"] <= monitor["workTop"])
      throw ValueError("Monitor work area must have a positive size")
  }
}
