#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\IniFile.ahk

class AKPlugin {
  __New(app) {
    this.App := app
    this.Config := Map()
  }
}

#Include ..\plugins\SyntheticWorkspaces.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesInputIntegrationTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesInputIntegrationTests)

class WorkspaceInputAppDouble {
  __New() {
    this.Config := Map("HOTKEYS", Map("CapsLock", "CustomTap()", "!CapsLock", "CustomAlt()", "^CapsLock", "CustomCtrl()"))
    this.InputRouter := 0
    this.Actions := []
    this.RebindCount := 0
    this.FullRebindCount := 0
    this.RefreshOnRebind := false
    this.Blocked := false
    this.Plugin := 0
  }

  RegisterInputRouter(router, owner, refresh) {
    this.InputRouter := router
    this.Owner := owner
    this.Refresh := refresh
    router.SetBlocked("hotkey-recording", this.Blocked)
  }

  UnregisterInputRouter(router) {
    if (this.InputRouter = router)
      this.InputRouter := 0
  }

  IsInputRoutingBlocked() {
    return this.Blocked
  }

  RebindAllHotkeys() {
    this.RebindCount += 1
    this.FullRebindCount += 1
    if (this.RefreshOnRebind && IsObject(this.InputRouter))
      this.Refresh.Call()
  }

  RefreshInputOwnedHotkeys() {
    this.RebindCount += 1
  }

  RunAction(actionText) {
    this.Actions.Push(actionText)
    if (RegExMatch(actionText, "^SwitchSyntheticWorkspace\((\w+)\)$", &slotMatch))
      this.Plugin.SwitchSyntheticWorkspace(slotMatch[1])
    if (RegExMatch(actionText, "^NavigateSyntheticWorkspaceOverview\((\w+),(\w+)\)$", &navigationMatch))
      this.Plugin._overviewRuntime.HandleInput(navigationMatch[1], navigationMatch[2])
    return true
  }

  CreateInputBackend(router, blockedCallback) {
    this.Backend := WorkspaceInputBackendDouble(router)
    return this.Backend
  }
}

class WorkspaceInputBackendDouble extends WindowsSyntheticWorkspaceInputBackend {
  __New(router) {
    super.__New(router)
    this.StartCount := 0
    this.StopCount := 0
    this.CloseCount := 0
    this.OnStopped := 0
    this.ThrowOnStop := false
  }

  Start() {
    this.StartCount += 1
    return true
  }

  Stop() {
    this.StopCount += 1
    if (this.ThrowOnStop)
      throw Error("simulated input stop failure")
    this._stopPending := this.HasReleaseGuards()
    if (!this._stopPending)
      this.OnStopped.Call()
    return true
  }

  Close() {
    this.CloseCount += 1
    return super.Close()
  }

  FinishPendingStop() {
    this._completePendingStop()
  }
}

class WorkspaceInputRuntimeDouble {
  __New() {
    this.LastWorkspaceId := ""
    this.StartCount := 0
    this.StopCount := 0
    this.RestoreCount := 0
  }

  Start() {
    this.StartCount += 1
  }

  Stop() {
    this.StopCount += 1
  }

  SwitchWorkspace(workspaceId) {
    this.LastWorkspaceId := workspaceId
    return true
  }

  PrepareForSuspend() {
    return true
  }

  ResumeAfterSuspend() {
    return true
  }

  RestoreAllWindows() {
    this.RestoreCount += 1
    return true
  }
}

class WorkspaceOverviewInputDouble {
  __New() {
    this.Actions := []
    this.InputSettings := Map()
    this.DimOtherMonitors := true
  }

  HandleInput(action, keyId:="") {
    this.Actions.Push(action)
    this.LastKeyId := keyId
    return true
  }
}

class WorkspaceOverviewForegroundDouble {
  Active := true

  IsForeground() {
    return this.Active
  }
}

