#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceService.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspacePersistence.ahk
#Include ..\plugins\SyntheticWorkspaces\OverviewRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewHost.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

commandSmoke := SyntheticWorkspaceCommandSmoke()
OnError(commandSmoke.OnError.Bind(commandSmoke))
OnExit((*) => commandSmoke.Close())
try {
  commandSmoke.Run()
  ExitApp(0)
} catch Error as smokeError {
  FileAppend("FAIL: " smokeError.Message "`n", "*")
  ExitApp(1)
}

class CommandSmokeBackend {
  __New(useDraft:=false, useTiles:=false, usePerformance:=false) {
    this.UseDraft := useDraft
    this.Snapshots := Map()
    this.FullReads := 0
    this.TargetReads := 0
    this.Writes := 0
    this.ApplyCount := 0
    this.FocusAttempts := 0
    this.Callback := 0
    this.ManagedCount := usePerformance ? 96 : useTiles ? 4 : useDraft ? 2 : 1
    loop 501 {
      windowHwnd := 1000 + A_Index
      this.Snapshots[windowHwnd] := Map("hwnd", windowHwnd, "pid", 10000 + A_Index, "classification", A_Index <= this.ManagedCount ? "managed" : "ignored",
        "classificationReason", "Sample only", "executableName", "Sample.exe", "windowClass", "SampleWindow", "ownerHwnd", 0, "rootOwnerHwnd", windowHwnd,
        "title", "Sample window", "visible", true, "responsive", true, "metadataReadable", true, "resizable", useDraft, "geometry", Map("left", 100, "top", 100, "width", 400, "height", 300))
    }
  }
  ReadText() => 0
  WriteAtomic(text) => this.Writes += 1
  Schedule(callback, delayMs) {
    this.CancelScheduled()
    this.Callback := callback
    SetTimer(callback, -delayMs)
  }
  CancelScheduled() {
    if (IsObject(this.Callback))
      SetTimer(this.Callback, 0)
    this.Callback := 0
  }
  Close() => this.CancelScheduled()
  Reopen() => true
  ReadTopLevelWindowSnapshots() {
    this.FullReads += 1
    snapshots := []
    for windowHwnd, snapshot in this.Snapshots
      snapshots.Push(snapshot)
    return snapshots
  }
  ReadWindowSnapshot(windowHwnd) {
    this.TargetReads += 1
    return this.Snapshots.Get(windowHwnd, 0)
  }
  ReadFocusSnapshot(windowHwnd, cachedStackIndex) => this.ReadWindowSnapshot(windowHwnd)
  ReadMonitors() => [Map("key", "sample-screen", "workLeft", 0, "workTop", 0, "workRight", 960, "workBottom", 640, "primary", true)]
  GetFallbackMonitorKey(monitors) => "sample-screen"
  GetForegroundHwnd() => 0
  TryRestoreOverviewFocus(windowHwnd, expectedPid, expectedForegroundHwnd) {
    this.FocusAttempts += 1
    return false
  }
  IsInternalWindow(windowHwnd) => false
  ApplyPlan(plan) {
    this.ApplyCount += 1
    if (this.UseDraft) {
      for windowPlan in plan["windows"] {
        if (windowPlan["applyGeometry"])
          this.Snapshots[windowPlan["hwnd"]]["geometry"] := windowPlan["target"]["geometry"].Clone()
      }
    }
    return Map("success", true)
  }
  VerifyPlan(plan) => true
  VerifyStackPlan(plan) => true
  RollbackPlan(plan) => true
  EmergencyRestore(records) => true
  CompleteTransaction(transactionId) => true
}

class CommandSmokePersistence extends SyntheticWorkspacePersistence {
  Captures := 0
  Resolves := 0
  ResolveWindows() {
    this.Resolves += 1
    return super.ResolveWindows()
  }
  _buildCandidate(currentMatches:=0) {
    this.Captures += 1
    return super._buildCandidate(currentMatches)
  }
}

