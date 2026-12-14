#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\InputBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\CapsLockSession.ahk
#Include ..\includes\InputRouter.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesFastTapTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesFastTapTests)

class SyntheticWorkspacesFastTapTests {
  Begin() {
    this.Actions := []
    this.Blocked := false
    this.Router := AKInputRouter((action) => this.Actions.Push(action), SyntheticWorkspaceCapsLockSession(Map("tapAction", "tap", "overviewAction", "overview")))
    this.Backend := SyntheticWorkspaceFastTapBackendDouble(this.Router, () => this.Blocked)
    this.Backend.Arm()
  }

  End() {
    this.Backend.Close()
  }

  T01_UpPredicateKeepsAnAcceptedDownBeforeItsCallback() {
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    Yunit.Assert(this.Backend._shouldOwn("capslock", false), "Accepted native down must own its up before the down callback runs")
    this.Backend._onManagedKey("capslock", true)
    this.Backend._onManagedKey("capslock", false)
    Yunit.Assert(this.Actions.Length = 1 && this.Actions[1] = "tap")
    Yunit.Assert(!this.Router.HasReleaseGuards() && !this.Router.IsSessionActive())
  }

  T02_NormalOrderAndAutoRepeatRunOneTapPerCycle() {
    loop 3 {
      this.Backend.Down("capslock")
      this.Backend.Down("capslock")
      Yunit.Assert(this.Actions.Length = A_Index - 1)
      this.Backend.Up("capslock")
      Yunit.Assert(this.Actions.Length = A_Index && this.Actions[A_Index] = "tap")
      Yunit.Assert(!this.Backend._shouldOwn("capslock", false))
    }
  }

  T03_QuickReleaseBeforeTheFirstRepairSampleStillRunsTap() {
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    this.Backend._onManagedKey("capslock", true)
    sample := this.Backend._filterRepairSnapshot(Map(), 100)
    this.Router.RepairPhysicalState(sample, 100)
    Yunit.Assert(this.Backend._shouldOwn("capslock", false))
    this.Backend._onManagedKey("capslock", false)
    Yunit.Assert(this.Actions.Length = 1 && this.Actions[1] = "tap")
  }

  T04_BlockingBetweenAcceptanceAndCallbackDrainsWithoutTap() {
    for blockRouter in [false, true] {
      Yunit.Assert(this.Backend._shouldOwn("capslock", true))
      this.Blocked := true
      this.Router.SetBlocked("test-block", blockRouter)
      Yunit.Assert(this.Backend._shouldOwn("capslock", false))
      this.Backend._onManagedKey("capslock", true)
      Yunit.Assert(!this.Router.IsSessionActive())
      this.Backend._onManagedKey("capslock", false)
      Yunit.Assert(!this.Actions.Length && !this.Backend.HasReleaseGuards())
      this.Blocked := false
      this.Router.SetBlocked("test-block", false)
    }
    this.Backend.Down("capslock")
    this.Backend.Up("capslock")
    Yunit.Assert(this.Actions.Length = 1)
  }

  T05_StopBeforeTheDownCallbackKeepsOnlyTheMatchingUp() {
    stopped := {count: 0}
    this.Backend.OnStopped := () => stopped.count += 1
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    Yunit.Assert(this.Backend.Stop() && this.Backend._stopPending)
    this.Backend._onManagedKey("capslock", true)
    Yunit.Assert(!this.Router.IsSessionActive() && !this.Backend._shouldOwn("w", true))
    Yunit.Assert(this.Backend._shouldOwn("capslock", false))
    this.Backend._onManagedKey("capslock", false)
    Yunit.Assert(!this.Actions.Length && stopped.count = 1)
    Yunit.Assert(!this.Backend._isStarted && !this.Backend.HasReleaseGuards())
  }

