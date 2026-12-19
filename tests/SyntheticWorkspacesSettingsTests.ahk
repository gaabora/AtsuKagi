#Requires AutoHotkey v2.0
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\SettingsService.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspacePersistence.ahk
#Include ..\plugins\SyntheticWorkspaces\RuntimeWindowCache.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesSettingsTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesSettingsTests)

class SyntheticSettingsTestBackend {
  __New(state) {
    this.Text := jsongo.Stringify(state)
    this.Writes := []
    this.ReadCount := 0
    this.ReopenCount := 0
    this.WriteFails := false
    this.Closed := false
    this.Callback := 0
    this.OnWrite := 0
  }

  ReadText() {
    this.ReadCount += 1
    return this.Text
  }

  WriteAtomic(text) {
    if (IsObject(this.OnWrite))
      this.OnWrite.Call()
    if (this.WriteFails)
      throw Error("Private save error at C:\Private\workspace-state.json")
    this.Text := text
    this.Writes.Push(text)
  }

  Schedule(callback, delayMs) {
    this.Callback := callback
    this.DelayMs := delayMs
  }

  CancelScheduled() {
    this.Callback := 0
  }

  Close() {
    this.Closed := true
    this.CancelScheduled()
  }

  Reopen() {
    this.ReopenCount += 1
    this.Closed := false
  }
}

class SyntheticSettingsTestCodec extends SyntheticWorkspaceStateJsonCodec {
  __New() {
    this.FailStringify := false
  }

  Stringify(candidate) {
    if (this.FailStringify)
      throw Error("Private codec error at C:\Private\workspace-state.json")
    return super.Stringify(candidate)
  }
}

class SyntheticSettingsTestStore extends SyntheticWorkspaceStateStore {
  __New(backend, codec) {
    super.__New(backend, codec)
    this.AfterSave := 0
  }

  SaveNow(candidate, preservePendingOnFailure := false) {
    saved := super.SaveNow(candidate, preservePendingOnFailure)
    if (saved && IsObject(this.AfterSave)) {
      callback := this.AfterSave
      this.AfterSave := 0
      callback.Call()
    }
    return saved
  }
}

class SyntheticSettingsTestRuntime {
  __New(state) {
    this.Model := SyntheticWorkspaceStateSchema.ToModel(state)
    this.Cache := SyntheticWorkspaceRuntimeWindowCache()
    this.SwitchingEnabled := true
    this.ApplyingTransaction := false
    this.NotifyCount := 0
  }

  IsSwitchingEnabled() {
    return this.SwitchingEnabled
  }

  IsApplyingTransaction() {
    return this.ApplyingTransaction
  }

  _notifyStateChanged() {
    this.NotifyCount += 1
  }
}

class SyntheticSettingsFixture {
  __New(active := false) {
    state := CreateSyntheticSettingsTestState()
    this.Backend := SyntheticSettingsTestBackend(state)
    this.Codec := SyntheticSettingsTestCodec()
    this.Store := SyntheticSettingsTestStore(this.Backend, this.Codec)
    Yunit.Assert(this.Store.Load(), "the test state must load")
    this.Service := SyntheticWorkspaceSettingsService(this.Store)
    this.Persistence := 0
    this.Runtime := 0
    if (active) {
      this.Runtime := SyntheticSettingsTestRuntime(state)
      this.Persistence := SyntheticWorkspacePersistence(this.Store)
      this.Persistence.Attach(this.Runtime)
      this.Service.AttachPersistence(this.Persistence)
      snapshot := Map("hwnd", 101, "pid", 1001, "executableName", "Editor.exe", "windowClass", "EditorWindow", "classification", "managed", "classificationReason", "settings test", "visible", true)
      this.Record := this.Runtime.Cache.Upsert(snapshot, "workspace-1")
      this.Record.MatchedProfileId := "profile-editor"
      this.Record.IdentitySaveEligible := true
      this.Record.State.Desired["placement"] := Map("monitorKey", "monitor-a", "normalized", Map("left", 0.1, "top", 0.2, "width", 0.5, "height", 0.4))
    }
  }
}

