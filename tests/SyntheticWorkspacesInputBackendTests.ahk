#Requires AutoHotkey v2.0
#SingleInstance Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\InputBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\CapsLockSession.ahk
#Include ..\plugins\SyntheticWorkspaces\OverviewInputBindings.ahk
#Include ..\includes\InputRouter.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesInputBackendTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesInputBackendTests)

class SyntheticWorkspaceBackendRouterDouble {
  __New() {
    this.Enabled := false
    this.SessionActive := false
    this.Guards := Map()
    this.Held := Map()
    this.Events := []
    this.Observed := []
    this.CancelReasons := []
    this.TickCount := 0
    this.RepairCount := 0
    this.LastRepair := Map()
  }

  ShouldConsume(keyId, isDown, physicalSnapshot) {
    return this.Guards.Has(keyId) || (isDown && this.Enabled)
  }

  HandleKey(keyId, isDown, nowMs, physicalSnapshot, nativeConsumed:=false) {
    this.Events.Push(Map("keyId", keyId, "isDown", isDown, "nowMs", nowMs))
    this.Held[keyId] := isDown
    if (isDown)
      this.Guards[keyId] := true
    else if (this.Guards.Has(keyId))
      this.Guards.Delete(keyId)
    if (keyId = "capslock")
      this.SessionActive := isDown
    return true
  }

  ObservePassThrough(keyId, isDown, nowMs, physicalSnapshot:=0) {
    this.Observed.Push(Map("keyId", keyId, "isDown", isDown))
  }

  RepairPhysicalState(snapshot, nowMs) {
    this.RepairCount += 1
    this.LastRepair := snapshot
    for keyId, isDown in this.Held {
      if (isDown && !snapshot.Get(keyId, false)) {
        this.Held[keyId] := false
        if (this.Guards.Has(keyId))
          this.Guards.Delete(keyId)
      }
    }
  }

  Tick(nowMs, physicalSnapshot:=0) {
    this.TickCount += 1
  }

  Cancel(reason) {
    this.CancelReasons.Push(reason)
    this.SessionActive := false
  }

  HasReleaseGuards() {
    return this.Guards.Count > 0
  }

  IsSessionActive() {
    return this.SessionActive
  }

  GetHeldSnapshot() {
    return this.Held.Clone()
  }
}

class SyntheticWorkspaceControlledInputBackend extends WindowsSyntheticWorkspaceInputBackend {
  __New(router, blockedCallback:=0) {
    super.__New(router, blockedCallback)
    this.PhysicalSnapshot := Map()
    this.NativeInputEnabled := false
  }

  GetPhysicalSnapshot() {
    return this.PhysicalSnapshot.Clone()
  }

  _shouldOwn(keyId, isDown, callbackArgs*) {
    if (callbackArgs.Length && !this.NativeInputEnabled)
      return false
    return super._shouldOwn(keyId, isDown)
  }
}

class SyntheticWorkspacesInputBackendTests {
  Begin() {
    this.Router := SyntheticWorkspaceBackendRouterDouble()
    this.Blocked := Map("value", false)
    this.Backend := SyntheticWorkspaceControlledInputBackend(this.Router, () => this.Blocked["value"])
  }

  End() {
    this.Backend.Close()
  }

  T01_RealRegistrationStartsAndFullyCleansUpWithoutOwningKeys() {
    Yunit.Assert(this.Backend.Start() && !this.Backend.Start(), "backend startup must be idempotent")
    Yunit.Assert(this.Backend._hotkeyRegistrations.Length = 20 && this.Backend._sessionNotificationRegistered, "small dynamic managed key set and session notifications must register")
    Yunit.Assert(!this.Backend._shouldOwn("capslock", true) && !this.Backend._shouldOwn("w", true), "passive backend must not suppress normal keyboard input")
    this.Backend.Close()
    Yunit.Assert(!this.Backend.IsRunning() && !this.Backend._hotkeyRegistrations.Length && !this.Backend._sessionNotificationRegistered && !this.Backend._sessionMessageRegistered, "close must disable callbacks and remove session listeners")
  }