  T06_MissingUpRepairCancelsWithoutCreatingATap() {
    this.Backend.Down("capslock")
    this.Backend.PhysicalSnapshot := Map()
    firstSample := this.Backend._filterRepairSnapshot(Map(), 100)
    this.Router.RepairPhysicalState(firstSample, 100)
    Yunit.Assert(this.Router.IsSessionActive())
    finalSample := this.Backend._filterRepairSnapshot(Map(), 150)
    this.Router.RepairPhysicalState(finalSample, 150)
    this.Backend._completePendingStop()
    Yunit.Assert(!this.Actions.Length && !this.Router.IsSessionActive())
    Yunit.Assert(!this.Backend.HasReleaseGuards())
    this.Backend.Down("capslock")
    this.Backend.Up("capslock")
    Yunit.Assert(this.Actions.Length = 1)
  }

  T07_MissingDownCallbackCannotLeaveANativeGuard() {
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    firstSample := this.Backend._filterRepairSnapshot(Map(), 100)
    Yunit.Assert(firstSample["capslock"] && this.Backend.HasReleaseGuards())
    finalSample := this.Backend._filterRepairSnapshot(Map(), 150)
    this.Router.RepairPhysicalState(finalSample, 150)
    Yunit.Assert(!this.Actions.Length && !this.Backend.HasReleaseGuards())
    Yunit.Assert(!this.Backend._shouldOwn("capslock", false))
  }

  T08_CloseClearsAcceptedNativeInputWithoutTapOrNotification() {
    stopped := {count: 0}
    this.Backend.OnStopped := () => stopped.count += 1
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    Yunit.Assert(this.Backend.Close())
    Yunit.Assert(!this.Backend._isStarted && !this.Backend.HasReleaseGuards())
    Yunit.Assert(!this.Backend._shouldOwn("capslock", false))
    Yunit.Assert(!this.Actions.Length && stopped.count = 0)
  }

  T09_PhysicalCapsLockAliasesUseTheSamePair() {
    for keyText in ["CapsLock", "sc03A", "vk14"] {
      keyId := this.Backend.GetBindingKeyId(keyText)
      Yunit.Assert(keyId = "capslock")
      Yunit.Assert(this.Backend._shouldOwn(keyId, true))
      Yunit.Assert(this.Backend._shouldOwn(keyId, false))
      this.Backend._onManagedKey(keyId, true)
      this.Backend._onManagedKey(keyId, false)
    }
    Yunit.Assert(this.Actions.Length = 3 && !this.Backend.HasReleaseGuards())
  }

  T10_UnboundQStillCancelsTheTap() {
    this.Backend.Down("capslock")
    Yunit.Assert(!this.Backend._shouldOwn("q", true))
    this.Router.ObservePassThrough("q", true)
    this.Router.ObservePassThrough("q", false)
    this.Backend.Up("capslock")
    Yunit.Assert(!this.Actions.Length && !this.Backend.HasReleaseGuards())
  }

  T11_DirectionReleasedBeforeStabilityStillCancelsTap() {
    this.Backend.Down("capslock")
    this.Backend.Down("w")
    this.Backend.Up("w")
    this.Backend.Up("capslock")
    Yunit.Assert(!this.Actions.Length && !this.Backend.HasReleaseGuards())
  }

  T12_SpaceLocksOtherActionsAndRunsOnce() {
    this.Backend.Down("capslock")
    this.Backend.Down("space")
    this.Backend.Down("space")
    this.Backend.Down("w")
    this.Backend.Up("w")
    this.Backend.Up("space")
    this.Backend.Up("capslock")
    Yunit.Assert(this.Actions.Length = 1 && this.Actions[1] = "overview")
  }

  T13_LegacyActionLocksOtherActionsAndRunsOnce() {
    this.Backend.Down("capslock")
    this.Backend.Down("lalt")
    this.Backend.Down("lalt")
    this.Backend.Down("space")
    this.Backend.Up("space")
    this.Backend.Up("lalt")
    this.Backend.Up("capslock")
    Yunit.Assert(this.Actions.Length = 1 && this.Actions[1] = "SwitchSelectedTextCase()")
  }

