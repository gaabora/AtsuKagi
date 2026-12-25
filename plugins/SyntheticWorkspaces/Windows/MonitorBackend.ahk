class WindowsSyntheticWorkspaceMonitorBackend {
  static QDC_ONLY_ACTIVE_PATHS := 0x00000002
  static ERROR_INSUFFICIENT_BUFFER := 122
  static DISPLAYCONFIG_PATH_INFO_SIZE := 72
  static DISPLAYCONFIG_MODE_INFO_SIZE := 64
  static DISPLAYCONFIG_SOURCE_DEVICE_NAME_SIZE := 84
  static DISPLAYCONFIG_TARGET_DEVICE_NAME_SIZE := 420
  static DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME := 1
  static DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME := 2
  static MONITOR_DEFAULTTOPRIMARY := 1

  ; Not WindowInfo.Monitors: each monitor also gets a key that stays the same after a restart, its device name and its handle.
  ReadMonitors() {
    devicePathsByName := this._readDevicePaths()
    monitors := []
    monitorCount := MonitorGetCount()
    primaryIndex := MonitorGetPrimary()
    monitorIndex := 1
    while (monitorIndex <= monitorCount) {
      MonitorGet(monitorIndex, &left, &top, &right, &bottom)
      MonitorGetWorkArea(monitorIndex, &workLeft, &workTop, &workRight, &workBottom)
      deviceName := MonitorGetName(monitorIndex)
      devicePath := devicePathsByName.Get(StrLower(deviceName), "")
      stableKey := devicePath != "" ? "display-path:" devicePath : "display-fallback:" StrLower(deviceName) ":" left "," top "," (right - left) "," (bottom - top)
      centerPoint := Buffer(8, 0)
      NumPut("Int", Floor((left + right) / 2), "Int", Floor((top + bottom) / 2), centerPoint)
      monitorHandle := DllCall("MonitorFromPoint", "Int64", NumGet(centerPoint, 0, "Int64"), "UInt", WindowsSyntheticWorkspaceMonitorBackend.MONITOR_DEFAULTTOPRIMARY, "Ptr")
      monitors.Push(Map(
        "key", stableKey,
        "identitySource", devicePath != "" ? "display-device-path" : "device-name-and-geometry",
        "deviceName", deviceName,
        "handle", monitorHandle,
        "left", left,
        "top", top,
        "right", right,
        "bottom", bottom,
        "workLeft", workLeft,
        "workTop", workTop,
        "workRight", workRight,
        "workBottom", workBottom,
        "primary", monitorIndex = primaryIndex
      ))
      monitorIndex += 1
    }
    return monitors
  }

  GetFallbackMonitorKey(monitors) {
    if (!(monitors is Array) || !monitors.Length)
      return ""
    pointerBuffer := Buffer(8, 0)
    pointerMonitorHandle := 0
    if (DllCall("GetCursorPos", "Ptr", pointerBuffer.Ptr))
      pointerMonitorHandle := DllCall("MonitorFromPoint", "Int64", NumGet(pointerBuffer, 0, "Int64"), "UInt", WindowsSyntheticWorkspaceMonitorBackend.MONITOR_DEFAULTTOPRIMARY, "Ptr")
    primaryKey := ""
    for monitor in monitors {
      if (pointerMonitorHandle && monitor.Get("handle", 0) = pointerMonitorHandle)
        return monitor["key"]
      if (monitor.Get("primary", false))
        primaryKey := monitor["key"]
    }
    return primaryKey != "" ? primaryKey : monitors[1]["key"]
  }

  _readDevicePaths() {
    devicePathsByName := Map()
    try {
      attemptNumber := 1
      while (attemptNumber <= 2) {
        pathCount := 0
        modeCount := 0
        result := DllCall("GetDisplayConfigBufferSizes", "UInt", WindowsSyntheticWorkspaceMonitorBackend.QDC_ONLY_ACTIVE_PATHS, "UInt*", &pathCount, "UInt*", &modeCount, "Int")
        if (result != 0 || pathCount < 1 || pathCount > 256 || modeCount < 1 || modeCount > 1024)
          return devicePathsByName
        pathBuffer := Buffer(pathCount * WindowsSyntheticWorkspaceMonitorBackend.DISPLAYCONFIG_PATH_INFO_SIZE, 0)
        modeBuffer := Buffer(modeCount * WindowsSyntheticWorkspaceMonitorBackend.DISPLAYCONFIG_MODE_INFO_SIZE, 0)
        result := DllCall("QueryDisplayConfig", "UInt", WindowsSyntheticWorkspaceMonitorBackend.QDC_ONLY_ACTIVE_PATHS, "UInt*", &pathCount, "Ptr", pathBuffer.Ptr, "UInt*", &modeCount, "Ptr", modeBuffer.Ptr, "Ptr", 0, "Int")
        if (result = WindowsSyntheticWorkspaceMonitorBackend.ERROR_INSUFFICIENT_BUFFER) {
          attemptNumber += 1
          continue
        }
        if (result != 0)
          return devicePathsByName
        pathIndex := 0
        while (pathIndex < pathCount) {
          pathOffset := pathIndex * WindowsSyntheticWorkspaceMonitorBackend.DISPLAYCONFIG_PATH_INFO_SIZE
          sourceName := this._readPathDeviceName(pathBuffer, pathOffset, false)
          targetPath := this._readPathDeviceName(pathBuffer, pathOffset + 20, true)
          if (sourceName != "" && targetPath != "") {
            sourceKey := StrLower(sourceName)
            targetKey := StrLower(targetPath)
            existingPath := devicePathsByName.Get(sourceKey, "")
            if (existingPath = "" || StrCompare(targetKey, existingPath) < 0)
              devicePathsByName[sourceKey] := targetKey
          }
          pathIndex += 1
        }
        return devicePathsByName
      }
    }
    return devicePathsByName
  }

  _readPathDeviceName(pathBuffer, pathOffset, readTarget) {
    requestSize := readTarget ? WindowsSyntheticWorkspaceMonitorBackend.DISPLAYCONFIG_TARGET_DEVICE_NAME_SIZE : WindowsSyntheticWorkspaceMonitorBackend.DISPLAYCONFIG_SOURCE_DEVICE_NAME_SIZE
    requestType := readTarget ? WindowsSyntheticWorkspaceMonitorBackend.DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME : WindowsSyntheticWorkspaceMonitorBackend.DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME
    request := Buffer(requestSize, 0)
    NumPut("UInt", requestType, "UInt", requestSize, request)
    NumPut("Int64", NumGet(pathBuffer, pathOffset, "Int64"), request, 8)
    NumPut("UInt", NumGet(pathBuffer, pathOffset + 8, "UInt"), request, 16)
    if (DllCall("DisplayConfigGetDeviceInfo", "Ptr", request.Ptr, "Int") != 0)
      return ""
    return StrGet(request.Ptr + (readTarget ? 164 : 20), readTarget ? 128 : 32, "UTF-16")
  }
}
