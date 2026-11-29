#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\OverviewRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceStateSchema.ahk
#Include ..\plugins\SyntheticWorkspaces\RuntimeWindowCache.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesOverviewTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesOverviewTests)

class SyntheticOverviewRuntimeDouble {
  __New() {
    this.Model := SyntheticWorkspaceStateSchema.ToModel(SyntheticWorkspaceStateSchema.CreateDefault())
    this.Cache := SyntheticWorkspaceRuntimeWindowCache()
    this.OnChanged := 0
    this.Monitors := [Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workRight", 1000, "workBottom", 800, "primary", true),
      Map("key", "monitor-b", "workLeft", 1000, "workTop", 0, "workRight", 1800, "workBottom", 600, "primary", false)]
    this.SwitchCount := 0
    this.FocusCount := 0
    this.MoveCount := 0
    this.RestoreCount := 0
    this.RestoredId := ""
    this.Busy := false
    this.RestoreFails := false
    this.FocusFails := false
    this.RefreshCount := 0
    this.RemoveOnRefresh := 0
    this.AddWindow(1001, "workspace-1", "Editor")
    this.AddWindow(1002, "workspace-3", "Browser")
    this.ForegroundId := this.Cache.GetByHwnd(1001).RuntimeRecordId
    this.Model.GetWorkspace("workspace-1").FocusHistory := [this.ForegroundId]
    this.Model.GetWorkspace("workspace-3").FocusHistory := [this.Cache.GetByHwnd(1002).RuntimeRecordId]
  }

  AddWindow(windowHwnd, workspaceId, title, classification:="managed") {
    return this.Cache.Upsert(Map("hwnd", windowHwnd, "pid", windowHwnd + 1000, "ownerHwnd", 0, "rootOwnerHwnd", windowHwnd,
      "classification", classification, "classificationReason", "Test window", "title", title, "executableName", title ".exe",
      "geometry", Map("left", 100, "top", 80, "width", 400, "height", 300), "visible", true), workspaceId)
  }

  IsApplyingTransaction() {
    return this.Busy
  }

  Refresh() {
    this.RefreshCount += 1
    if (this.RemoveOnRefresh) {
      this.Cache.RemoveByHwnd(this.RemoveOnRefresh)
      this.RemoveOnRefresh := 0
    }
    return this.Cache.Count()
  }

  GetMonitors() {
    return this.Monitors
  }

  CaptureOverviewFocus() {
    return this.ForegroundId
  }

  RestoreOverviewFocus(runtimeId) {
    this.RestoreCount += 1
    this.RestoredId := runtimeId
    if (this.RestoreFails)
      throw Error("Test focus restore failed")
    return true
  }

  SwitchWorkspace(workspaceId) {
    this.SwitchCount += 1
    this.Model.CommitActiveWorkspace(workspaceId)
    this.Model.PublishRevision()
    this._notify()
    return true
  }

  FocusWorkspaceWindow(runtimeId) {
    this.FocusCount += 1
    if (this.FocusFails)
      throw Error("Test destination focus failed")
    record := this.Cache.GetByRuntimeId(runtimeId)
    this.ForegroundId := record.RuntimeRecordId
    this.Model.CommitActiveWorkspace(record.WorkspaceId)
    this.Model.PublishRevision()
    this._notify()
    return true
  }

  MoveWindowToWorkspace(workspaceId, windowHwnd, preserveForeground:=false) {
    this.MoveCount += 1
    this.MovePreservesForeground := preserveForeground
    this.Cache.GetByHwnd(windowHwnd).AssignWorkspace(workspaceId)
    this.Model.PublishRevision()
    this._notify()
    return true
  }

  _notify() {
    if (IsObject(this.OnChanged))
      this.OnChanged.Call()
  }
}

class SyntheticOverviewHostDouble {
  __New() {
    this.OpenCount := 0
    this.HideCount := 0
    this.CloseCount := 0
    this.States := []
    this.Inputs := []
    this.OpenFails := false
    this.HideFails := false
    this.Scheduled := 0
    this.ScheduleCount := 0
  }