  T14_StopAfterTheDownCallbackDrainsWithoutTap() {
    this.Backend.Down("capslock")
    Yunit.Assert(this.Backend.Stop() && this.Backend._stopPending)
    this.Backend.Up("capslock")
    Yunit.Assert(!this.Actions.Length && !this.Backend._isStarted)
  }

  T15_CallbackFailureKeepsThePendingReleaseUntilCleanup() {
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    this.Backend._failCallback(Error("Test callback failure"))
    Yunit.Assert(this.Backend._stopPending && this.Backend._shouldOwn("capslock", false))
    this.Backend._onManagedKey("capslock", false)
    Yunit.Assert(this.Backend.LastCallbackError = "Test callback failure")
    Yunit.Assert(!this.Actions.Length && !this.Backend._isStarted && !this.Backend.HasReleaseGuards())
  }

  T16_SeedingAlreadyHeldCapsLockDoesNotClaimItsCycle() {
    this.Backend.PhysicalSnapshot := Map("capslock", true)
    this.Backend._seedExistingPhysicalKeys(this.Backend.PhysicalSnapshot)
    Yunit.Assert(!this.Backend._shouldOwn("capslock", true))
    Yunit.Assert(!this.Backend._shouldOwn("capslock", false))
    this.Router.RepairPhysicalState(Map(), 100)
    this.Backend.Down("capslock")
    this.Backend.Up("capslock")
    Yunit.Assert(this.Actions.Length = 1 && this.Actions[1] = "tap")
  }

  T17_PendingResumeDoesNotStartAnAcceptedOldCycle() {
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    this.Backend._lastBlocked := true
    this.Backend._onManagedKey("capslock", true)
    Yunit.Assert(!this.Router.IsSessionActive())
    Yunit.Assert(this.Backend._shouldOwn("capslock", false))
    this.Backend._onManagedKey("capslock", false)
    Yunit.Assert(!this.Actions.Length && !this.Backend.HasReleaseGuards())
  }

  T18_PendingKeySnapshotIsDetachedAndTracksTheHandoff() {
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    pendingKeys := this.Backend.GetPendingNativeKeys()
    Yunit.Assert(pendingKeys.Has("capslock") && this.Backend.HasReleaseGuards())
    Yunit.Assert(!this.Router.HasReleaseGuards())
    pendingKeys.Clear()
    Yunit.Assert(this.Backend.GetPendingNativeKeys().Has("capslock"))
    this.Backend._onManagedKey("capslock", true)
    Yunit.Assert(this.Backend.GetPendingNativeKeys().Count = 0)
    Yunit.Assert(this.Backend.HasReleaseGuards() && this.Router.HasReleaseGuards())
    this.Backend._onManagedKey("capslock", false)
    Yunit.Assert(!this.Backend.HasReleaseGuards() && this.Actions.Length = 1)
  }

  T19_StopWithMissingCallbacksFinishesAfterPhysicalRepair() {
    stopped := {count: 0}
    this.Backend.OnStopped := () => stopped.count += 1
    Yunit.Assert(this.Backend._shouldOwn("capslock", true))
    this.Backend.Stop()
    this.Router.RepairPhysicalState(this.Backend._filterRepairSnapshot(Map(), 100), 100)
    this.Backend._completePendingStop()
    Yunit.Assert(this.Backend._isStarted && stopped.count = 0)
    this.Router.RepairPhysicalState(this.Backend._filterRepairSnapshot(Map(), 150), 150)
    this.Backend._completePendingStop()
    Yunit.Assert(!this.Backend._isStarted && stopped.count = 1)
    Yunit.Assert(!this.Actions.Length && !this.Backend.HasReleaseGuards())
  }