  T02_PhysicalDirectionBindingsUseScanCodesInsteadOfLayoutText() {
    keyNames := WindowsSyntheticWorkspaceInputBackend.KEY_NAMES
    Yunit.Assert(keyNames["w"] = "sc011" && keyNames["a"] = "sc01E" && keyNames["s"] = "sc01F" && keyNames["d"] = "sc020", "WASD must use physical scan codes in every text layout")
    nativeBackend := WindowsSyntheticWorkspaceInputBackend(this.Router)
    try snapshot := nativeBackend.GetPhysicalSnapshot()
    finally nativeBackend.Close()
    Yunit.Assert(snapshot.Count = 14 && snapshot.Has("capslock") && snapshot.Has("rwin"), "physical snapshot must expose the complete small managed key and modifier set")
  }

  T03_BlockedOwnershipKeepsOnlyAlreadyConsumedReleaseGuards() {
    this.Backend.Start()
    this.Router.Enabled := true
    this.Router.Guards["w"] := true
    this.Blocked["value"] := true
    Yunit.Assert(!this.Backend._shouldOwn("capslock", true), "recording or suspension must block new CapsLock sessions")
    Yunit.Assert(this.Backend._shouldOwn("w", false) && this.Backend._shouldOwn("w", true), "a consumed held key must keep its up and repeat guard while blocked")
    this.Backend._onTimer()
    Yunit.Assert(this.Router.CancelReasons.Length = 1 && this.Router.TickCount = 0, "blocked transition must cancel logical input without dispatching a tick")
  }

  T04_StopDefersUnregisterUntilGuardedKeysRelease() {
    this.Backend.Start()
    this.Router.Guards["w"] := true
    this.Router.Held["w"] := true
    this.Backend.PhysicalSnapshot["w"] := true
    this.Backend.Stop()
    Yunit.Assert(!this.Backend.IsRunning() && this.Backend._stopPending && this.Backend._hotkeyRegistrations.Length = 20, "logical stop must retain guarded key-up callbacks")
    Yunit.Assert(!this.Backend._shouldOwn("capslock", true) && this.Backend._shouldOwn("w", false), "deferred stop must refuse new sessions but consume the guarded up")
    this.Backend._onManagedKey("w", false)
    Yunit.Assert(!this.Backend._isStarted && !this.Backend._hotkeyRegistrations.Length, "last guarded release must finish backend cleanup")
  }

  T05_MissedUpRepairRequiresTwoSeparatedSamples() {
    this.Router.Held["w"] := true
    this.Router.Guards["w"] := true
    firstSample := this.Backend._filterRepairSnapshot(Map("w", false), 100)
    earlySample := this.Backend._filterRepairSnapshot(Map("w", false), 125)
    finalSample := this.Backend._filterRepairSnapshot(Map("w", false), 150)
    Yunit.Assert(firstSample["w"] && earlySample["w"] && !finalSample["w"], "a just-missing key must not clear before two separated repair samples")
    this.Router.RepairPhysicalState(finalSample, 150)
    Yunit.Assert(!this.Router.HasReleaseGuards(), "confirmed missed up must remove stale suppression")
  }

  T06_ManagedCallbackUsesNormalizedKeyAndVisibleObserverOnlyDuringSession() {
    this.Backend.Start()
    this.Router.Enabled := true
    this.Backend.PhysicalSnapshot["capslock"] := true
    this.Backend._onManagedKey("capslock", true)
    Yunit.Assert(this.Router.Events.Length = 1 && this.Router.Events[1]["keyId"] = "capslock" && IsObject(this.Backend._inputObserver), "managed callback must start a session observer without decoding A_ThisHotkey")
    this.Backend._onObservedKeyDown(0, 0x51, 0x010)
    this.Backend._onObservedKeyDown(0, 0x51, 0x010)
    this.Backend._onObservedKeyUp(0, 0x51, 0x010)
    this.Backend._onObservedKeyDown(0, 0x57, 0x011)
    Yunit.Assert(this.Router.Observed.Length = 2 && this.Router.Observed[1]["keyId"] = "q", "unbound input must pass through once while managed observer events are ignored")
    this.Backend.PhysicalSnapshot["capslock"] := false
    this.Backend._onManagedKey("capslock", false)
    Yunit.Assert(!IsObject(this.Backend._inputObserver), "observer must stop as soon as the session closes")
  }