class CommandSmokeEvents extends WindowsSyntheticWorkspaceWindowEventService {
  Start(eventCallback, reconciliationCallback) {
    this._eventCallback := eventCallback
    this._reconciliationCallback := reconciliationCallback
    this._isRunning := true
  }
  _isChildWindow(windowHwnd) => false
  _scheduleEventDrain() => true
  RequestReconciliation() => true
}

class CommandSmokeHost extends WindowsSyntheticWorkspaceOverviewHost {
  OnReply := 0
  MeasureDraft := false
  DispatchMs := -1
  StateJsonMs := -1
  StateChars := 0
  __New(monitors, useDraft:=false) {
    super.__New(monitors, this._createView.Bind(this), useDraft ? "v2" : "legacy")
  }
  _showOptions(monitor) => "NA Hide " super._showOptions(monitor)
  ; Keep this real WebView hidden. Only the fake desktop may change during an exit.
  BeginDesktopTransition(workspaceId:="", readWarmFrame:=0) => true
  FinishDesktopTransition(success) => true
  GetDiagnosticTimeMs() {
    static frequency := 0
    if (!this.MeasureDraft)
      return super.GetDiagnosticTimeMs()
    if (!frequency)
      DllCall("QueryPerformanceFrequency", "Int64*", &frequency)
    DllCall("QueryPerformanceCounter", "Int64*", &ticks := 0)
    return Floor(ticks * 1000 / frequency)
  }
  _dispatchCommand(commandName, view, payload:="") {
    if (!this.MeasureDraft || commandName != "MoveWorkspaceWindow")
      return super._dispatchCommand(commandName, view, payload)
    startedAt := this.GetDiagnosticTimeMs()
    try return super._dispatchCommand(commandName, view, payload)
    finally this.DispatchMs := this.GetDiagnosticTimeMs() - startedAt
  }
  _createView(settings) {
    settings.DataDir := A_Temp "\Haribol-command-smoke-" ProcessExist() "-" A_TickCount
    return WebViewGui("+AlwaysOnTop -Caption -DPIScale", "Haribol command sample",, settings)
  }
  _stringify(value) {
    if (value is Map && value.Get("requestId", "") = "pipeline-move" && IsObject(this.OnReply))
      this.OnReply.Call()
    if (this.MeasureDraft && value is Map && value.Get("draftCount", 0) = 1) {
      startedAt := this.GetDiagnosticTimeMs()
      stateText := super._stringify(value)
      this.StateJsonMs := this.GetDiagnosticTimeMs() - startedAt
      this.StateChars := StrLen(stateText)
      return stateText
    }
    return super._stringify(value)
  }
  ReadDom(expression) => jsongo.Parse(this._webView.Control.ExecuteScript(expression, 3000))
}

