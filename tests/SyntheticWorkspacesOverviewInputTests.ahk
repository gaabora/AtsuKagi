#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\OverviewInputBindings.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\InputBackend.ahk
#Include ..\includes\InputRouter.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesOverviewInputTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesOverviewInputTests)

class SyntheticWorkspacesOverviewInputTests {
  T01_DefaultsAddEAndQWithoutReplacingPrimaryKeys() {
    config := SyntheticWorkspaceOverviewInputBindings.Build()
    Yunit.Assert(config["settings"]["confirmKeys"][1] = "Enter" && config["settings"]["confirmKeys"][2] = "E", "Enter and E must share confirmation")
    Yunit.Assert(config["settings"]["backKeys"][1] = "Escape" && config["settings"]["backKeys"][2] = "Q", "Escape and Q must share back")
    Yunit.Assert(config["bindings"].Length = 20, "four navigation keys in four modifier modes and four command keys by default")
  }

  T02_EmptyExtrasKeepTheTwoPrimaryKeys() {
    config := SyntheticWorkspaceOverviewInputBindings.Build("", "")
    Yunit.Assert(config["bindings"].Length = 18, "empty extra keys must not remove the primary commands")
  }

  T03_ListsNormalizeAndRemoveDuplicates() {
    config := SyntheticWorkspaceOverviewInputBindings.Build("F, r, F, Return", "X, Esc, x")
    Yunit.Assert(config["settings"]["confirmKeys"].Length = 3 && config["settings"]["backKeys"].Length = 2, "lists must normalize aliases and duplicate entries")
    Yunit.Assert(SyntheticWorkspaceOverviewInputBindings.GetCode("f") = "KeyF", "letter codes must be physical frontend codes")
  }

  T04_ConflictingNavigationAndCommandKeysAreRejected() {
    for pair in [["w", "q"], ["e", "e"], ["escape", "q"], ["e", "enter"], ["CapsLock", "q"], ["^e", "q"]] {
      rejected := false
      try SyntheticWorkspaceOverviewInputBindings.Build(pair[1], pair[2])
      catch ValueError
        rejected := true
      Yunit.Assert(rejected, "conflicting or composite overview keys must fail clearly")
    }
  }

  T05_NamedKeysAndFunctionKeysAreSupported() {
    config := SyntheticWorkspaceOverviewInputBindings.Build("F2, 7, Home", "Backspace")
    Yunit.Assert(config["settings"]["ownedCodes"].Length = 10, "valid extra named keys must be included in the owned code hints")
    Yunit.Assert(SyntheticWorkspaceOverviewInputBindings.GetCode("pgdn") = "PageDown", "named frontend codes must be stable")
  }

  T06_NativeLettersUseScanCodesAndTrackConfiguredReleases() {
    router := AKInputRouter((action) => 0)
    backend := WindowsSyntheticWorkspaceInputBackend(router)
    try {
      backend.ConfigureContextKeys(["e", "q", "enter", "escape", "f2", "7"])
      Yunit.Assert(backend._keyNames["e"] = "sc012" && backend._keyNames["q"] = "sc010", "extra letters must not depend on the active keyboard layout")
      Yunit.Assert(backend._getObservedKeyId(0x45, 0x012) = "e", "the observer must use the same physical ID as the managed callback")
      backend.ConfigureContextKeys(["x"])
      Yunit.Assert(backend._keyNames.Has("e") && backend._keyNames.Has("x"), "reconfiguration must keep old key-up support until the backend closes")
    } finally backend.Close()
  }

