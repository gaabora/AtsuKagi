#Include WindowFrameReader.ahk
#Include MonitorBackend.ahk
#Include WindowList.ahk

class WindowsSyntheticWorkspaceWindowBackend {
  static WS_EX_TOPMOST := 0x00000008
  static WS_EX_TOOLWINDOW := 0x00000080
  static WS_EX_LAYERED := 0x00080000
  static WS_CHILD := 0x40000000
  static WS_THICKFRAME := 0x00040000
  static GW_OWNER := 4
  static GA_ROOTOWNER := 3
  static MONITOR_DEFAULTTONEAREST := 2
  static DWMWA_EXTENDED_FRAME_BOUNDS := 9
  static DWMWA_CLOAKED := 14
  static DWMWA_BORDER_COLOR := 34
  static PROCESS_QUERY_LIMITED_INFORMATION := 0x1000
  static TOKEN_QUERY := 0x0008
  static TOKEN_ELEVATION := 20
  static VT_LPWSTR := 31
  static SHELL_CLASSES := Map("Shell_TrayWnd", true, "Shell_SecondaryTrayWnd", true, "Progman", true, "WorkerW", true)

  __New(blocklistCallback:=0, globalWindowCallback:=0, shellProcessId:=0, internalWindowCallback:=0, monitorBackend:=0, startupProgress:=0, iconSize:=0) {
    this._blocklistCallback := blocklistCallback
    this._globalWindowCallback := globalWindowCallback
    this._shellProcessId := shellProcessId ? shellProcessId : DllCall("GetCurrentProcessId", "UInt")
    this._internalWindowCallback := internalWindowCallback
    this._iconHandlesByPath := Map()
    ; The program data of each window from its last full read (see _readWindowAppMetadata).
    this._appDataByHwnd := Map()
    this._classesByHwnd := Map()
    this._hungByThread := 0
    this._iconSize := iconSize = 48 ? 48 : 0
    this._hostElevated := !!A_IsAdmin
    this.BlocklistRules := []
    this._monitorBackend := IsObject(monitorBackend) ? monitorBackend : WindowsSyntheticWorkspaceMonitorBackend()
    this._monitors := []
    this.StartupProgress := startupProgress
    this._discoveryActive := false
    this._discoveryIndex := 0
    this._discoveryTotal := 0
  }

  ReadGuardedWindowSnapshots(lookup) => this.ReadTopLevelWindowSnapshots(lookup)

  ReadTopLevelWindowSnapshots(lookup:=0) {
    this._discoveryActive := true
    this._discoveryIndex := 0
    this._discoveryTotal := 0
    try {
      this._reportDiscoveryStage("Reading native monitor inventory")
      this._monitors := this._monitorBackend.ReadMonitors()
      snapshots := []
      previousDetectHiddenWindows := A_DetectHiddenWindows
      DetectHiddenWindows(true)
      try {
        this._reportDiscoveryStage("Reading the native window list")
        windowHwnds := WindowsSyntheticWorkspaceWindowList.Read()
        this._discoveryTotal := windowHwnds.Length
        stackIndex := 1
        for windowHwnd in windowHwnds {
          this._discoveryIndex := stackIndex
          this._reportDiscoveryStage("Reading window metadata")
          if (IsObject(lookup)) {
            try pin := this._retainIgnored(windowHwnd, stackIndex, lookup.Call(windowHwnd))
            catch Any
              pin := 0
            if (IsObject(pin)) {
              snapshots.Push(pin)
              stackIndex += 1
              continue
            }
          }
          try snapshot := this._readWindowSnapshot(windowHwnd, stackIndex)
          catch Error as snapshotError
            snapshot := this._createFailedSnapshot(windowHwnd, stackIndex)
          this._applyClassification(snapshot)
          snapshots.Push(snapshot)
          stackIndex += 1
        }
      } finally {
        DetectHiddenWindows(previousDetectHiddenWindows)
      }
      this._reportDiscoveryStage("Native window discovery is complete")
      return snapshots
    } finally {
      this._discoveryActive := false
    }
  }