class SyntheticWorkspacesInputIntegrationTests {
  Begin() {
    this.App := WorkspaceInputAppDouble()
    this.Runtime := WorkspaceInputRuntimeDouble()
    this.Service := SyntheticWorkspaceService(0, this.Runtime)
    this.Plugin := SyntheticWorkspaces(this.App, this.Service, this.App.CreateInputBackend.Bind(this.App))
    this.App.Plugin := this.Plugin
    this.Plugin._init()
    this.Plugin.OnPluginsReady()
    this.Router := this.App.InputRouter
  }

  End() {
    this.Plugin._shutdown()
  }

  T01_CapsDirectionReachesTheServiceThroughCentralDispatch() {
    this.Router.HandleKey("capslock", true, 0, Map())
    this.Router.HandleKey("w", true, 10, Map("capslock", true))
    this.Router.HandleKey("d", true, 20, Map("capslock", true, "w", true))
    this.Router.Tick(120)
    Yunit.Assert(this.App.Actions.Length = 1 && this.App.Actions[1] = "SwitchSyntheticWorkspace(ne)", "stable direction should use the central action callback once")
    Yunit.Assert(this.Runtime.LastWorkspaceId = this.Service.Model.GetWorkspaceIdForSlot("ne"), "service should receive the workspace mapped to the selected slot")
  }

  T02_ConfiguredTapAndSideSpecificLegacyActionsStayConfigured() {
    this.App.Config["HOTKEYS"]["<!CapsLock"] := "CustomLeftAlt()"
    this.App.Refresh.Call()
    this.Router.HandleKey("capslock", true, 0, Map())
    this.Router.HandleKey("capslock", false, 10, Map())
    this.Router.HandleKey("capslock", true, 20, Map("lalt", true))
    this.Router.HandleKey("capslock", false, 30, Map("lalt", true))
    Yunit.Assert(this.App.Actions[1] = "CustomTap()" && this.App.Actions[2] = "CustomLeftAlt()", "router should preserve configured tap and exact side action")
  }

  T03_OwnedBindingsSkipNativeBinderAndUnrelatedBindingsStayNative() {
    for hotkeyText in ["CapsLock", "!CapsLock", "^CapsLock", "<!CapsLock", "CapsLock & W", "CapsLock & D & W", "CapsLock & Space", "vk14", "CapsLock & sc011"]
      Yunit.Assert(this.App.Owner.Call(hotkeyText), "router should own " hotkeyText)
    for hotkeyText in ["+^CapsLock", "#CapsLock", "^W", "W", "CapsLock & Q", "CapsLock & W & S"]
      Yunit.Assert(!this.App.Owner.Call(hotkeyText), "native binder should retain " hotkeyText)
  }

  T04_DisablingWaitsForConsumedKeyUpsBeforeRestoringNativeBindings() {
    this.Router.HandleKey("capslock", true, 0, Map())
    this.Router.HandleKey("w", true, 1, Map("capslock", true))
    this.Plugin.Config["WorkspaceInputEnabled"] := false
    this.Plugin.OnConfigChanged("WorkspaceInputEnabled", false)
    Yunit.Assert(this.Router.HasReleaseGuards() && this.App.Owner.Call("CapsLock"), "logical disable should retain consumed key guards and binder ownership")
    this.Router.HandleKey("w", false, 2, Map("capslock", true))
    this.Router.HandleKey("capslock", false, 3, Map())
    this.App.Backend.FinishPendingStop()
    Yunit.Assert(!this.Router.HasReleaseGuards() && this.App.InputRouter = 0 && !this.App.Owner.Call("CapsLock"), "native bindings should return after the complete consumed cycles end")
    Yunit.Assert(!this.App.Actions.Length, "disable must not dispatch the cancelled CapsLock tap")
  }