  Open(callback, state, dimOtherMonitors:=true) {
    this.OpenCount += 1
    this.CommandCallback := callback
    this.DimOtherMonitors := dimOtherMonitors
    this.States.Push(state)
    if (this.OpenFails)
      throw Error("Test WebView open failed")
  }

  Hide() {
    this.HideCount += 1
    if (this.HideFails)
      throw Error("Test WebView hide failed")
  }

  Close() {
    this.CloseCount += 1
  }

  SendState(state) {
    this.States.Push(state)
  }

  SendInput(action) {
    this.Inputs.Push(action)
  }

  Schedule(callback, delayMs) {
    this.ScheduleCount += 1
    this.DelayMs := delayMs
    this.Scheduled := callback
  }

  CancelScheduled() {
    this.Scheduled := 0
  }

  Fire() {
    callback := this.Scheduled
    this.Scheduled := 0
    callback.Call()
  }
}

class SyntheticOverviewFixture {
  __New() {
    this.Runtime := SyntheticOverviewRuntimeDouble()
    this.Host := SyntheticOverviewHostDouble()
    this.Overview := SyntheticWorkspaceOverviewRuntime(this.Runtime, this.Host)
    this.OpenStates := []
    this.Overview.OnOpenChanged := this.OpenStates.Push.Bind(this.OpenStates)
    this.Overview.Start()
  }

  Request(commandName, extras:=0, requestId:="test-request") {
    payload := Map("requestId", requestId, "basedOnRevision", this.Overview.GetState()["modelRevision"])
    if (extras is Map) {
      for keyName, value in extras
        payload[keyName] := value
    }
    return this.Overview.HandleCommand(commandName, payload)
  }

  Stop() {
    this.Overview.Stop()
  }
}

class SyntheticWorkspacesOverviewTests {
  T01_ShowDoesNotSwitchAndHideRestoresCapturedFocus() {
    fixture := SyntheticOverviewFixture()
    try {
      activeId := fixture.Runtime.Model.GetActiveWorkspaceId()
      capturedId := fixture.Runtime.ForegroundId
      Yunit.assert(fixture.Overview.Show() && !fixture.Overview.Show(), "show must open the overview once")
      Yunit.assert(fixture.Runtime.Model.GetActiveWorkspaceId() = activeId && fixture.Runtime.SwitchCount = 0, "opening must not switch workspaces")
      fixture.Runtime.ForegroundId := ""
      Yunit.assert(fixture.Overview.Hide() && !fixture.Overview.Hide(), "hide must close once")
      Yunit.assert(fixture.Runtime.RestoredId = capturedId && fixture.Runtime.RestoreCount = 1, "close without a choice must restore the captured managed window")
      Yunit.assert(fixture.OpenStates.Length = 2 && fixture.OpenStates[1] && !fixture.OpenStates[2], "input ownership must follow open and close")
    } finally fixture.Stop()
  }