  _retainIgnored(windowHwnd, stackIndex, record) {
    if (!IsObject(record) || record.Classification != "ignored" || record.WorkspaceId != "" || !record.Pid || record.IsHaribolShell
      || record.Pid = this._shellProcessId || WindowsSyntheticWorkspaceWindowBackend.SHELL_CLASSES.Has(record.WindowClass))
      return 0
    expected := record.ClassificationReason
    if (expected != "window is hidden" && expected != "window is DWM cloaked" && expected != "window uses the tool-window style" && expected != "window has no usable frame")
      return 0
    if (!DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &pid := 0, "UInt") || pid != record.Pid)
      return 0
    if (WinGetClass("ahk_id " windowHwnd) !== record.WindowClass || this._readWindowStyle(windowHwnd) & WindowsSyntheticWorkspaceWindowBackend.WS_CHILD)
      return 0
    internal := this._readRule(this._internalWindowCallback, windowHwnd)
    if (internal["matched"] || internal["failed"] || DllCall("GetWindow", "Ptr", windowHwnd, "UInt", 4, "Ptr") != record.OwnerHwnd
      || DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", 3, "Ptr") != record.RootOwnerHwnd)
      return 0
    visible := !!DllCall("IsWindowVisible", "Ptr", windowHwnd)
    if (expected = "window is hidden") {
      if (visible)
        return 0
    } else {
      if (!visible || DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", 14, "UInt*", &cloaked := 0, "UInt", 4, "Int") != 0)
        return 0
      if (expected = "window is DWM cloaked") {
        if (!cloaked)
          return 0
      } else {
        toolWindow := !!(WinGetExStyle("ahk_id " windowHwnd) & WindowsSyntheticWorkspaceWindowBackend.WS_EX_TOOLWINDOW)
        if (cloaked || (expected = "window uses the tool-window style" ? !toolWindow : toolWindow || this._hasUsableFrame(this._readWorkspaceFrame(windowHwnd, !!DllCall("IsIconic", "Ptr", windowHwnd)))))
          return 0
      }
    }
    return Map("hwnd", windowHwnd, "pid", pid, "classification", "ignored", "classificationReason", expected, "stackIndex", stackIndex, "retainedIgnored", record.RuntimeRecordId)
  }

  _reportDiscoveryStage(stage) {
    if (this._discoveryActive && IsObject(this.StartupProgress))
      try this.StartupProgress.Call(stage (this._discoveryTotal ? ": " this._discoveryIndex " of " this._discoveryTotal : ""))
  }

  ReadWindowSnapshot(windowHwnd) {
    return this._readSingleWindowSnapshot(windowHwnd)
  }

  ReadGeometryEventSnapshot(windowHwnd, cachedStackIndex) {
    return this._readSingleWindowSnapshot(windowHwnd, cachedStackIndex)
  }

  ReadFocusSnapshot(windowHwnd, cachedStackIndex) => this._readSingleWindowSnapshot(windowHwnd, cachedStackIndex)

  ReadEventSnapshot(windowHwnd, cachedStackIndex) => this._readSingleWindowSnapshot(windowHwnd, cachedStackIndex)

  _readSingleWindowSnapshot(windowHwnd, cachedStackIndex?) {
    if (!windowHwnd || !this._isWindow(windowHwnd))
      return 0
    previousDetectHiddenWindows := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    try {
      stackIndex := IsSet(cachedStackIndex) ? cachedStackIndex : this._readStackIndex(windowHwnd)
      try snapshot := this._readWindowSnapshot(windowHwnd, stackIndex)
      catch Error as snapshotError {
        if (!this._isWindow(windowHwnd))
          return 0
        snapshot := this._createFailedSnapshot(windowHwnd, stackIndex)
      }
      this._applyClassification(snapshot)
      return snapshot
    } finally {
      DetectHiddenWindows(previousDetectHiddenWindows)
    }
  }

  IsCaptureProtected(windowHwnd) {
    affinity := 0
    ; A failed read is not permission. Windows Graphics Capture still decides whether it can return a frame.
    return !!DllCall("GetWindowDisplayAffinity", "Ptr", windowHwnd, "UInt*", &affinity) && affinity != 0
  }

  IsThumbnailTargetCurrent(windowHwnd, expectedPid) {
    return this._hasWindowPid(windowHwnd, expectedPid)
  }

  _hasWindowPid(windowHwnd, expectedPid) {
    actualPid := 0
    return !!DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &actualPid, "UInt") && actualPid = expectedPid
  }

  ReadOutlineBorderColor(windowHwnd, expectedPid) {
    if (!windowHwnd || !expectedPid || !this._hasWindowPid(windowHwnd, expectedPid))
      return ""
    try colorRef := this._readBorderColorRef(windowHwnd)
    catch
      return ""
    if (colorRef < 0 || colorRef > 0xFFFFFF)
      return ""
    return Format("#{:02X}{:02X}{:02X}", colorRef & 255, (colorRef >> 8) & 255, (colorRef >> 16) & 255)
  }

