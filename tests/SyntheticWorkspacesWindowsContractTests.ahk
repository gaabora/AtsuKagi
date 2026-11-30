#Requires AutoHotkey v2.0
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesWindowsContractTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesWindowsContractTests)

class SyntheticWorkspaceContractEventService extends WindowsSyntheticWorkspaceWindowEventService {
  __New() {
    this.Events := []
    this.LastCallbackError := ""
    this._isRunning := true
    this._eventCallback := (eventData) => this.Events.Push(eventData)
  }

  Stop() {
    this._isRunning := false
    return true
  }
}

class SyntheticWorkspaceContractPlacementBackend extends WindowsSyntheticWorkspacePlacementBackend {
  __New() {
    super.__New()
    this.CoversValid := true
    this.StackValid := true
    this.Exists := true
    this.Topmost := false
    this.Minimized := false
    this.Geometry := Map("left", 10, "top", 20, "width", 300, "height", 200)
    this.ForegroundHwnd := 101
  }

  _verifyCoverGeometry() {
    return this.CoversValid
  }

  _verifyStack(plan) {
    return this.StackValid
  }

  _isWindow(windowHwnd) {
    return this.Exists
  }

  _readTopmost(windowHwnd) {
    return this.Topmost
  }

  _isMinimized(windowHwnd) {
    return this.Minimized
  }

  _readVisibleFrame(windowHwnd) {
    return this.Geometry
  }

  GetForegroundHwnd() {
    return this.ForegroundHwnd
  }

  Close() {
    return false
  }
}

class SyntheticWorkspacesWindowsContractTests {
  Begin() {
    this.Backend := SyntheticWorkspaceContractPlacementBackend()
    target := Map("geometry", this.Backend.Geometry.Clone(), "topmost", false, "minimized", false)
    this.WindowPlan := Map("hwnd", 101, "runtimeRecordId", "test-window", "classification", "managed", "role", "active", "target", target)
    this.Plan := Map("windows", [this.WindowPlan], "focusHwnd", 101, "priorFocusHwnd", 101, "inactiveHwnds", [])
  }

  T01_CreateAndShowKeepDifferentNativeEventTypes() {
    eventService := SyntheticWorkspaceContractEventService()
    Yunit.Assert(eventService._getEventType(WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE) = "create", "only native CREATE may report a new window")
    Yunit.Assert(eventService._getEventType(WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW) = "show", "native SHOW must not reset an existing window's identity or assignment")
    Yunit.Assert(eventService._getEventType(WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_FOREGROUND) = "activate", "the activation route must remain unchanged")
  }

  T02_NativeCallbackKeepsShowSeparateAndSkipsChildObjects() {
    eventService := SyntheticWorkspaceContractEventService()
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE, 101, 0, 0, 0, 1000)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW, 101, 0, 0, 0, 1001)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW, 101, 0, 1, 0, 1002)
    Yunit.Assert(eventService.Events.Length = 2 && eventService.Events[1]["type"] = "create" && eventService.Events[2]["type"] = "show", "callbacks must keep CREATE and SHOW separate while ignoring child objects")
    Yunit.Assert(eventService.Events[2]["hwnd"] = 101 && eventService.Events[2]["eventTime"] = 1001 && eventService.LastCallbackError = "", "the event must keep its window and timing without native hooks")
  }

  T03_CoverAndStackFailuresHaveDifferentReasons() {
    this.Backend.CoversValid := false
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "cover")
    coverReason := this.Backend.LastVerificationError
    this.Backend.CoversValid := true
    this.Backend.StackValid := false
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "stack")
    Yunit.Assert(this.Backend.LastVerificationError != coverReason, "a later stack error must not reuse the prior cover error")
  }

  T04_MissingWindowFailureIdentifiesItsTarget() {
    this.Backend.Exists := false
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "exists", true)
  }

  T05_TopmostMismatchIdentifiesThePropertyAndTarget() {
    this.Backend.Topmost := true
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "topmost", true)
  }

  T06_MinimizedMismatchIdentifiesThePropertyAndTarget() {
    this.Backend.Minimized := true
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "minimiz", true)
  }

  T07_GeometryMismatchIdentifiesThePropertyAndTarget() {
    this.Backend.Geometry["left"] += 100
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "geometry", true)
  }

  T08_DestinationAndPreservedForegroundFailuresHaveReasons() {
    this.Backend.ForegroundHwnd := 202
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "focus")
    this.Plan["preserveForeground"] := true
    this.Plan["priorFocusHwnd"] := 303
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "focus")
  }

  T09_InactiveForegroundCannotPassAnUnfocusedPlan() {
    this.Plan["focusHwnd"] := 0
    this.Plan["inactiveHwnds"] := [202]
    this.Backend.ForegroundHwnd := 202
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "focus")
  }

  T10_SuccessClearsAnEarlierVerificationReason() {
    this.Backend.Topmost := true
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "topmost", true)
    this.Backend.Topmost := false
    Yunit.Assert(this.Backend.VerifyPlan(this.Plan), "matching observed state must pass after the failure is repaired")
    Yunit.Assert(Type(this.Backend.LastVerificationError) = "String" && this.Backend.LastVerificationError = "", "successful verification must clear the previous reason")
  }

}

AssertSyntheticWorkspaceContractFailure(backend, plan, propertyName, requireTarget := false) {
  Yunit.Assert(!backend.VerifyPlan(plan), "a changed " propertyName " must fail read-back verification")
  reason := backend.LastVerificationError
  Yunit.Assert(Type(reason) = "String" && InStr(reason, propertyName), "the reason must name the failed " propertyName " check")
  if (requireTarget)
    Yunit.Assert(InStr(reason, "test-window"), "a window-state failure must identify the checked runtime window")
  Yunit.Assert(!RegExMatch(reason, "i)(hwnd|pid|path)="), "verification messages must not expose native handles or private paths")
}