  T05_OnReleaseSettingCommitsTheLastValidDirectionOnce() {
    this.Plugin.Config["WorkspaceSwitchMode"] := "on-release"
    this.Plugin.OnConfigChanged("WorkspaceSwitchMode", "on-release")
    this.Router.HandleKey("capslock", true, 0, Map())
    this.Router.HandleKey("s", true, 1, Map("capslock", true))
    this.Router.HandleKey("a", true, 2, Map("capslock", true, "s", true))
    this.Router.Tick(1000)
    Yunit.Assert(!this.App.Actions.Length, "on-release mode should not dispatch while held")
    this.Router.HandleKey("capslock", false, 1001, Map("s", true, "a", true))
    Yunit.Assert(this.App.Actions.Length = 1 && this.App.Actions[1] = "SwitchSyntheticWorkspace(sw)", "CapsLock release should commit the last valid direction")
  }

  T06_SuspendAndRecordingCancelLogicalInputWithReleaseGuards() {
    this.Router.HandleKey("capslock", true, 0, Map())
    this.Router.HandleKey("d", true, 1, Map("capslock", true))
    this.Plugin.BeforeAppSuspend()
    Yunit.Assert(this.Router.HasReleaseGuards() && !this.Router.IsSessionActive(), "suspend should clear logical session and keep physical release guards")
    this.Router.RepairPhysicalState(Map(), 200)
    this.Plugin.AfterAppResume()
    this.Router.SetBlocked("hotkey-recording", true)
    Yunit.Assert(!this.Router.ShouldConsume("capslock", true, Map()), "hotkey recording must block new workspace ownership")
    Yunit.Assert(!this.App.Actions.Length, "cancelled sessions must not dispatch actions")
  }

  T07_ActualIniSectionBindingsAreReadAndMissingLegacyIsNotInvented() {
    iniPath := A_Temp "\haribol-input-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount ".ini"
    FileAppend("[HOTKEYS]`nCapsLock=IniTap()`n", iniPath, "UTF-8")
    ini := IniFile(iniPath)
    ini.__pIniFile_Settings["SAVE_AUTOMATICALLY"] := false
    ini.HOTKEYS := Map("CapsLock", "IniTap()", "CapsLock & D & W", "CustomDiagonal()")
    options := SyntheticWorkspaceInputBindings.Build(ini.HOTKEYS)
    Yunit.Assert(options["tapAction"] = "IniTap()" && options["workspaceActions"]["ne"] = "CustomDiagonal()", "actual IniFile sections must keep configured actions")
    Yunit.Assert(options["altAction"] = "" && options["ctrlAction"] = "", "absent exact legacy bindings should not be silently created")
  }

  T08_CoreBinderAndRecordingHooksUseTheAppOwnedRouter() {
    appSource := ReadRepoFile("includes\AKApp.ahk")
    guiSource := ReadRepoFile("includes\AKGui.ahk")
    AssertSourceContainsAll(appSource, ["RegisterInputRouter(router", 'bindingOwner.Call(hotkeyDefinition["original"])', "this._turnOffHotkey(hotkeyText)", "IsHotkeyOwnedByInputRouter(KeyCombination)", "_refreshRoutedInputBindings()", 'SetBlocked("hotkey-recording"'], "app input ownership contract")
    AssertSourceContainsAll(guiSource, ["this.App.SetInputRecording(true)", "this.App.SetInputRecording(false)"], "recording transition contract")
  }

  T09_FailedBackendConstructionReturnsOwnershipToTheNativeBinder() {
    this.Plugin._shutdown()
    this.Plugin := SyntheticWorkspaces(this.App, this.Service, (router, blockedCallback) => FailWorkspaceInputBackendConstruction())
    this.Plugin._init()
    startError := 0
    try this.Plugin.OnPluginsReady()
    catch Error as caughtError
      startError := caughtError
    Yunit.Assert(IsObject(startError) && this.App.InputRouter = 0 && !this.App.Owner.Call("CapsLock"), "failed backend creation must not leave CapsLock owned without callbacks")
  }

