; Archived tests from tests\SyntheticWorkspacesWindowsContractTests.ahk. They check PreflightPlan refusals and the WaitForPlan commit gate. Step 3 of the placement core simplification (2026-12-15) removed both; FinishPlan checks once for the log.
; These methods are not loaded by any suite.

  T_PreflightReportsTheWindowAndReasonWithoutPlacement() {
    backend := SyntheticWorkspaceContractPreflightBackend()
    current := Map("geometry", backend.Geometry.Clone(), "minimized", false, "maximized", false)
    windowPlan := Map("hwnd", 101, "runtimeRecordId", "sample-window", "role", "active", "classification", "managed", "record", {Pid: 42}, "current", current, "applyGeometry", true)
    plan := Map("windows", [windowPlan])
    Yunit.Assert(backend.PreflightPlan(plan)["success"])
    backend.TargetPid := 43
    result := backend.PreflightPlan(plan)
    Yunit.Assert(!result["success"] && InStr(result["reason"], "property=identity") && InStr(result["reason"], "sample-window"))
    backend.TargetPid := 42
    backend.Responsive := false
    Yunit.Assert(InStr(backend.PreflightPlan(plan)["reason"], "property=not-responding"))
    backend.Responsive := true
    backend.Geometry["width"] += 1
    Yunit.Assert(InStr(backend.PreflightPlan(plan)["reason"], "property=frame"))
  }

  T_PreflightAcceptsAMinimizedWindowWithTheSamePid() {
    backend := SyntheticWorkspaceContractPreflightBackend()
    backend.Minimized := true
    current := Map("geometry", backend.Geometry.Clone(), "minimized", true, "maximized", false)
    windowPlan := Map("hwnd", 101, "runtimeRecordId", "minimized-window", "role", "inactive", "classification", "managed", "record", {Pid: 42}, "current", current, "applyGeometry", false)
    result := backend.PreflightPlan(Map("windows", [windowPlan]))
    Yunit.Assert(result["success"], "a minimized window with the same PID must pass preflight: " result.Get("reason", ""))
    backend.TargetPid := 43
    Yunit.Assert(InStr(backend.PreflightPlan(Map("windows", [windowPlan]))["reason"], "property=identity"), "a reused minimized window must still fail identity")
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

  T24_PlanWaiterDoesNotReadAfterASlowRetryGuard() {
    backend := SyntheticWorkspaceContractPlanWaiter([false, true])
    guardState := Map("calls", 0)
    settled := backend.WaitForPlan(this.Plan, SlowSyntheticWorkspaceRetryGuard.Bind(guardState))
    Yunit.Assert(!settled && backend.VerifyCount = 1 && guardState["calls"] = 2, "a guard that uses the remaining budget must prevent a later native read")
    Yunit.Assert(InStr(backend.LastVerificationError, "actual=pending"), "an expired retry must preserve its last native verification failure")
  }

  T25_PlanWaiterAcceptsACompletedReadAfterASlowGuard() {
    backend := SyntheticWorkspaceContractPlanWaiter([true])
    Yunit.Assert(backend.WaitForPlan(this.Plan, () => (Sleep(260), true)) && backend.VerifyCount = 1, "the retry budget must not reject a confirmed state")
    Yunit.Assert(backend.LastVerificationError = "", "do not record a timeout when verification and the guard succeed")
    backend := SyntheticWorkspaceContractPlanWaiter([true])
    Yunit.Assert(!backend.WaitForPlan(this.Plan, () => (Sleep(260), false)) && backend.VerifyCount = 1, "a late guard refusal must still stop the transaction")
  }

  PlanWaiterDrainsBusyEventsBeforeAnotherNativeVerification() {
    backend := SyntheticWorkspaceContractPlanWaiter([true, true])
    callbacks := []
    guard := () => (callbacks.Push(true), this.Plan["pendingWindowEvents"] := callbacks.Length < 3, true)
    Yunit.Assert(backend.WaitForPlan(this.Plan, guard) && callbacks.Length = 4 && backend.VerifyCount = 2,
      "a busy event batch must not accept an old verification or repeat native reads before the queue settles")
    Yunit.Assert(!this.Plan["pendingWindowEvents"] && backend.LastVerificationError = "")
  }

  PlanWaiterDoesNotCommitWhileEventsRemainBusy() {
    backend := SyntheticWorkspaceContractPlanWaiter([true])
    Yunit.Assert(!backend.WaitForPlan(this.Plan, () => (this.Plan["pendingWindowEvents"] := true, true)))
    Yunit.Assert(backend.VerifyCount = 1 && InStr(backend.LastVerificationError, "property=queue"), "bounded queue waiting must not hide a commit barrier")
  }
