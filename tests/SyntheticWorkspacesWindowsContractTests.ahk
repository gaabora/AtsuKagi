#Requires AutoHotkey v2.0
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesWindowsContractTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesWindowsContractTests)

class SyntheticWorkspaceContractEventService extends WindowsSyntheticWorkspaceWindowEventService {
  __New() {
    super.__New()
    this.Events := []
    this.LastCallbackError := ""
    this._isRunning := true
    this._eventCallback := (eventData) => this.Events.Push(eventData)
    this.ChildHwnds := Map()
    this.ChildCheckCount := 0
  }

  Stop() {
    return super.Stop()
  }

  _isChildWindow(windowHwnd) {
    this.ChildCheckCount += 1
    return this.ChildHwnds.Has(windowHwnd)
  }

  _scheduleEventDrain() {
    if (this._isRunning && !this._drainingEvents && this._pendingEvents.Length && this._eventDeliveryError = "")
      this._eventDrainScheduled := true
  }
}

class SyntheticWorkspaceChildSnapshotTestBackend extends WindowsSyntheticWorkspaceWindowBackend {
  __New() {
    super.__New(0, 0, 900)
    this.MetadataReads := 0
  }

  _readWindowStyle(windowHwnd) {
    return WindowsSyntheticWorkspaceWindowBackend.WS_CHILD
  }

  _readAppUserModelId(windowHwnd) {
    this.MetadataReads += 1
    throw Error("Child window app identity must not be read")
  }

