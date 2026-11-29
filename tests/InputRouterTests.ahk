#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\includes\InputRouter.ahk
#Include ..\plugins\SyntheticWorkspaces\CapsLockSession.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(InputRouterTests)
else
  Yunit.Use(YunitWindow).Test(InputRouterTests)

CreateInputRouterFixture(withCaps:=true) {
  actions := []
  session := withCaps ? SyntheticWorkspaceCapsLockSession(Map("tapAction", "tap", "overviewAction", "overview", "altAction", "alt", "ctrlAction", "ctrl")) : 0
  router := AKInputRouter((action) => actions.Push(action), session)
  return Map("router", router, "actions", actions)
}

class InputRouterTests {
  T01_NormalKeysPassAndNormalizationDoesNotDependOnLayout() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    Yunit.Assert(AKInputRouter.NormalizeKeyId("SC011") = "w" && AKInputRouter.NormalizeKeyId("LCONTROL") = "lctrl", "physical key aliases should use one canonical ID")
    Yunit.Assert(!router.ShouldConsume("w", true) && !router.ShouldConsume("space", true), "normal suffixes must pass with no owning session")
    router.ObservePassThrough("W", true)
    Yunit.Assert(router.IsKeyDown("SC011") && !router.ShouldConsume("w", false), "a passed key-down must have a passed key-up")
    router.ObservePassThrough("W", false)
    Yunit.Assert(!router.IsKeyDown("w") && router.GetHeldMask() = 0, "held state must clear after a normal release")
  }

  T02_CapsSessionConsumesCompleteCyclesAndDispatchesOnce() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    Yunit.Assert(router.HandleKey("capslock", true, 0, Map("capslock", true)), "CapsLock down should be owned")
    Yunit.Assert(router.HandleKey("w", true, 10, Map("capslock", true, "w", true)), "eligible direction down should be owned")
    router.Tick(109)
    Yunit.Assert(!fixture["actions"].Length, "a stable chord must wait the full 100 ms")
    router.Tick(110)
    router.HandleKey("w", true, 130, Map("capslock", true, "w", true))
    router.Tick(500)
    Yunit.Assert(fixture["actions"].Length = 1 && fixture["actions"][1] = "SwitchSyntheticWorkspace(n)", "held and repeated input must dispatch one switch")
    Yunit.Assert(router.HandleKey("w", false, 510, Map("capslock", true)) && router.HandleKey("capslock", false, 520, Map()), "owned key-up cycles must be consumed")
    Yunit.Assert(!router.HasReleaseGuards() && !router.IsSessionActive(), "normal completion must release every guard")
  }

  T03_PreheldDirectionsKeepTheirPassedReleaseAndCanRearm() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.HandleKey("capslock", true, 0, Map("capslock", true, "w", true))
    Yunit.Assert(!router.ShouldConsume("w", true) && !router.ShouldConsume("w", false), "preheld W must stay outside the CapsLock session")
    router.ObservePassThrough("w", false, 10)
    Yunit.Assert(router.ShouldConsume("w", true), "a fresh W after preheld release should be eligible")
    router.HandleKey("w", true, 20)
    router.Tick(120)
    Yunit.Assert(fixture["actions"].Length = 1, "a fresh direction must switch after the preheld key was released")
  }

  T04_CancelKeepsGuardsUntilPhysicalRelease() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.HandleKey("capslock", true, 0)
    router.HandleKey("w", true, 10)
    router.Cancel("focus-change")
    Yunit.Assert(!router.IsSessionActive() && router.HasReleaseGuards(), "logical cancellation must keep physical release guards")
    Yunit.Assert(router.ShouldConsume("w", false) && router.ShouldConsume("capslock", false), "canceled owned cycles still need consumed releases")
    router.HandleKey("w", false, 20)
    router.HandleKey("capslock", false, 30)
    router.Tick(200)
    Yunit.Assert(!router.HasReleaseGuards() && !fixture["actions"].Length, "canceled cycles must finish without any action")
  }

  T05_RecordingBlocksNewOwnershipButDoesNotDropExistingGuards() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.HandleKey("capslock", true, 0)
    router.HandleKey("w", true, 10)
    recordingToken := router.PushContext("hotkey-recording")
    Yunit.Assert(!router.IsSessionActive() && !router.ShouldConsume("d", true), "recording must cancel the workspace session and block new suffixes")
    Yunit.Assert(router.ShouldConsume("w", false), "recording must not lose the old owned W release")
    router.HandleKey("w", false, 20)
    router.HandleKey("capslock", false, 30)
    router.PopContext(recordingToken)
    Yunit.Assert(router.ShouldConsume("capslock", true), "workspace input should return after recording closes")
  }

  T06_MissedPrefixUpCancelsWithoutTapOrReleaseCommit() {
    actions := []
    session := SyntheticWorkspaceCapsLockSession(Map("switchMode", "on-release", "tapAction", "tap"))
    router := AKInputRouter((action) => actions.Push(action), session)
    router.HandleKey("capslock", true, 0)
    router.HandleKey("w", true, 10)
    router.RepairPhysicalState(Map(), 200)
    router.Tick(300)
    Yunit.Assert(!router.IsSessionActive() && !router.HasReleaseGuards() && !actions.Length, "repairing a missing CapsLock key-up must never dispatch a tap or release switch")
    router.HandleKey("capslock", true, 310)
    router.HandleKey("capslock", false, 320)
    Yunit.Assert(actions.Length = 1 && actions[1] = "tap", "the next complete key cycle should work normally")
  }

  T07_MissedDirectionUpRearmsWithoutLeavingSuppression() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.HandleKey("capslock", true, 0)
    router.HandleKey("w", true, 10)
    router.RepairPhysicalState(Map("capslock", true), 20)
    Yunit.Assert(!router.ShouldConsume("w", false) && !router.IsKeyDown("w"), "physical repair must remove stale W ownership")
    router.HandleKey("d", true, 30)
    router.Tick(130)
    Yunit.Assert(fixture["actions"].Length = 1 && fixture["actions"][1] = "SwitchSyntheticWorkspace(e)", "another direction should work during the same CapsLock hold")
  }

  T08_ContextPriorityAndLatestContextWin() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-space", [Map("key", "w", "action", "first")])
    router.PushContext("overview-window", [Map("key", "w", "action", "latest")])
    router.HandleKey("w", true, 0)
    router.HandleKey("w", false, 10)
    router.PushContext("workspace-system", [Map("key", "w", "action", "system")])
    router.PushContext("overview-settings", [Map("key", "w", "action", "settings")])
    router.HandleKey("w", true, 20)
    Yunit.Assert(fixture["actions"][1] = "latest" && fixture["actions"][2] = "system", "same-priority contexts use latest entry while workspace-system stays above overview")
  }

  T09_MostSpecificCompleteBindingWins() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-window", [Map("key", "d", "action", "single"), Map("requiredSuffixKeys", ["w", "d"], "action", "diagonal")])
    router.ObservePassThrough("w", true)
    router.HandleKey("d", true, 10)
    Yunit.Assert(fixture["actions"].Length = 1 && fixture["actions"][1] = "diagonal", "the more specific complete chord should beat a single key binding")
  }

  T10_StableBindingCommitsOnlyAfterItsDeadlineAndDoesNotRepeat() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-move", [Map("key", "d", "action", "move", "trigger", "stable-hold", "stableMs", 100)])
    router.HandleKey("d", true, 10)
    router.Tick(109)
    Yunit.Assert(!fixture["actions"].Length, "generic stable binding must wait its deadline")
    router.Tick(110)
    router.Tick(1000)
    Yunit.Assert(fixture["actions"].Length = 1, "stable generic binding should not repeat while held")
  }

  T11_ClosingContextCancelsTimerButKeepsItsKeyUpGuard() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    contextToken := router.PushContext("overview-move", [Map("key", "a", "action", "move", "trigger", "stable-hold")])
    router.HandleKey("a", true, 0)
    router.PopContext(contextToken)
    router.Tick(1000)
    Yunit.Assert(!fixture["actions"].Length && router.ShouldConsume("a", false), "context close should cancel the action but preserve the consumed release")
    router.HandleKey("a", false, 1001)
    Yunit.Assert(!router.HasReleaseGuards(), "the old context must release its final guard")
  }

  T12_ExplicitPassThroughStopsLowerContextSuppression() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-window", [Map("key", "w", "action", "move")])
    router.PushContext("overview-search", [Map("key", "w", "passThrough", true)])
    Yunit.Assert(!router.ShouldConsume("w", true), "search pass-through should prevent lower overview bindings from suppressing printable input")
    router.ObservePassThrough("w", true)
    Yunit.Assert(!fixture["actions"].Length && !router.ShouldConsume("w", false), "pass-through input must not run a lower action or own key-up")
  }

  T13_OpeningKeysMustReleaseBeforeOverviewNavigation() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.HandleKey("capslock", true, 0)
    router.HandleKey("space", true, 10)
    router.SetOverviewOpen(true, ["capslock", "space"])
    router.PushContext("overview-space", [Map("key", "w", "action", "navigate")])
    router.HandleKey("capslock", false, 20)
    Yunit.Assert(!router.ShouldConsume("w", true), "remaining opening Space must keep overview navigation blocked")
    router.HandleKey("space", false, 30)
    Yunit.Assert(router.ShouldConsume("w", true), "navigation may start after every opening key is released")
    router.HandleKey("w", true, 40)
    router.SetOverviewOpen(false)
    Yunit.Assert(router.ShouldConsume("w", false), "closing overview must preserve the final navigation release")
  }

  T14_DispatchFailureCleansLogicalStateAndKeepsGuardedRelease() {
    router := AKInputRouter((action) => InputRouterThrowDispatch(action))
    router.PushContext("overview-space", [Map("key", "w", "action", "broken")])
    dispatchError := 0
    try router.HandleKey("w", true, 0)
    catch Error as caughtError
      dispatchError := caughtError
    Yunit.Assert(IsObject(dispatchError) && router.GetActiveContext() = "" && router.ShouldConsume("w", false), "dispatch failure must close logical mode without losing the consumed key-up")
    router.HandleKey("w", false, 10)
    Yunit.Assert(!router.HasReleaseGuards(), "failed action release must still cleanly finish")
  }

  T15_ReleaseBindingSurvivesNormalPhysicalSamples() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-space", [Map("key", "space", "action", "choose", "trigger", "release")])
    router.HandleKey("space", true, 0)
    router.RepairPhysicalState(Map("space", true), 50)
    router.HandleKey("space", false, 100)
    Yunit.Assert(fixture["actions"].Length = 1 && fixture["actions"][1] = "choose", "normal physical sampling must not cancel an armed release action")
  }

  T16_SnapshotIsDetachedAndDisabledRouterRetainsOnlyOldGuards() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.HandleKey("capslock", true, 0)
    snapshot := router.GetMappingsSnapshot()
    snapshot["held"].Clear()
    Yunit.Assert(router.IsKeyDown("capslock"), "exposed snapshots must not mutate router state")
    router.SetEnabled(false)
    Yunit.Assert(!router.ShouldConsume("w", true) && router.ShouldConsume("capslock", false), "disabled router must own only its old consumed cycle")
    router.HandleKey("capslock", false, 10)
    router.SetEnabled(true)
    Yunit.Assert(router.ShouldConsume("capslock", true), "a clean router should resume ownership after enable")
  }

  T17_TimerUsesCurrentPhysicalStateBeforeRepairDebounceEnds() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.HandleKey("capslock", true, 0)
    router.HandleKey("w", true, 10)
    router.Tick(110, Map("capslock", true))
    Yunit.Assert(!fixture["actions"].Length, "a physically released suffix cannot commit while its key-up repair is still pending")
    genericFixture := CreateInputRouterFixture(false)
    genericRouter := genericFixture["router"]
    genericRouter.PushContext("overview-move", [Map("key", "d", "action", "move", "trigger", "stable-hold")])
    genericRouter.HandleKey("d", true, 0)
    genericRouter.Tick(100, Map())
    Yunit.Assert(!genericFixture["actions"].Length, "generic stable bindings must also check the current physical snapshot")
  }

  T18_PrefixReleaseCommitKeepsItsLastCompleteChord() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-move", [Map("prefixKey", "lalt", "key", "w", "action", "commit", "trigger", "release")])
    router.ObservePassThrough("lalt", true)
    router.HandleKey("w", true, 10)
    router.HandleKey("w", false, 20)
    router.RepairPhysicalState(Map("lalt", true), 30)
    Yunit.Assert(!fixture["actions"].Length && !router.ShouldConsume("lalt", false), "a passed prefix must wait and keep its native key-up")
    router.ObservePassThrough("lalt", false, 40)
    Yunit.Assert(fixture["actions"].Length = 1 && fixture["actions"][1] = "commit", "prefix release must commit the last complete chord even after suffix release")
  }

  T19_PrefixMustStartBeforeAnEligibleSuffix() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-move", [Map("prefixKey", "lalt", "requiredSuffixKeys", ["w", "d"], "action", "chord")])
    router.ObservePassThrough("w", true)
    router.ObservePassThrough("lalt", true)
    Yunit.Assert(!router.ShouldConsume("d", true), "a suffix held before the prefix must not complete the new chord")
    router.ObservePassThrough("w", false)
    router.ObservePassThrough("w", true)
    router.HandleKey("d", true, 10)
    Yunit.Assert(fixture["actions"].Length = 1, "fresh suffixes after the prefix may complete the chord")
  }

  T20_NewLogicalContextCancelsOldReleaseCommitWithoutDroppingItsGuard() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    router.PushContext("overview-space", [Map("key", "space", "action", "old-choice", "trigger", "release")])
    router.HandleKey("space", true, 0)
    router.PushContext("overview-search", [Map("key", "space", "passThrough", true)])
    Yunit.Assert(router.ShouldConsume("space", false), "context transition must preserve the old consumed cycle")
    router.HandleKey("space", false, 10)
    Yunit.Assert(!fixture["actions"].Length && !router.HasReleaseGuards(), "the old choice must not commit behind a newer logical context")
  }

  T21_PhysicalSamplesBeforeCallbacksDoNotDiscardFreshKeyDowns() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.RepairPhysicalState(Map("capslock", true), 0)
    Yunit.Assert(router.HandleKey("capslock", true, 1, Map("capslock", true)) && router.IsSessionActive(), "a sampled prefix still needs its first real key-down callback")
    router.RepairPhysicalState(Map("capslock", true, "w", true, "d", true), 10)
    Yunit.Assert(router.ShouldConsume("w", true) && router.ShouldConsume("d", true), "sampled suffixes after the prefix remain eligible for their first callbacks")
    router.HandleKey("w", true, 11, Map("capslock", true, "w", true, "d", true))
    router.HandleKey("d", true, 12, Map("capslock", true, "w", true, "d", true))
    router.Tick(112, Map("capslock", true, "w", true, "d", true))
    Yunit.Assert(fixture["actions"].Length = 1 && fixture["actions"][1] = "SwitchSyntheticWorkspace(ne)", "both queued direction callbacks must form one diagonal")
  }

  T22_PreheldPassSeedsStayOutsideNewOwnership() {
    fixture := CreateInputRouterFixture()
    router := fixture["router"]
    router.SetBlocked("backend-seed", true)
    router.ObservePassThrough("capslock", true)
    router.SetBlocked("backend-seed", false)
    Yunit.Assert(!router.ShouldConsume("capslock", true), "an already held passed CapsLock cannot start through auto-repeat after backend enable")
    router.ObservePassThrough("capslock", false)
    router.HandleKey("capslock", true, 10, Map("capslock", true, "w", true))
    Yunit.Assert(!router.ShouldConsume("w", true) && !router.ShouldConsume("w", false), "a suffix sampled before the CapsLock session stays pass-through")
    router.ObservePassThrough("w", false)
    Yunit.Assert(router.ShouldConsume("w", true), "a fresh suffix becomes eligible only after its passed release")
  }

  T23_NativeSelectedDownKeepsItsReleaseAfterContextCloses() {
    fixture := CreateInputRouterFixture(false)
    router := fixture["router"]
    contextToken := router.PushContext("overview-space", [Map("key", "w", "action", "old")])
    Yunit.Assert(router.ShouldConsume("w", true), "native predicate should select the old binding")
    router.PopContext(contextToken)
    Yunit.Assert(router.HandleKey("w", true, 0, Map("w", true), true), "already suppressed native down must stay consumed after context close")
    Yunit.Assert(router.ShouldConsume("w", false) && !fixture["actions"].Length, "native selected down needs a drain guard without running a stale action")
    router.PushContext("overview-window", [Map("key", "w", "action", "new", "repeat", true)])
    router.HandleKey("w", true, 10, Map("w", true), true)
    Yunit.Assert(!fixture["actions"].Length, "draining auto-repeat cannot run a new context action")
    router.HandleKey("w", false, 20, Map(), true)
    Yunit.Assert(!router.HasReleaseGuards(), "the native suppressed pair must finish cleanly")
    router.SetBlocked("recording", true)
    router.HandleKey("space", true, 30, Map("space", true), true)
    Yunit.Assert(router.ShouldConsume("space", false), "the same guard must survive a recording transition before callback")
    router.HandleKey("space", false, 40, Map(), true)
    Yunit.Assert(!router.HasReleaseGuards(), "recording must allow old native guards to drain")
    Yunit.Assert(AKInputRouter.NormalizeKeyId("vk14") = "capslock" && AKInputRouter.NormalizeKeyId("vk57") = "w" && AKInputRouter.NormalizeKeyId("vkA2") = "lctrl", "VK aliases must match scan-code and readable IDs")
  }
}

InputRouterThrowDispatch(action) {
  throw Error("simulated action failure: " action)
}