class SyntheticWorkspaceCommandSmoke {
  Service := 0
  Host := 0
  Run() {
    priorForeground := DllCall("GetForegroundWindow", "Ptr")
    useTiles := A_Args.Length > 1 && A_Args[2] = "--tiles"
    usePerformance := A_Args.Length > 1 && A_Args[2] = "--performance"
    useDraft := useTiles || usePerformance || (A_Args.Length > 1 && A_Args[2] = "--draft")
    backend := CommandSmokeBackend(useDraft, useTiles, usePerformance)
    events := CommandSmokeEvents()
    store := SyntheticWorkspaceStateStore(backend)
    this.Assert(store.Load(), "Sample state loads in memory only")
    model := SyntheticWorkspaceStateSchema.ToModel(store.Current)
    persistence := CommandSmokePersistence(store)
    this.Host := CommandSmokeHost(backend, useDraft)
    this.Host.MeasureDraft := usePerformance
    journal := SyntheticWorkspaceDiagnostics(this.Host.GetDiagnosticTimeMs.Bind(this.Host))
    runtime := SyntheticWorkspaceRuntime(model, backend, 0, events, backend, backend, persistence, journal)
    runtime.TilingEnabled := useTiles
    overview := SyntheticWorkspaceOverviewRuntime(runtime, this.Host)
    overview.UseOverviewV2 := useDraft
    overview.SettingsService := SyntheticWorkspaceSettingsService(store)
    overview.SettingsService.AttachPersistence(persistence)
    this.Host.Diagnostics := journal
    this.Service := SyntheticWorkspaceService(model, runtime, overview)
    this.Service.Start()
    if (useDraft) {
      this.Assert(store.Flush() && !store.HasPendingSave, "The startup save settles before measuring draft commands")
      if (usePerformance)
        this.RunPerformance(runtime, overview, backend, persistence, priorForeground)
      else if (useTiles)
        this.RunTiles(runtime, overview, backend, persistence, priorForeground)
      else this.RunDraft(runtime, overview, backend, persistence, priorForeground)
      return
    }
    resolvesBefore := persistence.Resolves
    capturesBefore := persistence.Captures
    startedAt := A_TickCount
    loop 501
      events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_NAMECHANGE, 1000 + A_Index, 0, 0, 0, A_TickCount)
    drain := events.DrainPending(1024, 5000)
    this.Assert(drain["status"] = "settled" && persistence.Resolves = resolvesBefore + 1, "A 501-window event burst resolves profiles once")
    this.Assert(persistence.Captures = capturesBefore, "The event burst does not construct save data inline")
    FileAppend("PERF: eventBurst=501 elapsedMs=" (A_TickCount - startedAt) " resolves=1 captures=0`n", "*")
    overview.Show()
    this.WaitDom("document.querySelectorAll('.workspace-cell').length === 9 && !document.getElementById('workspace-grid').classList.contains('actions-unavailable')")
    this.Assert(!DllCall("IsWindowVisible", "Ptr", this.Host.GetHostHwnd()), "The real command overview stays hidden")
    state := overview.GetState()
    runtimeId := runtime.Cache.GetByHwnd(1001).RuntimeRecordId
    payload := Map("requestId", "pipeline-move", "basedOnRevision", state["commandRevision"], "workspaceId", "workspace-3", "runtimeRecordId", runtimeId)
    readCount := backend.FullReads
    capturesBefore := persistence.Captures
    replyProbe := Map("protected", false)
    this.Host.OnReply := () => this.ProbeReply(runtime, backend, events, replyProbe)
    script := "chrome.webview.hostObjects.MoveWorkspaceWindow(" jsongo.Stringify(jsongo.Stringify(payload)) ").then(text => {window.__pipelineReply=JSON.parse(text)}, error => {window.__pipelineError=String(error)})"
    startedAt := A_TickCount
    this.Host._webView.Control.ExecuteScriptAsync(script)
    this.WaitDom("!!window.__pipelineReply || !!window.__pipelineError")
    elapsedMs := A_TickCount - startedAt
    reply := this.Host.ReadDom("window.__pipelineReply")
    this.Assert(reply is Map && reply["ok"] && runtime.Cache.GetByHwnd(1001).WorkspaceId = "workspace-3", "The real bridge returns the committed move, not an optimistic result")
    this.Assert(backend.FullReads = readCount + 1 && backend.ApplyCount = 1 && model.GetRevision() = 1, "One fresh scan validates the target and builds the plan before one apply and one model revision")
    this.Assert(replyProbe["protected"] && !runtime.IsBackgroundWorkPaused(), "Background repair waits through reply JSON and the scope then ends")
    this.Assert(persistence.Captures = capturesBefore + 1, "The move builds one immediate committed save, not one save per event")
    FileAppend("PERF: pipelineMoveMs=" elapsedMs " cacheWindows=" runtime.Cache.Count() " fullReads=2 applies=1 captures=1`n", "*")
    this.Assert(!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground, "The integrated command keeps the real foreground window unchanged")
    this.Close()
    this.Assert(!this.Host.GetHostHwnd() && !IsObject(backend.Callback) && !events.IsRunning(), "Cleanup stops the hidden host, save timer, and event queue")
  }

  RunDraft(runtime, overview, backend, persistence, priorForeground) {
    original := Map("left", 100, "top", 100, "width", 400, "height", 300)
    resize := Map("monitorKey", "sample-screen", "left", 100, "top", 100, "width", 450, "height", 320, "expected", original.Clone())
    moved := Map("monitorKey", "sample-screen", "left", 280, "top", 190, "width", 450, "height", 320)
    overview.Show()
    this.WaitDom("document.querySelectorAll('.workspace-cell').length===9 && Number(document.querySelector('#workspace-grid').dataset.session)===1")
    this.Assert(!DllCall("IsWindowVisible", "Ptr", this.Host.GetHostHwnd()), "The integrated draft WebView stays hidden")
    state := overview.GetState()
    editorId := runtime.Cache.GetByHwnd(1001).RuntimeRecordId
    terminalId := runtime.Cache.GetByHwnd(1002).RuntimeRecordId
    baseline := [backend.FullReads, backend.ApplyCount, backend.Writes, persistence.Captures]
    startedAt := A_TickCount
    first := this.InvokeDraft("ResizeWorkspaceWindow", state, "stage-editor-size", Map("workspaceId", "workspace-1", "runtimeRecordId", editorId, "resize", resize))
    this.Assert(first["ok"] && first["state"]["draftCount"] = 1, "A real typed resize stages one frame")
    second := this.InvokeDraft("MoveWorkspaceWindow", first["state"], "stage-editor-move", Map("workspaceId", "workspace-3", "runtimeRecordId", editorId, "placement", moved))
    this.Assert(second["ok"] && second["state"]["draftCount"] = 1, "A move uses the staged frame and coalesces with its resize")
    third := this.InvokeDraft("ResizeWorkspaceWindow", second["state"], "stage-terminal-size", Map("workspaceId", "workspace-1", "runtimeRecordId", terminalId, "resize", resize))
    this.Assert(third["ok"] && third["state"]["draftCount"] = 2, "The shared draft holds two edited windows")
    elapsedMs := A_TickCount - startedAt
    this.Assert(backend.FullReads = baseline[1] && backend.ApplyCount = baseline[2] && backend.Writes = baseline[3] && persistence.Captures = baseline[4], "Staging three edits makes no native scan, placement, or save")
    this.Assert(runtime.Cache.GetByHwnd(1001).WorkspaceId = "workspace-1" && backend.Snapshots[1001]["geometry"]["width"] = 400, "Neither native assignment nor original frame changes during staging")
    closed := this.InvokeDraft("CloseWorkspaceOverview", third["state"], "apply-current", Map(), false)
    this.Assert(closed["ok"] && !overview.IsOpen() && backend.ApplyCount = baseline[2] + 1, "Close applies one guarded native plan and then hides")
    this.Assert(backend.Snapshots[1002]["geometry"]["width"] = 450 && backend.Snapshots[1001]["geometry"]["width"] = 400, "Close changes only frames on the chosen current workspace")
    this.Assert(runtime.Cache.GetByHwnd(1001).WorkspaceId = "workspace-3" && runtime.GetDeferredOverviewPlacement(editorId)["left"] = 280, "An inactive assigned card keeps its new frame pending")
    this.Assert(this.Service.SwitchSyntheticWorkspace("e"), "An ordinary workspace entry consumes the pending frame")
    this.Assert(backend.ApplyCount = baseline[2] + 2 && backend.Snapshots[1001]["geometry"]["left"] = 280 && backend.Snapshots[1001]["geometry"]["width"] = 450 && !runtime.GetDeferredOverviewPlacement(editorId), "The newly shown workspace applies the combined move and resize only once")
    overview.Show()
    this.WaitDom("Number(document.querySelector('#workspace-grid')?.dataset.session)===2")
    clean := overview.GetState()
    beforeClose := [backend.FullReads, backend.ApplyCount, backend.Writes, runtime.Model.GetRevision()]
    startedClose := A_TickCount
    closed := this.InvokeDraft("CloseWorkspaceOverview", clean, "clean-close", Map(), false)
    elapsedClose := A_TickCount - startedClose
    this.Assert(closed["ok"] && !overview.IsOpen() && runtime.IsSwitchingEnabled() && backend.FocusAttempts = 1, "A clean close accepts one refused focus request and keeps switching enabled")
    this.Assert(backend.FullReads = beforeClose[1] && backend.ApplyCount = beforeClose[2] && backend.Writes = beforeClose[3] && runtime.Model.GetRevision() = beforeClose[4], "Clean close does not rescan, apply, save, or commit a desktop revision")
    this.Assert(this.Service.SwitchSyntheticWorkspace("n"), "The next workspace switch still runs after Windows refuses focus")
    FileAppend("PERF: cleanCloseMs=" elapsedClose " cacheWindows=" runtime.Cache.Count() " focusRefusals=1 fullReads=0 applies=0 saves=0`n", "*")
    this.Assert(!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground, "The fixture does not change real foreground focus")
    FileAppend("PERF: stagedEdits=3 elapsedMs=" elapsedMs " cacheWindows=" runtime.Cache.Count() " stageScans=0 stageApplies=0 stageSaves=0`n", "*")
    this.Close()
    FileAppend("DRAFT COMMAND SMOKE PASSED`n", "*")
  }

  RunPerformance(runtime, overview, backend, persistence, priorForeground) {
    loop backend.ManagedCount
      runtime.Cache.GetByHwnd(1000 + A_Index).AssignWorkspace("workspace-" (Mod(A_Index - 1, 8) + 1))
    overview.Show()
    this.WaitDom("document.querySelectorAll('.window-rect').length===" backend.ManagedCount)
    this.Assert(!DllCall("IsWindowVisible", "Ptr", this.Host.GetHostHwnd()), "All sample cards are rendered in a hidden v2 view")
    runtimeId := runtime.Cache.GetByHwnd(1001).RuntimeRecordId
    state := overview.GetState()
    selector := "[data-workspace-id=workspace-3] [data-runtime-record-id=" runtimeId "]"
    this.Assert(!this.Host.ReadDom("!!document.querySelector(" jsongo.Stringify(selector) ")"), "The measured card starts outside its target")
    this.Host.ReadDom("
    (
      (moved => {
        const receiver = window.WorkspaceOverview, original = receiver.receiveState;
        receiver.receiveState = state => {
          if (state.draftCount !== 1) return original(state);
          receiver.receiveState = original;
          const startedAt = performance.now();
          const observer = new MutationObserver(() => {
            if (!document.querySelector(moved)) return;
            observer.disconnect();
            const domMs = performance.now() - startedAt;
            requestAnimationFrame(() => { window.__sampleRender = {domMs, frameMs: performance.now() - startedAt}; });
          });
          observer.observe(document.querySelector('#workspace-grid'), {childList:true, subtree:true});
          return original(state);
        };
        return true;
      })
    )" "(" jsongo.Stringify(selector) ")")
    baseline := [backend.FullReads, backend.ApplyCount, backend.Writes, persistence.Captures]
    priorTargetReads := backend.TargetReads
    placement := Map("monitorKey", "sample-screen", "left", 245, "top", 170, "width", 400, "height", 300)
    requestId := "performance-stage-move"
    reply := this.InvokeDraft("MoveWorkspaceWindow", state, requestId, Map("workspaceId", "workspace-3", "runtimeRecordId", runtimeId, "placement", placement))
    this.Assert(reply["ok"] && reply["state"]["draftCount"] = 1, "The production bridge accepts one sample move")
    this.WaitDom("!!window.__sampleRender")
    render := this.Host.ReadDom("window.__sampleRender")
    phases := Map()
    for entry in overview.Diagnostics.GetSnapshot()["entries"] {
      if (entry["details"].Get("requestId", "") = requestId)
        phases[entry["stage"]] := entry["elapsedMs"]
    }
    this.Assert(phases.Get("command.end", -1) >= 0 && phases.Get("overview.reply-json", -1) >= 0 && this.Host.DispatchMs >= phases["command.end"]
      && this.Host.StateJsonMs >= 0 && this.Host.StateChars > 0, "Both state transfers are measured for the same staged request")
    this.Assert(render["frameMs"] >= render["domMs"] && render["domMs"] >= 0, "The next frame follows the confirmed DOM change")
    this.Assert(backend.FullReads = baseline[1] && backend.TargetReads = priorTargetReads && backend.ApplyCount = baseline[2] && backend.Writes = baseline[3] && persistence.Captures = baseline[4],
      "The measured stage needs no scan, target read, placement, state write or save capture")
    FileAppend("PERF: cache=" runtime.Cache.Count() " managed=" backend.ManagedCount " ignored=" (runtime.Cache.Count() - backend.ManagedCount) " stageScans=0 stageTargetReads=0 stageApplies=0 stageWrites=0"
      " hostDispatchMs=" this.Host.DispatchMs " commandMs=" phases["command.end"] " statePushJsonMs=" this.Host.StateJsonMs " stateChars=" this.Host.StateChars
      " replyJsonMs=" phases["overview.reply-json"] " stateToDomMs=" Round(render["domMs"], 1)
      " stateToNextFrameMs=" Round(render["frameMs"], 1) " (hidden WebView; frame callback, not physical paint)`n", "*")
    this.Assert(!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground, "Performance sampling keeps the real foreground unchanged")
    this.Close()
    FileAppend("PERFORMANCE COMMAND SMOKE PASSED`n", "*")
  }

  RunTiles(runtime, overview, backend, persistence, priorForeground) {
    overview.Show()
    this.WaitDom("!!document.querySelector('.workspace-gear button') && Number(document.querySelector('#workspace-grid').dataset.session)===1")
    this.Assert(!DllCall("IsWindowVisible", "Ptr", this.Host.GetHostHwnd()), "The native tiling overview stays hidden")
    state := overview.GetState()
    scope := Map("monitorKey", "sample-screen")
    workspaceId := "workspace-3"
    first := runtime.Cache.GetByHwnd(1001).RuntimeRecordId
    second := runtime.Cache.GetByHwnd(1002).RuntimeRecordId
    third := runtime.Cache.GetByHwnd(1003).RuntimeRecordId
    floating := runtime.Cache.GetByHwnd(1004).RuntimeRecordId
    leaves := [Map("windowId", first), Map("windowId", second), Map("windowId", third)]
    two := Map("axis", "x", "share", 500, "first", leaves[1], "second", leaves[2])
    nested := Map("axis", "x", "share", 500, "first", leaves[1], "second", Map("axis", "y", "share", 500, "first", leaves[3], "second", leaves[2]))
    baseline := [backend.FullReads, backend.ApplyCount, backend.Writes, persistence.Captures]
    for idx, root in [leaves[1], two, nested] {
      scope["updates"] := [Map("workspaceId", workspaceId, "enabled", true, "root", root)]
      scope["move"] := Map("workspaceId", workspaceId, "runtimeRecordId", [first, second, third][idx])
      result := this.InvokeDraft("StageWorkspaceLayout", state, "dock-" idx, scope.Clone())
      this.Assert(result["ok"], "The real bridge stages tile " idx (result["ok"] ? "" : ": " result["error"]["message"]))
      state := result["state"]
    }
    nested["second"]["share"] := 625
    scope["updates"] := [Map("workspaceId", workspaceId, "enabled", true, "root", nested)]
    scope["move"] := Map("workspaceId", workspaceId, "runtimeRecordId", floating,
      "placement", Map("monitorKey", "sample-screen", "left", 200, "top", 120, "width", 460, "height", 310))
    layout := this.InvokeDraft("StageWorkspaceLayout", state, "ratio-and-float", scope.Clone())
    this.Assert(layout["ok"], "The bridge stages a divider change and floating window together" (layout["ok"] ? "" : ": " layout["error"]["message"]))
    this.Assert(backend.FullReads = baseline[1] && backend.ApplyCount = baseline[2] && backend.Writes = baseline[3] && persistence.Captures = baseline[4], "Tile staging does not read, place or save")
    this.Assert(backend.Snapshots[1003]["geometry"]["height"] = 300 && runtime.Cache.GetByHwnd(1003).WorkspaceId = "workspace-1", "Staging has not changed real assignment or geometry")
    this.CheckOutlineWhileTiled(runtime, overview, backend, layout["state"])
    appearance := this.InvokeDraft("SetWorkspaceAppearance", layout["state"], "appearance-with-draft", Map("workspaceId", workspaceId, "customName", "Tiled work", "customColor", "325c8b"))
    this.Assert(appearance["ok"] && appearance["state"]["draftCount"] = layout["state"]["draftCount"], "Appearance keeps the current layout draft")
    this.Assert(runtime.Model.GetWorkspace(workspaceId).CustomName = "Tiled work" && runtime.Model.GetWorkspace(workspaceId).CustomColor = "325C8B", "Appearance uses the shared validated store")
    this.Assert(backend.FullReads = baseline[1] && backend.ApplyCount = baseline[2] && overview.IsOpen(), "Appearance does not scan, place or close")
    closed := this.InvokeDraft("CloseWorkspaceOverview", appearance["state"], "close-tiles", Map(), false)
    this.Assert(closed["ok"] && !overview.IsOpen(), "Close accepts the nested draft" (closed["ok"] ? "" : ": " closed["error"]["message"]))
    this.Assert(backend.ApplyCount = baseline[2] + 1 && backend.Snapshots[1003]["geometry"]["height"] = 300 && backend.Snapshots[1004]["geometry"]["left"] = 100,
      "Close on the current desk leaves other tile and floating frames alone")
    this.Assert(this.Service.SwitchSyntheticWorkspace("e"), "An ordinary entry applies the complete tile layout")
    this.Assert(backend.ApplyCount = baseline[2] + 2 && backend.Snapshots[1001]["geometry"]["width"] = 480 && backend.Snapshots[1003]["geometry"]["height"] = 400
      && backend.Snapshots[1002]["geometry"]["top"] = 400 && backend.Snapshots[1004]["geometry"]["left"] = 200, "Three tiles and one floating window have their guarded frames")
    overview.Show()
    this.WaitDom("Number(document.querySelector('#workspace-grid')?.dataset.session)===2")
    off := this.InvokeDraft("StageWorkspaceLayout", overview.GetState(), "disable-tiles", Map("monitorKey", "sample-screen", "updates", [Map("workspaceId", workspaceId, "enabled", false, "root", "")]))
    this.Assert(off["ok"] && backend.Snapshots[1003]["geometry"]["height"] = 400, "Turning off tiles also waits for exit")
    restored := this.InvokeDraft("CloseWorkspaceOverview", off["state"], "apply-freeform", Map(), false)
    this.Assert(restored["ok"] && backend.Snapshots[1003]["geometry"]["height"] = 300 && backend.Snapshots[1004]["geometry"]["left"] = 200,
      "Turning off tiles restores the earlier freeform frame but keeps the floating card")
    this.Assert(!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground, "Tiling smoke leaves the real foreground unchanged")
    this.Close()
    FileAppend("TILE COMMAND SMOKE PASSED`n", "*")
  }

  CheckOutlineWhileTiled(runtime, overview, backend, state) {
    before := [backend.FullReads, backend.ApplyCount, backend.Writes]
    this.WaitDom("Number(document.querySelector('#workspace-grid').dataset.draftCount)===" state["draftCount"] " && !!document.querySelector('.active-window')")
    runtimeId := this.Host.ReadDom("({id:document.querySelector('.active-window').dataset.runtimeRecordId})")["id"]
    record := runtime.Cache.GetByRuntimeId(runtimeId)
    this.Host.ReadDom("(()=>{document.querySelector('#outline-panel').open=true;const select=document.querySelector('#outline-window');select.value=" jsongo.Stringify(runtimeId) ";select.dispatchEvent(new Event('change',{bubbles:true}));return true})()")
    this.WaitDom("document.querySelector('#outline-window').value===" jsongo.Stringify(runtimeId) " && !!document.querySelector('#outline-color')")
    this.Host.ReadDom("(()=>{const picker=document.querySelector('#outline-color');picker.value='#2367ad';picker.dispatchEvent(new Event('change',{bubbles:true}));return true})()")
    target := "document.querySelector('.active-window[data-runtime-record-id=" jsongo.Stringify(runtimeId) "]')"
    this.WaitDom("getComputedStyle(" target ",'::after').borderTopColor==='rgb(35, 103, 173)' && !document.querySelector('#outline-reset').disabled")
    this.Assert(record.OutlineColorOverride == "#2367AD" && record.HasSessionOutlineColor, "The picker sends one actual bridge edit and paints the selected sample ring")
    this.Host.ReadDom("(()=>{document.querySelector('#outline-reset').click();return true})()")
    this.WaitDom("document.querySelector('#outline-reset').disabled && getComputedStyle(" target ",'::after').borderTopColor!=='rgb(35, 103, 173)'")
    this.Assert(record.OutlineColorOverride = "" && overview.IsOpen() && overview.GetState()["draftCount"] = state["draftCount"], "Reset restores the automatic ring and keeps the open tile draft")
    this.Assert(backend.FullReads = before[1] && backend.ApplyCount = before[2] && backend.Writes = before[3], "A session outline edit and reset do not scan, place, or write")
  }

  InvokeDraft(commandName, state, requestId, payload, addSession:=true) {
    payload["requestId"] := requestId
    payload["basedOnRevision"] := state["commandRevision"]
    if (addSession)
      payload["overviewSessionId"] := state["overviewSessionId"]
    script := "window.__draftReply=null;chrome.webview.hostObjects." commandName "(" jsongo.Stringify(jsongo.Stringify(payload)) ").then(text=>{window.__draftReply=JSON.parse(text)})"
    this.Host._webView.Control.ExecuteScriptAsync(script)
    this.WaitDom("window.__draftReply?.requestId===" jsongo.Stringify(requestId))
    return this.Host.ReadDom("window.__draftReply")
  }
  ProbeReply(runtime, backend, events, result) {
    readsBefore := backend.FullReads
    events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, 1001, 0, 0, 0, A_TickCount)
    events.DrainPending()
    runtime.Reconcile()
    result["protected"] := runtime.GetActivity()["busy"] && runtime.IsBackgroundWorkPaused() && backend.FullReads = readsBefore
  }
  WaitDom(expression) {
    startedAt := A_TickCount
    while (A_TickCount - startedAt < 7000) {
      if (this.Host.ReadDom("!!(" expression ")"))
        return
      Sleep(20)
    }
    throw Error("Integrated sample timed out: " expression)
  }
  Assert(condition, message) {
    if (!condition)
      throw Error(message)
    FileAppend("PASS: " message "`n", "*")
  }
  Close() {
    if (IsObject(this.Service))
      this.Service.Stop()
    if (IsObject(this.Host))
      this.Host.Close()
  }
  OnError(smokeError, mode) {
    FileAppend("FAIL: " smokeError.Message "`n", "*")
    this.Close()
    ExitApp(1)
    return true
  }
}