  T10_InputStopFailureStillRunsEmergencyWindowRecovery() {
    this.App.Backend.ThrowOnStop := true
    stopError := 0
    try this.Plugin.RestoreAllSyntheticWorkspaceWindows()
    catch Error as caughtError
      stopError := caughtError
    Yunit.Assert(IsObject(stopError) && this.Runtime.RestoreCount = 1, "input cleanup failure must not skip emergency window recovery")
  }

  T11_ExtraOverviewKeysDispatchOnlyWhileOpenAndKeepPrimaryKeys() {
    overview := WorkspaceOverviewInputDouble()
    this.Plugin._overviewRuntime := overview
    Yunit.Assert(!this.Router.ShouldConsume("e", true), "E must pass through outside the overview")
    this.Plugin._setOverviewInputOpen(true)
    Yunit.Assert(this.App.Owner.Call("e") && !this.App.Owner.Call("^q") && this.App.Owner.Call("*W"), "overview must claim bare keys, not app shortcuts with modifiers")
    for keyId in ["e", "q", "enter", "escape"] {
      this.Router.HandleKey(keyId, true, 10, Map())
      this.Router.HandleKey(keyId, true, 11, Map(keyId, true))
      this.Router.HandleKey(keyId, false, 12, Map())
    }
    Yunit.Assert(overview.Actions.Length = 4 && overview.Actions[1] = "confirm" && overview.Actions[2] = "back", "default E/Q must confirm/back once and keep Enter/Escape")
    Yunit.Assert(this.App.Actions.Length = 4 && this.App.Actions[1] = "NavigateSyntheticWorkspaceOverview(confirm,e)" && overview.LastKeyId = "escape", "overview selection must preserve its action key through the central dispatcher")
    this.Plugin._setOverviewInputOpen(false)
    Yunit.Assert(!this.Router.ShouldConsume("q", true) && this.Router.GetActiveContext() = "", "closing must remove local overview ownership")
    Yunit.Assert(!this.App.Owner.Call("e") && !this.App.Owner.Call("q"), "closed overview keys must return to the native app binder")
  }

  T12_ConfiguredOverviewKeysReplaceOnlyExtras() {
    overview := WorkspaceOverviewInputDouble()
    this.Plugin._overviewRuntime := overview
    this.Plugin.Config["OverviewConfirmKeys"] := "f, r"
    this.Plugin.Config["OverviewBackKeys"] := "x"
    this.Plugin._setOverviewInputOpen(true)
    Yunit.Assert(!this.Router.ShouldConsume("e", true) && !this.Router.ShouldConsume("q", true), "changed extra keys must not keep the old E/Q actions")
    for keyId in ["f", "r", "x", "enter", "escape"] {
      this.Router.HandleKey(keyId, true, 10, Map())
      this.Router.HandleKey(keyId, false, 11, Map())
    }
    Yunit.Assert(overview.Actions.Length = 5 && overview.Actions[3] = "back", "configured extra keys and primary keys must share the same handler")
    this.Plugin.Config["OverviewConfirmKeys"] := ""
    this.Plugin.Config["OverviewBackKeys"] := ""
    this.Plugin.OnConfigChanged("OverviewConfirmKeys", "")
    Yunit.Assert(!this.Router.ShouldConsume("f", true) && this.Router.ShouldConsume("enter", true), "empty extra settings must keep Enter/Escape only")
  }

  T26_OverviewMonitorSettingDoesNotRebindInput() {
    overview := WorkspaceOverviewInputDouble()
    this.Plugin._overviewRuntime := overview
    rebindCount := this.App.RebindCount
    this.Plugin.Config["OverviewOnAllMonitors"] := "true"
    this.Plugin.OnConfigChanged("OverviewOnAllMonitors", "true")
    Yunit.Assert(overview.ShowOnAllMonitors && this.App.RebindCount = rebindCount)
    this.Plugin.Config["OverviewOnAllMonitors"] := false
    this.Plugin.OnConfigChanged("OverviewOnAllMonitors", false)
    Yunit.Assert(!overview.ShowOnAllMonitors && this.App.RebindCount = rebindCount)
  }