  T07_SessionLockCancelsLogicalInputButKeepsReleaseGuards() {
    this.Backend.Start()
    this.Router.Enabled := true
    this.Router.Guards["capslock"] := true
    this.Backend._onSessionChange(WindowsSyntheticWorkspaceInputBackend.WTS_SESSION_LOCK, 0, 0, A_ScriptHwnd)
    Yunit.Assert(this.Router.CancelReasons[1] = "session-lock" && !this.Backend._shouldOwn("w", true) && this.Backend._shouldOwn("capslock", false), "session lock must cancel new ownership while preserving consumed key-up")
    this.Backend._onSessionChange(WindowsSyntheticWorkspaceInputBackend.WTS_SESSION_UNLOCK, 0, 0, A_ScriptHwnd)
    Yunit.Assert(this.Backend._shouldOwn("w", true), "unlock must permit configured ownership again")
  }

  T08_RestartDuringDeferredStopReusesRegistrationsSafely() {
    this.Backend.Start()
    this.Router.Guards["w"] := true
    this.Backend.Stop()
    this.Backend.Start()
    Yunit.Assert(this.Backend.IsRunning() && !this.Backend._stopPending && this.Backend._hotkeyRegistrations.Length = 20, "restart must reuse callbacks while an old release guard remains")
    Yunit.Assert(this.Backend._shouldOwn("w", false), "restart must not lose the old matching key-up guard")
  }

  T09_StopNotificationWaitsForGuardsAndCloseDoesNotNotify() {
    stoppedCounter := Map("value", 0)
    this.Backend.OnStopped := () => stoppedCounter["value"] += 1
    this.Backend.Start()
    this.Router.Guards["w"] := true
    this.Backend.Stop()
    Yunit.Assert(stoppedCounter["value"] = 0, "stop notification must wait for consumed key release")
    this.Backend._onManagedKey("w", false)
    Yunit.Assert(stoppedCounter["value"] = 1, "last consumed key-up must notify stop once")
    this.Backend.Start()
    this.Backend.Close()
    Yunit.Assert(stoppedCounter["value"] = 1, "forced exit cleanup must not invoke a rebinding callback")
  }

  T10_RealScanCodeCallbacksAndSuspendedGuardedRelease() {
    foregroundBefore := DllCall("GetForegroundWindow", "Ptr")
    capsToggleBefore := GetKeyState("CapsLock", "T")
    testGui := Gui("+ToolWindow", "Synthetic workspace native input check")
    inputEdit := testGui.Add("Edit", "w240")
    testGui.Show("w270 h70")
    try {
      DllCall("SetForegroundWindow", "Ptr", testGui.Hwnd)
      Yunit.Assert(DllCall("GetForegroundWindow", "Ptr") = testGui.Hwnd, "native input check requires an interactive session and its own focused test window")
      inputEdit.Focus()
      this.Backend.NativeInputEnabled := true
      this.Backend.Start()
      this.Router.Enabled := true
      this.Backend.PhysicalSnapshot["capslock"] := true
      SendLevel(1)
      SendEvent("{sc03A down}")
      WaitSyntheticWorkspaceInputEvents(this.Router, 1)
      Yunit.Assert(this.Router.Events.Length = 1 && this.Router.Events[1]["keyId"] = "capslock", "real scan-code hotkey must deliver CapsLock down once")
      this.Backend.PhysicalSnapshot["w"] := true
      SendEvent("{sc011 down}")
      WaitSyntheticWorkspaceInputEvents(this.Router, 2)
      this.Backend.PhysicalSnapshot["w"] := false
      SendEvent("{sc011 up}")
      WaitSyntheticWorkspaceInputEvents(this.Router, 3)
      Yunit.Assert(this.Router.Events.Length = 3 && this.Router.Events[2]["keyId"] = "w" && !this.Router.Events[3]["isDown"] && inputEdit.Value = "", "owned W down/up must be suppressed; events=" this.Router.Events.Length ", edit=" inputEdit.Value ", guards=" this.Router.Guards.Count)
      Suspend(true)
      this.Backend.PhysicalSnapshot["capslock"] := false
      SendEvent("{sc03A up}")
      WaitSyntheticWorkspaceInputEvents(this.Router, 4)
      Yunit.Assert(!this.Router.HasReleaseGuards() && this.Router.Events.Length = 4, "S-exempt guarded key-up must still run while regular hotkeys are suspended")
      Suspend(false)
      this.Router.Enabled := false
      SendEvent("{sc011}")
      deadline := A_TickCount + 500
      while (inputEdit.Value = "" && A_TickCount < deadline)
        Sleep(5)
      Yunit.Assert(StrLen(inputEdit.Value) = 1, "unowned W position must reach the focused test editor in its current layout")
    } finally {
      this.Backend.PhysicalSnapshot := Map()
      SendEvent("{sc011 up}{sc03A up}")
      Sleep(10)
      Suspend(false)
      SendLevel(0)
      this.Backend.Close()
      testGui.Destroy()
      if (GetKeyState("CapsLock", "T") != capsToggleBefore)
        SetCapsLockState(capsToggleBefore ? "On" : "Off")
      if (foregroundBefore)
        DllCall("SetForegroundWindow", "Ptr", foregroundBefore)
    }
  }

