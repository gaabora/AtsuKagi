#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\OverviewRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceStateSchema.ahk
#Include ..\plugins\SyntheticWorkspaces\RuntimeWindowCache.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessProxy.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesOverviewTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesOverviewTests)

class SyntheticOverviewRuntimeDouble {
  __New() {
    this.Model := SyntheticWorkspaceStateSchema.ToModel(SyntheticWorkspaceStateSchema.CreateDefault())
    this.Cache := SyntheticWorkspaceRuntimeWindowCache()
    this.OnChanged := 0
    this.ClockState := Map("now", 1000)
    this.Diagnostics := SyntheticWorkspaceDiagnostics(() => this.ClockState["now"])
    this.Monitors := [Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workRight", 1000, "workBottom", 800, "primary", true),
      Map("key", "monitor-b", "workLeft", 1000, "workTop", 0, "workRight", 1800, "workBottom", 600, "primary", false)]
    this.SwitchCount := 0
    this.FocusCount := 0
    this.MoveCount := 0
    this.ResizeCount := 0
    this.LastResize := 0
    this.DraftApplyCount := 0
    this.DraftRefuses := false
    this.DraftStopsEngine := false
    this.LastDraft := 0
    this.TilingEnabled := false
    this.TileRoots := Map()
    this.FloatingFrames := Map()
    this.Deferred := Map()
    this.CaptureFocusCount := 0
    this.RestoreCount := 0
    this.RestoredId := ""
    this.Busy := false
    this.ActivitySequence := 0
    this.OnActivityChanged := 0
    this.RestoreFails := false
    this.FocusFails := false
    this.MoveFails := false
    this.OnMove := 0
    this.RefreshCount := 0
    this.RemoveOnDrain := 0
    this.DrainCount := 0
    this.DrainSettled := true
    this.OnDrain := 0
    this.SwitchingEnabled := true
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

  IsBusy() => this.Busy

  GetActivity() {
    return Map("sequence", this.ActivitySequence, "busy", this.Busy, "phase", this.Busy ? "verify" : "", "attempt", this.Busy ? 1 : 0, "switchingEnabled", !!this.SwitchingEnabled)
  }

  Refresh() {
    this.RefreshCount += 1
    return this.Cache.Count()
  }

  IsSwitchingEnabled() {
    return this.SwitchingEnabled
  }

  DrainPendingWindowEvents() {
    this.DrainCount += 1
    if (IsObject(this.OnDrain))
      this.OnDrain.Call()
    if (this.RemoveOnDrain) {
      this.Cache.RemoveByHwnd(this.RemoveOnDrain)
      this.RemoveOnDrain := 0
    }
    return this.DrainSettled
  }

  GetMonitors() {
    return this.Monitors
  }

  CaptureOverviewFocus() {
    this.CaptureFocusCount += 1
    return this.ForegroundId
  }

  GetDeferredOverviewPlacement(runtimeRecordId) => this.Deferred.Get(runtimeRecordId, 0)

  GetOverviewTileRoot(workspaceId, monitorKey) => this.TileRoots.Get(workspaceId "|" monitorKey, 0)

  GetOverviewFloatingFrame(runtimeRecordId, monitorKey) => this.FloatingFrames.Get(runtimeRecordId, 0)

  ApplyOverviewDraft(workspaceId, edits, focusRuntimeId, preserveForeground, context, layouts:=0, present:=0) {
    this.DraftApplyCount += 1
    this.LastDraft := Map("workspaceId", workspaceId, "edits", edits, "focusRuntimeId", focusRuntimeId, "preserveForeground", preserveForeground, "layouts", layouts)
    if (this.DraftStopsEngine)
      this.SwitchingEnabled := false
    if (this.DraftRefuses)
      return false
    for runtimeId, edit in edits
      this.Cache.GetByRuntimeId(runtimeId).AssignWorkspace(edit["workspaceId"])
    this.Model.CommitActiveWorkspace(workspaceId)
    this.Model.PublishRevision()
    if (IsObject(present))
      present.Call()
    return true
  }

  ResizeWindowInWorkspace(workspaceId, windowHwnd, expectedRuntimeId, diagnosticContext, resize) {
    this.ResizeCount += 1
    this.LastResize := Map("workspaceId", workspaceId, "windowHwnd", windowHwnd, "expectedRuntimeId", expectedRuntimeId, "resize", resize)
    return true
  }

  RestoreOverviewFocus(runtimeId, context:=0) {
    this.RestoreCount += 1
    this.RestoredId := runtimeId
    if (this.HasProp("OnRestore"))
      this.OnRestore.Call()
    if (this.RestoreFails)
      throw Error("Test focus restore failed")
    return true
  }

  SwitchWorkspace(workspaceId, diagnosticContext:=0, present:=0) {
    this.SwitchCount += 1
    this.Model.CommitActiveWorkspace(workspaceId)
    this.Model.PublishRevision()
    this._notify()
    if (IsObject(present))
      present.Call()
    return true
  }

  FocusWorkspaceWindow(runtimeId, diagnosticContext:=0, present:=0) {
    this.FocusCount += 1
    if (this.FocusFails)
      throw Error("Test destination focus failed")
    record := this.Cache.GetByRuntimeId(runtimeId)
    this.ForegroundId := record.RuntimeRecordId
    this.Model.CommitActiveWorkspace(record.WorkspaceId)
    this.Model.PublishRevision()
    this._notify()
    if (IsObject(present))
      present.Call()
    return true
  }

  MoveWindowToWorkspace(workspaceId, windowHwnd, preserveForeground:=false, expectedRuntimeId:="", diagnosticContext:=0, placement:=0) {
    this.MoveCount += 1
    this.MovePreservesForeground := preserveForeground
    this.MoveExpectedRuntimeId := expectedRuntimeId
    this.MoveDiagnosticContext := diagnosticContext
    this.MovePlacement := placement
    if (IsObject(this.OnMove))
      this.OnMove.Call()
    if (this.MoveFails)
      throw Error("Test move verification failed C:\Private\window.ahk ahk_id 99999")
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
    this.RevealCount := 0
    this.RevealRefusalCount := 0
    this.TransitionAllowed := true
    this.Black := false
    this.CloseCount := 0
    this.States := []
    this.Inputs := []
    this.OpenFails := false
    this.HideFails := false
    this.Scheduled := 0
    this.ScheduleCount := 0
    this.DiagnosticSnapshots := []
    this.DiagnosticScheduleCount := 0
    this.DiagnosticScheduled := 0
    this.Activities := []
    this.ActivityScheduled := 0
    this.ThumbnailFrames := []
  }

  Open(callback, state, dimOtherMonitors:=true, showOnAllMonitors:=false) {
    this.OpenCount += 1
    this.CommandCallback := callback
    this.DimOtherMonitors := dimOtherMonitors
    this.ShowOnAllMonitors := showOnAllMonitors
    this.States.Push(state)
    if (this.OpenFails)
      throw Error("Test WebView open failed")
  }

  BeginDesktopTransition(workspaceId:="", readWarmFrame:=0) {
    this.TransitionStarts := this.HasProp("TransitionStarts") ? this.TransitionStarts + 1 : 1
    this.Black := this.TransitionAllowed
    return this.Black
  }

  FinishDesktopTransition(success) {
    if (success)
      this.RevealCount += 1
    else this.RevealRefusalCount += 1
    this.Black := false
    return true
  }

  Hide(keepTransition:=false) {
    this.HideCount += 1
    if (!keepTransition)
      this.Black := false
    this.CancelDiagnostics()
    this.CancelActivity()
    if (this.HideFails)
      throw Error("Test WebView hide failed")
  }

  Close() {
    this.CloseCount += 1
  }

  SendState(state) {
    this.States.Push(state)
  }

  GetVisiblePreviewMonitors() {
    return [Map("left", 0, "top", 0, "width", 1000, "height", 800)]
  }

  SendThumbnail(sessionId, runtimeRecordId, generation, dataUri) {
    this.ThumbnailFrames.Push([sessionId, runtimeRecordId, generation, dataUri])
    return true
  }

  SendInput(action, keyId:="") {
    this.Inputs.Push(action)
    this.LastInputKey := keyId
  }

  SendDiagnostics(snapshot) {
    this.DiagnosticSnapshots.Push(snapshot)
  }

  SendActivity(activity) {
    this.Activities.Push(activity)
  }

  ScheduleActivity(callback, delayMs) {
    this.ActivityScheduled := callback
  }

  CancelActivity() {
    this.ActivityScheduled := 0
  }

  FireActivity() {
    callback := this.ActivityScheduled
    this.ActivityScheduled := 0
    callback.Call()
  }

  ScheduleDiagnostics(callback, delayMs) {
    this.DiagnosticScheduleCount += 1
    this.DiagnosticScheduled := callback
  }

  CancelDiagnostics() {
    this.DiagnosticScheduled := 0
  }

  FireDiagnostics() {
    callback := this.DiagnosticScheduled
    this.DiagnosticScheduled := 0
    callback.Call()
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

; The real cover check walks the desktop window stack.
class SyntheticOverviewProcessProxyDouble extends WindowsSyntheticOverviewProcessProxy {
  _findAnchor() => IsObject(this._transition) ? 901 : 0
}

; A channel to the separate overview process, without a process.
class SyntheticOverviewProcessChannelDouble {
  __New() {
    this.Sent := []
    this.Incoming := []
  }
  Send(kind, payload) {
    this.Sent.Push(Map("kind", kind, "payload", payload))
    ; The worker covers the desktop at once.
    if (kind = "transition-begin")
      this.Receive("transition-ready", Map("ok", true, "error", "", "windows", [Map("hwnd", 901, "left", 0, "top", 0, "width", 1000, "height", 800)]))
    return true
  }
  Kinds() {
    kinds := ""
    for packet in this.Sent
      kinds .= (kinds = "" ? "" : ",") packet["kind"]
    return kinds
  }
  Poll() {
    packets := this.Incoming
    this.Incoming := []
    return packets
  }
  Close() {
  }
  Receive(kind, payload) => this.Incoming.Push(Map("version", 1, "kind", kind, "payload", payload))
  LastReply() {
    index := this.Sent.Length
    while (index >= 1) {
      if (this.Sent[index]["kind"] = "reply")
        return this.Sent[index]["payload"]
      index -= 1
    }
    return 0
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
    payload := Map("requestId", requestId, "basedOnRevision", this.Overview.GetState()["commandRevision"])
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

class SyntheticOverviewThumbnailDouble {
  __New() {
    this.Mode := "resize"
    this.Visible := Map()
    this.RefreshCount := 0
    this.LastError := ""
  }

  Available() => true
  GetThumbnailAppKey(record) => record.ExecutablePath
  GetThumbnailMode(record) => this.Mode
  SaveThumbnailMode(record, mode) {
    this.Mode := mode
    return true
  }

  SetPreviewVisible(ids) {
    this.Visible := ids
  }

  RefreshPolicies() {
    this.RefreshCount += 1
  }
}

class SyntheticOverviewOutlineDouble {
  LastError := ""
  Reads := 0
  Saves := 0
  ReadOutlineBorderColor(windowHwnd, expectedPid) {
    this.Reads += 1
    return windowHwnd = 1001 ? "#123456" : ""
  }
  SaveOutlineColor(record, color) {
    this.Saves += 1
    record.OutlineColorOverride := color
    record.HasSessionOutlineColor := !record.IdentitySaveEligible && color != ""
    return true
  }
}

class SyntheticWorkspacesOverviewTests {
  T55_V2CleanCloseHidesAtOnceWithoutADesktopTransition() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.Show()
      restores := fixture.Runtime.RestoreCount
      closed := fixture.Request("CloseWorkspaceOverview", 0, "clean-close")
      Yunit.assert(closed["ok"] && !fixture.Overview.IsOpen() && fixture.Host.HideCount = 1)
      Yunit.assert(!fixture.Host.HasProp("TransitionStarts") || !fixture.Host.TransitionStarts, "a Close without changes must not cover the desktop")
      Yunit.assert(fixture.Runtime.RestoreCount = restores + 1 && !fixture.Runtime.DraftApplyCount && !fixture.Runtime.SwitchCount, "it restores focus without a placement")
      fixture.Overview.Show()
      Yunit.assert(fixture.Overview.ApplyAndHide() && !fixture.Overview.IsOpen() && (!fixture.Host.HasProp("TransitionStarts") || !fixture.Host.TransitionStarts), "the Close key uses the same path")
    } finally fixture.Stop()
  }

  T54_V2SecondCloseAfterARefusedDraftLeavesWithoutApplying() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.Show()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      state := fixture.Overview.GetState()
      frame := Map("monitorKey", "monitor-a", "left", 200, "top", 80, "width", 400, "height", 300)
      payload := Map("requestId", "stage-bad-draft", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", record.RuntimeRecordId, "workspaceId", record.WorkspaceId, "placement", frame)
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      Yunit.assert(fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)["ok"])
      fixture.Runtime.DraftRefuses := true
      refused := fixture.Request("CloseWorkspaceOverview", 0, "close-refused")
      Yunit.assert(!refused["ok"] && fixture.Overview.IsOpen() && fixture.Runtime.DraftApplyCount = 1, "the first Close tries the draft and keeps the overview open")
      Yunit.assert(InStr(refused["error"]["message"], "Close the overview again"), "the refusal tells the user how to leave")
      closed := fixture.Request("CloseWorkspaceOverview", 0, "close-discards")
      Yunit.assert(closed["ok"] && !fixture.Overview.IsOpen() && fixture.Runtime.DraftApplyCount = 1, "the second Close leaves without the refused draft")
      Yunit.assert(record.WorkspaceId = "workspace-1" && fixture.Runtime.IsSwitchingEnabled())
    } finally fixture.Stop()
  }

  T53_V2PlacementFailureDismissesTheStoppedOverview() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.Show()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      state := fixture.Overview.GetState()
      frame := Map("monitorKey", "monitor-a", "left", 200, "top", 80, "width", 400, "height", 300)
      payload := Map("requestId", "stage-before-stop", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", record.RuntimeRecordId, "workspaceId", record.WorkspaceId, "placement", frame)
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      Yunit.assert(fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)["ok"])
      fixture.Runtime.DraftRefuses := true
      fixture.Runtime.DraftStopsEngine := true
      result := fixture.Request("CloseWorkspaceOverview", 0, "stopped-close")
      Yunit.assert(!result["ok"] && !fixture.Overview.IsOpen() && fixture.Host.HideCount = 1 && !fixture.Host.Black)
      Yunit.assert(!fixture.OpenStates[fixture.OpenStates.Length], "closing must release overview input")
    } finally fixture.Stop()
  }

  T52_V2RestoresMaximizedCardWithoutNativeWorkOnStage() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      normalFrame := Map("left", 100, "top", 80, "width", 400, "height", 300)
      maxFrame := Map("left", 0, "top", 0, "width", 1000, "height", 800)
      record.State.Observed["maximized"] := true
      record.State.Observed["resizable"] := true
      record.State.Observed["geometry"] := maxFrame
      record.State.Observed["normalGeometry"] := normalFrame
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      card := state["workspaces"][1]["windows"][1]
      Yunit.assert(card["maximized"] && card["canPlace"] && card["canResize"] && card["normalGeometry"]["width"] = 400)
      frame := normalFrame.Clone()
      frame["expected"] := maxFrame
      frame["monitorKey"] := "monitor-a"
      payload := Map("requestId", "restore-max", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", record.RuntimeRecordId, "workspaceId", record.WorkspaceId, "resize", frame)
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      staged := fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)
      Yunit.assert(staged["ok"] && staged["state"]["draftCount"] = 1 && !staged["state"]["workspaces"][1]["windows"][1]["maximized"])
      Yunit.assert(record.State.Observed["maximized"] && !fixture.Runtime.ResizeCount && !fixture.Runtime.DraftApplyCount)
      Yunit.assert(fixture.Overview.ApplyAndHide() && fixture.Runtime.LastDraft["edits"][record.RuntimeRecordId]["restoreMaximized"])
    } finally fixture.Stop()
  }

  OutlineCommandKeepsTheDraftAndRejectsAnOldSession() {
    fixture := SyntheticOverviewFixture()
    overview := fixture.Overview
    runtime := fixture.Runtime
    colors := SyntheticOverviewOutlineDouble()
    runtime.WindowBackend := colors
    runtime.Persistence := colors
    record := runtime.Cache.GetByHwnd(1001)
    overview.UseOverviewV2 := true
    try {
      overview.GetState()
      Yunit.Assert(!colors.Reads, "a closed overview does not inspect window borders")
      overview.Show()
      state := overview.GetState()
      beforeReads := colors.Reads
      card := state["workspaces"][1]["windows"][1]
      Yunit.Assert(beforeReads = 2 && card["borderColor"] == "#123456" && card["outlineOverride"] = "")
      payload := Map("requestId", "outline-picker", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", record.RuntimeRecordId, "color", "#352211")
      monitor := Map("key", "left", "left", 0, "top", 0, "width", 1000, "height", 800)
      other := Map("key", "right", "left", 1000, "top", 0, "width", 800, "height", 600)
      reply := overview.HandleCommand("SetWindowOutlineColor", payload, monitor)
      card := reply["state"]["workspaces"][1]["windows"][1]
      Yunit.Assert(reply["ok"] && card["outlineOverride"] == "#352211" && card["outlineSessionOnly"] && !card["outlineSaveEligible"])
      Yunit.Assert(reply["state"]["commandRevision"] = state["commandRevision"] && !reply["state"]["draftCount"] && overview.IsOpen())
      Yunit.Assert(overview.HandleCommand("SetWindowOutlineColor", payload, monitor)["ok"] && colors.Saves = 1, "same request cannot save twice")
      Yunit.Assert(!overview.HandleCommand("SetWindowOutlineColor", payload, other)["ok"], "a different view cannot replay the accepted request")
      payload["requestId"] := "wrong-monitor"
      Yunit.Assert(!overview.HandleCommand("SetWindowOutlineColor", payload, other)["ok"] && colors.Saves = 1)
      fixture.Host.Fire()
      Yunit.Assert(fixture.Host.States[-1]["workspaces"][1]["windows"][1]["outlineOverride"] == "#352211", "other views receive the accepted color")
      payload["requestId"] := "bad-outline", payload["color"] := "#112233x"
      Yunit.Assert(!overview.HandleCommand("SetWindowOutlineColor", payload, monitor)["ok"] && colors.Saves = 1)
      payload["requestId"] := "reset-outline", payload["color"] := ""
      reset := overview.HandleCommand("SetWindowOutlineColor", payload, monitor)
      Yunit.Assert(reset["ok"] && reset["state"]["workspaces"][1]["windows"][1]["borderColor"] == "#123456")
      Yunit.Assert(colors.Reads = beforeReads && !runtime.RefreshCount && !runtime.MoveCount && !runtime.FocusCount && !runtime.DraftApplyCount)
      overview.Hide(), overview.Show()
      Yunit.Assert(colors.Reads = beforeReads + 2 && !overview.HandleCommand("SetWindowOutlineColor", payload, monitor)["ok"] && colors.Saves = 2, "cached replies and native border colors are scoped to one open overview")
    } finally fixture.Stop()
  }
  ThumbnailModesHaveAnOpaqueAppTokenAndFramesUseASeparateChannel() {
    fixture := SyntheticOverviewFixture()
    thumbs := SyntheticOverviewThumbnailDouble()
    fixture.Runtime.Persistence := thumbs
    fixture.Overview.ThumbnailCoordinator := thumbs
    record := fixture.Runtime.Cache.GetByHwnd(1001)
    record.ExecutablePath := "C:\Private\Editor.exe"
    try {
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      frame := "data:image/jpeg;base64,/9j/2Q=="
      Yunit.Assert(thumbs.Visible.Has(record.RuntimeRecordId) && thumbs.Visible.Count = 1)
      Yunit.Assert(state["workspaces"][1]["windows"][1]["thumbnailMode"] == "resize")
      Yunit.Assert(state["workspaces"][1]["windows"][1]["thumbnailAppId"] == "app-1" && !InStr(jsongo.Stringify(state), "Private"))
      Yunit.Assert(fixture.Overview.PublishThumbnail(record.RuntimeRecordId, 42, frame))
      Yunit.Assert(fixture.Host.ThumbnailFrames.Length = 1 && fixture.Host.ThumbnailFrames[1][1] = state["overviewSessionId"])
      Yunit.Assert(fixture.Overview.GetState()["modelRevision"] = state["modelRevision"] && !InStr(jsongo.Stringify(fixture.Overview.GetState()), "data:image/jpeg"))
      reply := fixture.Request("SetWorkspaceThumbnailMode", Map("runtimeRecordId", record.RuntimeRecordId, "thumbnailMode", "off"))
      Yunit.Assert(reply["ok"] && thumbs.Mode == "off" && thumbs.RefreshCount = 1 && fixture.Overview.IsOpen())
      Yunit.Assert(reply["state"]["commandRevision"] = state["commandRevision"])
      fixture.Host.Fire()
      latest := fixture.Host.States[fixture.Host.States.Length]
      Yunit.Assert(latest["workspaces"][1]["windows"][1]["thumbnailMode"] == "off", "other views need the saved settings even when a command reply already has them")
      invalid := fixture.Request("SetWorkspaceThumbnailMode", Map("runtimeRecordId", record.RuntimeRecordId, "thumbnailMode", "invalid"), "bad-mode")
      Yunit.Assert(!invalid["ok"] && thumbs.RefreshCount = 1)
      record.ExecutablePath := "C:\Other\Editor.exe"
      stale := fixture.Overview.HandleCommand("SetWorkspaceThumbnailMode", Map("requestId", "stale-app", "basedOnRevision", state["commandRevision"], "runtimeRecordId", record.RuntimeRecordId, "thumbnailMode", "slow"))
      Yunit.Assert(!stale["ok"] && stale["error"]["code"] == "stale-revision" && thumbs.RefreshCount = 1)
      fixture.Overview.Hide()
      Yunit.Assert(!thumbs.Visible.Count && !fixture.Overview.PublishThumbnail(record.RuntimeRecordId, 43, frame))
    } finally fixture.Stop()
  }
  T41_AllMonitorOptionPassesOneSessionToTheHost() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.ShowOnAllMonitors := true
      Yunit.assert(fixture.Overview.Show(), "open one overview session")
      Yunit.assert(fixture.Host.OpenCount = 1 && fixture.Host.ShowOnAllMonitors && !fixture.Host.DimOtherMonitors)
      Yunit.assert(fixture.Overview.Hide() && fixture.Host.HideCount = 1 && fixture.Runtime.RestoreCount = 1)
    } finally fixture.Stop()
  }

  T00b_UseHostChangesTheViewOnlyWhileClosed() {
    fixture := SyntheticOverviewFixture()
    try {
      oldHost := fixture.Host
      newHost := SyntheticOverviewHostDouble()
      fixture.Overview.Show()
      Yunit.assert(!fixture.Overview.UseHost(newHost) && fixture.Overview.Host = oldHost, "an open overview keeps its host")
      fixture.Overview.Hide()
      Yunit.assert(fixture.Overview.UseHost(newHost) && fixture.Overview.Host = newHost && newHost.HasProp("OnCommandStarted") && IsObject(newHost.OnCommandStarted), "a closed overview takes the new host with the command callbacks")
      Yunit.assert(fixture.Overview.Show() && newHost.OpenCount = 1, "the next open uses the new host")
      fixture.Overview.Hide()
      Yunit.assert(fixture.Overview.UseHost(oldHost) && fixture.Overview.Host = oldHost, "the old host comes back after a fallback")
    } finally fixture.Stop()
  }

  T00c_ProcessOverviewSwitchesBehindTheWorkerCover() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      channel := SyntheticOverviewProcessChannelDouble()
      proxy := SyntheticOverviewProcessProxyDouble(channel, 4242)
      Yunit.assert(fixture.Overview.UseHost(proxy) && fixture.Overview.Show() && channel.Sent[channel.Sent.Length]["kind"] = "open", "the runtime opens the process overview")
      state := fixture.Overview.GetState()
      channel.Receive("command", Map("requestId", "process-switch", "name", "SwitchWorkspace", "request", Map("requestId", "process-switch", "basedOnRevision", state["commandRevision"], "workspaceId", "workspace-3"), "sentAt", A_TickCount))
      proxy.Pump()
      reply := channel.LastReply()
      Yunit.assert(IsObject(reply) && reply["requestId"] = "process-switch" && reply["response"]["ok"], "the switch from the process overview succeeds: " jsongo.Stringify(reply))
      Yunit.assert(fixture.Runtime.Model.GetActiveWorkspaceId() = "workspace-3" && !fixture.Overview.IsOpen(), "the workspace changed and the overview closed")
      Yunit.assert(RegExMatch(channel.Kinds(), "accepted,transition-begin,.*transition-finish,.*hide.*reply$") && channel.Sent[channel.Sent.Length - 1]["payload"]["keepTransition"], "cover, place, reveal, hide without cutting the reveal, reply; kinds=" channel.Kinds())
    } finally fixture.Stop()
  }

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

  T40_ProjectionUsesWorkspaceGroupsAndShowsConfirmedMembership() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Runtime.Cache.DefineProp("GetAll", {Call: (*) => Integer("Overview must not read the full cache")})
      record := fixture.Runtime.Cache.GetByHwnd(1002)
      state := fixture.Overview.GetState()
      Yunit.assert(state["workspaces"][3]["windows"][1]["runtimeRecordId"] = record.RuntimeRecordId)
      record.AssignWorkspace("workspace-2")
      state := fixture.Overview.GetState()
      Yunit.assert(state["workspaces"][3]["windowCount"] = 0 && state["workspaces"][2]["windows"][1]["runtimeRecordId"] = record.RuntimeRecordId)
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

  T04a_RestoredPlacementOfAClosedWorkspaceIsThePreviewFrame() {
    fixture := SyntheticOverviewFixture()
    try {
      record := fixture.Runtime.Cache.GetByHwnd(1002)
      monitors := fixture.Runtime.GetMonitors()
      placement := Map("monitorKey", monitors[1]["key"], "normalized", Map("left", 0.1, "top", 0.1, "width", 0.6, "height", 0.8))
      record.State.Desired := Map("workspaceId", record.WorkspaceId, "placement", placement)
      expected := SyntheticWorkspaceGeometry.Resolve(placement, monitors)["geometry"]
      preview := fixture.Overview.GetState()["workspaces"][3]["windows"][1]
      Yunit.assert(preview["runtimeRecordId"] = record.RuntimeRecordId && preview["geometry"]["width"] = expected["width"] && preview["geometry"]["left"] = expected["left"], "a restart restores the saved frame; the card shows it before the workspace opens")
    } finally fixture.Stop()
  }

  T04b_HungWindowStaysOnItsWorkspaceWithAMarkAndItsThumbnail() {
    fixture := SyntheticOverviewFixture()
    try {
      record := fixture.Runtime.Cache.GetByHwnd(1002)
      before := fixture.Overview.GetState()["workspaces"][3]["windows"][1]
      ; The window backend keeps a hung window managed. Only the Responsive flag changes.
      record.Responsive := false
      preview := fixture.Overview.GetState()["workspaces"][3]["windows"][1]
      Yunit.assert(preview["runtimeRecordId"] = record.RuntimeRecordId && preview["notResponding"] && !preview["unsupported"] && InStr(preview["title"], "(not responding)"), "a hung window must keep its card on its workspace with a not-responding mark")
      Yunit.assert(preview["thumbnailAppId"] = before["thumbnailAppId"] && preview["canPlace"], "a hung window keeps its thumbnail and can still be dragged; the backend queues its move")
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
      Yunit.assert(fixture.Runtime.MoveExpectedRuntimeId = record.RuntimeRecordId, "the fresh move check must retain the selected runtime identity")
      Yunit.assert(reply["modelRevision"] = reply["state"]["modelRevision"], "all reply revisions must describe the returned complete state")
    } finally fixture.Stop()
  }

  T07_DuplicateRequestsDoNotRepeatTheMutation() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      payload := Map("requestId", "move-once", "basedOnRevision", fixture.Overview.GetState()["commandRevision"], "workspaceId", "workspace-3", "runtimeRecordId", fixture.Runtime.Cache.GetByHwnd(1001).RuntimeRecordId)
      first := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      second := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(first["ok"] && second["ok"] && fixture.Runtime.MoveCount = 1, "replayed requests must return their first reply without another mutation")
      payload["workspaceId"] := "workspace-4"
      conflict := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(!conflict["ok"] && conflict["error"]["code"] = "request-id-reused" && fixture.Runtime.MoveCount = 1, "a request ID cannot be reused for another payload")
    } finally fixture.Stop()
  }

  PositionedDropUsesOnlyTheSendingViewWorkArea() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      preview := state["workspaces"][1]["windows"][1]
      Yunit.Assert(preview["canPlace"] && state["moveSnap"]["neighborDistance"] = 20)
      monitor := Map("key", "monitor-a", "workLeft", -1200, "workTop", 30, "workWidth", 1200, "workHeight", 800)
      placement := Map("monitorKey", "monitor-a", "left", -820, "top", 120, "width", 400, "height", 300)
      payload := Map("requestId", "drop-position", "basedOnRevision", state["commandRevision"], "workspaceId", "workspace-1", "runtimeRecordId", record.RuntimeRecordId, "placement", placement)
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, monitor)
      pinned := fixture.Runtime.MovePlacement
      Yunit.Assert(reply["ok"] && fixture.Runtime.MoveCount = 1 && fixture.Runtime.MovePreservesForeground && fixture.Overview.IsOpen())
      Yunit.Assert(pinned["left"] = -820 && pinned["workLeft"] = -1200 && pinned["workRight"] = 0 && pinned["workBottom"] = 830 && placement.Count = 5)
      payload["requestId"] := "drop-other-view"
      monitor["key"] := "monitor-b"
      Yunit.Assert(!fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, monitor)["ok"] && fixture.Runtime.MoveCount = 1)
      payload["requestId"] := "drop-invalid"
      monitor["key"] := "monitor-a"
      placement["workLeft"] := -100000
      Yunit.Assert(!fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, monitor)["ok"] && fixture.Runtime.MoveCount = 1, "the WebView cannot choose the native work area")
    } finally fixture.Stop()
  }

  T08_DisplayChangesDoNotInvalidateAMove() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      record.DisplayTitle := "New document"
      record.State.Observed["geometry"]["left"] := 250
      fixture.Runtime.ForegroundId := fixture.Runtime.Cache.GetByHwnd(1002).RuntimeRecordId
      fixture.Runtime.Model.GetWorkspace("workspace-3").FocusHistory := []
      fixture.Runtime.Model.GetWorkspace("workspace-1").CustomName := "Work"
      fixture.Runtime.Model.PublishRevision()
      fixture.Overview.LastError := "An old command failed"
      after := fixture.Overview.GetState()
      Yunit.assert(after["modelRevision"] > before["modelRevision"] && after["commandRevision"] = before["commandRevision"], "title, preview geometry, focus, appearance, model publications, and messages must update only the display revision")
      payload := Map("requestId", "display-move", "basedOnRevision", before["commandRevision"], "workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId)
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(reply["ok"] && fixture.Runtime.MoveCount = 1 && record.WorkspaceId = "workspace-3", "a drop must remain valid after display-only updates")
      Yunit.assert(reply["state"]["commandRevision"] > before["commandRevision"], "the committed source-workspace change must publish a new command revision")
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
      fixture.Runtime.RemoveOnDrain := 1002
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

  CleanCloseDoesNotRejectWhenOnlyFocusFails() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.Show()
      fixture.Runtime.RestoreFails := true
      reply := fixture.Request("CloseWorkspaceOverview", 0, "escape-close")
      Yunit.Assert(reply["ok"] && !reply["state"]["isOpen"] && !fixture.OpenStates[2] && fixture.Runtime.SwitchingEnabled)
      Yunit.Assert(fixture.Runtime.RestoreCount = 1 && !fixture.Runtime.DraftApplyCount && !fixture.Runtime.SwitchCount)
      traced := false
      for entry in fixture.Runtime.Diagnostics.GetSnapshot()["entries"] {
        if (entry["stage"] = "overview.close" && entry["details"].Get("requestId", "") = "escape-close")
          traced := entry["details"]["result"] = "closed" && entry["details"].Has("reason")
      }
      Yunit.Assert(traced, "the journal distinguishes a closed view from a refused focus request")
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

  ; The overview key can come while a switch still ends. It failed with "Wait for the workspace switch to finish".
  T12b_AToggleDuringARunningActionWaitsForIt() {
    fixture := SyntheticOverviewFixture()
    errors := []
    try {
      fixture.Overview.OnDeferredError := (reason) => errors.Push(reason)
      periods := []
      fixture.Overview.SetWaitTimer := (callback, periodMs) => periods.Push(periodMs)
      fixture.Runtime.Busy := true
      Yunit.assert(!fixture.Overview.Toggle() && !fixture.Overview.Toggle(), "a toggle while busy waits, and a second press is the same request")
      fixture.Overview._runWaitingToggle()
      Yunit.assert(!fixture.Overview.IsOpen() && fixture.Overview._waitingToggle = "open")
      fixture.Runtime.Busy := false
      fixture.Overview._runWaitingToggle()
      Yunit.assert(fixture.Overview.IsOpen() && fixture.Overview._waitingToggle = "" && !errors.Length && periods[1] = 25 && periods[periods.Length] = 0, "it opens when the action ends, and the timer stops")
      fixture.Runtime.Busy := true
      fixture.Overview.Toggle()
      Yunit.assert(fixture.Overview._waitingToggle = "close")
      fixture.Runtime.Busy := false
      fixture.Overview._runWaitingToggle()
      Yunit.assert(!fixture.Overview.IsOpen(), "a close waits too")
      fixture.Runtime.Busy := true
      fixture.Overview.Toggle()
      fixture.Overview._waitingToggleSince -= 9000
      fixture.Overview._runWaitingToggle()
      Yunit.assert(!fixture.Overview.IsOpen() && errors.Length = 1 && fixture.Overview._waitingToggle = "", "an action that never ends gives one message")
    } finally {
      fixture.Runtime.Busy := false
      fixture.Stop()
    }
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

  T18_CachedShowStateAndCloseDoNotReadAllWindows() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      reply := fixture.Overview.HandleCommand("GetWorkspaceOverviewState", Map("requestId", "cached-state"))
      Yunit.assert(reply["ok"] && reply["state"]["switchingEnabled"], "state must report the live switching capability")
      reply := fixture.Request("CloseWorkspaceOverview")
      Yunit.assert(reply["ok"] && !fixture.Overview.IsOpen(), "close must keep its normal cleanup")
      Yunit.assert(!fixture.Runtime.RefreshCount && !fixture.Runtime.DrainCount, "show, read state, and close must not add full scans or event drains")
    } finally fixture.Stop()
  }

  T19_CapturedChangesDrainBeforeTheRevisionCheck() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      payload := Map("requestId", "captured-change", "basedOnRevision", fixture.Overview.GetState()["commandRevision"], "workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId)
      fixture.Runtime.OnDrain := () => record.AssignWorkspace("workspace-2")
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(!reply["ok"] && reply["error"]["code"] = "stale-revision" && !fixture.Runtime.MoveCount, "a captured source-workspace change must invalidate the old command revision before mutation")
      Yunit.assert(fixture.Runtime.DrainCount = 1 && !fixture.Runtime.RefreshCount, "the overview must drain once instead of reading all windows")
    } finally fixture.Stop()
  }

  T20_StoppedRuntimeRejectsMutationsWithoutReadsAndStillCloses() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Runtime.SwitchingEnabled := false
      fixture.Runtime.LastSwitchError := "Native failure C:\Private\window-state.json ahk_id 12345"
      fixture.Overview.LastError := fixture.Runtime.LastSwitchError
      runtimeId := fixture.Runtime.Cache.GetByHwnd(1001).RuntimeRecordId
      for command in ["SwitchWorkspace", "FocusWorkspaceWindow", "MoveWorkspaceWindow"] {
        extras := command = "SwitchWorkspace" ? Map("workspaceId", "workspace-3") : command = "FocusWorkspaceWindow" ? Map("runtimeRecordId", runtimeId) : Map("workspaceId", "workspace-3", "runtimeRecordId", runtimeId)
        reply := fixture.Request(command, extras, "stopped-" command)
        Yunit.assert(!reply["ok"] && reply["error"]["code"] = "workspace-stopped" && !reply["state"]["switchingEnabled"], "stopped switching must reject " command " with its current capability")
        Yunit.assert(!InStr(jsongo.Stringify(reply), "Private") && !InStr(jsongo.Stringify(reply), "ahk_id"), "native failures must stay out of overview replies")
      }
      Yunit.assert(!fixture.Runtime.RefreshCount && !fixture.Runtime.DrainCount && !fixture.Runtime.MoveCount && !fixture.Runtime.FocusCount && !fixture.Runtime.SwitchCount, "disabled mutations must fail before scans, drains, or actions")
      stateReply := fixture.Overview.HandleCommand("GetWorkspaceOverviewState", Map("requestId", "stopped-state"))
      Yunit.assert(stateReply["ok"] && fixture.Request("CloseWorkspaceOverview")["ok"], "state and close must remain available after an engine failure")
    } finally fixture.Stop()
  }

  T21_BusyEventDrainCanRetryWithoutAMutation() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Runtime.DrainSettled := false
      extras := Map("workspaceId", "workspace-3", "runtimeRecordId", fixture.Runtime.Cache.GetByHwnd(1001).RuntimeRecordId)
      reply := fixture.Request("MoveWorkspaceWindow", extras, "drain-busy")
      Yunit.assert(!reply["ok"] && reply["error"]["code"] = "workspace-busy" && !fixture.Runtime.MoveCount && fixture.Overview.IsOpen(), "an unsettled event queue must reject a mutation without closing the overview")
      fixture.Runtime.DrainSettled := true
      reply := fixture.Request("MoveWorkspaceWindow", extras, "drain-busy")
      Yunit.assert(reply["ok"] && fixture.Runtime.MoveCount = 1 && fixture.Runtime.DrainCount = 2 && !fixture.Runtime.RefreshCount, "the same request may run once after the bounded drain settles")
    } finally fixture.Stop()
  }

  T22_DrainFailureReturnsOnlyASafeRuntimeMessage() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Runtime.OnDrain := FailSyntheticOverviewCapturedEvents.Bind(fixture.Runtime)
      reply := fixture.Request("SwitchWorkspace", Map("workspaceId", "workspace-3"))
      Yunit.assert(!reply["ok"] && !reply["state"]["switchingEnabled"] && !fixture.Runtime.SwitchCount, "a failed event drain must block the action")
      Yunit.assert(!InStr(jsongo.Stringify(reply), "Private") && InStr(reply["state"]["lastError"], "switching is stopped"), "a native queue error must use a safe overview error")
    } finally fixture.Stop()
  }

  T23_QueuedTitleChangeDoesNotRejectAWorkspaceClick() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      fixture.Runtime.OnDrain := () => record.DisplayTitle := "Changed while queued"
      payload := Map("requestId", "display-switch", "basedOnRevision", before["commandRevision"], "workspaceId", "workspace-4")
      reply := fixture.Overview.HandleCommand("SwitchWorkspace", payload)
      Yunit.assert(reply["ok"] && fixture.Runtime.SwitchCount = 1 && fixture.Runtime.DrainCount = 1, "a title event queued before a workspace click must not reject the switch")
      Yunit.assert(reply["modelRevision"] > before["modelRevision"] && !fixture.Overview.IsOpen(), "the accepted click must close the overview and return a newer display state")
    } finally fixture.Stop()
  }

  T24_DisplayChangesDoNotRejectAWindowFocusChoice() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      record := fixture.Runtime.Cache.GetByHwnd(1002)
      record.DisplayTitle := "Another tab"
      record.State.Observed["minimized"] := true
      payload := Map("requestId", "display-focus", "basedOnRevision", before["commandRevision"], "runtimeRecordId", record.RuntimeRecordId)
      reply := fixture.Overview.HandleCommand("FocusWorkspaceWindow", payload)
      Yunit.assert(reply["ok"] && fixture.Runtime.FocusCount = 1, "a display update or minimized state must not cancel a fresh focus choice")
    } finally fixture.Stop()
  }

  T25_ReusedWindowHandleRejectsTheOldRuntimeIdentity() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      oldRuntimeId := fixture.Runtime.Cache.GetByHwnd(1001).RuntimeRecordId
      fixture.Runtime.OnDrain := ReplaceSyntheticOverviewWindow.Bind(fixture.Runtime)
      payload := Map("requestId", "reused-move", "basedOnRevision", before["commandRevision"], "workspaceId", "workspace-3", "runtimeRecordId", oldRuntimeId)
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      Yunit.assert(!reply["ok"] && reply["error"]["code"] = "stale-revision" && !fixture.Runtime.MoveCount, "a reused HWND must not move the replacement window")
      Yunit.assert(fixture.Runtime.Cache.GetByHwnd(1001).RuntimeRecordId != oldRuntimeId, "the replacement must have a new runtime identity")
    } finally fixture.Stop()
  }

  T26_SlotChangesAndReopenedSessionsRejectOldCommands() {
    for changeKind in ["slot", "session"] {
      fixture := SyntheticOverviewFixture()
      try {
        fixture.Overview.Show()
        before := fixture.Overview.GetState()
        if (changeKind = "slot")
          fixture.Runtime.Model.SwapSlots("n", "e")
        else {
          fixture.Overview.Hide()
          fixture.Overview.Show()
        }
        payload := Map("requestId", "old-" changeKind, "basedOnRevision", before["commandRevision"], "workspaceId", "workspace-4")
        reply := fixture.Overview.HandleCommand("SwitchWorkspace", payload)
        Yunit.assert(!reply["ok"] && reply["error"]["code"] = "stale-revision" && !fixture.Runtime.SwitchCount, "a changed " changeKind " must reject a command from the old view")
      } finally fixture.Stop()
    }
  }

  T27_DisappearanceAndSupportChangesStillInvalidateCommands() {
    for changeKind in ["disappearance", "support"] {
      fixture := SyntheticOverviewFixture()
      try {
        fixture.Overview.Show()
        before := fixture.Overview.GetState()
        record := fixture.Runtime.Cache.GetByHwnd(1001)
        if (changeKind = "disappearance")
          fixture.Runtime.Cache.RemoveByHwnd(record.Hwnd)
        else
          record.SetClassification("unsupported", "Test window stopped responding")
        payload := Map("requestId", "changed-" changeKind, "basedOnRevision", before["commandRevision"], "workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId)
        reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
        Yunit.assert(!reply["ok"] && reply["error"]["code"] = "stale-revision" && !fixture.Runtime.MoveCount, "a real window " changeKind " must still invalidate the command")
      } finally fixture.Stop()
    }
  }

  T28_DiagnosticPushDoesNotChangeEitherRevisionOrRebuildTheGrid() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      stateCount := fixture.Host.States.Length
      fixture.Runtime.Diagnostics.Write("host.delivery", Map("result", "failed", "operation", "input"))
      fixture.Host.FireDiagnostics()
      after := fixture.Overview.GetState()
      Yunit.assert(before["modelRevision"] = after["modelRevision"] && before["commandRevision"] = after["commandRevision"], "diagnostics must not change either state revision")
      Yunit.assert(fixture.Host.States.Length = stateCount && fixture.Host.DiagnosticSnapshots.Length = 2 && !fixture.Runtime.RefreshCount, "journal pushes must use their separate channel without a state push or scan")
    } finally fixture.Stop()
  }

  T29_MoveJournalLinksTheRequestToItsConfirmedAssignmentAndTime() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      fixture.Runtime.OnMove := () => fixture.Runtime.ClockState["now"] := 1085
      reply := fixture.Request("MoveWorkspaceWindow", Map("workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId), "trace-move")
      entries := fixture.Runtime.Diagnostics.GetSnapshot()["entries"]
      entry := entries[entries.Length]
      details := entry["details"]
      Yunit.assert(reply["ok"] && entry["stage"] = "command.end" && entry["elapsedMs"] = 85, "the completed command must have its exact host duration")
      Yunit.assert(details["requestId"] = "trace-move" && details["sourceWorkspaceId"] = "workspace-1" && details["actualWorkspaceId"] = "workspace-3" && details["result"] = "confirmed", "a move log must show the source and confirmed destination, not only the requested destination")
      Yunit.assert(fixture.Runtime.MoveDiagnosticContext["requestId"] = "trace-move", "the request identity must reach the native transaction context")
    } finally fixture.Stop()
  }

  T30_StaleCommandJournalIncludesBothRevisionsAndTheRejection() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      record.AssignWorkspace("workspace-2")
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", Map("requestId", "trace-stale", "basedOnRevision", before["commandRevision"], "runtimeRecordId", record.RuntimeRecordId, "workspaceId", "workspace-3"))
      entries := fixture.Runtime.Diagnostics.GetSnapshot()["entries"]
      details := entries[entries.Length]["details"]
      Yunit.assert(!reply["ok"] && details["result"] = "rejected" && details["errorCode"] = "stale-revision", "a stale action must have a linked rejection, not a successful move record")
      Yunit.assert(details["requestedRevision"] < details["currentRevision"] && details["actualWorkspaceId"] = "workspace-2", "the rejection must show the current revision and actual assignment")
    } finally fixture.Stop()
  }

  T31_FailedMoveJournalNeverReportsItsRequestedDestinationAsActual() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Runtime.MoveFails := true
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      reply := fixture.Request("MoveWorkspaceWindow", Map("workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId), "trace-failed")
      entries := fixture.Runtime.Diagnostics.GetSnapshot()["entries"]
      details := entries[entries.Length]["details"]
      Yunit.assert(!reply["ok"] && details["result"] = "rejected" && details["actualWorkspaceId"] = "workspace-1" && details["destinationWorkspaceId"] = "workspace-3", "a failed move must retain the actual source separately from the requested destination")
      Yunit.assert(!InStr(details["reason"], "Private") && !InStr(details["reason"], "99999"), "diagnostic error text must be safe for the overview bridge")
      Yunit.assert(!InStr(reply["error"]["message"], "Private") && !InStr(reply["error"]["message"], "99999"), "command replies must not add private paths to the frontend journal")
    } finally fixture.Stop()
  }

  T32_ActionKeysAndDiagnosticsSurviveClosingAndReopening() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Overview.HandleInput("confirm", "e")
      sequence := fixture.Runtime.Diagnostics.GetSnapshot()["sequence"]
      fixture.Overview.Hide()
      fixture.Runtime.Diagnostics.Write("failure", Map("reason", "background verification failed"), -1, "error")
      fixture.Overview.Show()
      fixture.Host.FireDiagnostics()
      snapshot := fixture.Host.DiagnosticSnapshots[fixture.Host.DiagnosticSnapshots.Length]
      Yunit.assert(fixture.Host.LastInputKey = "e" && snapshot["sequence"] > sequence, "only the action key must reach input diagnostics and history must survive reopen")
      foundFailure := false
      for entry in snapshot["entries"]
        foundFailure := foundFailure || entry["stage"] = "failure"
      Yunit.assert(foundFailure, "background failures captured while hidden must appear after reopen")
    } finally fixture.Stop()
  }

  T33_FailedDiagnosticOutputDoesNotChangeTheCommandResult() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      fixture.Overview.OnDiagnostics := (snapshot) => Integer("failed diagnostic output")
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      reply := fixture.Request("MoveWorkspaceWindow", Map("workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId), "trace-output-failed")
      fixture.Host.FireDiagnostics()
      Yunit.assert(reply["ok"] && record.WorkspaceId = "workspace-3" && fixture.Overview.LastError = "", "a failed journal output must not undo the command or change its UI error")
    } finally fixture.Stop()
  }

  T34_ReplayedRequestsAreNotReportedAsAnotherMove() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      payload := Map("requestId", "trace-replay", "basedOnRevision", fixture.Overview.GetState()["commandRevision"], "workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId)
      fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload)
      entries := fixture.Runtime.Diagnostics.GetSnapshot()["entries"]
      details := entries[entries.Length]["details"]
      Yunit.assert(fixture.Runtime.MoveCount = 1 && details["replayed"] && InStr(details["result"], "no command repeated"), "cached replies must be distinct from another actual move")
    } finally fixture.Stop()
  }

  T35_LiveBusyActivityUsesItsOwnTimerAndKeepsBothRevisions() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      stateCount := fixture.Host.States.Length
      fixture.Runtime.Busy := true
      fixture.Runtime.ActivitySequence += 1
      fixture.Runtime.OnActivityChanged.Call()
      fixture.Host.FireActivity()
      activity := fixture.Host.Activities[fixture.Host.Activities.Length]
      Yunit.assert(activity["busy"] && activity["phase"] = "verify" && fixture.Host.States.Length = stateCount, "busy must arrive through the independent activity channel without a state push")
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", Map("requestId", "busy-live", "basedOnRevision", before["commandRevision"], "runtimeRecordId", fixture.Runtime.Cache.GetByHwnd(1001).RuntimeRecordId, "workspaceId", "workspace-3"))
      Yunit.assert(!reply["ok"] && reply["error"]["code"] = "workspace-busy" && !fixture.Runtime.MoveCount && !fixture.Runtime.RefreshCount, "the host must keep rejecting busy mutations before any read or move")
      Yunit.assert(reply["state"]["modelRevision"] = before["modelRevision"] && reply["state"]["commandRevision"] = before["commandRevision"], "live activity must not invalidate a command revision")
      fixture.Runtime.Busy := false
      fixture.Runtime.SwitchingEnabled := false
      fixture.Runtime.ActivitySequence += 1
      fixture.Runtime.OnActivityChanged.Call()
      fixture.Host.FireActivity()
      activity := fixture.Host.Activities[fixture.Host.Activities.Length]
      Yunit.assert(!activity["busy"] && !activity["switchingEnabled"], "idle after a failure must not advertise live switching capability")
    } finally {
      fixture.Runtime.Busy := false
      fixture.Stop()
    }
  }
  T36_CommandDefersModelAndJournalPushesUntilItsReplyExists() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      counts := Map("states", fixture.Host.States.Length, "diagnostics", fixture.Host.DiagnosticSnapshots.Length)
      fixture.Runtime.OnMove := () => TrySyntheticOverviewMidCommandPush(fixture, counts)
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      reply := fixture.Request("MoveWorkspaceWindow", Map("workspaceId", "workspace-3", "runtimeRecordId", record.RuntimeRecordId), "scoped-move")
      Yunit.assert(reply["ok"] && counts["unchanged"], "state and journal timers must not do full output work inside a command")
      Yunit.assert(!fixture.Overview._commandScopeDepth && IsObject(fixture.Host.Scheduled) && IsObject(fixture.Host.DiagnosticScheduled), "the final reply must release and schedule the combined output")
    } finally fixture.Stop()
  }

  T41_ResizeIsV2OnlyAndPinsTheSendingViewAndOriginalFrame() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.Show()
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      record.State.Observed["resizable"] := true
      foreground := fixture.Runtime.ForegroundId
      state := fixture.Overview.GetState()
      initialRect := Map("left", 100, "top", 80, "width", 400, "height", 300)
      resize := Map("monitorKey", "monitor-a", "left", 100, "top", 80, "width", 500, "height", 320, "expected", initialRect)
      payload := Map("requestId", "resize-v2", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", record.RuntimeRecordId, "workspaceId", record.WorkspaceId, "resize", resize)
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      Yunit.assert(!fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)["ok"] && !fixture.Runtime.ResizeCount)
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.ResizeGesture := "alt-right"
      state := fixture.Overview.GetState()
      Yunit.assert(state["resizeGesture"] = "alt-right" && state["workspaces"][1]["windows"][1]["canResize"])
      payload["basedOnRevision"] := state["commandRevision"]
      focusReads := fixture.Runtime.CaptureFocusCount
      drains := fixture.Runtime.DrainCount
      staged := fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)
      Yunit.assert(staged["ok"] && staged["state"]["draftCount"] = 1 && staged["state"]["workspaces"][1]["windows"][1]["geometry"]["width"] = 500)
      Yunit.assert(!fixture.Runtime.ResizeCount && !fixture.Runtime.DraftApplyCount && fixture.Runtime.CaptureFocusCount = focusReads && fixture.Runtime.DrainCount = drains)
      Yunit.assert(fixture.Runtime.ForegroundId = foreground && fixture.Overview.IsOpen())
      Yunit.assert(fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)["ok"] && !fixture.Runtime.DraftApplyCount, "a duplicate resize does not apply or restage the draft")
      payload["basedOnRevision"] := staged["state"]["commandRevision"]
      payload["requestId"] := "resize-wrong-monitor"
      sender["key"] := "monitor-b"
      Yunit.assert(!fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)["ok"])
      sender["key"] := "monitor-a"
      payload["requestId"] := "resize-wrong-session"
      payload["overviewSessionId"] += 1
      Yunit.assert(!fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)["ok"])
      payload["overviewSessionId"] := state["overviewSessionId"]
      payload["requestId"] := "resize-with-quasi-rectangle"
      initialRect["width"] := 400.5
      Yunit.assert(!fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)["ok"])
      Yunit.assert(!fixture.Runtime.ResizeCount && fixture.Runtime.SwitchingEnabled)
      Yunit.assert(fixture.Overview.ApplyAndHide())
      pinned := fixture.Runtime.LastDraft["edits"][record.RuntimeRecordId]
      Yunit.assert(fixture.Runtime.DraftApplyCount = 1 && pinned["workRight"] = 1000 && pinned["expected"]["width"] = 400 && !resize.Has("workRight"))
    } finally fixture.Stop()
  }

  T42_V2FocusHistorySurvivesShellFocusAndDoesNotChangeTheCommandRevision() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Runtime.ForegroundId := ""
      north := fixture.Runtime.Model.GetWorkspace("workspace-1")
      recent := fixture.Runtime.Cache.GetByHwnd(1001)
      neighbor := fixture.Runtime.AddWindow(1003, "workspace-1", "Another editor")
      north.FocusHistory := [neighbor.RuntimeRecordId, recent.RuntimeRecordId]
      fixture.Overview.Show()
      before := fixture.Overview.GetState()
      byRank := Map()
      for record in before["workspaces"][1]["windows"]
        byRank[record["runtimeRecordId"]] := record["focusRank"]
      Yunit.assert(before["activeWindowRuntimeId"] = "" && byRank[neighbor.RuntimeRecordId] = 1 && byRank[recent.RuntimeRecordId] = 2)
      Yunit.assert(before["workspaces"][3]["windows"][1]["focusRank"] = 1, "inactive workspaces keep their own history")
      north.FocusHistory := [recent.RuntimeRecordId, neighbor.RuntimeRecordId]
      after := fixture.Overview.GetState()
      Yunit.assert(after["modelRevision"] > before["modelRevision"] && after["commandRevision"] = before["commandRevision"])
    } finally fixture.Stop()
  }

  T43_V2SnapIsOffByDefaultAndIndependentOfWinDrag() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.ReadMoveSnap := () => Map("enabled", true, "distance", 18, "neighborEnabled", true, "neighborDistance", 30)
      fixture.Overview.Show()
      legacy := fixture.Overview.GetState()["moveSnap"]
      Yunit.assert(legacy["enabled"] && legacy["distance"] = 18 && legacy["neighborDistance"] = 30)
      fixture.Overview.UseOverviewV2 := true
      overview := fixture.Overview.GetState()["moveSnap"]
      Yunit.assert(!overview["enabled"] && !overview["neighborEnabled"] && overview["distance"] = 8)
      fixture.Overview.OverviewSnapEnabled := true
      fixture.Overview.OverviewSnapThreshold := 6
      overview := fixture.Overview.GetState()["moveSnap"]
      Yunit.assert(overview["enabled"] && overview["neighborEnabled"] && overview["distance"] = 6 && overview["neighborDistance"] = 6)
      fixture.Overview.OverviewSnapThreshold := 0
      overview := fixture.Overview.GetState()["moveSnap"]
      Yunit.assert(!overview["enabled"] && !overview["neighborEnabled"])
    } finally fixture.Stop()
  }

  T44_V2MoveAndResizeComposeAndApplyOnceWhenSelectingTheStagedWindow() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      record.State.Observed["resizable"] := true
      fixture.Overview.Show()
      initial := fixture.Overview.GetState()
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      placement := Map("monitorKey", "monitor-a", "left", 200, "top", 120, "width", 400, "height", 300)
      payload := Map("requestId", "draft-move", "basedOnRevision", initial["commandRevision"], "overviewSessionId", initial["overviewSessionId"],
        "runtimeRecordId", record.RuntimeRecordId, "workspaceId", "workspace-2", "placement", placement)
      focusReads := fixture.Runtime.CaptureFocusCount
      drains := fixture.Runtime.DrainCount
      moved := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)
      Yunit.assert(moved["ok"] && moved["state"]["workspaces"][1]["windows"].Length = 0 && moved["state"]["workspaces"][2]["windowCount"] = 1)
      stagedFrame := moved["state"]["workspaces"][2]["windows"][1]["geometry"]
      Yunit.assert(stagedFrame["left"] = 200 && record.WorkspaceId = "workspace-1" && !fixture.Runtime.MoveCount)
      Yunit.assert(fixture.Host.States[fixture.Host.States.Length]["draftCount"] = 1, "all views receive the same staged state")
      payload := Map("requestId", "draft-resize", "basedOnRevision", moved["state"]["commandRevision"], "overviewSessionId", initial["overviewSessionId"],
        "runtimeRecordId", record.RuntimeRecordId, "workspaceId", "workspace-2", "resize", Map("monitorKey", "monitor-a", "left", 200, "top", 120, "width", 500, "height", 320, "expected", stagedFrame))
      resized := fixture.Overview.HandleCommand("ResizeWorkspaceWindow", payload, sender)
      Yunit.assert(resized["ok"] && resized["state"]["draftCount"] = 1 && resized["state"]["workspaces"][2]["windows"][1]["geometry"]["width"] = 500)
      Yunit.assert(fixture.Runtime.CaptureFocusCount = focusReads && fixture.Runtime.DrainCount = drains && !fixture.Runtime.DraftApplyCount)
      fixture.Runtime.DraftRefuses := true
      failed := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", record.RuntimeRecordId), "refuse-draft")
      Yunit.assert(!failed["ok"] && failed["state"]["draftCount"] = 1 && fixture.Overview.IsOpen() && !fixture.Host.HideCount)
      fixture.Runtime.DraftRefuses := false
      committed := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", record.RuntimeRecordId), "commit-draft")
      Yunit.assert(committed["ok"] && !fixture.Overview.IsOpen() && committed["state"]["draftCount"] = 0 && fixture.Host.RevealCount = 1)
      applied := fixture.Runtime.LastDraft["edits"][record.RuntimeRecordId]
      Yunit.assert(applied["sourceWorkspaceId"] = "workspace-1" && applied["workspaceId"] = "workspace-2" && applied["expected"]["left"] = 100 && applied["expected"]["width"] = 400)
      Yunit.assert(applied["left"] = 200 && applied["width"] = 500 && fixture.Runtime.LastDraft["focusRuntimeId"] = record.RuntimeRecordId && fixture.Runtime.LastDraft["workspaceId"] = "workspace-2")
      Yunit.assert(fixture.Runtime.DraftApplyCount = 2 && !fixture.Runtime.RestoreCount && !fixture.Runtime.FocusCount)
    } finally fixture.Stop()
  }

  T45_V2DraftUsesDeferredGeometryAndInternalHideDiscardsWithoutApply() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      record := fixture.Runtime.Cache.GetByHwnd(1001)
      record.State.Observed["resizable"] := true
      fixture.Runtime.Deferred[record.RuntimeRecordId] := Map("left", 200, "top", 120, "width", 450, "height", 350)
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      card := state["workspaces"][1]["windows"][1]
      Yunit.assert(card["canResize"] && card["geometry"]["width"] = 450)
      placement := Map("monitorKey", "monitor-a", "left", 250, "top", 130, "width", 450, "height", 350)
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      payload := Map("requestId", "deferred-move", "basedOnRevision", state["commandRevision"], "runtimeRecordId", record.RuntimeRecordId, "workspaceId", "workspace-1", "placement", placement)
      Yunit.assert(!fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)["ok"], "every v2 edit must name its open session")
      payload["overviewSessionId"] := state["overviewSessionId"]
      Yunit.assert(fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)["ok"])
      fixture.Overview.Hide()
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      Yunit.assert(!fixture.Runtime.DraftApplyCount && state["draftCount"] = 0 && state["workspaces"][1]["windows"][1]["geometry"]["left"] = 200)
      Yunit.assert(!fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)["ok"], "a previous session cannot replay an edit")
    } finally fixture.Stop()
  }

  T66_OnlyAcceptedUserExitsRevealTheDesktop() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.Show()
      fixture.Overview.Hide()
      Yunit.Assert(!fixture.Host.RevealCount, "internal hide must not animate")
      fixture.Overview.Show()
      ; A Close without changes moves no windows. It hides at once and restores focus without a cover.
      restores := fixture.Runtime.RestoreCount
      Yunit.Assert(fixture.Overview.ApplyAndHide() && !fixture.Host.RevealCount && !fixture.Runtime.SwitchCount && fixture.Runtime.RestoreCount = restores + 1)
      fixture.Overview.Show()
      Yunit.Assert(fixture.Overview.ApplyAndSwitch("workspace-2") && fixture.Host.RevealCount = 1 && fixture.Runtime.SwitchCount = 1)
      fixture.Overview.UseOverviewV2 := false
      fixture.Overview.Show()
      Yunit.Assert(fixture.Request("SwitchWorkspace", Map("workspaceId", "workspace-3"))["ok"] && fixture.Host.RevealCount = 1, "legacy exits still hide at once")
    } finally fixture.Stop()
  }

  T67a_AnExitReadsTheRevisionWithoutAFullSnapshot() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.Show()
      overview := fixture.Overview
      full := overview.GetState()
      lastState := overview._lastState
      light := overview.GetState(false, true)
      Yunit.Assert(light["commandRevision"] = full["commandRevision"] && overview._lastState = lastState, "the same state has the same revision, and the light read replaces nothing")
      overview._draftRevision += 1
      Yunit.Assert(overview.GetState(false, true)["commandRevision"] = full["commandRevision"] + 1, "a change still makes an old request stale")
    } finally fixture.Stop()
  }

  T67_V2ExitWaitsForBlackBeforeDrainAndClosesOnlyAfterCommit() {
    fixture := SyntheticOverviewFixture()
    try {
      fixture.Overview.UseOverviewV2 := true
      fixture.Overview.Show()
      fixture.Host.TransitionAllowed := false
      reply := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", fixture.Runtime.ForegroundId), "no-black")
      Yunit.Assert(!reply["ok"] && fixture.Overview.IsOpen() && !fixture.Runtime.FocusCount && !fixture.Runtime.DrainCount)
      fixture.Host.TransitionAllowed := true
      fixture.Runtime.OnDrain := (*) => Yunit.Assert(fixture.Host.Black, "check window events only after black")
      fixture.Runtime.FocusFails := true
      reply := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", fixture.Runtime.ForegroundId), "under-black-refused")
      Yunit.Assert(!reply["ok"] && fixture.Overview.IsOpen() && !fixture.Host.Black && fixture.Host.RevealRefusalCount = 1 && !fixture.Host.RevealCount)
      fixture.Runtime.FocusFails := false
      reply := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", fixture.Runtime.ForegroundId), "under-black-accepted")
      Yunit.Assert(reply["ok"] && !fixture.Overview.IsOpen() && fixture.Host.RevealCount = 1)
      fixture.Overview.Show()
      fixture.Runtime.DrainSettled := false
      reply := fixture.Request("FocusWorkspaceWindow", Map("runtimeRecordId", fixture.Runtime.ForegroundId), "under-black-events")
      Yunit.Assert(reply["ok"] && !fixture.Overview.IsOpen() && fixture.Host.RevealCount = 2, "window events that keep coming do not refuse the exit")
      fixture.Runtime.DrainSettled := true
      fixture.Overview.Show()
      fixture.Host.TransitionAllowed := false
      reply := fixture.Request("CloseWorkspaceOverview", 0, "safe-close-no-layer")
      Yunit.Assert(reply["ok"] && !fixture.Overview.IsOpen() && fixture.Runtime.RestoreCount = 1 && !fixture.Host.Black, "a clean close needs no cover, so it hides and restores focus even when a cover is unavailable")
    } finally fixture.Stop()
  }

  T46_V2StagesNestedTilesAndFloatingFramesWithoutNativeChanges() {
    fixture := SyntheticOverviewFixture()
    try {
      runtime := fixture.Runtime
      fixture.Overview.UseOverviewV2 := true
      first := runtime.Cache.GetByHwnd(1001)
      second := runtime.AddWindow(1003, "workspace-1", "Terminal")
      third := runtime.Cache.GetByHwnd(1002)
      for record in [first, second, third]
        record.State.Observed["resizable"] := true
      fixture.Overview.Show()
      initial := fixture.Overview.GetState()
      sender := Map("key", "monitor-a", "left", 0, "top", 0, "width", 1000, "height", 800, "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      firstLeaf := Map("windowId", first.RuntimeRecordId)
      secondLeaf := Map("windowId", second.RuntimeRecordId)
      thirdLeaf := Map("windowId", third.RuntimeRecordId)
      nested := Map("axis", "y", "share", 500, "first", secondLeaf, "second", thirdLeaf)
      root := Map("axis", "x", "share", 600, "first", firstLeaf, "second", nested)
      update := Map("workspaceId", "workspace-1", "enabled", true, "root", root)
      move := Map("workspaceId", "workspace-1", "runtimeRecordId", third.RuntimeRecordId)
      payload := Map("requestId", "nested", "basedOnRevision", initial["commandRevision"], "overviewSessionId", initial["overviewSessionId"], "monitorKey", "monitor-a", "updates", [update], "move", move)
      Yunit.assert(!initial["tileEditingEnabled"] && !fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)["ok"], "native tiling is off by default")

      runtime.TilingEnabled := true
      initial := fixture.Overview.GetState()
      payload["basedOnRevision"] := initial["commandRevision"]
      focusReads := runtime.CaptureFocusCount
      staged := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(staged["ok"] && initial["tileEditingEnabled"] && staged["state"]["draftCount"] = 3, "three frames stage as one tile layout")
      Yunit.assert(third.WorkspaceId = "workspace-3" && runtime.CaptureFocusCount = focusReads && !runtime.DrainCount && !runtime.DraftApplyCount)
      state := staged["state"]
      Yunit.assert(state["workspaces"][1]["tileLayouts"][1]["root"]["second"]["second"]["windowId"] = third.RuntimeRecordId)
      wrongSender := sender.Clone()
      wrongSender["key"] := "monitor-b"
      Yunit.assert(!fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, wrongSender)["ok"], "a cached request must still match the sending monitor")

      replacement := Map("axis", "x", "share", 550, "first", firstLeaf, "second", secondLeaf)
      newMove := move.Clone()
      newMove["placement"] := Map("monitorKey", "monitor-a", "left", 120, "top", 140, "width", 360, "height", 220)
      payload := Map("requestId", "float", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "monitorKey", "monitor-a",
        "updates", [Map("workspaceId", "workspace-1", "enabled", true, "root", replacement)], "move", newMove)
      floated := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(floated["ok"] && !runtime.DraftApplyCount, "floating and its collapsed tree stage together")
      Yunit.assert(fixture.Overview.ApplyAndHide(), "normal close commits the complete draft")
      applied := runtime.LastDraft
      Yunit.assert(runtime.DraftApplyCount = 1 && applied["layouts"]["workspace-1"]["monitor-a"]["root"]["share"] = 550)
      Yunit.assert(applied["edits"][first.RuntimeRecordId]["width"] = 550 && applied["edits"][second.RuntimeRecordId]["left"] = 550)
      floatedFrame := applied["edits"][third.RuntimeRecordId]
      Yunit.assert(floatedFrame["width"] = 360 && floatedFrame["layoutKind"] = "float" && floatedFrame["sourceWorkspaceId"] = "workspace-3")
    } finally fixture.Stop()
  }

  ; A strict tile layout keeps its mode in the draft and the applied layout. A window cannot float into it.
  T46b_V2StrictTilesRefuseAFloatingWindow() {
    fixture := SyntheticOverviewFixture()
    try {
      runtime := fixture.Runtime
      fixture.Overview.UseOverviewV2 := true
      runtime.TilingEnabled := true
      first := runtime.Cache.GetByHwnd(1001)
      second := runtime.AddWindow(1003, "workspace-1", "Terminal")
      outsider := runtime.Cache.GetByHwnd(1002)
      for record in [first, second, outsider]
        record.State.Observed["resizable"] := true
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      sender := Map("key", "monitor-a", "left", 0, "top", 0, "width", 1000, "height", 800, "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      root := Map("axis", "x", "share", 500, "first", Map("windowId", first.RuntimeRecordId), "second", Map("windowId", second.RuntimeRecordId))
      payload := Map("requestId", "strict-on", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "monitorKey", "monitor-a",
        "updates", [Map("workspaceId", "workspace-1", "enabled", true, "root", root, "mode", "strict")])
      staged := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(staged["ok"] && staged["state"]["workspaces"][1]["tileLayouts"][1]["mode"] = "strict", "the draft shows the strict mode")
      state := staged["state"]
      move := Map("workspaceId", "workspace-1", "runtimeRecordId", outsider.RuntimeRecordId, "placement", Map("monitorKey", "monitor-a", "left", 100, "top", 100, "width", 300, "height", 200))
      payload := Map("requestId", "strict-float", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "monitorKey", "monitor-a",
        "updates", [Map("workspaceId", "workspace-1", "enabled", true, "root", root)], "move", move)
      refused := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(!refused["ok"] && InStr(refused["error"]["message"], "strict"), "a window cannot float in a strict workspace")
      badMode := Map("requestId", "bad-mode", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "monitorKey", "monitor-a",
        "updates", [Map("workspaceId", "workspace-1", "enabled", true, "root", root, "mode", "loose")])
      Yunit.assert(!fixture.Overview.HandleCommand("StageWorkspaceLayout", badMode, sender)["ok"], "an unknown mode is refused")
      Yunit.assert(fixture.Overview.ApplyAndHide())
      Yunit.assert(runtime.LastDraft["layouts"]["workspace-1"]["monitor-a"]["mode"] = "strict", "the apply step gets the strict mode")
    } finally fixture.Stop()
  }

  T47_V2RejectsForeignTreeLeavesAndRestoresFreeformWhenDisabled() {
    fixture := SyntheticOverviewFixture()
    try {
      runtime := fixture.Runtime
      fixture.Overview.UseOverviewV2 := true
      runtime.TilingEnabled := true
      current := runtime.Cache.GetByHwnd(1001)
      current.State.Observed["resizable"] := true
      outsider := runtime.Cache.GetByHwnd(1002)
      runtime.TileRoots["workspace-1|monitor-a"] := Map("windowId", current.RuntimeRecordId)
      runtime.FloatingFrames[current.RuntimeRecordId] := Map("left", 140, "top", 120, "width", 440, "height", 320)
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      for card in state["workspaces"][1]["windows"] {
        if (card["runtimeRecordId"] = current.RuntimeRecordId)
          Yunit.assert(card["floatGeometry"]["width"] = 440, "a tiled card carries the frame it had before its tile")
      }
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      payload := Map("requestId", "foreign-tile", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "monitorKey", "monitor-a",
        "updates", [Map("workspaceId", "workspace-1", "enabled", true, "root", Map("windowId", outsider.RuntimeRecordId))])
      rejected := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(!rejected["ok"] && !rejected["state"]["draftCount"] && !runtime.DraftApplyCount)
      payload["requestId"] := "untile"
      payload["updates"] := [Map("workspaceId", "workspace-1", "enabled", false, "root", "")]
      staged := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(staged["ok"] && !staged["state"]["workspaces"][1]["tileLayouts"].Length)
      Yunit.assert(staged["state"]["workspaces"][1]["windows"][1]["geometry"]["left"] = 140 && !runtime.DraftApplyCount)
      Yunit.assert(fixture.Overview.ApplyAndHide() && runtime.LastDraft["edits"][current.RuntimeRecordId]["layoutKind"] = "float")
    } finally fixture.Stop()
  }

  T51_TurningTilingOnFloatsAnEarlierPlainEdit() {
    fixture := SyntheticOverviewFixture()
    try {
      runtime := fixture.Runtime
      fixture.Overview.UseOverviewV2 := true
      runtime.TilingEnabled := true
      tiled := runtime.Cache.GetByHwnd(1001)
      tiled.State.Observed["resizable"] := true
      outsider := runtime.Cache.GetByHwnd(1002)
      outsider.AssignWorkspace("workspace-1")
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      sender := Map("key", "monitor-a", "left", 0, "top", 0, "width", 1000, "height", 800, "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      frame := SyntheticOverviewTestCardFrame(state, outsider.RuntimeRecordId)
      placement := Map("monitorKey", "monitor-a", "left", frame["left"] + 30, "top", frame["top"], "width", frame["width"], "height", frame["height"])
      payload := Map("requestId", "plain", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", outsider.RuntimeRecordId, "workspaceId", "workspace-1", "placement", placement)
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)
      Yunit.assert(reply["ok"] && fixture.Overview._draft[outsider.RuntimeRecordId].Get("layoutKind", "") = "", "a move on a freeform workspace is a plain edit")
      state := reply["state"]
      update := Map("workspaceId", "workspace-1", "enabled", true, "root", Map("windowId", tiled.RuntimeRecordId))
      payload := Map("requestId", "tiles-on", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "monitorKey", "monitor-a", "updates", [update])
      staged := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(staged["ok"], "tiling turns on: " staged.Get("error", Map()).Get("message", ""))
      Yunit.assert(fixture.Overview._draft[outsider.RuntimeRecordId]["layoutKind"] = "float", "the earlier plain edit now floats, so the apply step accepts it")
    } finally fixture.Stop()
  }

  T50_AWindowThatRefusedItsTileShowsWhereItIs() {
    fixture := SyntheticOverviewFixture()
    try {
      runtime := fixture.Runtime
      fixture.Overview.UseOverviewV2 := true
      runtime.TilingEnabled := true
      activeId := runtime.Model.GetActiveWorkspaceId()
      record := runtime.Cache.GetByHwnd(1001)
      record.AssignWorkspace(activeId)
      record.State.Observed["visible"] := true
      record.State.Observed["minimized"] := false
      record.State.Observed["maximized"] := false
      runtime.TileRoots[activeId "|monitor-a"] := Map("windowId", record.RuntimeRecordId)
      record.State.Observed["geometry"] := Map("left", 300, "top", 120, "width", 400, "height", 300)
      card := SyntheticOverviewTestCard(fixture.Overview.GetState(), record.RuntimeRecordId)
      Yunit.assert(card["geometry"]["left"] = 300 && card["geometry"]["width"] = 400, "the card shows the real frame, not the tile")
      Yunit.assert(card.Get("tileMismatch", false) && InStr(card["title"], "did not fit its tile"), "the card is marked")
      ; A terminal that rounds its size by a few pixels still counts as in its tile.
      record.State.Observed["geometry"] := Map("left", 0, "top", 0, "width", 994, "height", 789)
      card := SyntheticOverviewTestCard(fixture.Overview.GetState(), record.RuntimeRecordId)
      Yunit.assert(!card.Get("tileMismatch", false) && card["geometry"]["width"] = 1000 && !InStr(card["title"], "did not fit"), "a window in its tile shows the tile frame without a mark")
    } finally fixture.Stop()
  }

  T49_MaximizedCardOnATileStagesARestore() {
    fixture := SyntheticOverviewFixture()
    try {
      runtime := fixture.Runtime
      fixture.Overview.UseOverviewV2 := true
      runtime.TilingEnabled := true
      record := runtime.Cache.GetByHwnd(1001)
      record.State.Observed["resizable"] := true
      record.State.Observed["maximized"] := true
      record.State.Observed["geometry"] := Map("left", 0, "top", 0, "width", 1000, "height", 800)
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      Yunit.assert(SyntheticOverviewTestCard(state, record.RuntimeRecordId)["maximized"] && SyntheticOverviewTestCard(state, record.RuntimeRecordId)["canResize"])
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      update := Map("workspaceId", record.WorkspaceId, "enabled", true, "root", Map("windowId", record.RuntimeRecordId))
      payload := Map("requestId", "tile-maximized", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "monitorKey", "monitor-a", "updates", [update])
      reply := fixture.Overview.HandleCommand("StageWorkspaceLayout", payload, sender)
      Yunit.assert(reply["ok"], "a maximized window can take a tile: " reply.Get("error", Map()).Get("message", ""))
      edit := fixture.Overview._draft[record.RuntimeRecordId]
      Yunit.assert(edit["layoutKind"] = "tile" && edit["restoreMaximized"], "the apply step must restore the window before it takes the tile")
      Yunit.assert(!SyntheticOverviewTestCard(reply["state"], record.RuntimeRecordId)["maximized"], "the card shows the normal tile frame")
    } finally fixture.Stop()
  }

  T48b_AWindowMovedToAnotherWorkspaceIsDrawnOnTopThere() {
    frame := Map("left", 10, "top", 10, "width", 300, "height", 200)
    card := (id) => Map("runtimeRecordId", id, "geometry", frame.Clone(), "isActive", false, "focusRank", 0)
    base := Map("activeWindowRuntimeId", "", "workspaces", [
      Map("id", "east", "windows", [card("moved"), card("east-other")]),
      Map("id", "north", "windows", [card("north-big"), card("north-small")])])
    projector := {_draft: Map("moved", Map("workspaceId", "north", "left", 40, "top", 40, "width", 300, "height", 200)), _layoutDraft: Map()}
    projector.base := SyntheticWorkspaceOverviewRuntime.Prototype
    state := projector._projectDraft(base)
    north := state["workspaces"][2]["windows"]
    Yunit.assert(north.Length = 3 && north[3]["runtimeRecordId"] = "moved" && north[3].Get("stagedMove", false) && !north[1].Has("stagedMove"), "the moved card is last, so it is drawn above the cards of its new workspace")
    Yunit.assert(state["workspaces"][1]["windows"].Length = 1, "the moved card leaves its old workspace")
  }

  T48_PlainMoveIntoOrOutOfLiveTilesFloatsOverThem() {
    fixture := SyntheticOverviewFixture()
    try {
      runtime := fixture.Runtime
      fixture.Overview.UseOverviewV2 := true
      runtime.TilingEnabled := true
      tiled := runtime.Cache.GetByHwnd(1001)
      tiled.State.Observed["resizable"] := true
      outsider := runtime.Cache.GetByHwnd(1002)
      runtime.TileRoots["workspace-1|monitor-a"] := Map("windowId", tiled.RuntimeRecordId)
      fixture.Overview.Show()
      state := fixture.Overview.GetState()
      sender := Map("key", "monitor-a", "workLeft", 0, "workTop", 0, "workWidth", 1000, "workHeight", 800)
      frame := SyntheticOverviewTestCardFrame(state, outsider.RuntimeRecordId)
      placement := Map("monitorKey", "monitor-a", "left", 300, "top", 200, "width", frame["width"], "height", frame["height"])
      payload := Map("requestId", "float-in", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", outsider.RuntimeRecordId, "workspaceId", "workspace-1", "placement", placement)
      reply := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)
      Yunit.assert(reply["ok"], "a plain move into a workspace with tiles must float over the tiles: " reply.Get("error", Map()).Get("message", ""))
      Yunit.assert(fixture.Overview._draft[outsider.RuntimeRecordId]["layoutKind"] = "float" && fixture.Overview._draft[outsider.RuntimeRecordId]["workspaceId"] = "workspace-1")
      state := reply["state"]
      tiledFrame := SyntheticOverviewTestCardFrame(state, tiled.RuntimeRecordId)
      placement := Map("monitorKey", "monitor-a", "left", tiledFrame["left"], "top", tiledFrame["top"], "width", tiledFrame["width"], "height", tiledFrame["height"])
      payload := Map("requestId", "tile-out", "basedOnRevision", state["commandRevision"], "overviewSessionId", state["overviewSessionId"], "runtimeRecordId", tiled.RuntimeRecordId, "workspaceId", "workspace-3", "placement", placement)
      refused := fixture.Overview.HandleCommand("MoveWorkspaceWindow", payload, sender)
      Yunit.assert(!refused["ok"] && InStr(refused["error"]["message"], "out of its tile"), "a window in a tile must leave the tile tree first")
      Yunit.assert(fixture.Overview.ApplyAndHide() && runtime.LastDraft["edits"][outsider.RuntimeRecordId]["layoutKind"] = "float", "the floating move is applied")
    } finally fixture.Stop()
  }
}


SyntheticOverviewTestCard(state, runtimeRecordId) {
  for workspace in state["workspaces"] {
    for window in workspace["windows"] {
      if (window["runtimeRecordId"] = runtimeRecordId)
        return window
    }
  }
  throw Error("The test card is missing")
}

SyntheticOverviewTestCardFrame(state, runtimeRecordId) {
  for workspace in state["workspaces"] {
    for window in workspace["windows"] {
      if (window["runtimeRecordId"] = runtimeRecordId)
        return window["geometry"]
    }
  }
  throw Error("The test card is missing")
}

TrySyntheticOverviewMidCommandPush(fixture, counts) {
  fixture.Overview._pushState()
  fixture.Overview._flushDiagnostics()
  counts["unchanged"] := fixture.Host.States.Length = counts["states"] && fixture.Host.DiagnosticSnapshots.Length = counts["diagnostics"]
}

FailSyntheticOverviewCapturedEvents(runtime) {
  runtime.SwitchingEnabled := false
  throw Error("Native callback failure C:\Private\window-state.json")
}

ReplaceSyntheticOverviewWindow(runtime) {
  return runtime.Cache.Upsert(Map("hwnd", 1001, "pid", 9001, "ownerHwnd", 0, "rootOwnerHwnd", 1001, "classification", "managed", "classificationReason", "Replacement window", "title", "Replacement", "visible", true), "workspace-1")
}
