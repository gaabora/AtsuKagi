#Requires AutoHotkey v2.0
#SingleInstance Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\RuntimeWindowCache.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk

if (A_Args.Length >= 2 && A_Args[1] = "--unresponsive-fixture") {
  StartSyntheticWorkspaceNativeHangFixture(A_Args[2])
  return
}

if (A_Args.Length >= 3 && A_Args[1] = "--owner-fixture") {
  StartSyntheticWorkspaceNativeOwnerFixture(A_Args[2], A_Args[3] = "dialog", A_Args[3] = "topmost")
  return
}

if (A_Args.Length && A_Args[1] = "--foreign-owner-cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesForeignOwnerPlacementTests)
  ExitApp()
}

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesPlacementTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesPlacementTests)

StartSyntheticWorkspaceNativeHangFixture(token) {
  static fixtureGui := 0
  fixtureGui := CreateSyntheticWorkspacePlacementWindow("frozen " token, "553366", "+AlwaysOnTop -Caption")
  OnMessage(0x8001, (messageParams*) => DllCall("Sleep", "UInt", 6500))
  Persistent(true)
}

StartSyntheticWorkspaceNativeOwnerFixture(token, withDialog, alreadyTopmost:=false) {
  static anchorGui := 0, rootGui := 0, dialogGui := 0
  anchorGui := CreateSyntheticWorkspacePlacementWindow("foreign anchor " token, "224466")
  rootGui := CreateSyntheticWorkspacePlacementWindow("foreign root " token, "225522", alreadyTopmost ? "+AlwaysOnTop" : "")
  if (withDialog)
    dialogGui := CreateSyntheticWorkspacePlacementWindow("foreign dialog " token, "226655", "+Owner" rootGui.Hwnd)
  OnMessage(0x8002, (messageParams*) => DllCall("Sleep", "UInt", 150))
  SetTimer(() => ExitApp(), -12000)
  Persistent(true)
}

class SyntheticWorkspaceForeignOwnerFixture {
  __New(withDialog, alreadyTopmost:=false) {
    token := A_TickCount "-" ProcessExist()
    commandLine := '"' A_AhkPath '" /ErrorStdOut=UTF-8 "' A_ScriptFullPath '" --owner-fixture "' token '" "' (alreadyTopmost ? "topmost" : withDialog ? "dialog" : "single") '"'
    Run(commandLine, A_ScriptDir, "Hide", &fixturePid)
    this.Pid := fixturePid
    try {
      this.AnchorHwnd := WinWait("SW native check foreign anchor " token " ahk_pid " fixturePid,, 3)
      this.RootHwnd := WinWait("SW native check foreign root " token " ahk_pid " fixturePid,, 3)
      this.DialogHwnd := withDialog ? WinWait("SW native check foreign dialog " token " ahk_pid " fixturePid,, 3) : 0
      if (!this.AnchorHwnd || !this.RootHwnd || (withDialog && !this.DialogHwnd))
        throw Error("The test-owned foreign process did not create its sample windows")
    } catch Error as fixtureError {
      this.Close()
      throw fixtureError
    }
  }

  Close() {
    if (ProcessExist(this.Pid)) {
      ProcessClose(this.Pid)
      ProcessWaitClose(this.Pid, 2)
    }
    if (ProcessExist(this.Pid))
      throw Error("The test-owned foreign process did not stop")
  }
}

class SyntheticWorkspaceScopedPlacementBackend extends WindowsSyntheticWorkspacePlacementBackend {
  _readCoverAreas() {
    MonitorGetWorkArea(MonitorGetPrimary(), &workLeft, &workTop, &workRight, &workBottom)
    return [Map("left", workLeft + 20, "top", workTop + 20, "width", 120, "height", 80), Map("left", workLeft + 145, "top", workTop + 20, "width", 120, "height", 80)]
  }

  _applyFocus(plan) {
    return plan.Get("focusHwnd", 0) ? super._applyFocus(plan) : true
  }
}

class SyntheticWorkspaceCountedPlacementBackend extends SyntheticWorkspaceScopedPlacementBackend {
  __New() {
    super.__New()
    this.ApplyCount := 0
    this.BeforeApply := 0
  }

  ApplyPlan(plan) {
    this.ApplyCount += 1
    if (IsObject(this.BeforeApply))
      this.BeforeApply.Call()
    return super.ApplyPlan(plan)
  }
}

class SyntheticWorkspaceStartupCoverTestBackend extends SyntheticWorkspaceScopedPlacementBackend {
  IgnoreRaiseHwnd := 0

  _setStackPosition(windowHwnd, insertAfterHwnd) {
    if (windowHwnd = this.IgnoreRaiseHwnd && insertAfterHwnd = WindowsSyntheticWorkspacePlacementBackend.HWND_TOP)
      return true
    return super._setStackPosition(windowHwnd, insertAfterHwnd)
  }
}

class SyntheticWorkspaceScopedNativeSnapshotBackend extends WindowsSyntheticWorkspaceWindowBackend {
  __New(windowHwnds, shellHwnd) {
    super.__New()
    this.WindowHwnds := windowHwnds
    this.ShellHwnd := shellHwnd
  }

  ; Same signature as the real backend: the guarded read passes a cache lookup. The scoped sample reads its own windows only, so it does not use it.
  ReadTopLevelWindowSnapshots(lookup:=0) {
    this._monitors := this._monitorBackend.ReadMonitors()
    snapshots := []
    for windowHwnd in this.WindowHwnds {
      snapshot := this.ReadWindowSnapshot(windowHwnd)
      if (snapshot is Map)
        snapshots.Push(snapshot)
    }
    return snapshots
  }