  T27_V2TransitionSettingsApplyWithoutInputChanges() {
    host := {}
    this.Plugin._overviewHost := host
    this.Plugin._useOverviewV2 := true
    rebindCount := this.App.RebindCount
    this.Plugin._configureOverviewTransition()
    Yunit.Assert(host.FadeToBlackMs = 150 && host.RevealDesktopMs = 150 && host.RevealSettleMs = 30)
    this.Plugin.Config["OverviewRevealSettleMs"] := 80
    this.Plugin.OnConfigChanged("OverviewRevealSettleMs", 80)
    Yunit.Assert(host.RevealSettleMs = 80)
    for sample in [["160", 160], ["154.5", 150], ["155", 160], ["-7", 0], ["503", 500], ["invalid", 150]] {
      this.Plugin.Config["OverviewFadeToBlackMs"] := sample[1]
      this.Plugin.OnConfigChanged("OverviewFadeToBlackMs", sample[1])
      Yunit.Assert(host.FadeToBlackMs = sample[2] && host.RevealDesktopMs = 150)
    }
    this.Plugin.Config["OverviewRevealDesktopMs"] := 0
    this.Plugin.OnConfigChanged("OverviewRevealDesktopMs", 0)
    Yunit.Assert(host.FadeToBlackMs = 150 && host.RevealDesktopMs = 0)
    this.Plugin._useOverviewV2 := false
    this.Plugin.Config["OverviewRevealDesktopMs"] := 70
    this.Plugin.OnConfigChanged("OverviewRevealDesktopMs", 70)
    Yunit.Assert(host.RevealDesktopMs = 0 && this.App.RebindCount = rebindCount)
  }

  T13_OverviewCloseKeepsConsumedExtraKeyUpGuard() {
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    this.Plugin._setOverviewInputOpen(true)
    this.Router.HandleKey("e", true, 10, Map())
    this.Plugin._setOverviewInputOpen(false)
    Yunit.Assert(this.Router.ShouldConsume("e", false) && !this.Router.ShouldConsume("q", true), "close must keep only an already consumed key-up")
    this.Router.HandleKey("e", false, 20, Map())
    Yunit.Assert(!this.Router.HasReleaseGuards(), "extra key release must clear the guard")
  }

  T14_OverviewNavigationStillWorksWithCapsInputDisabled() {
    overview := WorkspaceOverviewInputDouble()
    this.Plugin._overviewRuntime := overview
    this.Plugin.Config["WorkspaceInputEnabled"] := false
    this.Plugin.OnConfigChanged("WorkspaceInputEnabled", false)
    this.Plugin._setOverviewInputOpen(true)
    this.Router := this.App.InputRouter
    this.Router.HandleKey("e", true, 10, Map())
    this.Router.HandleKey("e", false, 11, Map())
    Yunit.Assert(overview.Actions.Length = 1 && overview.Actions[1] = "confirm", "manual overview input must not depend on the CapsLock shortcut setting")
    Yunit.Assert(!this.Router.ShouldConsume("capslock", true), "CapsLock must retain native behavior when its workspace mode is off")
  }