  T11_PreheldManagedReleaseIsObservedBeforeAQuickRepress() {
    session := SyntheticWorkspaceCapsLockSession()
    router := AKInputRouter((action) => 0, session)
    backend := SyntheticWorkspaceControlledInputBackend(router)
    try {
      router.SetEnabled(true)
      backend.Start()
      backend.PhysicalSnapshot := Map("capslock", true, "w", true)
      backend._onManagedKey("capslock", true)
      Yunit.Assert(!router.ShouldConsume("w", true, backend.PhysicalSnapshot), "preheld W must initially remain application input")
      backend.PhysicalSnapshot["w"] := false
      backend._onObservedKeyUp(0, 0x57, 0x011)
      backend.PhysicalSnapshot["w"] := true
      Yunit.Assert(router.ShouldConsume("w", true, backend.PhysicalSnapshot), "observed preheld W-up must rearm its next physical press without waiting for the repair timer")
      backend._onObservedKeyDown(0, 0x57, 0x011)
      backend._onManagedKey("w", true)
      Yunit.Assert(router.HasReleaseGuards(), "owned repress must enter one matching release guard")
    } finally
      backend.Close()
  }

  T12_RealCallbacksFeedThePortableStableDiagonalSessionOnce() {
    foregroundBefore := DllCall("GetForegroundWindow", "Ptr")
    capsToggleBefore := GetKeyState("CapsLock", "T")
    actions := []
    session := SyntheticWorkspaceCapsLockSession()
    router := AKInputRouter((action) => actions.Push(action), session)
    backend := SyntheticWorkspaceControlledInputBackend(router)
    testGui := Gui("+ToolWindow", "Synthetic workspace diagonal input check")
    inputEdit := testGui.Add("Edit", "w240")
    testGui.Show("w270 h70")
    try {
      DllCall("SetForegroundWindow", "Ptr", testGui.Hwnd)
      Yunit.Assert(DllCall("GetForegroundWindow", "Ptr") = testGui.Hwnd, "integrated input check requires its own focused test window")
      inputEdit.Focus()
      backend.NativeInputEnabled := true
      backend.Start()
      SendLevel(1)
      backend.PhysicalSnapshot := Map("capslock", true)
      SendEvent("{sc03A down}")
      deadline := A_TickCount + 500
      while (!router.IsSessionActive() && A_TickCount < deadline)
        Sleep(5)
      Yunit.Assert(router.IsSessionActive(), "native CapsLock callback must start the portable session")
      backend.PhysicalSnapshot["w"] := true
      SendEvent("{sc011 down}")
      deadline := A_TickCount + 500
      while (!router.IsKeyDown("w") && A_TickCount < deadline)
        Sleep(5)
      backend.PhysicalSnapshot["d"] := true
      SendEvent("{sc020 down}")
      deadline := A_TickCount + 500
      while (!router.IsKeyDown("d") && A_TickCount < deadline)
        Sleep(5)
      Yunit.Assert(actions.Length = 0, "native direction callbacks must not switch before the stable interval")
      Sleep(140)
      sessionState := session.GetStateSnapshot()
      Yunit.Assert(actions.Length = 1 && actions[1] = "SwitchSyntheticWorkspace(ne)", "native callbacks must commit one stable NE action; actions=" actions.Length ", held=" sessionState["heldDirectionMask"] ", pending=" sessionState["pendingDirectionMask"] ", error=" backend.LastCallbackError)
      Sleep(120)
      Yunit.Assert(actions.Length = 1 && inputEdit.Value = "", "holding the same native chord must not repeat or reach the editor")
      backend.PhysicalSnapshot := Map()
      SendEvent("{sc011 up}{sc020 up}{sc03A up}")
      Sleep(30)
      Yunit.Assert(!router.IsSessionActive() && !router.HasReleaseGuards(), "native chord release must clear its session and suppression guards")
    } finally {
      backend.PhysicalSnapshot := Map()
      SendEvent("{sc011 up}{sc020 up}{sc03A up}")
      Sleep(10)
      SendLevel(0)
      backend.Close()
      testGui.Destroy()
      if (GetKeyState("CapsLock", "T") != capsToggleBefore)
        SetCapsLockState(capsToggleBefore ? "On" : "Off")
      if (foregroundBefore)
        DllCall("SetForegroundWindow", "Ptr", foregroundBefore)
    }
  }