  AlternateModifierWaitsForWASDAndRepairsMissedRelease() {
    journal := []
    this.Router.SetCapsSession(SyntheticWorkspaceCapsLockSession(Map("modifier", "alt-shift", "tapAction", "tap", "onDiagnostic", (row) => journal.Push(row))))
    held := Map("lalt", true, "lshift", true, "w", true)
    Yunit.Assert(!this.Router.ShouldConsume("lalt", true, held) && !this.Router.ShouldConsume("lshift", true, held))
    this.Router.ObservePassThrough("w", true, 10)
    Yunit.Assert(!this.Router.ShouldConsume("w", true, held), "a pre-held direction must not start on repeat")
    this.Router.ObservePassThrough("w", false, 20)
    Yunit.Assert(this.Router.HandleKey("w", true, 30, held))
    this.Router.Tick(129, held)
    Yunit.Assert(!this.Actions.Length)
    this.Router.Tick(130, held)
    this.Router.Tick(230, held)
    Yunit.Assert(this.Actions.Length = 1 && this.Actions[1] = "SwitchSyntheticWorkspace(n)")
    Yunit.Assert(journal.Length = 2 && journal[1]["result"] = "start" && journal[2]["slotId"] = "n")
    this.Router.RepairPhysicalState(Map(), 240)
    Yunit.Assert(!this.Router.HasReleaseGuards() && !this.Router.IsSessionActive())
    this.Router.HandleKey("capslock", true, 250, Map("capslock", true))
    this.Router.HandleKey("capslock", false, 260, Map())
    Yunit.Assert(this.Actions.Length = 2 && this.Actions[2] = "tap", "CapsLock keeps its old tap action")
  }

  CtrlAltReleasesOnceAndDoesNotOwnAltGr() {
    this.Router.SetCapsSession(SyntheticWorkspaceCapsLockSession(Map("modifier", "ctrl-alt", "switchMode", "on-release")))
    Yunit.Assert(!this.Router.ShouldConsume("w", true, Map("lctrl", true, "ralt", true, "w", true)))
    held := Map("lctrl", true, "lalt", true, "d", true)
    Yunit.Assert(this.Router.HandleKey("d", true, 10, held))
    this.Router.Tick(200, held)
    Yunit.Assert(!this.Actions.Length)
    this.Router.ObservePassThrough("lalt", false, 220)
    this.Router.ObservePassThrough("lctrl", false, 230)
    Yunit.Assert(this.Actions.Length = 1 && this.Actions[1] = "SwitchSyntheticWorkspace(e)")
    Yunit.Assert(this.Router.HandleKey("d", false, 240, Map()) && !this.Router.HasReleaseGuards())
  }

  AlternateObserverAcceptsItsScanCodeListWithoutStartingInput() {
    observer := InputHook("V L0 I1")
    this.Backend._observedKeys := Map("q", true, "lalt", true)
    this.Backend._configureObserverNotifications(observer, false)
    Yunit.Assert(!observer.InProgress && !this.Backend._observerFull)
    Yunit.Assert(!this.Backend._observedKeys.Has("q") && this.Backend._observedKeys.Has("lalt"), "narrow mode drops key state it can no longer observe")
    this.Backend._configureObserverNotifications(observer, true)
    Yunit.Assert(!observer.InProgress && this.Backend._observerFull)
  }
}

class SyntheticWorkspaceFastTapBackendDouble extends WindowsSyntheticWorkspaceInputBackend {
  __New(router, blockedCallback) {
    super.__New(router, blockedCallback)
    this.PhysicalSnapshot := Map()
  }

  Arm() {
    this._isStarted := true
    this._acceptingInput := true
  }

  GetPhysicalSnapshot() {
    return this.PhysicalSnapshot.Clone()
  }

  Down(keyId) {
    this.PhysicalSnapshot[keyId] := true
    Yunit.Assert(this._shouldOwn(keyId, true), "Expected owned down: " keyId)
    this._onManagedKey(keyId, true)
  }

  Up(keyId) {
    this.PhysicalSnapshot[keyId] := false
    Yunit.Assert(this._shouldOwn(keyId, false), "Expected owned up: " keyId)
    this._onManagedKey(keyId, false)
  }

  _syncObserver() {
  }
}