  T15_BackgroundOverviewPassesTypingButKeepsTheCapsToggle() {
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    this.Plugin._overviewHost := WorkspaceOverviewForegroundDouble()
    this.Plugin._setOverviewInputOpen(true)
    this.Plugin._overviewHost.Active := false
    Yunit.Assert(!this.Router.ShouldConsume("e", true) && !this.Router.ShouldConsume("w", true), "a background overview must not consume normal application typing")
    this.Router.HandleKey("capslock", true, 10, Map())
    this.Router.HandleKey("space", true, 20, Map("capslock", true))
    Yunit.Assert(this.App.Actions.Length = 1 && this.App.Actions[1] = "ToggleSyntheticWorkspaceOverview()", "the global CapsLock toggle must remain available outside overview focus")
    this.Router.HandleKey("space", false, 30, Map("capslock", true))
    this.Router.HandleKey("capslock", false, 40, Map())
    this.Plugin._overviewHost.Active := true
    Yunit.Assert(this.Router.ShouldConsume("e", true), "returning to the overview must restore its context without reopening")
  }

  T16_CapsTapDoesNotRebindNativeHotkeys() {
    initialRebindCount := this.App.RebindCount
    for tapIndex in [0, 100] {
      this.Router.HandleKey("capslock", true, tapIndex, Map())
      this.App.Backend._completePendingStop()
      this.Router.HandleKey("capslock", false, tapIndex + 10, Map())
      this.App.Backend._completePendingStop()
    }
    Yunit.Assert(this.App.Actions.Length = 2 && this.App.Actions[1] = "CustomTap()", "each CapsLock tap must keep its configured action")
    Yunit.Assert(this.App.RebindCount = initialRebindCount, "ordinary CapsLock release must not rebind any native hotkeys")
  }