  _readCachedIcon(executablePath) {
    this.MetadataReads += 1
    throw Error("Child window app icon must not be read")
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

class SyntheticWorkspaceContractPlanWaiter extends SyntheticWorkspaceContractPlacementBackend {
  __New(results) {
    super.__New()
    this.Results := results
    this.VerifyCount := 0
  }

  VerifyPlan(plan) {
    this.VerifyCount += 1
    verified := this.Results.Length ? this.Results.RemoveAt(1) : false
    this.LastVerificationError := verified ? "" : "property=stack expected=settled actual=pending"
    return verified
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
    Yunit.Assert(!eventService.Events.Length, "native callbacks must only queue events")
    eventService.DrainPending()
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

  T11_NativeChildWindowsDoNotReachTheRuntimeCallback() {
    eventService := SyntheticWorkspaceContractEventService()
    eventService.ChildHwnds[101] := true
    metadataReads := Map("count", 0)
    eventService._eventCallback := (eventData) => metadataReads["count"] += 1
    for nativeEvent in [WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_DESTROY]
      eventService._onWinEvent(0, nativeEvent, 101, 0, 0, 0, 1000)
    Yunit.Assert(!metadataReads["count"] && eventService.ChildCheckCount = 3, "real WS_CHILD windows must be filtered before runtime snapshot or metadata work")
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, 102, 0, 0, 0, 1001)
    eventService.DrainPending()
    Yunit.Assert(metadataReads["count"] = 1, "top-level window events must still reach the runtime")
  }

  T12_ChildSnapshotSkipsAllExpensiveWindowMetadata() {
    backend := SyntheticWorkspaceChildSnapshotTestBackend()
    snapshot := backend._readWindowSnapshot(101, 1)
    classification := backend.ClassifySnapshot(snapshot)
    Yunit.Assert(snapshot["child"] && !snapshot["snapshotFailed"] && !backend.MetadataReads, "native child detection must return before app identity, icons, or other window metadata reads")
    Yunit.Assert(classification["class"] = "ignored" && snapshot["geometry"] is Map && snapshot.Has("pid") && snapshot.Has("ownerHwnd"), "the early ignored snapshot must keep the complete cache payload shape")
    backend.Close()
  }

  T13_TopLevelOwnedDialogsAreNotChildControls() {
    backend := SyntheticWorkspaceChildSnapshotTestBackend()
    snapshot := Map("hwnd", 101, "pid", 1001, "child", false, "windowClass", "#32770", "ownerHwnd", 100, "rootOwnerHwnd", 100, "visible", true, "responsive", true)
    Yunit.Assert(backend.ClassifySnapshot(snapshot)["class"] = "owned-dialog", "a top-level modal dialog must keep its owner-group policy")
    snapshot["child"] := true
    Yunit.Assert(backend.ClassifySnapshot(snapshot)["class"] = "ignored", "a child control must not become an owned dialog through GA_ROOTOWNER")
    backend.Close()
  }

  T14_ReentrantNativeNotificationWaitsForTheCurrentDelivery() {
    eventService := SyntheticWorkspaceContractEventService()
    state := Map("depth", 0, "maxDepth", 0, "reads", 0)
    eventService._eventCallback := (eventData) => ReadSyntheticContractMetadataAndEmit(eventService, state)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, 101, 0, 0, 0, 1)
    Yunit.Assert(!state["reads"], "capturing a native event must not query metadata")
    first := eventService.DrainPending(1, 100)
    Yunit.Assert(first["status"] = "busy" && state["reads"] = 1 && state["maxDepth"] = 1, "a nested native event must remain queued outside the current metadata read")
    second := eventService.DrainPending(1, 100)
    Yunit.Assert(second["status"] = "settled" && state["reads"] = 2 && state["maxDepth"] = 1, "later delivery must not recurse into metadata")
  }

  T15_CoalescingCannotCrossCreateAndDestroyBoundaries() {
    eventService := SyntheticWorkspaceContractEventService()
    for eventType in ["geometry", "geometry", "create", "geometry", "geometry", "destroy", "create", "geometry"]
      eventService._queueWindowEvent(Map("type", eventType, "hwnd", 101, "nativeEvent", 0, "eventTime", 1))
    Yunit.Assert(eventService.DrainPending(64, 100)["status"] = "settled" && eventService.Events.Length = 6, "only repeated property events within one lifetime may merge")
    expected := ["geometry", "create", "geometry", "destroy", "create", "geometry"]
    for idx, eventData in eventService.Events
      Yunit.Assert(eventData["type"] = expected[idx], "creation and destruction must keep FIFO order")
  }

  T16_OverflowAndCallbackErrorsRemainExplicitFailures() {
    eventService := SyntheticWorkspaceContractEventService()
    loop WindowsSyntheticWorkspaceWindowEventService.MAX_PENDING_EVENTS + 1
      eventService._queueWindowEvent(Map("type", "create", "hwnd", A_Index, "nativeEvent", 0, "eventTime", 1))
    result := eventService.DrainPending()
    Yunit.Assert(result["status"] = "failed" && InStr(result["reason"], "overflow") && !eventService.Events.Length, "overflow must not silently discard events and report success")
    eventService.Stop()
    Yunit.Assert(!eventService._pendingEvents.Length && !eventService._eventDrainScheduled && !eventService._eventDeliveryError, "stop must clear the queue, worker, and failure state")
    failing := SyntheticWorkspaceContractEventService()
    failing._eventCallback := (eventData) => Integer("invalid delivery")
    failing._queueWindowEvent(Map("type", "create", "hwnd", 101, "nativeEvent", 0, "eventTime", 1))
    Yunit.Assert(failing.DrainPending()["status"] = "failed" && failing.LastCallbackError != "", "callback failures must be sticky until cleanup")
  }

  T17_PlanWaiterChecksCapturedEventsEvenAfterImmediateVerification() {
    backend := SyntheticWorkspaceContractPlanWaiter([true])
    callbacks := []
    Yunit.Assert(backend.WaitForPlan(this.Plan, () => (callbacks.Push(true), true)) && callbacks.Length = 1 && backend.VerifyCount = 1, "verified placement must still pass the captured-event guard before success")
  }

  T18_PlanWaiterAcceptsOnlyTheLaterVerifiedState() {
    backend := SyntheticWorkspaceContractPlanWaiter([false, false, true])
    callbacks := []
    Yunit.Assert(backend.WaitForPlan(this.Plan, () => (callbacks.Push(true), true)) && backend.VerifyCount = 3 && callbacks.Length = 5, "pending placement must be guarded after verification and before each retry")
    Yunit.Assert(backend.LastVerificationError = "", "a later successful verification must clear its pending reason")
  }

  T19_PlanWaiterStopsImmediatelyWhenTheTransactionBecomesStale() {
    backend := SyntheticWorkspaceContractPlanWaiter([false, true])
    Yunit.Assert(!backend.WaitForPlan(this.Plan, () => false) && backend.VerifyCount = 1, "a real external change must stop settling before another verification")
    Yunit.Assert(InStr(backend.LastVerificationError, "property=stack"), "an aborted wait must retain its last verification reason")
    verifiedBackend := SyntheticWorkspaceContractPlanWaiter([true])
    Yunit.Assert(!verifiedBackend.WaitForPlan(this.Plan, () => false), "a verified native state must not bypass a stale transaction guard")
  }

  T20_PlanWaiterKeepsOneDeadlineWithoutReapplying() {
    backend := SyntheticWorkspaceContractPlanWaiter([])
    startedAt := A_TickCount
    Yunit.Assert(!backend.WaitForPlan(this.Plan, () => true), "unconfirmed placement must fail when the one deadline ends")
    Yunit.Assert(A_TickCount - startedAt >= 250 && backend.VerifyCount > 1 && InStr(backend.LastVerificationError, "actual=pending"), "the bounded wait must retain the final read-back reason")
  }

  T21_PlanWaiterDoesNotHideCallbackFailures() {
    backend := SyntheticWorkspaceContractPlanWaiter([true])
    caughtMessage := ""
    try backend.WaitForPlan(this.Plan, () => Integer("failed event guard"))
    catch Error as guardError
      caughtMessage := guardError.Message
    Yunit.Assert(caughtMessage != "" && backend.VerifyCount = 1, "a captured-event callback failure must propagate through the normal transaction cleanup")
  }

  T22_PlanWaiterChecksForStopBeforeAnotherNativeRead() {
    backend := SyntheticWorkspaceContractPlanWaiter([false, true])
    callbacks := []
    continued := backend.WaitForPlan(this.Plan, () => (callbacks.Push(true), callbacks.Length = 1))
    Yunit.Assert(!continued && backend.VerifyCount = 1 && callbacks.Length = 2, "stop during a local yield must prevent the next native verification")
  }

  T23_StackDiagnosticsDescribeOnlySafeWindowIdentity() {
    this.WindowPlan["record"] := {Classification: "owned-dialog", ExecutableName: "AutoHotkey64.exe", WindowClass: "#32770", Title: "Private title", Hwnd: 101, Pid: 900, ExecutablePath: "C:\Private\app.exe"}
    description := this.Backend._describePlanWindow(this.Plan, 101)
    for detail in ["test-window", "class=owned-dialog", "app=AutoHotkey64.exe", "windowClass=#32770"]
      Yunit.Assert(InStr(description, detail), "verification identity must include " detail)
    Yunit.Assert(!InStr(description, "Private") && !RegExMatch(description, "i)(title|hwnd|pid|path)="), "verification identity must not contain window content or native identifiers")
    this.WindowPlan.Delete("record")
    Yunit.Assert(this.Backend._describePlanWindow(this.Plan, 101) = "test-window", "record-free fake plans must keep the runtime-ID fallback")
  }

  T24_PlanWaiterDoesNotReadAfterASlowRetryGuard() {
    backend := SyntheticWorkspaceContractPlanWaiter([false, true])
    guardState := Map("calls", 0)
    settled := backend.WaitForPlan(this.Plan, SlowSyntheticWorkspaceRetryGuard.Bind(guardState))
    Yunit.Assert(!settled && backend.VerifyCount = 1 && guardState["calls"] = 2, "a guard that uses the remaining budget must prevent a later native read")
    Yunit.Assert(InStr(backend.LastVerificationError, "actual=pending"), "an expired retry must preserve its last native verification failure")
  }

  T25_PlanWaiterDoesNotAcceptALateGuardedSuccess() {
    backend := SyntheticWorkspaceContractPlanWaiter([true])
    Yunit.Assert(!backend.WaitForPlan(this.Plan, () => (Sleep(260), true)) && backend.VerifyCount = 1, "a slow guard must not turn a late confirmation into a successful commit")
    Yunit.Assert(InStr(backend.LastVerificationError, "property=settle") && InStr(backend.LastVerificationError, "deadline-expired"), "a late verified state must have a clear confirmation-deadline reason")
  }

}

SlowSyntheticWorkspaceRetryGuard(state) {
  state["calls"] += 1
  if (state["calls"] = 2)
    Sleep(260)
  return true
}

ReadSyntheticContractMetadataAndEmit(eventService, state) {
  state["depth"] += 1
  state["maxDepth"] := Max(state["maxDepth"], state["depth"])
  state["reads"] += 1
  if (state["reads"] = 1)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, 101, 0, 0, 0, 2)
  state["depth"] -= 1
}

AssertSyntheticWorkspaceContractFailure(backend, plan, propertyName, requireTarget := false) {
  Yunit.Assert(!backend.VerifyPlan(plan), "a changed " propertyName " must fail read-back verification")
  reason := backend.LastVerificationError
  Yunit.Assert(Type(reason) = "String" && InStr(reason, propertyName), "the reason must name the failed " propertyName " check")
  if (requireTarget)
    Yunit.Assert(InStr(reason, "test-window"), "a window-state failure must identify the checked runtime window")
  Yunit.Assert(!RegExMatch(reason, "i)(hwnd|pid|path)="), "verification messages must not expose native handles or private paths")
}
