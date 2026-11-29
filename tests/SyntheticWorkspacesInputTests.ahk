#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\CapsLockSession.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesInputTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesInputTests)

class SyntheticWorkspaceInputSessionDriver {
  __New(options:=0) {
    this.Session := SyntheticWorkspaceCapsLockSession(options)
    this.Held := Map()
    this.Guards := Map()
    this.Actions := []
  }

  Down(keyId, nowMs:=0) {
    this.Held[keyId] := true
    consumed := this.Session.CanConsume(keyId, true, this.Held)
    if (consumed) {
      this.Guards[keyId] := true
      this._record(this.Session.HandleKey(keyId, true, nowMs, this.Held))
    } else
      this.Session.ObservePassThrough(keyId, true)
    return consumed
  }

  Up(keyId, nowMs:=0) {
    if (this.Held.Has(keyId))
      this.Held.Delete(keyId)
    consumed := this.Guards.Has(keyId)
    if (consumed) {
      this.Guards.Delete(keyId)
      this._record(this.Session.HandleKey(keyId, false, nowMs, this.Held))
    } else
      this.Session.ObservePassThrough(keyId, false)
    return consumed
  }

  Tick(nowMs) {
    this._record(this.Session.Tick(nowMs, this.Held))
  }

  _record(actions) {
    for actionString in actions
      this.Actions.Push(actionString)
  }
}

class SyntheticWorkspacesInputTests {
  T01_CapsTapRunsOnlyOnRelease() {
    driver := SyntheticWorkspaceInputSessionDriver()
    Yunit.Assert(driver.Down("capslock") && driver.Actions.Length = 0, "CapsLock down must start without an early tap")
    Yunit.Assert(driver.Up("capslock") && driver.Actions.Length = 1 && driver.Actions[1] = "SwitchKeyboardLayout()", "CapsLock up must run its configured tap once")
    driver.Up("capslock")
    Yunit.Assert(driver.Actions.Length = 1, "duplicate prefix up must not repeat tap")
  }

  T02_EveryDirectionMaskUsesItsCanonicalSlot() {
    chords := [Map("keys", ["w"], "slot", "n"), Map("keys", ["w", "d"], "slot", "ne"), Map("keys", ["d"], "slot", "e"), Map("keys", ["s", "d"], "slot", "se"), Map("keys", ["s"], "slot", "s"), Map("keys", ["s", "a"], "slot", "sw"), Map("keys", ["a"], "slot", "w"), Map("keys", ["w", "a"], "slot", "nw")]
    for chord in chords {
      driver := SyntheticWorkspaceInputSessionDriver()
      driver.Down("capslock")
      for keyId in chord["keys"]
        driver.Down(keyId)
      driver.Tick(99)
      Yunit.Assert(!driver.Actions.Length, "direction must stay unchanged for the full 100 ms")
      driver.Tick(100)
      Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(" chord["slot"] ")", "every cardinal and diagonal must resolve its exact slot")
      driver.Up("capslock", 101)
      Yunit.Assert(driver.Actions.Length = 1, "direction use must cancel tap")
    }
  }

  T03_DiagonalPressAndReleaseOrderDoesNotRepeatOrChangeCommit() {
    for keyOrder in [["w", "d"], ["d", "w"]] {
      for releaseOrder in [["w", "d"], ["d", "w"]] {
        driver := SyntheticWorkspaceInputSessionDriver()
        driver.Down("capslock")
        driver.Down(keyOrder[1], 0)
        driver.Down(keyOrder[2], 20)
        driver.Tick(120)
        driver.Up(releaseOrder[1], 130)
        driver.Tick(250)
        driver.Up(releaseOrder[2], 260)
        driver.Up("capslock", 270)
        Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(ne)", "all diagonal press and release orders should keep one committed diagonal")
      }
    }
  }