CreateSyntheticSettingsTestState() {
  state := SyntheticWorkspaceStateSchema.CreateDefault()
  state["windowProfiles"].Push(Map("id", "profile-editor", "source", "user", "priority", 100, "identityConfirmed", true,
    "match", Map("executableName", "Editor.exe"), "workspaceId", "workspace-1", "placementsByMonitor", Map("monitor-a", Map("left", 0.1, "top", 0.2, "width", 0.5, "height", 0.4)), "preferredMonitorKey", "monitor-a", "visuals", Map("customTitle", "Project")))
  workspace := state["workspaces"][1]
  workspace["layoutsByMonitor"]["monitor-a"] := Map("templateId", "freeform", "gaps", Map("outer", 0.02, "inner", 0.01), "profileOrder", ["profile-editor"])
  workspace["focusHistory"] := ["profile-editor"]
  state["appVisualRules"].Push(Map("id", "editor-style", "priority", 10, "match", Map("executableName", "Editor.exe"), "visuals", Map("baseColor", "112233")))
  state["quickLaunchEntries"].Push(Map("id", "launch-editor", "displayName", "Editor", "executablePath", "C:\Apps\Editor.exe", "arguments", ["--project", "Example"]))
  state["controlCenter"] := Map("providers", ["quickLaunch"], "pins", [Map("type", "quickLaunch", "id", "launch-editor")])
  return SyntheticWorkspaceStateSchema.Validate(state)
}

SyntheticSettingsRequest(customName := "Work", customColor := "AABBCC", workspaceId := "workspace-1") {
  return Map("workspaceId", workspaceId, "customName", customName, "customColor", customColor)
}

AssertSyntheticSettingsEqual(first, second, message) {
  Yunit.Assert(jsongo.Stringify(first) = jsongo.Stringify(second), message)
}

ReenterSyntheticSettingsGeometrySave(fixture) {
  fixture.Record.State.Desired["placement"]["normalized"]["left"] := 0.75
  fixture.NestedSave := fixture.Persistence.Save(false)
}

ReenterSyntheticSettingsAfterSave(fixture) {
  fixture.Record.State.Desired["placement"]["normalized"]["left"] := 0.85
  fixture.NestedSave := fixture.Persistence.Save(false)
  fixture.NestedAppearance := fixture.Service.SaveAppearance(SyntheticSettingsRequest("Nested", "445566"))
  fixture.AfterNestedSave := fixture.Persistence.Save(false)
}