  ReadReconciliationWindowSnapshots(knownHidden:=0) {
    return this.ReadTopLevelWindowSnapshots()
  }

  _applyClassification(snapshot) {
    isShell := snapshot["hwnd"] = this.ShellHwnd
    isOwned := snapshot.Get("ownerHwnd", 0) || snapshot.Get("rootOwnerHwnd", snapshot["hwnd"]) != snapshot["hwnd"]
    snapshot["classification"] := isShell ? "shell" : isOwned ? "owned-dialog" : "managed"
    snapshot["classificationReason"] := "explicitly scoped native test window"
    snapshot["isHaribolShell"] := isShell
  }
}

CreateSyntheticWorkspacePlacementWindow(title, color, options:="") {
  MonitorGetWorkArea(MonitorGetPrimary(), &workLeft, &workTop, &workRight, &workBottom)
  windowGui := Gui("+ToolWindow -DPIScale " options, "SW native check " title)
  windowGui.BackColor := color
  windowGui.Show("NA x" (workLeft + 35) " y" (workTop + 35) " w180 h100")
  return windowGui
}

CreateSyntheticWorkspaceNativeWindowPlan(backend, windowGui, role:="active", overrides:=0) {
  windowHwnd := windowGui.Hwnd
  observedState := Map("geometry", backend._readVisibleFrame(windowHwnd), "topmost", backend._readTopmost(windowHwnd), "minimized", backend._isMinimized(windowHwnd), "visible", true)
  snapshot := Map("hwnd", windowHwnd, "classification", "managed", "classificationReason", "native test window", "responsive", true, "visible", true, "geometry", observedState["geometry"])
  record := SyntheticWorkspaceRuntimeWindowRecord("native-" windowHwnd, snapshot, "workspace-1")
  record.State.Desired := observedState.Clone()
  windowPlan := Map("hwnd", windowHwnd, "record", record, "runtimeRecordId", record.RuntimeRecordId, "classification", "managed", "role", role, "prior", observedState.Clone(), "current", observedState.Clone(), "target", observedState.Clone(), "applyGeometry", false, "applyTopmost", false, "applyMinimized", false, "moveOffscreen", false)
  if (overrides is Map) {
    for propertyName, propertyValue in overrides
      windowPlan[propertyName] := propertyValue
  }
  return windowPlan
}

CreateSyntheticWorkspaceNativePlan(windowPlans, activeGroups:=0, inactiveGroups:=0, specialGroups:=0, shellHwnds:=0) {
  return Map("transactionId", "native-transaction", "windows", windowPlans, "activeGroups", activeGroups is Array ? activeGroups : [], "inactiveGroups", inactiveGroups is Array ? inactiveGroups : [], "specialTopmostGroups", specialGroups is Array ? specialGroups : [], "shellHwnds", shellHwnds is Array ? shellHwnds : [], "inactiveHwnds", [], "focusHwnd", 0, "priorFocusHwnd", 0)
}

class SyntheticWorkspacesPlacementTests {
  Begin() {
    this.Backend := SyntheticWorkspaceScopedPlacementBackend()
    this.Backend.Start()
    this.Windows := []
    this.ForegroundBefore := this.Backend.GetForegroundHwnd()
  }

  End() {
    this.Backend.Close()
    for windowGui in this.Windows
      try windowGui.Destroy()
    if (this.ForegroundBefore && this.Backend.GetForegroundHwnd() != this.ForegroundBefore)
      DllCall("SetForegroundWindow", "Ptr", this.ForegroundBefore)
  }

  ; A window outside every monitor has no invisible border in the DWM frame. The reader keeps the border it saw on screen, so a window that comes back lands on its old frame.
  T00_OffscreenWindowKeepsItsVisibleFrameAndComesBackExactly() {
    sizable := Gui("+Resize -DPIScale", "SW native check border")
    this.Windows.Push(sizable)
    MonitorGetWorkArea(MonitorGetPrimary(), &workLeft, &workTop)
    sizable.Show("NA x" (workLeft + 60) " y" (workTop + 60) " w300 h200")
    onScreen := this.Backend._readVisibleFrame(sizable.Hwnd)
    windowRect := this.Backend._readWindowRect(sizable.Hwnd)
    Yunit.Assert(windowRect["width"] > onScreen["width"], "the test window has an invisible border")
    hidden := Map("left", 9000, "top", onScreen["top"], "width", onScreen["width"], "height", onScreen["height"])
    Yunit.Assert(this.Backend._moveWindow(sizable.Hwnd, hidden))
    offScreen := this.Backend._readVisibleFrame(sizable.Hwnd)
    Yunit.Assert(offScreen["left"] = 9000 && offScreen["width"] = onScreen["width"] && offScreen["height"] = onScreen["height"], "offscreen " offScreen["left"] "," offScreen["width"] "x" offScreen["height"] " on screen " onScreen["left"] "," onScreen["width"] "x" onScreen["height"] " rect " windowRect["width"])
    Yunit.Assert(this.Backend._moveWindow(sizable.Hwnd, onScreen))
    back := this.Backend._readVisibleFrame(sizable.Hwnd)
    Yunit.Assert(back["left"] = onScreen["left"] && back["top"] = onScreen["top"] && back["width"] = onScreen["width"] && back["height"] = onScreen["height"], "back " back["left"] "," back["width"] "x" back["height"])
  }