  T17_RearmedCapsChordsDoNotRebindNativeHotkeys() {
    initialRebindCount := this.App.RebindCount
    this.Router.HandleKey("capslock", true, 0, Map())
    this.App.Backend._completePendingStop()
    this.Router.HandleKey("w", true, 10, Map("capslock", true))
    this.Router.Tick(110)
    this.Router.HandleKey("w", false, 120, Map("capslock", true))
    this.App.Backend._completePendingStop()
    this.Router.HandleKey("d", true, 130, Map("capslock", true))
    this.Router.Tick(230)
    this.Router.HandleKey("d", false, 240, Map("capslock", true))
    this.Router.HandleKey("capslock", false, 250, Map())
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.Actions.Length = 2 && this.App.Actions[1] = "SwitchSyntheticWorkspace(n)" && this.App.Actions[2] = "SwitchSyntheticWorkspace(e)", "one CapsLock hold must keep both direction gestures")
    Yunit.Assert(this.App.RebindCount = initialRebindCount, "direction releases must not rebind native hotkeys")
  }

  T18_OverviewCloseRestoresGuardedNativeBindingOnce() {
    this.App.Config["HOTKEYS"]["e"] := "NativeE()"
    this.App.RefreshOnRebind := true
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    this.Plugin._setOverviewInputOpen(true)
    this.Router.HandleKey("e", true, 10, Map())
    this.App.Backend._completePendingStop()
    this.Plugin._setOverviewInputOpen(false)
    initialRebindCount := this.App.RebindCount
    Yunit.Assert(this.App.Owner.Call("e") && this.Plugin._nativeBindingRestorePending, "a held old overview key must keep native binding restoration pending")
    this.Router.HandleKey("e", false, 20, Map())
    this.App.Backend._completePendingStop()
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.RebindCount = initialRebindCount + 1 && !this.App.Owner.Call("e"), "release must restore a configured native binding exactly once")
    Yunit.Assert(!this.Plugin._nativeBindingRestorePending, "the deferred restore must clear before rebind")
  }

  T19_ChangedOverviewKeysKeepOldAliasesUntilRelease() {
    this.App.Config["HOTKEYS"]["sc012"] := "NativeScanE()"
    this.App.Config["HOTKEYS"]["vk45"] := "NativeVirtualE()"
    this.App.RefreshOnRebind := true
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    this.Plugin._setOverviewInputOpen(true)
    this.Router.HandleKey("e", true, 10, Map())
    this.App.Backend._completePendingStop()
    this.Plugin.Config["OverviewConfirmKeys"] := "f"
    this.Plugin.OnConfigChanged("OverviewConfirmKeys", "f")
    this.App.Refresh.Call()
    this.App.Refresh.Call()
    initialRebindCount := this.App.RebindCount
    Yunit.Assert(this.Plugin._nativeBindingRestorePending && this.App.Owner.Call("sc012") && this.App.Owner.Call("vk45"), "old key aliases must remain guarded across repeated configuration")
    this.Router.HandleKey("e", false, 20, Map())
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.RebindCount = initialRebindCount + 1, "changed extra keys must restore their old native bindings once")
    Yunit.Assert(!this.App.Owner.Call("sc012") && !this.App.Owner.Call("vk45") && this.App.Owner.Call("f"), "old aliases must return while the new overview key stays owned")
  }

  T20_GuardReleaseWithoutNativeBindingDoesNotRebind() {
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    this.Plugin._setOverviewInputOpen(true)
    this.Router.HandleKey("e", true, 10, Map())
    this.App.Backend._completePendingStop()
    this.Plugin._setOverviewInputOpen(false)
    initialRebindCount := this.App.RebindCount
    this.Router.HandleKey("e", false, 20, Map())
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.RebindCount = initialRebindCount && !this.Plugin._nativeBindingRestorePending, "there is no native E binding to restore in this config")
  }

  T21_DisableUsesOnlyTheBackendStopRefreshAfterRelease() {
    this.Router.HandleKey("capslock", true, 0, Map())
    this.App.Backend._completePendingStop()
    this.Plugin.Config["WorkspaceInputEnabled"] := false
    this.Plugin.OnConfigChanged("WorkspaceInputEnabled", false)
    initialRebindCount := this.App.RebindCount
    Yunit.Assert(this.Plugin._nativeBindingRestorePending, "disabled CapsLock bindings must wait for the consumed key-up")
    this.Router.HandleKey("capslock", false, 10, Map())
    this.App.Backend._completePendingStop()
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.RebindCount = initialRebindCount + 1 && this.App.InputRouter = 0, "backend stop must restore native bindings without a second guards-drained refresh")
    Yunit.Assert(!this.Plugin._nativeBindingRestorePending, "backend stop must clear any deferred binding restore")
  }

  T22_ActiveOverviewKeyReleaseDoesNotRebind() {
    this.App.Config["HOTKEYS"]["e"] := "NativeE()"
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    this.Plugin._setOverviewInputOpen(true)
    initialRebindCount := this.App.RebindCount
    this.Router.HandleKey("e", true, 10, Map())
    this.App.Backend._completePendingStop()
    this.Router.HandleKey("e", false, 20, Map())
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.RebindCount = initialRebindCount && this.App.Owner.Call("e"), "a key still owned by the open overview must not trigger native rebinding")
  }

  T23_DisableKeepsAnAcceptedNativeCapsCycleOwned() {
    this.App.Backend._pendingNativeDowns["capslock"] := true
    this.App.Backend._completePendingStop()
    this.Plugin.Config["WorkspaceInputEnabled"] := false
    this.Plugin.OnConfigChanged("WorkspaceInputEnabled", false)
    initialRebindCount := this.App.RebindCount
    Yunit.Assert(!this.Router.HasReleaseGuards() && this.App.Backend.HasReleaseGuards(), "native acceptance must remain visible before the logical down callback")
    Yunit.Assert(this.App.Owner.Call("CapsLock") && this.Plugin._nativeBindingRestorePending, "disable must not return an accepted native cycle to the app binder early")
    this.App.Backend._pendingNativeDowns.Delete("capslock")
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.RebindCount = initialRebindCount + 1 && this.App.InputRouter = 0 && !this.App.Owner.Call("CapsLock"), "the backend stop refresh returns native CapsLock only after its cycle drains")
    Yunit.Assert(!this.App.Actions.Length)
  }

  T24_OverviewCloseKeepsAnAcceptedNativeExtraKeyOwned() {
    this.App.Config["HOTKEYS"]["sc012"] := "NativeE()"
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    this.Plugin._setOverviewInputOpen(true)
    this.App.Backend._pendingNativeDowns["e"] := true
    this.App.Backend._completePendingStop()
    this.Plugin._setOverviewInputOpen(false)
    initialRebindCount := this.App.RebindCount
    Yunit.Assert(!this.Router.HasReleaseGuards() && this.App.Owner.Call("sc012"), "closing must keep the native-accepted E cycle even before its logical callback")
    Yunit.Assert(this.Plugin._nativeBindingRestorePending)
    this.App.Backend._pendingNativeDowns.Delete("e")
    this.App.Backend._completePendingStop()
    Yunit.Assert(this.App.RebindCount = initialRebindCount + 1 && !this.App.Owner.Call("sc012"), "the exact native extra-key binding returns after native guards drain")
    Yunit.Assert(!this.App.Actions.Length)
  }

  T25_OverviewOpenAndCloseKeepTheCapsSessionAndUnrelatedBindings() {
    this.Plugin._overviewRuntime := WorkspaceOverviewInputDouble()
    startCount := this.App.Backend.StartCount
    fullRebindCount := this.App.FullRebindCount
    this.Plugin._setOverviewInputOpen(true)
    this.Plugin._setOverviewInputOpen(false)
    Yunit.Assert(this.App.FullRebindCount = fullRebindCount, "overview transitions must not rebind all app hotkeys or refresh settings")
    Yunit.Assert(this.App.Backend.StartCount = startCount, "overview transitions must not restart the configured CapsLock backend")
    Yunit.Assert(this.Router.ShouldConsume("capslock", true) && !this.App.Owner.Call("e"), "CapsLock must stay configured while ordinary overview keys return")
  }

  OverviewLeavesModifiedAppShortcutsAndKeepsGuardedKeyUps() {
    overview := WorkspaceOverviewInputDouble()
    this.Plugin._overviewRuntime := overview
    this.Plugin._setOverviewInputOpen(true)
    for hotkeyText in ["^#!Esc", "#Enter", "#Esc", ">!Enter", "^q", "+w", "F20 & Enter"]
      Yunit.Assert(!this.App.Owner.Call(hotkeyText), "overview must not unregister " hotkeyText)
    for modifierKey in ["lwin", "ralt", "lctrl", "rshift"]
      Yunit.Assert(!this.Router.ShouldConsume("enter", true, Map(modifierKey, true)), "modified Enter must pass through the native predicate")
    this.Router.ObservePassThrough("enter", true, 10, Map("lwin", true, "enter", true))
    this.Router.ObservePassThrough("enter", false, 11)
    Yunit.Assert(!overview.Actions.Length, "an observed native shortcut must not also confirm the overview")
    Yunit.Assert(this.Router.HandleKey("enter", true, 20, Map()) && this.Router.ShouldConsume("enter", false, Map("lwin", true)))
    Yunit.Assert(!this.App.Owner.Call("#Enter") && this.Router.HandleKey("enter", false, 21, Map("lwin", true)))
    Yunit.Assert(overview.Actions.Length = 1 && !this.Router.HasReleaseGuards())
  }

  WorkspaceModifierSettingUsesOnlyTargetedRefresh() {
    fullRebindCount := this.App.FullRebindCount
    refreshCount := this.App.RebindCount
    this.Plugin.Config["WorkspaceSwitchModifier"] := "alt-shift"
    this.Plugin.OnConfigChanged("WorkspaceSwitchModifier", "alt-shift")
    Yunit.Assert(this.App.FullRebindCount = fullRebindCount && this.App.RebindCount = refreshCount + 1)
  }
}

FailWorkspaceInputBackendConstruction() {
  throw Error("simulated input backend creation failure")
}