class SyntheticWorkspacesSettingsTests {
  ThumbnailModeAppliesToTheAppAndPreservesSavedVisuals() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Record.ExecutablePath := "C:\Apps\Editor.exe"
    sibling := {ExecutablePath: "c:\apps\editor.exe", AppUserModelId: "", Title: "Another file"}
    packaged := {ExecutablePath: sibling.ExecutablePath, AppUserModelId: "Editor.App"}
    otherApp := {ExecutablePath: "C:\Other\Editor.exe", AppUserModelId: ""}
    Yunit.Assert(fixture.Persistence.GetThumbnailMode(sibling) == "resize")
    Yunit.Assert(fixture.Persistence.SaveThumbnailMode(fixture.Record, "off"))
    Yunit.Assert(fixture.Persistence.GetThumbnailMode(sibling) == "off" && fixture.Persistence.GetThumbnailMode(packaged) == "off")
    Yunit.Assert(fixture.Persistence.GetThumbnailMode(otherApp) == "resize")
    Yunit.Assert(!fixture.Persistence.SaveThumbnailMode(sibling, "off") && fixture.Backend.Writes.Length = 1)
    Yunit.Assert(fixture.Persistence.SaveThumbnailMode(packaged, "slow"))
    restored := SyntheticWorkspacePersistence(fixture.Store)
    Yunit.Assert(restored.GetThumbnailMode(packaged) == "slow" && restored.GetThumbnailMode(sibling) == "off")
    savedState := fixture.Store.Current
    Yunit.Assert(savedState["appVisualRules"][1]["visuals"]["baseColor"] == "112233" && savedState["windowProfiles"][1]["visuals"]["customTitle"] == "Project")
    Yunit.Assert(savedState["quickLaunchEntries"].Length = 1 && savedState["controlCenter"]["pins"].Length = 1)
  }

  NewWindowNoticeRuleIsSavedForTheApp() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Record.ExecutablePath := "C:\Apps\Editor.exe"
    sibling := {ExecutablePath: "c:\apps\editor.exe", AppUserModelId: ""}
    otherApp := {ExecutablePath: "C:\Other\Editor.exe", AppUserModelId: ""}
    Yunit.Assert(!fixture.Persistence.IsNewWindowNoticeOff(sibling))
    Yunit.Assert(fixture.Persistence.SaveNewWindowNoticeOff(fixture.Record))
    Yunit.Assert(fixture.Persistence.IsNewWindowNoticeOff(sibling) && !fixture.Persistence.IsNewWindowNoticeOff(otherApp))
    Yunit.Assert(!fixture.Persistence.SaveNewWindowNoticeOff(sibling), "a second rule for the same app is not saved")
    restored := SyntheticWorkspacePersistence(fixture.Store)
    Yunit.Assert(restored.IsNewWindowNoticeOff(sibling), "the rule is read again after a restart")
    Yunit.Assert(fixture.Persistence.ClearNewWindowNoticeOff(sibling) && !fixture.Persistence.IsNewWindowNoticeOff(fixture.Record))
    Yunit.Assert(!SyntheticWorkspacePersistence(fixture.Store).IsNewWindowNoticeOff(sibling), "the notice is on again after a restart")
    Yunit.Assert(fixture.Persistence.SaveNewWindowNoticeOff(fixture.Record), "the rule can be set again")
    bad := fixture.Store.Current.Clone()
    rules := []
    for rule in fixture.Store.Current["appVisualRules"]
      rules.Push(rule.Clone())
    rules[rules.Length]["newWindowNotice"] := "on"
    bad["appVisualRules"] := rules
    rejected := false
    try SyntheticWorkspaceStateSchema.Validate(bad)
    catch Error
      rejected := true
    Yunit.Assert(rejected, "only off is a valid notice rule")
  }

  AppPinIsSavedForTheAppAndCanBeRemoved() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Record.ExecutablePath := "C:\Apps\Editor.exe"
    sibling := {ExecutablePath: "c:\apps\editor.exe", AppUserModelId: ""}
    workspaceId := fixture.Store.Current["slotMap"]["e"]
    Yunit.Assert(fixture.Persistence.GetAppPin(sibling) = "")
    Yunit.Assert(fixture.Persistence.SetAppPin(fixture.Record, workspaceId) && fixture.Persistence.GetAppPin(sibling) = workspaceId)
    Yunit.Assert(!fixture.Persistence.SetAppPin(sibling, workspaceId), "the same pin is not saved twice")
    Yunit.Assert(SyntheticWorkspacePersistence(fixture.Store).GetAppPin(sibling) = workspaceId, "the pin is read again after a restart")
    Yunit.Assert(fixture.Persistence.SetAppPin(sibling, "") && fixture.Persistence.GetAppPin(fixture.Record) = "")
    Yunit.Assert(SyntheticWorkspacePersistence(fixture.Store).GetAppPin(sibling) = "", "the removed pin stays removed")
  }

  FailedThumbnailModeSaveKeepsTheOldModeAndPendingGeometry() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Record.AppUserModelId := "Editor.App"
    fixture.Persistence.SaveThumbnailMode(fixture.Record, "off")
    Yunit.Assert(fixture.Persistence.Save(false) && fixture.Store.HasPendingSave)
    fixture.Backend.WriteFails := true
    caught := false
    try fixture.Persistence.SaveThumbnailMode(fixture.Record, "slow")
    catch Error as saveError
      caught := InStr(saveError.Message, "previous mode") && !InStr(saveError.Message, "C:\Private")
    Yunit.Assert(caught && fixture.Store.HasPendingSave && fixture.Persistence.GetThumbnailMode(fixture.Record) == "off")
    Yunit.Assert(fixture.Store.Current["appVisualRules"][2]["thumbnailMode"] == "off")
  }

  T01_OfflineSnapshotHasEightSafeRowsAndDoesNotWrite() {
    fixture := SyntheticSettingsFixture()
    snapshot := fixture.Service.GetSnapshot()
    Yunit.Assert(snapshot["canEdit"] && snapshot["error"] = "" && snapshot["workspaces"].Length = 8, "saved workspaces must be available before the engine starts")
    row := snapshot["workspaces"][1]
    Yunit.Assert(row["id"] = "workspace-1" && row["slot"] = "n" && row["badge"] = "⬆️" && row["directionLabel"] = "Top", "rows must use the saved ID and canonical slot metadata")
    Yunit.Assert(row["customName"] = "" && row["customColor"] = "" && row["defaultColor"] = "#49A84A" && row["color"] = row["defaultColor"], "empty custom fields must use the canonical defaults")
    Yunit.Assert(!InStr(jsongo.Stringify(snapshot), "C:\\Apps") && !fixture.Backend.Writes.Length && fixture.Backend.ReadCount = 1, "settings snapshots must not expose saved paths or reload or write state")
    fixture.Store.Close()
  }

  T02_DescriptorKeepsDocumentedDefaultsAndNineActions() {
    descriptor := SyntheticWorkspaceSettingsDescriptor.Describe()
    Yunit.Assert(descriptor["plugin"]["id"] = "SyntheticWorkspaces" && descriptor["config"].Length = 34 && descriptor["config"][4]["key"] = "InactiveWindowHandling" && descriptor["config"][5]["key"] = "DesktopTint" && descriptor["config"][5]["default"] = 0 && descriptor["actions"].Length = 9, "descriptor must keep the documented settings and public actions")
    defaults := Map()
    for setting in descriptor["config"] {
      defaults[setting["key"]] := setting["default"]
      if (setting["key"] = "OverviewTransitionMode")
        Yunit.Assert(setting["options"][2]["value"] = "zoom")
      if (setting["key"] = "OverviewFadeToBlackMs" || setting["key"] = "OverviewRevealDesktopMs") {
        limits := setting["validation"]
        Yunit.Assert(setting["type"] = "integer" && setting["control"] = "range" && limits["min"] = 0 && limits["max"] = 500 && limits["step"] = 10)
      }
    }
    Yunit.Assert(defaults["OverviewFadeToBlackMs"] = 150 && defaults["OverviewRevealDesktopMs"] = 150 && defaults["OverviewRevealSettleMs"] = 30 && defaults["OverviewTransitionMode"] = "zoom")
    Yunit.Assert(defaults["WorkspaceInputEnabled"] && defaults["WorkspaceSwitchMode"] = "while-held", "input settings must keep their defaults")
    Yunit.Assert(defaults["WorkspaceSwitchModifier"] = "capslock" && defaults["WorkspaceWindowBlocklist"] = "")
    Yunit.Assert(defaults["InactiveWindowHandling"] = "offscreen", "inactive windows must move outside the screen by default")
    Yunit.Assert(defaults["OverviewInSeparateProcess"] = false, "the separate overview process is off by default")
    Yunit.Assert(defaults["OverviewConfirmKeys"] = "e" && defaults["OverviewBackKeys"] = "q" && defaults["DimOtherMonitorsInOverview"] && !defaults["OverviewOnAllMonitors"], "overview settings must keep their defaults")
    Yunit.Assert(!defaults["UseOverviewV2"] && !defaults["OverviewTilingEnabled"] && !defaults["OverviewSnapEnabled"], "new overview, tiling and snapping must stay opt-in")
    Yunit.Assert(defaults["OverviewSnapThreshold"] = 8 && defaults["OverviewResizeGesture"] = "right", "use eight desktop pixels for enabled snapping and right-drag to resize")
    descriptor["config"][1]["default"] := false
    Yunit.Assert(SyntheticWorkspaceSettingsDescriptor.Describe()["config"][1]["default"], "descriptor callers must receive separate maps")
  }

  T03_OfflineSaveAndResetChangeOnlyTheSelectedAppearance() {
    fixture := SyntheticSettingsFixture()
    expected := fixture.Store.Current
    expected["workspaces"][1]["customName"] := "Work"
    expected["workspaces"][1]["customColor"] := "AABBCC"
    result := fixture.Service.SaveAppearance(SyntheticSettingsRequest("Work", "aabbcc"))
    Yunit.Assert(result["ok"], "offline appearance changes must save through the shared store")
    AssertSyntheticSettingsEqual(fixture.Store.Current, expected, "appearance must keep profiles, layouts, histories, slots, launches, and other workspaces")
    Yunit.Assert(fixture.Service.ResetAppearance("workspace-1")["ok"], "reset must use the same validated save path")
    AssertSyntheticSettingsEqual(fixture.Store.Current, CreateSyntheticSettingsTestState(), "reset must restore only the selected custom name and color")
    Yunit.Assert(fixture.Backend.ReadCount = 1, "saving must not reload the state file")
    fixture.Store.Close()
  }

  T03b_WallpaperSavesWithTheAppearanceAndCanBeDropped() {
    fixture := SyntheticSettingsFixture()
    request := SyntheticSettingsRequest("Work", "aabbcc")
    request["wallpaper"] := "C:\Pictures\desk.jpg"
    Yunit.Assert(fixture.Service.SaveAppearance(request)["ok"] && fixture.Store.Current["workspaces"][1]["wallpaper"] = "C:\Pictures\desk.jpg", "the picture saves with the name and color")
    Yunit.Assert(fixture.Service.SaveAppearance(SyntheticSettingsRequest("Work", "aabbcc"))["ok"] && fixture.Store.Current["workspaces"][1]["wallpaper"] = "C:\Pictures\desk.jpg", "a request without a picture keeps the picture")
    Yunit.Assert(fixture.Service.GetSnapshot()["workspaces"][1]["wallpaper"] = "C:\Pictures\desk.jpg", "the settings snapshot shows the picture")
    request["wallpaper"] := "desk.jpg"
    Yunit.Assert(!fixture.Service.SaveAppearance(request)["ok"] && fixture.Store.Current["workspaces"][1]["wallpaper"] = "C:\Pictures\desk.jpg", "a path that is not full does not save")
    request["wallpaper"] := ""
    Yunit.Assert(fixture.Service.SaveAppearance(request)["ok"] && !fixture.Store.Current["workspaces"][1].Has("wallpaper"), "an empty picture drops it")
    fixture.Store.Close()
  }

  T04_InvalidIdsNamesColorsAndExtraFieldsDoNotWrite() {
    fixture := SyntheticSettingsFixture()
    invalidRequests := [SyntheticSettingsRequest("Work", "12345"), SyntheticSettingsRequest("Work", "#AABBCC"), SyntheticSettingsRequest("Bad`nname"), SyntheticSettingsRequest({}, "AABBCC"), SyntheticSettingsRequest("Work", "AABBCC", "missing-workspace")]
    extra := SyntheticSettingsRequest()
    extra["slot"] := "e"
    invalidRequests.Push(extra)
    for request in invalidRequests
      Yunit.Assert(!fixture.Service.SaveAppearance(request)["ok"], "invalid or wider requests must be rejected")
    AssertSyntheticSettingsEqual(fixture.Store.Current, CreateSyntheticSettingsTestState(), "validation must leave all saved state unchanged")
    Yunit.Assert(!fixture.Backend.Writes.Length, "invalid requests must not reach the writer")
    fixture.Store.Close()
  }

  T05_InvalidLoadBlocksEditsWithoutWritingDefaults() {
    fixture := SyntheticSettingsFixture()
    fixture.Backend.Text := "{"
    Yunit.Assert(!fixture.Store.Load(), "invalid JSON must fail to load")
    snapshot := fixture.Service.GetSnapshot()
    Yunit.Assert(!snapshot["canEdit"] && snapshot["error"] != "" && !fixture.Service.ResetAppearance("workspace-1")["ok"], "load errors must make appearance read-only")
    Yunit.Assert(fixture.Backend.Text = "{" && !fixture.Backend.Writes.Length, "settings must not replace broken state with defaults")
    fixture.Store.Close()
  }

  T06_FailedOfflineWriteKeepsCommittedStateAndHidesPrivatePaths() {
    fixture := SyntheticSettingsFixture()
    fixture.Backend.WriteFails := true
    result := fixture.Service.SaveAppearance(SyntheticSettingsRequest())
    Yunit.Assert(!result["ok"] && !InStr(result["error"], "C:\") && !InStr(result["error"], "Private"), "write errors must use a safe message")
    AssertSyntheticSettingsEqual(fixture.Store.Current, CreateSyntheticSettingsTestState(), "failed writes must not change committed state")
    fixture.Store.Close()
  }

  T07_ActiveSaveKeepsLatestGeometryAndSurvivesTheNextSave() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Record.State.Desired["placement"]["normalized"]["left"] := 0.35
    Yunit.Assert(fixture.Persistence.Save(false) && fixture.Store.HasPendingSave, "the latest valid geometry must be queued")
    result := fixture.Service.SaveAppearance(SyntheticSettingsRequest())
    Yunit.Assert(result["ok"] && !fixture.Store.HasPendingSave, "appearance must write the latest complete candidate")
    Yunit.Assert(fixture.Store.Current["windowProfiles"][1]["placementsByMonitor"]["monitor-a"]["left"] = 0.35, "appearance must not replace pending geometry with older disk data")
    Yunit.Assert(fixture.Runtime.Model.GetWorkspace("workspace-1").CustomName = "Work" && fixture.Runtime.Model.GetRevision() = 1 && fixture.Runtime.NotifyCount = 1, "successful appearance changes must update the live model once")
    Yunit.Assert(fixture.Persistence.Save(true) && fixture.Store.Current["workspaces"][1]["customColor"] = "AABBCC", "a later persistence save must keep the new appearance")
    fixture.Store.Close()
  }

  T08_FailedActiveWriteKeepsPendingGeometryAndLiveAppearance() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Record.State.Desired["placement"]["normalized"]["left"] := 0.45
    fixture.Persistence.Save(false)
    fixture.Backend.WriteFails := true
    Yunit.Assert(!fixture.Service.SaveAppearance(SyntheticSettingsRequest())["ok"] && fixture.Store.HasPendingSave, "a failed appearance write must retain the pending valid candidate")
    Yunit.Assert(fixture.Runtime.Model.GetWorkspace("workspace-1").CustomName = "" && !fixture.Runtime.Model.GetRevision() && !fixture.Runtime.NotifyCount, "failed writes must not change the live appearance or publish a revision")
    fixture.Backend.WriteFails := false
    Yunit.Assert(fixture.Store.Flush(), "pending geometry must still be writable after recovery")
    Yunit.Assert(fixture.Store.Current["windowProfiles"][1]["placementsByMonitor"]["monitor-a"]["left"] = 0.45 && fixture.Store.Current["workspaces"][1]["customName"] = "", "recovery must save geometry without the rejected appearance")
    fixture.Store.Close()
  }

  T09_DisabledRuntimeDoesNotCapturePostFailureGeometry() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Runtime.SwitchingEnabled := false
    fixture.Record.State.Desired["placement"]["normalized"]["left"] := 0.95
    Yunit.Assert(fixture.Service.SaveAppearance(SyntheticSettingsRequest())["ok"], "appearance must remain editable while switching is disabled")
    Yunit.Assert(fixture.Store.Current["windowProfiles"][1]["placementsByMonitor"]["monitor-a"]["left"] = 0.1, "a disabled runtime must use committed logical state, not post-failure window state")
    fixture.Store.Close()
  }

  T10_TransactionRejectsAppearanceWithoutCancelingPendingSave() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Persistence.Save(false)
    fixture.Runtime.ApplyingTransaction := true
    result := fixture.Service.SaveAppearance(SyntheticSettingsRequest())
    Yunit.Assert(!result["ok"] && fixture.Store.HasPendingSave && !fixture.Backend.Writes.Length, "a transaction must block appearance writes without disturbing its pending state")
    fixture.Store.Close()
  }

  T11_ClosedStoreReopensWithoutReloadingOrStartingTheRuntime() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Runtime.SwitchingEnabled := false
    fixture.Store.Close()
    Yunit.Assert(fixture.Service.SaveAppearance(SyntheticSettingsRequest())["ok"], "settings must support an attached but stopped engine")
    Yunit.Assert(fixture.Backend.ReopenCount = 1 && fixture.Backend.ReadCount = 1 && !fixture.Runtime.SwitchingEnabled, "reopen must not reload state or start window services")
    fixture.Store.Close()
  }

  T12_QueuedCallbackCannotOverwriteAnImmediateSave() {
    fixture := SyntheticSettingsFixture()
    pending := fixture.Store.Current
    pending["workspaces"][1]["customName"] := "Old pending"
    fixture.Store.ScheduleSave(pending)
    fixture.Backend.OnWrite := () => fixture.Store._savePending()
    Yunit.Assert(fixture.Service.SaveAppearance(SyntheticSettingsRequest())["ok"], "an immediate save must remain safe while an old callback is queued")
    Yunit.Assert(fixture.Backend.Writes.Length = 1 && fixture.Store.Current["workspaces"][1]["customName"] = "Work", "an older callback must not overwrite the committed appearance")
    fixture.Store.Close()
  }

  T13_CodecFailureAlsoKeepsThePriorPendingCandidate() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Record.State.Desired["placement"]["normalized"]["left"] := 0.55
    fixture.Persistence.Save(false)
    fixture.Codec.FailStringify := true
    Yunit.Assert(!fixture.Service.SaveAppearance(SyntheticSettingsRequest())["ok"] && fixture.Store.HasPendingSave, "codec failures must preserve pending valid state too")
    fixture.Codec.FailStringify := false
    Yunit.Assert(fixture.Store.Flush() && fixture.Store.Current["windowProfiles"][1]["placementsByMonitor"]["monitor-a"]["left"] = 0.55, "a later flush must retain that geometry")
    fixture.Store.Close()
  }

  T14_SnapshotsReadLiveLogicalAppearanceWithoutSaving() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Runtime.Model.GetWorkspace("workspace-1").CustomName := "Live name"
    snapshot := fixture.Service.GetSnapshot()
    Yunit.Assert(snapshot["workspaces"][1]["label"] = "Live name" && !fixture.Backend.Writes.Length && fixture.Backend.ReadCount = 1, "snapshots must reflect the active logical model without writing or reloading")
    fixture.Store.Close()
  }

  T15_SettingsAndPersistenceMustShareOneStore() {
    fixture := SyntheticSettingsFixture()
    other := SyntheticSettingsFixture(true)
    rejected := false
    try fixture.Service.AttachPersistence(other.Persistence)
    catch ValueError
      rejected := true
    Yunit.Assert(rejected && fixture.Service.Store = fixture.Store, "a second state writer must not attach to the settings service")
    fixture.Store.Close()
    other.Store.Close()
  }

  T16_NestedGeometrySaveCannotQueueAnOldAppearance() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Backend.OnWrite := () => ReenterSyntheticSettingsGeometrySave(fixture)
    Yunit.Assert(fixture.Service.SaveAppearance(SyntheticSettingsRequest())["ok"], "the outer appearance save must complete")
    Yunit.Assert(!fixture.NestedSave && !fixture.Store.HasPendingSave && fixture.Backend.Writes.Length = 1, "a nested save must not queue a complete state with the old appearance")
    fixture.Backend.OnWrite := 0
    Yunit.Assert(fixture.Persistence.Save(false) && fixture.Store.Flush(), "a later normal save must still capture the current desired geometry")
    Yunit.Assert(fixture.Store.Current["workspaces"][1]["customName"] = "Work" && fixture.Store.Current["windowProfiles"][1]["placementsByMonitor"]["monitor-a"]["left"] = 0.75, "later geometry must not revert committed appearance")
    fixture.Store.Close()
  }

  T17_AppearanceGuardCoversTheGapAfterTheStoreReturns() {
    fixture := SyntheticSettingsFixture(true)
    fixture.Store.AfterSave := () => ReenterSyntheticSettingsAfterSave(fixture)
    Yunit.Assert(fixture.Service.SaveAppearance(SyntheticSettingsRequest())["ok"], "appearance publication must complete after the store returns")
    Yunit.Assert(!fixture.NestedSave && !fixture.NestedAppearance["ok"] && !fixture.AfterNestedSave, "nested saves must stay blocked until the outer appearance is published")
    Yunit.Assert(!fixture.Store.HasPendingSave && fixture.Backend.Writes.Length = 1 && !fixture.Persistence._savingSettings, "recursive rejection must not clear the outer guard or leave it set after completion")
    Yunit.Assert(fixture.Runtime.Model.GetWorkspace("workspace-1").CustomName = "Work" && fixture.Runtime.Model.GetRevision() = 1, "only the outer appearance may update the model")
    Yunit.Assert(fixture.Persistence.Save(false) && fixture.Store.Flush(), "normal saving must resume after appearance publication")
    Yunit.Assert(fixture.Store.Current["workspaces"][1]["customName"] = "Work" && fixture.Store.Current["windowProfiles"][1]["placementsByMonitor"]["monitor-a"]["left"] = 0.85, "later geometry must retain the published appearance")
    fixture.Store.Close()
  }
}