  T02_CanonicalSlotsLabelsColorsAndWorkAreas() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Runtime.Model.GetWorkspace("workspace-1").CustomName := "Work"
      fixture.Runtime.Model.GetWorkspace("workspace-1").CustomColor := "112233"
      state := fixture.Overview.GetState()
      Yunit.assert(state["workspaces"].Length = 8 && state["monitors"].Length = 2, "the state must contain eight workspaces and all monitor work areas")
      expectedColors := ["#112233", "#8DA63E", "#D48A33", "#D25B42", "#C84C61", "#8556B4", "#3D70C4", "#3F97A2"]
      expectedBadges := ["⬆️", "↗️", "➡️", "↘️", "⬇️", "↙️", "⬅️", "↖️"]
      for idx, workspace in state["workspaces"] {
        Yunit.assert(workspace["badge"] = expectedBadges[idx] && workspace["color"] = expectedColors[idx], "every slot must keep its canonical badge and resolved color")
        Yunit.assert(workspace["label"] = (idx = 1 ? "Work" : expectedBadges[idx]), "untouched labels must show only one arrow")
      }
      Yunit.assert(state["monitors"][2]["left"] = 1000 && state["monitors"][2]["width"] = 800, "preview monitors must use work-area bounds")
    } finally fixture.Stop()
  }

  T03_StateUsesDistinctActiveAndLastActiveMarkersWithoutNativeIds() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Runtime.ForegroundId := ""
      state := fixture.Overview.GetState()
      active := state["workspaces"][1]["windows"][1]
      inactive := state["workspaces"][3]["windows"][1]
      Yunit.assert(active["isActive"] && !active["isLastActive"] && !inactive["isActive"] && inactive["isLastActive"], "the real foreground and inactive last-active windows need different markers")
      stateText := jsongo.Stringify(state)
      Yunit.assert(!RegExMatch(stateText, 'i)"(hwnd|pid|executablePath|ownerHwnd|rootOwnerHwnd)"\s*:'), "the browser must receive safe runtime IDs instead of native window IDs or private paths")
    } finally fixture.Stop()
  }

  T04_OffscreenUnsupportedWindowUsesIntendedPreviewGeometry() {
    fixture := SyntheticOverviewFixture()
    try {
      record := fixture.Runtime.Cache.GetByHwnd(1002)
      record.SetClassification("unsupported", "Test frozen window")
      record.State.Observed["geometry"] := Map("left", -20000, "top", -20000, "width", 400, "height", 300)
      record.State.Desired["geometry"] := Map("left", 300, "top", 200, "width", 400, "height", 300)
      record.NeedsIdentityRule := true
      record.IdentitySessionLabel := "1 of 3"
      preview := fixture.Overview.GetState()["workspaces"][3]["windows"][1]
      Yunit.assert(preview["geometry"]["left"] = 300 && preview["unsupported"] && preview["needsIdentityRule"] && preview["sessionLabel"] = "1 of 3", "an offscreen unsupported window must stay visible with clear identity and support markers")
    } finally fixture.Stop()
  }

  T05_FocusChoiceClosesBeforeOneRuntimeTransaction() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      targetId := fixture.Runtime.Cache.GetByHwnd(1002).RuntimeRecordId
      reply := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", targetId))
      Yunit.assert(reply["ok"] && fixture.Runtime.FocusCount = 1 && fixture.Runtime.SwitchCount = 0, "a window choice must use the explicit focus transaction once, not a switch followed by focus")
      Yunit.assert(!fixture.Overview.IsOpen() && fixture.Runtime.RestoreCount = 0 && !fixture.OpenStates[2], "choice must close and clear input without restoring the previous focus")
      Yunit.assert(fixture.Runtime.Model.GetActiveWorkspaceId() = "workspace-3", "the destination window workspace must be active")
    } finally fixture.Stop()
  }

  T06_MoveIsOneRuntimeCommandAndReplyUsesMatchingRequestId() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      reply := fixture.Request("MoveWorkspaceWindow", Map("workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId), "move-one")
      Yunit.assert(reply["ok"] && reply["requestId"] = "move-one" && fixture.Runtime.MoveCount = 1, "a drop must produce one move and a matching structured reply")
      Yunit.assert(record.WorkspaceId = "workspace-3" && fixture.Overview.IsOpen(), "moving a session-only window must not close the overview")
      Yunit.assert(fixture.Runtime.MovePreservesForeground, "a drop must keep the overview foreground instead of focusing the active application")
      Yunit.assert(reply["modelRevision"] = reply["state"]["modelRevision"], "all reply revisions must describe the returned complete state")
    } finally fixture.Stop()
  }

  T07_DuplicateRequestsDoNotRepeatTheMutation() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      payload := Map("requestId", "move-once", "basedOnRevision", fixture.Overview.GetState()["modelRevision"], "workspaceId", "workspace-3", "runtimeRecordId", fixture.Runtime.Cache.GetByHwnd(1001).RuntimeRecordId)
      first := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      second := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(first["ok"] && second["ok"] && fixture.Runtime.MoveCount = 1, "replayed requests must return their first reply without another mutation")
      payload["workspaceId"] := "workspace-4"
      conflict := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(!conflict["ok"] && conflict["error"]["code"] = "request-id-reused" && fixture.Runtime.MoveCount = 1, "a request ID cannot be reused for another payload")
    } finally fixture.Stop()
  }

  T08_ChangedObservedStateRejectsStaleMutation() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      previousRevision := fixture.Overview.GetState()["modelRevision"]
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      record.DisplayTitle := "New document"
      payload := Map("requestId", "stale-move", "basedOnRevision", previousRevision, "workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId)
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(!reply["ok"] && reply["error"]["code"] = "stale-revision" && fixture.Runtime.MoveCount = 0, "a title or geometry update must invalidate a mutation based on older browser state")
      Yunit.assert(reply["modelRevision"] > previousRevision && reply["state"]["workspaces"][1]["windows"][1]["title"] = "New document", "a rejection must carry the newest host state")
    } finally fixture.Stop()
  }

  T09_UnknownReferencesAndBrowserHandlesCannotMutateWindows() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      badPayloads := [Map("workspaceId", "unknown"), Map("workspaceId", "workspace-3", "hwnd", 1001), Map("workspaceId", "workspace-3", "action", "Run()")]
      for idx, extra in badPayloads {
        reply := fixture.Request("SwitchWorkspace", extra, "bad-" idx)
        Yunit.assert(!reply["ok"] && fixture.Runtime.SwitchCount = 0 && fixture.Overview.IsOpen(), "unknown references or executable browser fields must fail before close or mutation")
      }
      fixture.Runtime.RemoveOnRefresh := 1002
      reply := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", fixture.Runtime.Cache.GetByHwnd(1002).RuntimeRecordId), "closed-window")
      Yunit.assert(!reply["ok"] && fixture.Runtime.FocusCount = 0, "a window closed since the browser snapshot must not receive focus")
    } finally fixture.Stop()
  }

  T10_CloseCleansInputEvenWhenHideAndFocusRestoreFail() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Host.HideFails := true
      fixture.Runtime.RestoreFails := true
      reply := fixture.Request("CloseWorkspaceOverview")
      Yunit.assert(!reply["ok"] && !fixture.Overview.IsOpen() && !fixture.OpenStates[2], "failed host close or focus restore must still remove input contexts")
      Yunit.assert(fixture.Runtime.RestoreCount = 1 && !IsObject(fixture.Host.Scheduled), "focus restore and timer cleanup must both be attempted")
    } finally fixture.Stop()
  }

  T11_OpenFailureRestoresFocusAndClearsInput() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Host.OpenFails := true
      caught := false
      try fixture.Overview.Show()
      catch Error
        caught := true
      Yunit.assert(caught && !fixture.Overview.IsOpen() && fixture.Runtime.RestoreCount = 1, "failed WebView open must restore safe focus and leave no open state")
      Yunit.assert(fixture.OpenStates.Length = 1 && !fixture.OpenStates[1], "failed open must issue close cleanup even before input was installed")
    } finally fixture.Stop()
  }

  T12_UpdatesCoalesceAndDoNotPublishPendingState() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Runtime.Cache.GetByHwnd(1001).DisplayTitle := "Updated"
      fixture.Overview.RequestUpdate()
      fixture.Overview.RequestUpdate()
      Yunit.assert(fixture.Host.ScheduleCount = 1 && fixture.Host.DelayMs = 50, "rapid changes must combine into one 50 ms push")
      fixture.Runtime.Busy := true
      fixture.Host.Fire()
      Yunit.assert(fixture.Host.States.Length = 1 && IsObject(fixture.Host.Scheduled), "pending transaction state must not reach the browser")
      fixture.Runtime.Busy := false
      fixture.Host.Fire()
      Yunit.assert(fixture.Host.States.Length = 2 && fixture.Host.States[2]["workspaces"][1]["windows"][1]["title"] = "Updated", "the next push must contain the complete committed state")
      fixture.Overview.RequestUpdate()
      fixture.Host.Fire()
      Yunit.assert(fixture.Host.States.Length = 2, "unchanged snapshots must not create another state push")
    } finally fixture.Stop()
  }

  T13_ConfiguredInputHintsAndNativeActionsUseOnePath() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.InputSettings := Map("confirmKeys", ["Enter", "R"], "backKeys", ["Escape", "F"], "ownedCodes", ["Enter", "KeyR", "Escape", "KeyF"])
      fixture.Overview.Show()
      for action in ["north", "south", "west", "east", "confirm", "back"]
        Yunit.assert(fixture.Overview.HandleInput(action), "native navigation must use the existing overview input method")
      state := fixture.Overview.GetState()
      Yunit.assert(state["input"]["confirmKeys"][2] = "R" && state["input"]["backKeys"][2] = "F" && fixture.Host.Inputs.Length = 6, "hints must reflect configured aliases without a second keyboard dispatcher")
      fixture.Overview.Hide()
      Yunit.assert(!fixture.Overview.HandleInput("confirm"), "overview aliases must stop after close")
    } finally fixture.Stop()
  }

  T14_StopRestoresThePreviousChangeCallbackAndClosesHost() {
    runtime := SyntheticOverviewRuntimeDouble()
    host := SyntheticOverviewHostDouble()
    previousCallback := (*) => 0
    runtime.OnChanged := previousCallback
    overview := SyntheticWorkspaceOverviewRuntime(runtime, host)
    Yunit.assert(overview.Start() && !overview.Start(), "start must be safe twice")
    overview.Show()
    Yunit.assert(overview.Stop() && !overview.Stop() && host.CloseCount = 1, "stop must close once")
    Yunit.assert(runtime.OnChanged = previousCallback && !overview.IsOpen(), "stop must release its runtime subscription")
  }

  T15_PortableControllerHasNoPlatformOrExecutionCalls() {
    source := FileRead(A_ScriptDir "\..\plugins\SyntheticWorkspaces\OverviewRuntime.ahk")
    Yunit.assert(!RegExMatch(source, "i)\b(?:WinGet\w*|WinMove|WinActivate|DllCall|GetKeyState|SetTimer|Run|FileAppend|FileDelete|FileMove)\s*\("), "portable overview logic must use its runtime and host interfaces")
  }

  T16_EachOpenHasANewSessionEvenWithoutAHiddenStatePush() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      firstSession := fixture.Host.States[1]["overviewSessionId"]
      fixture.Overview.Hide()
      fixture.Overview.Show()
      secondSession := fixture.Host.States[2]["overviewSessionId"]
      Yunit.assert(secondSession > firstSession && fixture.Host.States[2]["isOpen"], "a reused page needs a new session token to reset selection when no hidden state was pushed")
      fixture.Overview.Show()
      Yunit.assert(fixture.Overview.GetState()["overviewSessionId"] = secondSession, "focusing an already open overview must not start another session")
    } finally fixture.Stop()
  }

  T17_PersistenceErrorsAreVisibleWithoutPrivatePathsAndClearAfterRecovery() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Runtime.Persistence := {LastError: "Cannot write C:\Private\Workspace\state.json"}
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      failedRevision := state["modelRevision"]
      Yunit.assert(state["lastError"] = "Changes are not saved. Check the workspace state file.", "the overview must expose a delayed persistence error with a clear safe message")
      Yunit.assert(!InStr(jsongo.Stringify(state), "Private"), "state diagnostics must not disclose a private local path")
      fixture.Overview.LastError := "The selected window closed"
      Yunit.assert(fixture.Overview.GetState()["lastError"] = "The selected window closed", "an overview command error must keep priority over the file warning")
      fixture.Overview.LastError := ""
      fixture.Runtime.Persistence.LastError := ""
      state := fixture.Overview.GetState()
      Yunit.assert(state["lastError"] = "" && state["modelRevision"] > failedRevision, "a successful later save must clear the file warning in a newer state")
    } finally fixture.Stop()
  }
}