  T04_ChangedValidChordRestartsTheStableDeadline() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Down("d", 90)
    driver.Tick(100)
    driver.Tick(189)
    Yunit.Assert(driver.Actions.Length = 0, "old cardinal deadline must not commit after a diagonal change")
    driver.Tick(190)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(ne)", "new diagonal deadline must commit after its own stable 100 ms")
  }

  T05_AutoRepeatDoesNotRestartTheTimerOrRepeatTheAction() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Down("w", 50)
    driver.Down("capslock", 60)
    driver.Tick(100)
    Yunit.Assert(driver.Actions.Length = 1, "auto-repeat must not restart the initial deadline")
    driver.Down("w", 500)
    driver.Tick(1000)
    Yunit.Assert(driver.Actions.Length = 1, "held key auto-repeat must not dispatch again")
  }

  T06_ReleasingEveryDirectionRearmsWhileCapsRemainsHeld() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Tick(100)
    driver.Up("w", 110)
    driver.Down("d", 120)
    driver.Tick(220)
    Yunit.Assert(driver.Actions.Length = 2 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)" && driver.Actions[2] = "SwitchSyntheticWorkspace(e)", "one prefix hold must allow separate direction gestures")
  }

  T07_InvalidMaskCancelsOnlyItsTimer() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Down("s", 50)
    driver.Tick(150)
    state := driver.Session.GetStateSnapshot()
    Yunit.Assert(!driver.Actions.Length && !state["pendingDirectionMask"] && state["directionGestureArmed"], "opposite directions must cancel pending work without disarming the session")
    driver.Up("s", 160)
    driver.Tick(259)
    Yunit.Assert(!driver.Actions.Length, "valid recovery must start a fresh deadline")
    driver.Tick(260)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)", "valid recovery should commit within the same prefix hold")
  }

  T08_InvalidMaskAfterCommitDoesNotRearmBeforeAllDirectionsRelease() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Tick(100)
    driver.Down("s", 110)
    driver.Up("s", 120)
    driver.Tick(1000)
    Yunit.Assert(driver.Actions.Length = 1, "invalid then valid masks must not rearm an already committed gesture")
    driver.Up("w", 1010)
    driver.Down("a", 1020)
    driver.Tick(1120)
    Yunit.Assert(driver.Actions.Length = 2 && driver.Actions[2] = "SwitchSyntheticWorkspace(w)", "zero eligible directions must rearm after an invalid mask")
  }

  T09_ThirdDirectionIsInvalidAndCanRecover() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Down("d", 10)
    driver.Down("a", 20)
    driver.Tick(200)
    Yunit.Assert(driver.Actions.Length = 0 && driver.Session.GetStateSnapshot()["currentValidDirectionMask"] = 0, "a third managed direction must be invalid")
    driver.Up("a", 210)
    driver.Tick(310)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(ne)", "removing the third direction should recover the diagonal")
  }

  T10_PreheldSuffixCyclePassesAndANewPressBecomesEligible() {
    driver := SyntheticWorkspaceInputSessionDriver()
    Yunit.Assert(!driver.Down("w"), "a suffix without a session must pass")
    driver.Down("capslock", 10)
    Yunit.Assert(!driver.Down("w", 20), "preheld auto-repeat must pass through")
    driver.Tick(200)
    Yunit.Assert(!driver.Actions.Length && !driver.Up("w", 210), "the complete preheld suffix cycle must pass")
    Yunit.Assert(driver.Down("w", 220), "a fresh suffix press after the passed up should become eligible")
    driver.Tick(320)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)", "fresh press should commit in the same CapsLock hold")
  }

  T11_UnboundKeyPassesAndCancelsTap() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    Yunit.Assert(!driver.Down("q", 10), "unbound Q must pass")
    driver.Up("q", 20)
    driver.Up("capslock", 30)
    Yunit.Assert(driver.Actions.Length = 0, "unbound Q must cancel the prefix tap")
  }

  T12_ExtraUnboundKeyDoesNotInvalidateAnActiveDirection() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Down("q", 20)
    driver.Tick(100)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)", "extra unmanaged keys must not alter the direction match")
  }

  T13_SpaceFirstDispatchesOnceAndLocksAllCapsActions() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    Yunit.Assert(driver.Down("space") && driver.Actions.Length = 1 && driver.Actions[1] = "ToggleSyntheticWorkspaceOverview()", "Space-first must toggle immediately")
    driver.Down("space", 10)
    driver.Down("w", 20)
    driver.Tick(200)
    driver.Down("lalt", 210)
    driver.Up("w", 220)
    driver.Down("d", 230)
    driver.Tick(400)
    driver.Up("capslock", 410)
    Yunit.Assert(driver.Actions.Length = 1, "held Space, direction changes, and legacy keys must not replace a locked result")
  }

  T14_DirectionFirstConsumesSpaceAndAllowsLaterGestures() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    Yunit.Assert(driver.Down("space", 20), "Space after direction mode must be consumed")
    driver.Tick(100)
    driver.Up("w", 110)
    driver.Up("space", 120)
    driver.Down("d", 130)
    driver.Tick(230)
    Yunit.Assert(driver.Actions.Length = 2 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)" && driver.Actions[2] = "SwitchSyntheticWorkspace(e)", "Space after direction must neither toggle nor stop future gestures")
  }

  T15_LegacyChordsWorkInEitherOrderAndKeepPreheldModifiersPassed() {
    for legacyKey, legacyAction in Map("lalt", "SwitchSelectedTextCase()", "ralt", "SwitchSelectedTextCase()", "lctrl", "SwitchSelectedTextLayout()", "rctrl", "SwitchSelectedTextLayout()") {
      preheldDriver := SyntheticWorkspaceInputSessionDriver()
      Yunit.Assert(!preheldDriver.Down(legacyKey), "legacy modifier pressed before prefix must pass")
      preheldDriver.Down("capslock", 10)
      Yunit.Assert(!preheldDriver.Up(legacyKey, 20), "preheld modifier key-up must pass")
      preheldDriver.Up("capslock", 30)
      Yunit.Assert(preheldDriver.Actions.Length = 1 && preheldDriver.Actions[1] = legacyAction, "preheld legacy family must dispatch once")
      suffixDriver := SyntheticWorkspaceInputSessionDriver()
      suffixDriver.Down("capslock")
      Yunit.Assert(suffixDriver.Down(legacyKey, 10), "legacy modifier pressed after prefix must be owned")
      Yunit.Assert(suffixDriver.Up(legacyKey, 20), "owned modifier key-up must stay consumed")
      suffixDriver.Up("capslock", 30)
      Yunit.Assert(suffixDriver.Actions.Length = 1 && suffixDriver.Actions[1] = legacyAction, "suffix legacy family must dispatch once")
    }
  }

  T16_BothPreheldLegacyFamiliesCancelTapWithoutConsumingModifiers() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("lalt")
    driver.Down("rctrl")
    driver.Down("capslock")
    Yunit.Assert(!driver.Up("lalt") && !driver.Up("rctrl"), "conflicting preheld modifier key-up events must pass")
    driver.Up("capslock")
    Yunit.Assert(!driver.Actions.Length, "both preheld families must run neither a legacy action nor tap")
  }

  T17_LegacyAfterDirectionDoesNotReplaceTheDirectionFamily() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    Yunit.Assert(!driver.Down("lalt", 10), "a legacy key after direction mode must not claim another action family")
    driver.Tick(100)
    driver.Up("capslock", 110)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)", "direction mode must keep its original family")
  }

  T18_ShiftAndWinPreheldLeaveModifiedCapsLockUnowned() {
    for modifierKey in ["lshift", "rshift", "lwin", "rwin"] {
      driver := SyntheticWorkspaceInputSessionDriver()
      driver.Down(modifierKey)
      Yunit.Assert(!driver.Down("capslock") && !driver.Session.IsActive(), "unmanaged modified CapsLock should remain with the normal binder")
    }
  }

  T19_OnReleaseCommitsTheLastValidDirectionExactlyOnce() {
    driver := SyntheticWorkspaceInputSessionDriver(Map("switchMode", "on-release"))
    driver.Down("capslock")
    driver.Down("w")
    driver.Down("d", 10)
    driver.Tick(1000)
    Yunit.Assert(!driver.Actions.Length && !driver.Session.GetStateSnapshot()["pendingDirectionMask"], "on-release mode must not start a stable-hold commit")
    driver.Up("capslock", 1010)
    driver.Up("w", 1020)
    driver.Up("d", 1030)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(ne)", "prefix release must commit the newest valid direction once")
  }

  T20_OnReleaseRetainsTheLastValidMaskWhileCurrentMaskIsInvalid() {
    driver := SyntheticWorkspaceInputSessionDriver(Map("switchMode", "on-release"))
    driver.Down("capslock")
    driver.Down("w")
    driver.Down("s", 10)
    Yunit.Assert(driver.Session.GetStateSnapshot()["currentValidDirectionMask"] = 0, "opposite pair must remain invalid in on-release mode")
    driver.Up("capslock", 20)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)", "invalid current mask must keep the last valid mask for release")
  }

  T21_PhysicalMismatchCannotCommitAStaleDirection() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Held.Delete("w")
    driver.Tick(100)
    Yunit.Assert(!driver.Actions.Length && !driver.Session.GetStateSnapshot()["pendingDirectionMask"], "missed suffix key-up must not dispatch from stale logical state")
    driver.Session.Cancel("missed key-up")
    driver.Up("capslock", 110)
    Yunit.Assert(!driver.Actions.Length && !driver.Session.IsActive(), "repair cancellation must not dispatch a late tap")
  }

  T22_CancelStopsTimersAndDoesNotDispatchTap() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock")
    driver.Down("w")
    driver.Session.Cancel("recording started")
    driver.Tick(1000)
    driver.Up("capslock", 1010)
    Yunit.Assert(!driver.Actions.Length && !driver.Session.IsActive(), "logical cleanup must stop pending input without a tap or workspace action")
  }

  T23_ConfiguredActionsAndSideSpecificLegacyActionsAreUsed() {
    configuredActions := Map("n", "CustomNorth()")
    options := Map("tapAction", "CustomTap()", "altAction", "GenericAlt()", "legacyActions", Map("lalt", "LeftAlt()", "rctrl", "RightCtrl()"), "workspaceActions", configuredActions)
    driver := SyntheticWorkspaceInputSessionDriver(options)
    driver.Down("capslock")
    driver.Down("w")
    driver.Tick(100)
    Yunit.Assert(driver.Actions[1] = "CustomNorth()", "workspace selection must return its configured action")
    driver := SyntheticWorkspaceInputSessionDriver(options)
    driver.Down("lalt")
    driver.Down("capslock")
    Yunit.Assert(driver.Actions[1] = "LeftAlt()", "preheld left legacy must prefer its configured side-specific action")
    driver := SyntheticWorkspaceInputSessionDriver(options)
    driver.Down("capslock")
    driver.Down("rctrl")
    Yunit.Assert(driver.Actions[1] = "RightCtrl()", "suffix right legacy must prefer its configured side-specific action")
    driver := SyntheticWorkspaceInputSessionDriver(options)
    driver.Down("ralt")
    driver.Down("capslock")
    Yunit.Assert(driver.Actions[1] = "GenericAlt()", "unconfigured legacy side must use the family action")
  }

  T24_SnapshotCopiesCannotChangeTheSession() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("w")
    driver.Down("capslock")
    state := driver.Session.GetStateSnapshot()
    state["ignoredPreheldSuffixes"].Delete("w")
    state["sessionMode"] := "space"
    Yunit.Assert(!driver.Session.CanConsume("w", true, driver.Held) && driver.Session.GetStateSnapshot()["sessionMode"] = "", "published state must not let a caller remove internal preheld guards")
  }

  T25_DirectionKeysOutsideASessionAndPreheldSpacePass() {
    driver := SyntheticWorkspaceInputSessionDriver()
    for keyId in ["w", "a", "s", "d", "space"] {
      Yunit.Assert(!driver.Down(keyId) && !driver.Up(keyId), "managed suffixes without a Caps session must reach the app")
    }
    driver.Down("space")
    driver.Down("capslock")
    Yunit.Assert(!driver.Down("space", 10) && !driver.Up("space", 20), "Space held before Caps must stay unowned for its complete cycle")
    driver.Down("w", 30)
    driver.Tick(130)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(n)", "preheld Space must not lock out a later valid direction")
  }

  T26_InvalidModeFailsAndPortableSourceHasNoNativeInputCalls() {
    invalidModeError := 0
    try SyntheticWorkspaceCapsLockSession(Map("switchMode", "instant"))
    catch Error as caughtError
      invalidModeError := caughtError
    Yunit.Assert(IsObject(invalidModeError), "unknown switch modes must fail clearly")
    source := FileRead(A_ScriptDir "\..\plugins\SyntheticWorkspaces\CapsLockSession.ahk")
    Yunit.Assert(!RegExMatch(source, "i)\b(?:DllCall|GetKeyState|Hotkey|HotIf|InputHook|SetTimer|SendInput|SendEvent|A_TickCount|A_ThisHotkey)\b"), "portable input rules must not depend on native input or timers")
  }

  T27_ReleasedFirstSuffixDoesNotMergeWithTheNextGesture() {
    driver := SyntheticWorkspaceInputSessionDriver()
    driver.Down("capslock", 0)
    driver.Down("w", 10)
    driver.Up("w", 50)
    driver.Down("d", 60)
    driver.Tick(110)
    Yunit.Assert(!driver.Actions.Length, "the cancelled first gesture must not commit at its old deadline")
    driver.Tick(160)
    Yunit.Assert(driver.Actions.Length = 1 && driver.Actions[1] = "SwitchSyntheticWorkspace(e)", "non-overlapping W then D must select East, not North East")
  }

  T28_UnboundManagedSuffixesPassAndCancelTheTap() {
    for keyId in ["space", "w"] {
      driver := SyntheticWorkspaceInputSessionDriver(Map("overviewAction", "", "workspaceActions", Map()))
      driver.Down("capslock")
      Yunit.Assert(!driver.Down(keyId, 10) && !driver.Up(keyId, 20), "a suffix without an active binding must pass its complete cycle")
      driver.Up("capslock", 30)
      Yunit.Assert(!driver.Actions.Length, "an unbound non-modifier suffix must cancel the CapsLock tap")
    }
  }
}