  T13_PassThroughObserverUsesOnlyRealModalContexts() {
    actions := []
    router := AKInputRouter((action) => actions.Push(action))
    backend := SyntheticWorkspaceControlledInputBackend(router)
    try {
      router.PushContext("workspace-system")
      backend.Start()
      backend._syncObserver()
      Yunit.Assert(!IsObject(backend._inputObserver), "idle system context must not start a permanent input observer")
      contextToken := router.PushContext("overview-search", [Map("key", "q", "passThrough", true, "action", "search-key")])
      backend._syncObserver()
      Yunit.Assert(IsObject(backend._inputObserver), "a real modal context may observe explicit pass-through bindings")
      backend._onObservedKeyDown(0, 0x51, 0x010)
      backend._onObservedKeyUp(0, 0x51, 0x010)
      Yunit.Assert(actions.Length = 1 && actions[1] = "search-key", "modal visible observer must dispatch a readable pass-through key binding")
      router.PopContext(contextToken)
      backend._syncObserver()
      Yunit.Assert(!IsObject(backend._inputObserver), "closing the last modal context must stop the observer")
    } finally
      backend.Close()
  }

  T14_EnableAndRecordingResumeDoNotClaimAlreadyHeldCapsLock() {
    session := SyntheticWorkspaceCapsLockSession()
    router := AKInputRouter((action) => 0, session)
    blocked := Map("value", false)
    backend := SyntheticWorkspaceControlledInputBackend(router, () => blocked["value"])
    try {
      backend.PhysicalSnapshot := Map("capslock", true)
      backend.Start()
      Yunit.Assert(!backend._shouldOwn("capslock", true) && !router.IsSessionActive(), "enabling input while CapsLock is already held must not create a new session from auto-repeat")
      backend.PhysicalSnapshot := Map()
      router.RepairPhysicalState(Map(), 100)
      blocked["value"] := true
      backend._onTimer()
      backend.PhysicalSnapshot := Map("capslock", true)
      backend._onTimer()
      blocked["value"] := false
      Yunit.Assert(!backend._shouldOwn("capslock", true), "pending recording resume must refuse new ownership until existing keys are seeded")
      backend._onTimer()
      Yunit.Assert(!backend._shouldOwn("capslock", true) && !router.IsSessionActive(), "CapsLock already held during recording must stay preheld after resume")
      backend.PhysicalSnapshot := Map()
      router.RepairPhysicalState(Map(), 200)
      backend.PhysicalSnapshot := Map("capslock", true)
      Yunit.Assert(backend._shouldOwn("capslock", true), "a fresh CapsLock press after physical release must remain eligible")
    } finally
      backend.Close()
  }