  T01_RealCoversDoNotActivateAndStayInOneBand() {
    activeGui := CreateSyntheticWorkspacePlacementWindow("active", "225522")
    inactiveGui := CreateSyntheticWorkspacePlacementWindow("inactive", "552222")
    this.Windows.Push(activeGui, inactiveGui)
    activePlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, activeGui)
    inactivePlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, inactiveGui, "inactive")
    plan := CreateSyntheticWorkspaceNativePlan([activePlan, inactivePlan], [[activeGui.Hwnd]], [[inactiveGui.Hwnd]])
    foregroundBefore := this.Backend.GetForegroundHwnd()
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"], "native cover placement should apply")
    Yunit.Assert(this.Backend.GetForegroundHwnd() = foregroundBefore, "non-activating covers must keep foreground")
    Yunit.Assert(this.Backend.VerifyPlan(plan) && this.Backend._coversByMonitor.Count = 2, "real covers must be a contiguous band between active and inactive windows")
  }

  T02_TopmostAndShellStayAboveTheNormalBandAndCleanUp() {
    activeGui := CreateSyntheticWorkspacePlacementWindow("normal", "225522")
    topmostGui := CreateSyntheticWorkspacePlacementWindow("topmost", "442266", "+AlwaysOnTop")
    shellGui := CreateSyntheticWorkspacePlacementWindow("shell", "665522")
    this.Windows.Push(activeGui, topmostGui, shellGui)
    activePlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, activeGui)
    specialPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, topmostGui)
    shellPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, shellGui, "shell")
    plan := CreateSyntheticWorkspaceNativePlan([activePlan, specialPlan, shellPlan], [[activeGui.Hwnd]], [], [[topmostGui.Hwnd]], [shellGui.Hwnd])
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"] && this.Backend.VerifyPlan(plan), "native topmost and shell bands must verify")
    Yunit.Assert(this.Backend._readTopmost(shellGui.Hwnd), "shell must stay above application topmost windows")
    this.Backend.EmergencyRestore([activePlan["record"], specialPlan["record"], shellPlan["record"]])
    Yunit.Assert(!this.Backend._readTopmost(shellGui.Hwnd) && this.Backend._readTopmost(topmostGui.Hwnd), "cleanup must restore original shell and app topmost state")
    Yunit.Assert(!this.Backend._coversByMonitor.Count, "cleanup must remove every real cover")
  }

  T03_InactiveTopmostClearsAndReturnsOnActivation() {
    topmostGui := CreateSyntheticWorkspacePlacementWindow("saved topmost", "442266", "+AlwaysOnTop")
    this.Windows.Push(topmostGui)
    windowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, topmostGui, "inactive", Map("applyTopmost", true))
    windowPlan["target"]["topmost"] := false
    inactivePlan := CreateSyntheticWorkspaceNativePlan([windowPlan], [], [[topmostGui.Hwnd]])
    Yunit.Assert(this.Backend.ApplyPlan(inactivePlan)["success"] && !this.Backend._readTopmost(topmostGui.Hwnd), "inactive topmost state should clear")
    this.Backend.CompleteTransaction(inactivePlan["transactionId"])
    windowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, topmostGui, "active", Map("applyTopmost", true))
    windowPlan["target"]["topmost"] := true
    activePlan := CreateSyntheticWorkspaceNativePlan([windowPlan], [], [], [[topmostGui.Hwnd]])
    Yunit.Assert(this.Backend.ApplyPlan(activePlan)["success"] && this.Backend.VerifyPlan(activePlan), "active topmost state should return")
  }

  T04_FullscreenStateMinimizesAndReturnsToItsRectangle() {
    fullscreenGui := CreateSyntheticWorkspacePlacementWindow("fullscreen style", "224466", "-Caption")
    this.Windows.Push(fullscreenGui)
    savedRect := this.Backend._readVisibleFrame(fullscreenGui.Hwnd)
    windowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, fullscreenGui, "inactive", Map("applyMinimized", true))
    windowPlan["target"]["minimized"] := true
    plan := CreateSyntheticWorkspaceNativePlan([windowPlan])
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"] && this.Backend._isMinimized(fullscreenGui.Hwnd), "inactive fullscreen handling should minimize")
    this.Backend.CompleteTransaction(plan["transactionId"])
    windowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, fullscreenGui, "active", Map("applyMinimized", true))
    windowPlan["target"]["minimized"] := false
    windowPlan["target"]["geometry"] := savedRect
    plan := CreateSyntheticWorkspaceNativePlan([windowPlan], [[fullscreenGui.Hwnd]])
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"] && this.Backend.VerifyPlan(plan), "fullscreen restore should verify")
    Yunit.Assert(this.Backend._rectsMatch(savedRect, this.Backend._readVisibleFrame(fullscreenGui.Hwnd)), "fullscreen handling must restore the saved rectangle")
  }

  T05_NativeRollbackKeepsNewExternalGeometry() {
    windowGui := CreateSyntheticWorkspacePlacementWindow("rollback", "225522")
    this.Windows.Push(windowGui)
    windowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, windowGui, "active", Map("applyGeometry", true))
    targetRect := windowPlan["target"]["geometry"].Clone()
    targetRect["left"] += 20
    windowPlan["target"]["geometry"] := targetRect
    plan := CreateSyntheticWorkspaceNativePlan([windowPlan], [[windowGui.Hwnd]])
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"], "native geometry should apply")
    externalRect := targetRect.Clone()
    externalRect["left"] += 30
    this.Backend._moveWindow(windowGui.Hwnd, externalRect)
    Yunit.Assert(this.Backend.RollbackPlan(plan), "conditional native rollback should finish")
    Yunit.Assert(this.Backend._rectsMatch(externalRect, this.Backend._readVisibleFrame(windowGui.Hwnd)), "native rollback must not overwrite a newer external rectangle")
  }

  T06_RetryKeepsTheFirstAttemptUndoJournal() {
    windowGui := CreateSyntheticWorkspacePlacementWindow("retry undo", "225522")
    this.Windows.Push(windowGui)
    windowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, windowGui, "active", Map("applyGeometry", true))
    originalRect := windowPlan["prior"]["geometry"]
    targetRect := originalRect.Clone()
    targetRect["left"] += 45
    windowPlan["target"]["geometry"] := targetRect
    plan := CreateSyntheticWorkspaceNativePlan([windowPlan], [[windowGui.Hwnd]])
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"], "first attempt must apply geometry")
    windowPlan["applyGeometry"] := false
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"], "repair can reuse the already applied rectangle")
    Yunit.Assert(this.Backend.RollbackPlan(plan) && this.Backend._rectsMatch(originalRect, this.Backend._readVisibleFrame(windowGui.Hwnd)), "retry must keep undo data from the first attempt")
  }

  T07_CoverVerificationDetectsBrokenStackAndCleanupRemovesCovers() {
    activeGui := CreateSyntheticWorkspacePlacementWindow("active", "225522")
    inactiveGui := CreateSyntheticWorkspacePlacementWindow("inactive", "552222")
    this.Windows.Push(activeGui, inactiveGui)
    plan := CreateSyntheticWorkspaceNativePlan([CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, activeGui), CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, inactiveGui, "inactive")], [[activeGui.Hwnd]], [[inactiveGui.Hwnd]])
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"] && this.Backend.VerifyStackPlan(plan), "initial native stack must verify")
    this.Backend._setStackPosition(inactiveGui.Hwnd, 0)
    Yunit.Assert(!this.Backend.VerifyStackPlan(plan), "native verification must detect an inactive window above covers")
    this.Backend.EmergencyRestore([])
    Yunit.Assert(!this.Backend._coversByMonitor.Count && DllCall("IsWindowVisible", "Ptr", activeGui.Hwnd) && DllCall("IsWindowVisible", "Ptr", inactiveGui.Hwnd), "failed-stack recovery must remove covers and leave test windows reachable")
  }

  T08_ReconciliationRequestsCoalesceAndStopCleansHooks() {
    eventService := WindowsSyntheticWorkspaceWindowEventService()
    counter := Map("value", 0)
    eventService.Start((eventData) => 0, () => counter["value"] += 1)
    try {
      Yunit.Assert(eventService.RequestReconciliation() && !eventService.RequestReconciliation(), "native service should merge repeated reconciliation requests")
      Sleep(100)
      Yunit.Assert(counter["value"] = 1, "coalesced native request must run once")
      eventService.RequestReconciliation()
    } finally
      eventService.Stop()
    Sleep(80)
    Yunit.Assert(counter["value"] = 1 && !eventService._winEventHooks.Length && !eventService._winEventCallback, "stop must clean requested timer, native hooks, and callback")
  }

  T09_FrozenWindowUsesBoundedHelperAndReturnsAfterResponse() {
    token := A_TickCount
    commandLine := '"' A_AhkPath '" /ErrorStdOut=UTF-8 "' A_ScriptFullPath '" --unresponsive-fixture "' token '"'
    Run(commandLine, A_ScriptDir, "Hide", &fixturePid)
    try {
      fixtureHwnd := WinWait("SW native check frozen " token " ahk_pid " fixturePid,, 3)
      Yunit.Assert(fixtureHwnd, "isolated native frozen test process must create its window")
      originalRect := this.Backend._readWindowRect(fixtureHwnd)
      originalFocusHwnd := this.Backend.GetForegroundHwnd()
      PostMessage(0x8001, 0, 0,, "ahk_id " fixtureHwnd)
      deadline := A_TickCount + 6000
      while (!DllCall("IsHungAppWindow", "Ptr", fixtureHwnd) && A_TickCount < deadline)
        Sleep(100)
      Yunit.Assert(DllCall("IsHungAppWindow", "Ptr", fixtureHwnd), "isolated fixture must be non-responsive before the helper is tested")
      snapshot := Map("hwnd", fixtureHwnd, "classification", "unsupported", "classificationReason", "native fixture is not responding", "responsive", false, "visible", true, "topmost", true, "geometry", originalRect)
      record := SyntheticWorkspaceRuntimeWindowRecord("native-frozen", snapshot, "workspace-1")
      windowPlan := Map("hwnd", fixtureHwnd, "record", record, "runtimeRecordId", record.RuntimeRecordId, "classification", "unsupported", "role", "unsupported", "prior", record.State.Observed, "target", record.State.Observed, "moveOffscreen", true)
      plan := CreateSyntheticWorkspaceNativePlan([windowPlan])
      startedAt := A_TickCount
      Yunit.Assert(this.Backend.ApplyPlan(plan)["success"] && A_TickCount - startedAt < 400, "main process must return without waiting for the frozen window")
      Sleep(650)
      movedRect := this.Backend._readWindowRect(fixtureHwnd)
      Yunit.Assert(this.Backend._isRectOutsideVirtualDesktop(movedRect), "helper must move the frozen fixture fully outside the virtual desktop")
      Yunit.Assert(movedRect["width"] = originalRect["width"] && movedRect["height"] = originalRect["height"], "helper must preserve frozen window size")
      Yunit.Assert(this.Backend._readTopmost(fixtureHwnd) && !this.Backend._isMinimized(fixtureHwnd) && this.Backend.GetForegroundHwnd() = originalFocusHwnd, "helper must preserve topmost, minimized state, and focus")
      Yunit.Assert(this.Backend._coversByMonitor.Count = 2 && !this.Backend._offscreenByHwnd[fixtureHwnd]["helperPid"], "helper timeout must stop the owned process and keep covers")
      deadline := A_TickCount + 3000
      while (DllCall("IsHungAppWindow", "Ptr", fixtureHwnd) && A_TickCount < deadline)
        Sleep(100)
      Yunit.Assert(!DllCall("IsHungAppWindow", "Ptr", fixtureHwnd), "isolated fixture must respond again")
      record.Responsive := true
      record.SetClassification("managed", "native fixture responded")
      repairedHwnds := this.Backend.RepairRecoveredUnsupported([record])
      Sleep(50)
      Yunit.Assert(repairedHwnds.Length = 1 && this.Backend._rectsMatch(originalRect, this.Backend._readWindowRect(fixtureHwnd)), "responsive fixture must return to its original rectangle")
    } finally {
      if (ProcessExist(fixturePid))
        ProcessClose(fixturePid)
    }
  }

  T10_RootAndOwnedDialogRemainAboveTheSameCoverBand() {
    rootGui := CreateSyntheticWorkspacePlacementWindow("root", "225522")
    dialogGui := CreateSyntheticWorkspacePlacementWindow("owned dialog", "226655", "+Owner" rootGui.Hwnd)
    inactiveGui := CreateSyntheticWorkspacePlacementWindow("inactive", "552222")
    this.Windows.Push(rootGui, dialogGui, inactiveGui)
    rootPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, rootGui)
    dialogPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, dialogGui)
    inactivePlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, inactiveGui, "inactive")
    plan := CreateSyntheticWorkspaceNativePlan([rootPlan, dialogPlan, inactivePlan], [[dialogGui.Hwnd, rootGui.Hwnd]], [[inactiveGui.Hwnd]])
    Yunit.Assert(this.Backend.ApplyPlan(plan)["success"] && this.Backend.VerifyPlan(plan), "real owner and dialog should stay in one active band")
    ownerHwnd := DllCall("GetWindow", "Ptr", dialogGui.Hwnd, "UInt", 4, "Ptr")
    Yunit.Assert(ownerHwnd = rootGui.Hwnd, "native test must use a real owner relationship")
  }

  T11_DestinationFocusIsVerifiedAndCleanupKeepsWindowsReachable() {
    activeGui := CreateSyntheticWorkspacePlacementWindow("focus target", "225522")
    this.Windows.Push(activeGui)
    windowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, activeGui)
    plan := CreateSyntheticWorkspaceNativePlan([windowPlan], [[activeGui.Hwnd]])
    plan["focusHwnd"] := activeGui.Hwnd
    plan["priorFocusHwnd"] := this.ForegroundBefore
    applyResult := this.Backend.ApplyPlan(plan)
    Yunit.Assert(applyResult["success"] && this.Backend.VerifyPlan(plan), "destination native focus must match the requested HWND: " applyResult["reason"] " foreground=" this.Backend.GetForegroundHwnd() " prior=" this.ForegroundBefore " target=" activeGui.Hwnd)
    Yunit.Assert(this.Backend.GetForegroundHwnd() = activeGui.Hwnd, "real destination window should be foreground")
    this.Backend.EmergencyRestore([windowPlan["record"]])
    Yunit.Assert(DllCall("IsWindowVisible", "Ptr", activeGui.Hwnd) && !this.Backend._isMinimized(activeGui.Hwnd), "emergency cleanup should keep the destination window reachable")
  }

  T12_RealRuntimeSwitchesWorkspacesAndRestoresWhileSuspended() {
    windowAGui := CreateSyntheticWorkspacePlacementWindow("runtime A", "225522")
    windowBGui := CreateSyntheticWorkspacePlacementWindow("runtime B", "552222")
    topmostAGui := CreateSyntheticWorkspacePlacementWindow("runtime topmost A", "442266", "+AlwaysOnTop")
    shellGui := CreateSyntheticWorkspacePlacementWindow("runtime shell", "665522")
    this.Windows.Push(windowAGui, windowBGui, topmostAGui, shellGui)
    snapshotBackend := SyntheticWorkspaceScopedNativeSnapshotBackend([windowAGui.Hwnd, windowBGui.Hwnd, topmostAGui.Hwnd, shellGui.Hwnd], shellGui.Hwnd)
    model := SyntheticWorkspaceService.CreateDefaultModel()
    runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, this.Backend, snapshotBackend._monitorBackend)
    service := SyntheticWorkspaceService(model, runtime)
    service.Start()
    try {
      workspaceAId := model.GetWorkspaceIdForSlot("n")
      workspaceBId := model.GetWorkspaceIdForSlot("e")
      runtime.Cache.GetByHwnd(windowBGui.Hwnd).AssignWorkspace(workspaceBId)
      model.GetWorkspace(workspaceAId).FocusHistory := [runtime.Cache.GetByHwnd(windowAGui.Hwnd).RuntimeRecordId]
      Yunit.Assert(service.SwitchSyntheticWorkspace("e") && model.GetActiveWorkspaceId() = workspaceBId, "real service must commit workspace B through the guarded runtime")
      Yunit.Assert(this.Backend.GetForegroundHwnd() = windowBGui.Hwnd && !this.Backend._readTopmost(topmostAGui.Hwnd), "real runtime must focus B and clear inactive A topmost")
      Yunit.Assert(this.Backend.VerifyStackPlan(runtime._lastCommittedPlan), "real runtime native bands must verify on B")
      Yunit.Assert(service.SwitchSyntheticWorkspace("n") && model.GetActiveWorkspaceId() = workspaceAId, "real service must return to A")
      Yunit.Assert(this.Backend.GetForegroundHwnd() = windowAGui.Hwnd && this.Backend._readTopmost(topmostAGui.Hwnd), "real runtime must restore A focus history and saved topmost")
      runtime.FocusWorkspaceWindow(runtime.Cache.GetByHwnd(topmostAGui.Hwnd).RuntimeRecordId)
      Yunit.Assert(this.Backend.GetForegroundHwnd() = topmostAGui.Hwnd && model.GetActiveWorkspaceId() = workspaceAId, "overview requested focus must select the exact real destination window inside one transaction")
      capturedId := runtime.CaptureOverviewFocus()
      runtime.FocusWorkspaceWindow(runtime.Cache.GetByHwnd(windowAGui.Hwnd).RuntimeRecordId)
      runtime.RestoreOverviewFocus(capturedId)
      Yunit.Assert(this.Backend.GetForegroundHwnd() = windowAGui.Hwnd, "clean close must not take focus from a different foreground window")
      Yunit.Assert(runtime.Cache.GetByHwnd(topmostAGui.Hwnd).State.Observed["topmost"], "verified native state must be read back before later cleanup saves current intent")
      service.PrepareForSuspend()
      Suspend(true)
      Yunit.Assert(service.RestoreAllSyntheticWorkspaceWindows() && !this.Backend._coversByMonitor.Count, "emergency recovery must run even while AutoHotkey hotkeys are suspended")
      Suspend(false)
      Yunit.Assert(service.ResumeAfterSuspend() && runtime.IsSwitchingEnabled(), "real runtime must refresh and re-enable after resume")
      service.SwitchSyntheticWorkspace("e")
      service.SwitchSyntheticWorkspace("n")
    } finally {
      Suspend(false)
      service.Stop()
    }
    Yunit.Assert(!this.Backend._coversByMonitor.Count && !this.Backend._readTopmost(shellGui.Hwnd) && this.Backend._readTopmost(topmostAGui.Hwnd), "stop must remove covers and restore original real special-window state")
  }

  T13_ForeignOwnerAndDialogMoveBelowTheSameCoverBand() {
    fixture := SyntheticWorkspaceForeignOwnerFixture(true)
    try {
      anchorPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: fixture.AnchorHwnd})
      rootPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: fixture.RootHwnd})
      dialogPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: fixture.DialogHwnd})
      primePlan := CreateSyntheticWorkspaceNativePlan([anchorPlan, rootPlan, dialogPlan], [[fixture.DialogHwnd, fixture.RootHwnd], [fixture.AnchorHwnd]])
      Yunit.Assert(this.Backend.ApplyPlan(primePlan)["success"] && SyntheticPlacementSettles(this.Backend, primePlan), "the foreign owner group must start above the test covers")
      rootPlan["role"] := "inactive"
      dialogPlan["role"] := "inactive"
      plan := CreateSyntheticWorkspaceNativePlan([anchorPlan, rootPlan, dialogPlan], [[fixture.AnchorHwnd]], [[fixture.DialogHwnd, fixture.RootHwnd]])
      Yunit.Assert(DllCall("GetWindow", "Ptr", fixture.DialogHwnd, "UInt", 4, "Ptr") = fixture.RootHwnd, "the foreign sample must have a real native owner relation")
      PostMessage(0x8002, 0, 0,, "ahk_id " fixture.RootHwnd)
      applied := this.Backend.ApplyPlan(plan)["success"]
      immediate := this.Backend.VerifyPlan(plan)
      settled := SyntheticPlacementSettles(this.Backend, plan)
      FileAppend("NATIVE OWNER: immediate=" immediate " settled=" settled " reason=" RegExReplace(this.Backend.LastVerificationError, "native-\d+", "test-window") "`n", "*")
      Yunit.Assert(applied && settled, "both foreign owner and dialog must settle below the same covers")
      Yunit.Assert(this.Backend.GetForegroundHwnd() = this.ForegroundBefore, "foreign owner placement must not activate a test window")
    } finally fixture.Close()
  }

  T14_ForeignAsyncPlacementWaitsForItsNativeAck() {
    fixture := SyntheticWorkspaceForeignOwnerFixture(false)
    try {
      anchorPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: fixture.AnchorHwnd})
      rootPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: fixture.RootHwnd})
      primePlan := CreateSyntheticWorkspaceNativePlan([anchorPlan, rootPlan], [[fixture.RootHwnd], [fixture.AnchorHwnd]])
      Yunit.Assert(this.Backend.ApplyPlan(primePlan)["success"] && SyntheticPlacementSettles(this.Backend, primePlan), "the foreign single window must start above the covers")
      rootPlan["role"] := "inactive"
      plan := CreateSyntheticWorkspaceNativePlan([anchorPlan, rootPlan], [[fixture.AnchorHwnd]], [[fixture.RootHwnd]])
      PostMessage(0x8002, 0, 0,, "ahk_id " fixture.RootHwnd)
      applied := this.Backend.ApplyPlan(plan)["success"]
      immediate := this.Backend.VerifyPlan(plan)
      settled := SyntheticPlacementSettles(this.Backend, plan)
      FileAppend("NATIVE ASYNC: immediate=" immediate " settled=" settled "`n", "*")
      Yunit.Assert(applied && !immediate && settled, "a delayed foreign acknowledgement must fail immediate verification but pass the bounded read-back wait")
      Yunit.Assert(this.Backend.GetForegroundHwnd() = this.ForegroundBefore, "waiting for the foreign process must preserve foreground focus")
    } finally fixture.Close()
  }

  T15_ForeignRuntimeMoveCommitsAfterOneDelayedApply() {
    fixture := SyntheticWorkspaceForeignOwnerFixture(true)
    backend := SyntheticWorkspaceCountedPlacementBackend()
    snapshots := SyntheticWorkspaceScopedNativeSnapshotBackend([fixture.AnchorHwnd, fixture.RootHwnd, fixture.DialogHwnd], 0)
    model := SyntheticWorkspaceService.CreateDefaultModel()
    runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, backend, snapshots._monitorBackend)
    try {
      runtime.Start()
      Yunit.Assert(runtime.Cache.GetByHwnd(fixture.DialogHwnd).Classification = "owned-dialog" && runtime.Cache.GetByHwnd(fixture.DialogHwnd).RootOwnerHwnd = fixture.RootHwnd, "the scoped native snapshot must retain its real owned-dialog classification")
      runtime._runSwitchTransaction(model.GetActiveWorkspaceId(), Map(), true)
      priorApplies := backend.ApplyCount
      priorRevision := model.GetRevision()
      sourceId := model.GetActiveWorkspaceId()
      destinationId := model.GetWorkspaceIdForSlot("e")
      backend.BeforeApply := () => PostMessage(0x8002, 0, 0,, "ahk_id " fixture.RootHwnd)
      moved := runtime.MoveWindowToWorkspace(destinationId, fixture.RootHwnd, true)
      Yunit.Assert(moved && backend.ApplyCount = priorApplies + 1 && model.GetRevision() = priorRevision + 1, "the real foreign-window runtime must commit after one delayed apply, not enter a false repair")
      Yunit.Assert(runtime.Cache.GetByHwnd(fixture.RootHwnd).WorkspaceId = destinationId && runtime.Cache.GetByHwnd(fixture.DialogHwnd).WorkspaceId = destinationId, "the real runtime must move the entire native owner group")
      Yunit.Assert(model.GetActiveWorkspaceId() = sourceId && runtime.IsSwitchingEnabled() && backend.GetForegroundHwnd() = this.ForegroundBefore, "the native move must keep its source workspace, switching capability, and foreground focus")
      FileAppend("NATIVE RUNTIME: applies=" (backend.ApplyCount - priorApplies) " commits=" (model.GetRevision() - priorRevision) "`n", "*")
    } finally {
      try runtime.Stop()
      finally fixture.Close()
    }
  }

  T16_DelayedAlreadyTopmostWindowStaysBelowTheLocalShell() {
    fixture := SyntheticWorkspaceForeignOwnerFixture(false, true)
    shellGui := 0
    try {
      shellGui := CreateSyntheticWorkspacePlacementWindow("local topmost shell", "665522", "+AlwaysOnTop")
      specialPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: fixture.RootHwnd})
      shellPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, shellGui, "shell")
      shellPlan["record"].SetClassification("shell", "test-owned local shell")
      shellPlan["record"].ExecutableName := "AutoHotkey64.exe"
      shellPlan["record"].WindowClass := "AutoHotkeyGUI"
      plan := CreateSyntheticWorkspaceNativePlan([specialPlan, shellPlan], [], [], [[fixture.RootHwnd]], [shellGui.Hwnd])
      Yunit.Assert(this.Backend._readTopmost(fixture.RootHwnd), "the foreign window must already be topmost before its delayed request")
      PostMessage(0x8002, 0, 0,, "ahk_id " fixture.RootHwnd)
      applied := this.Backend.ApplyPlan(plan)["success"]
      early := SyntheticPlacementSettles(this.Backend, plan)
      Sleep(200)
      late := this.Backend.VerifyPlan(plan)
      reason := RegExReplace(this.Backend.LastVerificationError, "native-\d+", "test-window")
      FileAppend("NATIVE TOPMOST: early=" early " late=" late " reason=" reason "`n", "*")
      Yunit.Assert(this.Backend.GetForegroundHwnd() = this.ForegroundBefore, "the cross-queue topmost test must keep the original foreground")
      Yunit.Assert(applied && early && late, "a delayed foreign topmost request must not overtake the already-verified local shell")
    } finally {
      try fixture.Close()
      finally {
        if (IsObject(shellGui))
          shellGui.Destroy()
      }
    }
  }

  T17_IndependentForeignQueuesKeepTheNormalCoverBands() {
    slowFixture := SyntheticWorkspaceForeignOwnerFixture(false)
    fastFixture := 0
    try {
      fastFixture := SyntheticWorkspaceForeignOwnerFixture(false)
      activeHwnd := fastFixture.AnchorHwnd
      slowHwnd := slowFixture.RootHwnd
      fastHwnd := fastFixture.RootHwnd
      activePlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: activeHwnd})
      slowPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: slowHwnd})
      fastPlan := CreateSyntheticWorkspaceNativeWindowPlan(this.Backend, {Hwnd: fastHwnd})
      primePlan := CreateSyntheticWorkspaceNativePlan([activePlan, slowPlan, fastPlan], [[activeHwnd], [slowHwnd], [fastHwnd]])
      Yunit.Assert(this.Backend.ApplyPlan(primePlan)["success"] && SyntheticPlacementSettles(this.Backend, primePlan), "both foreign roots must start above the covers")
      slowPlan["role"] := "inactive"
      fastPlan["role"] := "inactive"
      plan := CreateSyntheticWorkspaceNativePlan([activePlan, slowPlan, fastPlan], [[activeHwnd]], [[slowHwnd], [fastHwnd]])
      PostMessage(0x8002, 0, 0,, "ahk_id " slowHwnd)
      Yunit.Assert(this.Backend.ApplyPlan(plan)["success"] && SyntheticPlacementSettles(this.Backend, plan), "both inactive foreign roots must settle below the same local cover band")
      Sleep(170)
      Yunit.Assert(this.Backend.VerifyPlan(plan) && this.Backend.GetForegroundHwnd() = this.ForegroundBefore, "late placement must keep both bands without changing foreground focus")
    } finally {
      try slowFixture.Close()
      finally {
        if (IsObject(fastFixture))
          fastFixture.Close()
      }
    }
  }
}