  _readBorderColorRef(windowHwnd) {
    colorRef := 0xFFFFFFFF
    result := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspaceWindowBackend.DWMWA_BORDER_COLOR, "UInt*", &colorRef, "UInt", 4, "Int")
    return result = 0 ? colorRef : -1
  }

  ReadWindowSnapshots(windowHwnds) {
    if (!(windowHwnds is Array))
      throw TypeError("Window snapshot batch requires an Array")
    previousDetectHiddenWindows := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    try {
      this._monitors := this._monitorBackend.ReadMonitors()
      this._hungByThread := Map()
      ranks := this._readStackRanks()
      snapshots := Map()
      for windowHwnd in windowHwnds {
        if (!windowHwnd || !this._isWindow(windowHwnd)) {
          snapshots[windowHwnd] := 0
          continue
        }
        try snapshot := this._readWindowSnapshot(windowHwnd, ranks.Get(windowHwnd, 0), true)
        catch Error {
          if (!this._isWindow(windowHwnd)) {
            snapshots[windowHwnd] := 0
            continue
          }
          snapshot := this._createFailedSnapshot(windowHwnd, ranks.Get(windowHwnd, 0))
        }
        this._applyClassification(snapshot)
        snapshots[windowHwnd] := snapshot
      }
      return snapshots
    } finally {
      this._hungByThread := 0
      DetectHiddenWindows(previousDetectHiddenWindows)
    }
  }

  ReadStackRanks() {
    previousDetectHiddenWindows := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    try return this._readStackRanks()
    finally DetectHiddenWindows(previousDetectHiddenWindows)
  }

  AreWindowsAlive(windowHwnds) {
    for windowHwnd in windowHwnds {
      if (!this._isWindow(windowHwnd))
        return false
    }
    return true
  }

  FindClosedWindows(windowHwnds) {
    closed := []
    for windowHwnd in windowHwnds {
      if (!this._isWindow(windowHwnd))
        closed.Push(windowHwnd)
    }
    return closed
  }

  ; knownHidden: the handles that the cache knows as hidden windows without a role. Programs keep hundreds of them, and they were most of the 0.5 s of this read. While such a window stays hidden, only its handle and its place are returned.
  ReadReconciliationWindowSnapshots(knownHidden:=0) {
    this._monitors := this._monitorBackend.ReadMonitors()
    snapshots := []
    previousDetectHiddenWindows := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    try {
      stackIndex := 1
      for windowHwnd in WindowsSyntheticWorkspaceWindowList.Read() {
        if (knownHidden is Map && knownHidden.Has(windowHwnd) && !DllCall("IsWindowVisible", "Ptr", windowHwnd))
          snapshots.Push(Map("hwnd", windowHwnd, "stackIndex", stackIndex, "stillHidden", true))
        else
          try snapshots.Push(this._readReconciliationWindowSnapshot(windowHwnd, stackIndex))
        stackIndex += 1
      }
    } finally {
      DetectHiddenWindows(previousDetectHiddenWindows)
    }
    return snapshots
  }

  Close() {
    for executablePath, iconHandle in this._iconHandlesByPath {
      if (iconHandle)
        try DllCall("DestroyIcon", "Ptr", iconHandle)
    }
    this._iconHandlesByPath := Map()
  }

  __Delete() {
    try this.Close()
  }

  _applyClassification(snapshot) {
    classification := this.ClassifySnapshot(snapshot)
    snapshot["classification"] := classification["class"]
    snapshot["classificationReason"] := classification["reason"]
  }

  ClassifySnapshot(snapshot) {
    if (!(snapshot is Map))
      throw TypeError("Window classification snapshot must be a Map")
    if (snapshot.Get("child", false))
      return Map("class", "ignored", "reason", "window is a child control, not a top-level workspace window")
    internalWindowResult := snapshot.Has("internalWindowResult") ? snapshot["internalWindowResult"] : this._readRule(this._internalWindowCallback, snapshot.Get("hwnd", 0))
    if (internalWindowResult["matched"])
      return Map("class", "ignored", "reason", "window is an internal synthetic workspace surface")
    if (internalWindowResult["failed"])
      return Map("class", "unsupported", "reason", "internal-window check failed")
    if (snapshot.Get("snapshotFailed", false))
      return Map("class", "unsupported", "reason", "window snapshot could not be read")
    hasFrame := !snapshot.Has("geometry") || this._hasUsableFrame(snapshot["geometry"])
    if (hasFrame && snapshot.Get("pid", 0) = this._shellProcessId)
      return Map("class", "shell", "reason", "window belongs to the Haribol process")
    windowClass := snapshot.Get("windowClass", "")
    if (hasFrame && WindowsSyntheticWorkspaceWindowBackend.SHELL_CLASSES.Has(windowClass))
      return Map("class", "shell", "reason", "window is part of the Windows shell")
    ; Windows shows a "Ghost" copy of a window that does not respond. The real window keeps its card, so the copy gets none.
    if (windowClass == "Ghost")
      return Map("class", "ignored", "reason", "window is the system copy of a window that is not responding")
    if (!snapshot.Get("visible", false))
      return Map("class", "ignored", "reason", "window is hidden")
    if (snapshot.Get("cloaked", false))
      return Map("class", "ignored", "reason", "window is DWM cloaked")
    if (snapshot.Get("toolWindow", false) && !snapshot.Get("ownerDecoration", false))
      return Map("class", "ignored", "reason", "window uses the tool-window style")
    if (!hasFrame)
      return Map("class", "ignored", "reason", "window has no usable frame")
    if (snapshot.Get("blocklistCheckFailed", false))
      return Map("class", "unsupported", "reason", "workspace blocklist check failed")
    if (snapshot.Get("globalRuleCheckFailed", false))
      return Map("class", "unsupported", "reason", "global-window rule check failed")
    if (snapshot.Get("blocklisted", false))
      return Map("class", "ignored", "reason", "window matches the workspace blocklist")
    if (snapshot.Get("protected", false) || !snapshot.Get("metadataReadable", true))
      return Map("class", "unsupported", "reason", "window process is protected or unreadable")
    if (snapshot.Get("elevated", false) && !this._hostElevated)
      return Map("class", "unsupported", "reason", "window needs an elevated Haribol process")
    ; A window that is not responding stays managed: it keeps its workspace and overview card. Placement skips native writes to it until it responds.
    if (snapshot.Get("ownerHwnd", 0) || snapshot.Get("rootOwnerHwnd", snapshot.Get("hwnd", 0)) != snapshot.Get("hwnd", 0))
      return Map("class", "owned-dialog", "reason", "window follows its root owner")
    if (snapshot.Get("globalWindow", false))
      return Map("class", "global", "reason", "window matches an explicit global rule")
    return Map("class", "managed", "reason", "normal controllable top-level window")
  }

  _readWindowSnapshot(windowHwnd, stackIndex, reuseAppData:=false) {
    style := this._readWindowStyle(windowHwnd)
    if (style & WindowsSyntheticWorkspaceWindowBackend.WS_CHILD) {
      snapshot := this._createFailedSnapshot(windowHwnd, stackIndex)
      snapshot["child"] := true
      snapshot["snapshotFailed"] := false
      snapshot["metadataReadable"] := true
      snapshot["protected"] := false
      snapshot["appUserModelIdReason"] := "AppUserModelID is not read for a child window"
      return snapshot
    }
    ; Each call that goes into the Windows kernel costs about 0.2 ms, and several times more while the overview zooms. Ask only what can change. A window without an owner is its own root owner.
    ownerHwnd := DllCall("GetWindow", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspaceWindowBackend.GW_OWNER, "Ptr")
    windowPid := 0
    threadId := DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &windowPid, "UInt")
    snapshot := Map(
      "hwnd", windowHwnd,
      "pid", 0,
      "isHaribolShell", false,
      "child", false,
      "executablePath", "",
      "executableName", "",
      "windowClass", "",
      "title", "",
      "normalizedTitle", "",
      "appUserModelId", "",
      "appUserModelIdAvailable", false,
      "appUserModelIdReason", "AppUserModelID capability is not implemented yet",
      "ownerHwnd", ownerHwnd,
      "rootOwnerHwnd", ownerHwnd ? DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspaceWindowBackend.GA_ROOTOWNER, "Ptr") : windowHwnd,
      "popupHwnd", DllCall("GetLastActivePopup", "Ptr", windowHwnd, "Ptr"),
      "visible", !!DllCall("IsWindowVisible", "Ptr", windowHwnd),
      "minimized", !!DllCall("IsIconic", "Ptr", windowHwnd),
      "maximized", !!DllCall("IsZoomed", "Ptr", windowHwnd),
      "resizable", !!(style & WindowsSyntheticWorkspaceWindowBackend.WS_THICKFRAME),
      "responsive", !this._isHungWindow(windowHwnd, threadId),
      "stackIndex", stackIndex,
      "snapshotFailed", false,
      "metadataReadable", true,
      "elevated", false,
      "protected", false,
      "blocklisted", false,
      "blocklistCheckFailed", false,
      "globalWindow", false,
      "globalRuleCheckFailed", false,
      "icon", 0,
      "baseColor", "",
      "colorPreset", ""
    )
    ; Direct calls: WinGetPID, WinGetClass, WinGetTitle and WinGetExStyle together took about 1 ms for each window.
    snapshot["pid"] := windowPid
    if (!windowPid)
      snapshot["metadataReadable"] := false
    snapshot["isHaribolShell"] := snapshot["pid"] = this._shellProcessId
    snapshot["windowClass"] := reuseAppData ? this._readKnownWindowClass(windowHwnd, threadId) : this._readWindowClass(windowHwnd)
    if (snapshot["windowClass"] = "")
      snapshot["metadataReadable"] := false
    snapshot["title"] := this._readWindowTitle(windowHwnd)
    snapshot["normalizedTitle"] := Trim(RegExReplace(snapshot["title"], "\s+", " "))
    extendedStyle := DllCall("GetWindowLongW", "Ptr", windowHwnd, "Int", -20, "UInt")
    snapshot["topmost"] := (extendedStyle & WindowsSyntheticWorkspaceWindowBackend.WS_EX_TOPMOST) != 0
    snapshot["toolWindow"] := (extendedStyle & WindowsSyntheticWorkspaceWindowBackend.WS_EX_TOOLWINDOW) != 0
    snapshot["ownerDecoration"] := this._isOwnerDecoration(snapshot, extendedStyle)
    snapshot["cloaked"] := this._isWindowCloaked(windowHwnd)
    snapshot["geometry"] := this._readWorkspaceFrame(windowHwnd, snapshot["minimized"], reuseAppData)
    snapshot["monitor"] := this._readMonitor(windowHwnd)
    if (snapshot["maximized"])
      snapshot["normalGeometry"] := this._readNormalFrame(windowHwnd, snapshot["monitor"], snapshot["toolWindow"])
    snapshot["fullscreen"] := !snapshot["maximized"] && this._isFullscreen(snapshot["geometry"], snapshot["monitor"], snapshot["visible"], snapshot["minimized"])
    return this._completeWindowSnapshot(snapshot, windowHwnd, reuseAppData)
  }

  _completeWindowSnapshot(snapshot, windowHwnd, reuseAppData:=false) {
    snapshot["internalWindowResult"] := this._readRule(this._internalWindowCallback, windowHwnd)
    classification := this.ClassifySnapshot(snapshot)["class"]
    if (classification = "ignored" || classification = "unsupported")
      snapshot["appUserModelIdReason"] := "AppUserModelID is not read for an excluded window"
    else
      this._readWindowAppMetadata(snapshot, windowHwnd, reuseAppData)
    snapshot["displayTitle"] := snapshot["title"]
    return snapshot
  }

  ; reuseAppData: a batch read (before and after each switch) takes the program name, path, access rights and AppUserModelID from the last full read of the same window, process and class. These reads were half of the batch time.
  ; The process keeps the first three for its whole life. A window event reads the window in full, so a changed AppUserModelID still arrives. The exclusion rules always run: the settings can change them.
  _readWindowAppMetadata(snapshot, windowHwnd, reuseAppData:=false) {
    selector := "ahk_id " windowHwnd
    appData := reuseAppData ? this._appDataByHwnd.Get(windowHwnd, 0) : 0
    if (IsObject(appData) && (appData.Pid != snapshot["pid"] || appData.WindowClass !== snapshot["windowClass"]))
      appData := 0
    if (IsObject(appData))
      snapshot["executableName"] := appData.ExecutableName
    else {
      try snapshot["executableName"] := WinGetProcessName(selector)
      catch
        snapshot["metadataReadable"] := false
    }
    if (this.MatchesBlocklist(snapshot["executableName"], snapshot["windowClass"])) {
      snapshot["blocklisted"] := true
      return
    }
    blocklistResult := this._readRule(this._blocklistCallback, windowHwnd)
    snapshot["blocklisted"] := blocklistResult["matched"]
    snapshot["blocklistCheckFailed"] := blocklistResult["failed"]
    if (snapshot["blocklisted"] || snapshot["blocklistCheckFailed"])
      return
    processAccess := IsObject(appData) ? appData.Access : this._readProcessAccess(snapshot["pid"])
    snapshot["elevated"] := processAccess["elevated"]
    snapshot["protected"] := processAccess["protected"]
    if (IsObject(appData))
      snapshot["executablePath"] := appData.ExecutablePath
    else {
      try snapshot["executablePath"] := WinGetProcessPath(selector)
      catch {
        snapshot["metadataReadable"] := false
        return
      }
    }
    if ((snapshot["elevated"] && !this._hostElevated) || snapshot["protected"] || !snapshot["metadataReadable"]) {
      snapshot["icon"] := this._readCachedIcon(snapshot["executablePath"])
      return
    }
    globalRuleResult := this._readRule(this._globalWindowCallback, windowHwnd)
    snapshot["globalWindow"] := globalRuleResult["matched"]
    snapshot["globalRuleCheckFailed"] := globalRuleResult["failed"]
    this._reportDiscoveryStage("Reading window app identity")
    appUserModelIdResult := IsObject(appData) ? appData.AppUserModelId : this._readAppUserModelId(windowHwnd)
    if (!IsObject(appData))
      this._rememberAppData(windowHwnd, {Pid: snapshot["pid"], WindowClass: snapshot["windowClass"], ExecutableName: snapshot["executableName"], ExecutablePath: snapshot["executablePath"], Access: processAccess, AppUserModelId: appUserModelIdResult})
    snapshot["appUserModelId"] := appUserModelIdResult["value"]
    snapshot["appUserModelIdAvailable"] := appUserModelIdResult["available"]
    snapshot["appUserModelIdReason"] := appUserModelIdResult["reason"]
    this._reportDiscoveryStage("Reading the window app icon")
    snapshot["icon"] := this._readCachedIcon(snapshot["executablePath"])
  }

  _rememberAppData(windowHwnd, appData) {
    if (this._appDataByHwnd.Count >= 512) {
      for rememberedHwnd in this._appDataByHwnd.Clone() {
        if (!this._isWindow(rememberedHwnd))
          this._appDataByHwnd.Delete(rememberedHwnd)
      }
    }
    this._appDataByHwnd[windowHwnd] := appData
  }

  _createFailedSnapshot(windowHwnd, stackIndex) {
    return Map(
      "hwnd", windowHwnd,
      "pid", 0,
      "isHaribolShell", false,
      "executablePath", "",
      "executableName", "",
      "windowClass", "",
      "title", "",
      "normalizedTitle", "",
      "appUserModelId", "",
      "appUserModelIdAvailable", false,
      "appUserModelIdReason", "window snapshot could not be read",
      "ownerHwnd", 0,
      "rootOwnerHwnd", windowHwnd,
      "popupHwnd", 0,
      "geometry", Map(),
      "monitor", Map(),
      "visible", false,
      "minimized", false,
      "maximized", false,
      "resizable", false,
      "fullscreen", false,
      "topmost", false,
      "cloaked", false,
      "responsive", false,
      "stackIndex", stackIndex,
      "snapshotFailed", true,
      "metadataReadable", false,
      "elevated", false,
      "protected", true,
      "toolWindow", false,
      "blocklisted", false,
      "blocklistCheckFailed", false,
      "globalWindow", false,
      "globalRuleCheckFailed", false,
      "displayTitle", "",
      "icon", 0,
      "baseColor", "",
      "colorPreset", ""
    )
  }

  ; The class of a window never changes. The thread ID shows that the handle still belongs to the same window.
  _readKnownWindowClass(windowHwnd, threadId) {
    known := this._classesByHwnd.Get(windowHwnd, 0)
    if (IsObject(known) && known.ThreadId = threadId)
      return known.WindowClass
    windowClass := this._readWindowClass(windowHwnd)
    if (this._classesByHwnd.Count >= 512)
      this._classesByHwnd.Clear()
    if (threadId && windowClass != "")
      this._classesByHwnd[windowHwnd] := {ThreadId: threadId, WindowClass: windowClass}
    return windowClass
  }

  ; Windows stops to answer per thread, so one batch read asks once for all windows of a thread.
  _isHungWindow(windowHwnd, threadId) {
    ; A timer can run another batch read meanwhile and clear the property.
    hungByThread := this._hungByThread
    if (!IsObject(hungByThread) || !threadId)
      return !!DllCall("IsHungAppWindow", "Ptr", windowHwnd)
    if (!hungByThread.Has(threadId))
      hungByThread[threadId] := !!DllCall("IsHungAppWindow", "Ptr", windowHwnd)
    return hungByThread[threadId]
  }

  _readWindowClass(windowHwnd) {
    nameBuffer := Buffer(514, 0)
    length := DllCall("GetClassNameW", "Ptr", windowHwnd, "Ptr", nameBuffer, "Int", 257, "Int")
    return length ? StrGet(nameBuffer, length, "UTF-16") : ""
  }

  ; InternalGetWindowText reads the stored title in one call. GetWindowTextW gives the same text for a window of another process, but needs a second call for the length.
  _readWindowTitle(windowHwnd) {
    shortBuffer := Buffer(1024, 0)
    length := DllCall("InternalGetWindowText", "Ptr", windowHwnd, "Ptr", shortBuffer, "Int", 512, "Int")
    if (length < 511)
      return length ? StrGet(shortBuffer, length, "UTF-16") : ""
    capacity := DllCall("GetWindowTextLengthW", "Ptr", windowHwnd, "Int") + 1
    if (capacity <= 1)
      return ""
    titleBuffer := Buffer(capacity * 2, 0)
    length := DllCall("GetWindowTextW", "Ptr", windowHwnd, "Ptr", titleBuffer, "Int", capacity, "Int")
    return length ? StrGet(titleBuffer, length, "UTF-16") : ""
  }

  _readWindowStyle(windowHwnd) {
    styleCall := A_PtrSize = 8 ? "GetWindowLongPtrW" : "GetWindowLongW"
    return DllCall(styleCall, "Ptr", windowHwnd, "Int", -16, "Ptr")
  }

  _readVisibleFrame(windowHwnd) => WindowsSyntheticWorkspaceFrameReader.ReadVisibleFrame(windowHwnd)

  _hasUsableFrame(frame) => frame.Get("width", 0) > 0 && frame.Get("height", 0) > 0

  _isOwnerDecoration(snapshot, extendedStyle) {
    if (!snapshot["visible"] || !snapshot["pid"] || snapshot["windowClass"] != "WindowShadow" || !snapshot["ownerHwnd"] || snapshot["ownerHwnd"] != snapshot["rootOwnerHwnd"]
      || !snapshot["toolWindow"] || !(extendedStyle & WindowsSyntheticWorkspaceWindowBackend.WS_EX_LAYERED))
      return false
    ownerPid := 0
    return !!DllCall("GetWindowThreadProcessId", "Ptr", snapshot["ownerHwnd"], "UInt*", &ownerPid, "UInt") && ownerPid = snapshot["pid"]
  }

  _readNormalFrame(windowHwnd, monitor, toolWindow) {
    placement := Buffer(44, 0)
    NumPut("UInt", placement.Size, placement)
    if (!DllCall("GetWindowPlacement", "Ptr", windowHwnd, "Ptr", placement))
      return Map()
    frame := this._rectBufferToMap(placement, 28)
    if (!toolWindow && monitor is Map) {
      frame["left"] += monitor.Get("workLeft", 0) - monitor.Get("left", 0)
      frame["top"] += monitor.Get("workTop", 0) - monitor.Get("top", 0)
    }
    return frame
  }

  _readWorkspaceFrame(windowHwnd, minimized, reuseSettled:=false) {
    frame := reuseSettled ? WindowsSyntheticWorkspaceFrameReader.ReadSettledFrame(windowHwnd) : this._readVisibleFrame(windowHwnd)
    if (!minimized || this._hasUsableFrame(frame))
      return frame
    placement := Buffer(44, 0)
    NumPut("UInt", placement.Size, placement)
    if (!DllCall("GetWindowPlacement", "Ptr", windowHwnd, "Ptr", placement.Ptr))
      return frame
    return this._rectBufferToMap(placement, 28)
  }

  static ParseBlocklist(text) {
    rules := []
    for ruleText in StrSplit(text, ",") {
      rule := Map()
      for term in StrSplit(Trim(ruleText), "+") {
        if (!RegExMatch(Trim(term), "i)^(exe|class):\s*([^:/\\]+)$", &match) || Trim(match[2]) = "" || rule.Has(StrLower(match[1]))) {
          rule.Clear()
          break
        }
        rule[StrLower(match[1])] := StrLower(Trim(match[2]))
      }
      if (rule.Count)
        rules.Push(rule)
    }
    return rules
  }

  MatchesBlocklist(executableName, windowClass) {
    executableName := StrLower(executableName)
    windowClass := StrLower(windowClass)
    for rule in this.BlocklistRules {
      if ((!rule.Has("exe") || rule["exe"] = executableName) && (!rule.Has("class") || rule["class"] = windowClass))
        return true
    }
    return false
  }

  _rectBufferToMap(rectBuffer, offset:=0) {
    left := NumGet(rectBuffer, offset, "Int")
    top := NumGet(rectBuffer, offset + 4, "Int")
    right := NumGet(rectBuffer, offset + 8, "Int")
    bottom := NumGet(rectBuffer, offset + 12, "Int")
    return Map("left", left, "top", top, "width", right - left, "height", bottom - top)
  }

  _readMonitor(windowHwnd) {
    monitorHandle := DllCall("MonitorFromWindow", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspaceWindowBackend.MONITOR_DEFAULTTONEAREST, "Ptr")
    if (!monitorHandle)
      return Map()
    for monitor in this._monitors {
      if (monitor["handle"] = monitorHandle)
        return monitor.Clone()
    }
    monitorInfo := Buffer(40, 0)
    NumPut("UInt", monitorInfo.Size, monitorInfo, 0)
    if (!DllCall("User32\GetMonitorInfoW", "Ptr", monitorHandle, "Ptr", monitorInfo.Ptr))
      return Map()
    return Map(
      "handle", monitorHandle,
      "left", NumGet(monitorInfo, 4, "Int"),
      "top", NumGet(monitorInfo, 8, "Int"),
      "right", NumGet(monitorInfo, 12, "Int"),
      "bottom", NumGet(monitorInfo, 16, "Int"),
      "workLeft", NumGet(monitorInfo, 20, "Int"),
      "workTop", NumGet(monitorInfo, 24, "Int"),
      "workRight", NumGet(monitorInfo, 28, "Int"),
      "workBottom", NumGet(monitorInfo, 32, "Int")
    )
  }

  _isFullscreen(geometry, monitor, visible, minimized) {
    if (!visible || minimized || !(geometry is Map) || !(monitor is Map) || !geometry.Count || !monitor.Count)
      return false
    tolerance := 2
    return Abs(geometry["left"] - monitor["left"]) <= tolerance
      && Abs(geometry["top"] - monitor["top"]) <= tolerance
      && Abs(geometry["left"] + geometry["width"] - monitor["right"]) <= tolerance
      && Abs(geometry["top"] + geometry["height"] - monitor["bottom"]) <= tolerance
  }

  _isWindowCloaked(windowHwnd) {
    cloaked := 0
    try return DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspaceWindowBackend.DWMWA_CLOAKED, "UInt*", &cloaked, "UInt", 4, "Int") = 0 && !!cloaked
    return false
  }

  _readProcessAccess(processId) {
    if (!processId)
      return Map("elevated", false, "protected", true)
    processHandle := DllCall("OpenProcess", "UInt", WindowsSyntheticWorkspaceWindowBackend.PROCESS_QUERY_LIMITED_INFORMATION, "Int", false, "UInt", processId, "Ptr")
    if (!processHandle)
      return Map("elevated", false, "protected", true)
    tokenHandle := 0
    try {
      if (!DllCall("Advapi32\OpenProcessToken", "Ptr", processHandle, "UInt", WindowsSyntheticWorkspaceWindowBackend.TOKEN_QUERY, "Ptr*", &tokenHandle))
        return Map("elevated", false, "protected", true)
      elevationBuffer := Buffer(4, 0)
      returnLength := 0
      if (!DllCall("Advapi32\GetTokenInformation", "Ptr", tokenHandle, "Int", WindowsSyntheticWorkspaceWindowBackend.TOKEN_ELEVATION, "Ptr", elevationBuffer.Ptr, "UInt", elevationBuffer.Size, "UInt*", &returnLength))
        return Map("elevated", false, "protected", true)
      return Map("elevated", !!NumGet(elevationBuffer, 0, "UInt"), "protected", false)
    } finally {
      if (tokenHandle)
        DllCall("CloseHandle", "Ptr", tokenHandle)
      DllCall("CloseHandle", "Ptr", processHandle)
    }
  }

  _readRule(callback, windowHwnd) {
    if (!IsObject(callback))
      return Map("matched", false, "failed", false)
    try return Map("matched", !!callback.Call(windowHwnd), "failed", false)
    catch
      return Map("matched", false, "failed", true)
  }

  _readStackIndex(windowHwnd) {
    stackIndex := 1
    for stackedHwnd in WindowsSyntheticWorkspaceWindowList.Read() {
      if (stackedHwnd = windowHwnd)
        return stackIndex
      stackIndex += 1
    }
    return 0
  }

  _readStackRanks() => WindowsSyntheticWorkspaceWindowList.ReadRanks()

  _isWindow(windowHwnd) {
    return !!DllCall("IsWindow", "Ptr", windowHwnd)
  }

  _readReconciliationWindowSnapshot(windowHwnd, stackIndex) {
    if (!DllCall("IsWindow", "Ptr", windowHwnd))
      throw Error("Window disappeared during reconciliation")
    selector := "ahk_id " windowHwnd
    title := ""
    extendedStyle := 0
    try title := WinGetTitle(selector)
    try extendedStyle := WinGetExStyle(selector)
    minimized := !!DllCall("IsIconic", "Ptr", windowHwnd)
    return Map(
      "hwnd", windowHwnd,
      "title", title,
      "ownerHwnd", DllCall("GetWindow", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspaceWindowBackend.GW_OWNER, "Ptr"),
      "rootOwnerHwnd", DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspaceWindowBackend.GA_ROOTOWNER, "Ptr"),
      "geometry", this._readWorkspaceFrame(windowHwnd, minimized),
      "visible", !!DllCall("IsWindowVisible", "Ptr", windowHwnd),
      "minimized", minimized,
      "maximized", !!DllCall("IsZoomed", "Ptr", windowHwnd),
      "topmost", (extendedStyle & WindowsSyntheticWorkspaceWindowBackend.WS_EX_TOPMOST) != 0,
      "cloaked", this._isWindowCloaked(windowHwnd),
      "responsive", !DllCall("IsHungAppWindow", "Ptr", windowHwnd),
      "stackIndex", stackIndex
    )
  }

  _readAppUserModelId(windowHwnd) {
    propertyStorePointer := 0
    propertyVariant := 0
    try {
      propertyStoreIid := this._createGuid("{886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99}")
      result := DllCall("Shell32\SHGetPropertyStoreForWindow", "Ptr", windowHwnd, "Ptr", propertyStoreIid.Ptr, "Ptr*", &propertyStorePointer, "Int")
      if (result < 0 || !propertyStorePointer)
        return Map("value", "", "available", false, "reason", "AppUserModelID unavailable: " this._formatHResult(result))
      propertyKey := this._createGuid("{9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3}", 20)
      NumPut("UInt", 5, propertyKey, 16)
      propertyVariant := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
      getValueMethod := NumGet(NumGet(propertyStorePointer, 0, "Ptr"), 5 * A_PtrSize, "Ptr")
      result := DllCall(getValueMethod, "Ptr", propertyStorePointer, "Ptr", propertyKey.Ptr, "Ptr", propertyVariant.Ptr, "Int")
      if (result < 0)
        return Map("value", "", "available", false, "reason", "AppUserModelID unavailable: " this._formatHResult(result))
      variantType := NumGet(propertyVariant, 0, "UShort")
      if (variantType = 0)
        return Map("value", "", "available", false, "reason", "AppUserModelID is not set")
      if (variantType != WindowsSyntheticWorkspaceWindowBackend.VT_LPWSTR)
        return Map("value", "", "available", false, "reason", "AppUserModelID has an unsupported value type")
      valuePointer := NumGet(propertyVariant, 8, "Ptr")
      appUserModelId := valuePointer ? StrGet(valuePointer, "UTF-16") : ""
      if (appUserModelId = "")
        return Map("value", "", "available", false, "reason", "AppUserModelID is empty")
      return Map("value", appUserModelId, "available", true, "reason", "AppUserModelID read from the window property store")
    } catch Error as appUserModelIdError {
      return Map("value", "", "available", false, "reason", "AppUserModelID unavailable: " appUserModelIdError.Message)
    } finally {
      if (IsObject(propertyVariant))
        try DllCall("Ole32\PropVariantClear", "Ptr", propertyVariant.Ptr)
      if (propertyStorePointer)
        this._releaseComPointer(propertyStorePointer)
    }
  }

  _createGuid(guidText, bufferSize:=16) {
    guidBuffer := Buffer(bufferSize, 0)
    result := DllCall("Ole32\CLSIDFromString", "WStr", guidText, "Ptr", guidBuffer.Ptr, "Int")
    if (result < 0)
      throw Error("CLSIDFromString failed: " this._formatHResult(result))
    return guidBuffer
  }

  _releaseComPointer(interfacePointer) {
    releaseMethod := NumGet(NumGet(interfacePointer, 0, "Ptr"), 2 * A_PtrSize, "Ptr")
    DllCall(releaseMethod, "Ptr", interfacePointer, "UInt")
  }

  _formatHResult(result) {
    return Format("0x{:08X}", result & 0xFFFFFFFF)
  }

  _readCachedIcon(executablePath) {
    if (executablePath = "")
      return 0
    cacheKey := StrLower(executablePath)
    if (this._iconHandlesByPath.Has(cacheKey))
      return this._iconHandlesByPath[cacheKey]
    if (this._iconSize) {
      iconHandle := 0
      result := -1
      try result := DllCall("Shell32\SHDefExtractIconW", "WStr", executablePath, "Int", 0, "UInt", 0, "Ptr*", &iconHandle, "Ptr", 0, "UInt", this._iconSize, "Int")
      if (result = 0 && iconHandle) {
        this._iconHandlesByPath[cacheKey] := iconHandle
        return iconHandle
      }
      if (iconHandle)
        DllCall("DestroyIcon", "Ptr", iconHandle)
    }
    largeIconHandle := 0
    smallIconHandle := 0
    try DllCall("Shell32\ExtractIconExW", "WStr", executablePath, "Int", 0, "Ptr*", &largeIconHandle, "Ptr*", &smallIconHandle, "UInt", 1, "UInt")
    iconHandle := this._iconSize && largeIconHandle ? largeIconHandle : smallIconHandle ? smallIconHandle : largeIconHandle
    if (smallIconHandle && largeIconHandle && smallIconHandle != largeIconHandle)
      DllCall("DestroyIcon", "Ptr", iconHandle = smallIconHandle ? largeIconHandle : smallIconHandle)
    this._iconHandlesByPath[cacheKey] := iconHandle
    return iconHandle
  }
}
