class SyntheticWorkspaceGeometry {
  static Capture(geometry, monitor) {
    this._validateRect(geometry)
    this._validateMonitor(monitor)
    workWidth := monitor["workRight"] - monitor["workLeft"]
    workHeight := monitor["workBottom"] - monitor["workTop"]
    return Map("monitorKey", monitor["key"], "normalized", Map(
      "left", (geometry["left"] - monitor["workLeft"]) / workWidth,
      "top", (geometry["top"] - monitor["workTop"]) / workHeight,
      "width", geometry["width"] / workWidth,
      "height", geometry["height"] / workHeight
    ))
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
    geometry := Map(
      "left", Round(targetMonitor["workLeft"] + normalized["left"] * workWidth),
      "top", Round(targetMonitor["workTop"] + normalized["top"] * workHeight),
      "width", Max(1, Round(normalized["width"] * workWidth)),
      "height", Max(1, Round(normalized["height"] * workHeight))
    )
    return Map("geometry", this.Clamp(geometry, targetMonitor), "monitorKey", targetMonitor["key"], "isFallback", !IsObject(savedMonitor))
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