  T15_NativeAcceptedDownKeepsItsUpGuardIfContextBlocksBeforeCallback() {
    actions := []
    router := AKInputRouter((action) => actions.Push(action), SyntheticWorkspaceCapsLockSession())
    backend := SyntheticWorkspaceControlledInputBackend(router)
    try {
      backend.Start()
      Yunit.Assert(backend._shouldOwn("capslock", true), "native predicate may accept CapsLock before recording starts")
      router.SetBlocked("hotkey-recording", true)
      backend.PhysicalSnapshot := Map("capslock", true)
      backend._onManagedKey("capslock", true)
      Yunit.Assert(router.HasReleaseGuards() && !router.IsSessionActive(), "already-suppressed native down must keep a drain guard without starting an action")
      router.SetBlocked("hotkey-recording", false)
      backend.PhysicalSnapshot := Map()
      backend._onManagedKey("capslock", false)
      Yunit.Assert(!router.HasReleaseGuards() && !actions.Length, "drained native key-up must clear suppression without a tap action")
    } finally
      backend.Close()
  }

  T16_RealExtraKeysAndPrimaryKeysShareOneOverviewRoute() {
    foregroundBefore := DllCall("GetForegroundWindow", "Ptr")
    actions := []
    router := AKInputRouter((action) => actions.Push(action))
    backend := SyntheticWorkspaceControlledInputBackend(router)
    testGui := Gui("+ToolWindow", "Synthetic workspace overview key check")
    inputEdit := testGui.Add("Edit", "w240")
    testGui.Show("w270 h70")
    try {
      DllCall("SetForegroundWindow", "Ptr", testGui.Hwnd)
      Yunit.Assert(DllCall("GetForegroundWindow", "Ptr") = testGui.Hwnd, "overview key check requires its own focused test window")
      inputEdit.Focus()
      bindings := SyntheticWorkspaceOverviewInputBindings.Build()
      backend.ConfigureContextKeys(bindings["keyIds"])
      router.SetOverviewOpen(true)
      router.PushContext("overview-space", bindings["bindings"])
      backend.NativeInputEnabled := true
      backend.Start()
      SendLevel(1)
      for keyPair in [["e", "sc012"], ["q", "sc010"], ["enter", "Enter"], ["escape", "Escape"]] {
        backend.PhysicalSnapshot[keyPair[1]] := true
        SendEvent("{" keyPair[2] " down}")
        Sleep(25)
        backend.PhysicalSnapshot[keyPair[1]] := false
        SendEvent("{" keyPair[2] " up}")
        Sleep(25)
      }
      ; Each action text ends with the key that sent it, so the extra key and the primary key give the same command with different key names.
      expectedActions := ["confirm,e", "back,q", "confirm,enter", "back,escape"]
      Yunit.Assert(actions.Length = 4 && inputEdit.Value = "", "native E/Q and Enter/Escape must dispatch once without reaching the edit control")
      for idx, expectedAction in expectedActions
        Yunit.Assert(actions[idx] = "NavigateSyntheticWorkspaceOverview(" expectedAction ")", "key " idx " must send " expectedAction ", got " actions[idx])
      backend.PhysicalSnapshot["e"] := true
      SendEvent("{sc012 down}")
      Sleep(25)
      router.SetOverviewOpen(false)
      backend.PhysicalSnapshot["e"] := false
      SendEvent("{sc012 up}")
      Sleep(25)
      Yunit.Assert(!router.HasReleaseGuards() && inputEdit.Value = "", "closing while E is held must consume its matching release and leave no guard")
      SendEvent("{sc010}")
      Sleep(25)
      Yunit.Assert(inputEdit.Value != "", "Q must reach normal input after the overview closes, under any layout")
    } finally {
      backend.PhysicalSnapshot := Map()
      SendEvent("{sc012 up}{sc010 up}{Enter up}{Escape up}")
      SendLevel(0)
      backend.Close()
      testGui.Destroy()
      if (foregroundBefore)
        DllCall("SetForegroundWindow", "Ptr", foregroundBefore)
    }
  }
}

WaitSyntheticWorkspaceInputEvents(router, expectedCount) {
  deadline := A_TickCount + 500
  while (router.Events.Length < expectedCount && A_TickCount < deadline)
    Sleep(5)
}