class SyntheticWorkspacesForeignOwnerPlacementTests {
  Begin() {
    this.Backend := SyntheticWorkspaceScopedPlacementBackend()
    this.Backend.Start()
    this.ForegroundBefore := this.Backend.GetForegroundHwnd()
  }

  End() {
    this.Backend.Close()
  }

  T01_ForeignInactiveOwnerGroup() {
    SyntheticWorkspacesPlacementTests.Prototype.T13_ForeignOwnerAndDialogMoveBelowTheSameCoverBand.Call(this)
  }

  T02_ForeignDelayedAcknowledgement() {
    SyntheticWorkspacesPlacementTests.Prototype.T14_ForeignAsyncPlacementWaitsForItsNativeAck.Call(this)
  }

  T03_ForeignRuntimeMove() {
    SyntheticWorkspacesPlacementTests.Prototype.T15_ForeignRuntimeMoveCommitsAfterOneDelayedApply.Call(this)
  }

  T04_ForeignTopmostAndLocalShell() {
    SyntheticWorkspacesPlacementTests.Prototype.T16_DelayedAlreadyTopmostWindowStaysBelowTheLocalShell.Call(this)
  }

  T05_IndependentForeignNormalBands() {
    SyntheticWorkspacesPlacementTests.Prototype.T17_IndependentForeignQueuesKeepTheNormalCoverBands.Call(this)
  }