  T07_OpeningAndClosingGuardsIncludeExtraKeys() {
    actions := []
    router := AKInputRouter((action) => actions.Push(action))
    router.ObservePassThrough("e", true)
    router.SetOverviewOpen(true)
    router.PushContext("overview-space", SyntheticWorkspaceOverviewInputBindings.Build()["bindings"])
    Yunit.Assert(!router.ShouldConsume("enter", true), "an opening key must block all navigation until release")
    router.ObservePassThrough("e", false)
    router.HandleKey("q", true, 10, Map())
    router.SetOverviewOpen(false)
    Yunit.Assert(actions.Length = 1 && actions[1] = "NavigateSyntheticWorkspaceOverview(back,q)" && router.ShouldConsume("q", false), "a consumed extra key must keep its key-up after close")
    router.HandleKey("q", false, 20, Map())
    Yunit.Assert(!router.HasReleaseGuards() && !router.ShouldConsume("q", true), "closed overview input must leave normal applications unblocked")
  }

  T08_TemporaryFocusLossAndSeedingKeepOverviewBindings() {
    actions := []
    router := AKInputRouter((action) => actions.Push(action))
    backend := WindowsSyntheticWorkspaceInputBackend(router)
    try {
      router.SetOverviewOpen(true)
      router.PushContext("overview-space", SyntheticWorkspaceOverviewInputBindings.Build()["bindings"])
      backend._seedExistingPhysicalKeys(Map("q", true))
      Yunit.Assert(router.GetActiveContext() = "overview-space" && router.GetMappingsSnapshot()["overviewOpen"], "native startup and resume seeding must keep the overview context")
      router.ObservePassThrough("q", false)
      backend._cancelTransientInput("input-blocked")
      backend._seedExistingPhysicalKeys(Map())
      router.HandleKey("e", true, 10, Map())
      router.HandleKey("e", false, 20, Map())
      Yunit.Assert(actions.Length = 1 && actions[1] = "NavigateSyntheticWorkspaceOverview(confirm,e)", "Alt-Tab or session-lock return must restore normal overview navigation")
    } finally backend.Close()
  }

  ; Each modifier mode of WASD reaches exactly one overview action. Ctrl or Win with W reaches none.
  T10_ModifiersChooseTheWasdMode() {
    actions := []
    router := AKInputRouter((action) => actions.Push(action))
    router.SetOverviewOpen(true)
    router.PushContext("overview-space", SyntheticWorkspaceOverviewInputBindings.Build()["bindings"])
    for row in [[[], "north"], [["lalt"], "space-north"], [["rshift"], "move-north"], [["lalt", "lshift"], "send-north"], [["lctrl"], ""], [["lalt", "lwin"], ""]] {
      actions.Length := 0
      for modifierKey in row[1]
        router.ObservePassThrough(modifierKey, true)
      router.HandleKey("w", true, 10, Map())
      router.HandleKey("w", false, 20, Map())
      for modifierKey in row[1]
        router.ObservePassThrough(modifierKey, false)
      expected := row[2] = "" ? 0 : 1
      Yunit.Assert(actions.Length = expected && (!expected || actions[1] = "NavigateSyntheticWorkspaceOverview(" row[2] ",w)"), "W with " row.Length " gave " (actions.Length ? actions[1] : "nothing"))
    }
  }

  T09_DrainedKeyGuardsRequestNativeBindingRefresh() {
    router := AKInputRouter((action) => 0)
    backend := WindowsSyntheticWorkspaceInputBackend(router)
    notifications := []
    backend.OnGuardsDrained := () => notifications.Push(true)
    try {
      router.SetOverviewOpen(true)
      router.PushContext("overview-space", SyntheticWorkspaceOverviewInputBindings.Build()["bindings"])
      router.HandleKey("e", true, 10, Map())
      backend._completePendingStop()
      router.SetOverviewOpen(false)
      router.HandleKey("e", false, 20, Map())
      backend._completePendingStop()
      backend._completePendingStop()
      Yunit.Assert(notifications.Length = 1, "native extra-key bindings must return once after the last consumed release")
      backend.ConfigureContextKeys(["e", "q"])
      Yunit.Assert(backend.GetBindingKeyId("sc012") = "e" && backend.GetBindingKeyId("vk51") = "q", "the app binder must recognize scan-code and virtual-key aliases")
    } finally backend.Close()
  }
}