  T06_StartupCoversFallBelowAnActiveWindowThatDoesNotRise() {
    fixture := SyntheticWorkspaceForeignOwnerFixture(false)
    backend := SyntheticWorkspaceStartupCoverTestBackend()
    try {
      backend.Start()
      Yunit.Assert(backend._ensureCovers(), "create the two small test-owned covers")
      for monitorNumber, cover in backend._coversByMonitor
        Yunit.Assert(backend._setStackPosition(cover["hwnd"], WindowsSyntheticWorkspacePlacementBackend.HWND_TOP), "start with both local covers above the test target")
      target := CreateSyntheticWorkspaceNativeWindowPlan(backend, {Hwnd: fixture.RootHwnd})
      inactive := CreateSyntheticWorkspaceNativeWindowPlan(backend, {Hwnd: fixture.AnchorHwnd}, "inactive")
      plan := CreateSyntheticWorkspaceNativePlan([target, inactive], [[fixture.RootHwnd]], [[fixture.AnchorHwnd]])
      plan["preserveForeground"] := true
      plan["priorFocusHwnd"] := this.ForegroundBefore
      Yunit.Assert(!backend.VerifyPlan(plan) && InStr(backend.LastVerificationError, "expected=above-covers-normal-band"), "reproduce the active window starting below the covers")
      backend.IgnoreRaiseHwnd := fixture.RootHwnd
      Yunit.Assert(backend.ApplyPlan(plan)["success"] && SyntheticPlacementSettles(backend, plan), "one cold-start apply must lower the covers without relying on the foreign raise")
      Yunit.Assert(backend.GetForegroundHwnd() = this.ForegroundBefore, "the native sample must not change foreground focus")
    } finally {
      try backend.Close()
      finally fixture.Close()
    }
  }
}

; The backend checks a plan once. Native foreign windows settle later, so a test checks again for at most 250 ms.
SyntheticPlacementSettles(backend, plan) {
  startedAt := A_TickCount
  loop {
    if (backend.FinishPlan(plan))
      return true
    if (A_TickCount - startedAt >= 250)
      return false
    Sleep(10)
  }
}
