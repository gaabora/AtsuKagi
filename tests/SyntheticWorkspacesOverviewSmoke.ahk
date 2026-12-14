#Requires AutoHotkey v2.0
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewHost.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceDiagnostics.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

overviewSmoke := SyntheticWorkspaceOverviewSmoke()
OnError(overviewSmoke.OnUnhandledError.Bind(overviewSmoke))
OnExit(overviewSmoke.OnExit.Bind(overviewSmoke))
try {
  overviewSmoke.Run()
  ExitApp(0)
} catch Error as smokeError {
  FileAppend("FAIL: " smokeError.Message "`n", "*")
  ExitApp(1)
} finally overviewSmoke.Close()

class SyntheticOverviewSmokeMonitor {
  ReadMonitors() {
    return [Map("key", "smoke-screen", "left", 40, "top", 40, "right", 1000, "bottom", 720, "workLeft", 40, "workTop", 40, "workRight", 1000, "workBottom", 680, "primary", true),
      Map("key", "smoke-right", "left", 1300, "top", 50, "right", 2020, "bottom", 490, "workLeft", 1300, "workTop", 50, "workRight", 2020, "workBottom", 450, "primary", false)]
  }

  GetFallbackMonitorKey(monitors) {
    return "smoke-screen"
  }
}

class SyntheticOverviewSmokeHost extends WindowsSyntheticWorkspaceOverviewHost {
  static NextProfileNumber := 1

  __New(showWindow, isPeer:=false, renderer:="legacy") {
    this.ShowWindow := showWindow
    this.IsPeer := isPeer
    super.__New(SyntheticOverviewSmokeMonitor(), this._createSampleWebView.Bind(this), renderer)
  }

  _createPeerHost() => SyntheticOverviewSmokeHost(false, true, this._renderer)

  _createSampleWebView(settings) {
    profileNumber := SyntheticOverviewSmokeHost.NextProfileNumber++
    settings.DataDir := A_Temp "\Haribol-overview-smoke-" ProcessExist() "-" A_TickCount "-" profileNumber
    return WebViewGui("+AlwaysOnTop -Caption -DPIScale", "Haribol overview sample",, settings)
  }

  _showOptions(monitor) {
    if (this.HasProp("CheckPreparedImage") && this.CheckPreparedImage) {
      probe := this.ReadDom("({prepared:window.__v2Card?.querySelector('.window-thumbnail')===window.__v2Image})")
      this.PreparedImageAtShow := !!probe["prepared"]
    }
    return (this.IsPeer ? "" : "NA ") (this.ShowWindow ? "" : "Hide ") super._showOptions(monitor)
  }

  ReadDom(expression) {
    result := this._webView.Control.ExecuteScript(expression, 3000)
    return jsongo.Parse(result)
  }

  Capture(path) {
    stream := WebView2.CreateFileStream(path, "w")
    capture := this._webView.Control.CapturePreviewAsync(0, stream)
    capture.await(3000)
  }
}

class SyntheticWorkspaceOverviewSmoke {
  __New() {
    this.Host := 0
    this.State := this._createState()
    this.GetCount := 0
    this.MoveCount := 0
    this.ResizeCount := 0
    this.LastResize := 0
    this.UseOverviewV2 := false
    this.DraftTargets := Map()
    this.PendingFrames := Map()
    this.AppliedFrames := Map()
    this.ApplyCount := 0
    this.RejectNextApply := false
    this.FocusCount := 0
    this.ThumbnailModeCount := 0
    this.LastFocusedId := ""
  }

  Run() {
    showWindow := this._hasArgument("--show")
    allMonitors := this._hasArgument("--all-monitors")
    overviewV2 := this._hasArgument("--v2")
    this.UseOverviewV2 := overviewV2
    if (showWindow && (allMonitors || overviewV2))
      throw Error("The multi-monitor and v2 smoke must stay hidden")
    this.Host := SyntheticOverviewSmokeHost(showWindow, false, overviewV2 ? "v2" : "legacy")
    if (overviewV2) {
      this.State["resizeGesture"] := "right"
      this.State["draftCount"] := 0
      for workspace in this.State["workspaces"] {
        workspace["tiledMonitorKeys"] := []
        for windowRecord in workspace["windows"]
          windowRecord["canResize"] := windowRecord["runtimeRecordId"] = "runtime-1001"
      }
    }
    this.Journal := SyntheticWorkspaceDiagnostics(this.Host.GetDiagnosticTimeMs.Bind(this.Host))
    this.Host.Diagnostics := this.Journal
    this.Host.SendDiagnostics(this.Journal.GetSnapshot())
    this.Host.SendActivity(Map("sequence", 0, "busy", false, "phase", "", "attempt", 0, "switchingEnabled", true))
    priorForeground := DllCall("GetForegroundWindow", "Ptr")
    openStartedAt := A_TickCount
    this.Host.Open(this.HandleCommand.Bind(this), this.State, false, allMonitors)
    this._assert(!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground, "Non-activating host keeps the current foreground window")
    this._assert(showWindow || !DllCall("IsWindowVisible", "Ptr", this.Host.GetHostHwnd(), "Int"), "The CLI sample stays hidden")
    styleCall := A_PtrSize = 8 ? "GetWindowLongPtrW" : "GetWindowLongW"
    exStyle := DllCall(styleCall, "Ptr", this.Host.GetHostHwnd(), "Int", -20, "Ptr")
    this._assert((exStyle & 0x8) != 0, "Overview owns topmost so active topmost applications cannot cover it")
    if (overviewV2) {
      this._runV2(allMonitors, priorForeground, openStartedAt)
      return
    }
    this._waitFor("document.querySelectorAll('.workspace-cell').length === 9 && document.querySelectorAll('[data-workspace-id]').length === 8", "Nine overview cells load and receive the sample workspaces")
    result := this.Host.ReadDom("({workspaces:document.querySelectorAll('[data-workspace-id]').length,center:document.querySelector('[data-slot=center]')?.textContent||'',distractions:document.querySelectorAll('.slot-badge,.monitor-boundary,.monitor-label').length,windows:document.querySelectorAll('.window-rect').length,active:document.querySelectorAll('.is-active-window').length,last:document.querySelectorAll('.is-last-active').length,hints:document.querySelector('#key-hints')?.textContent||'',columns:getComputedStyle(document.querySelector('#workspace-grid')).gridTemplateColumns.split(' ').length,title:document.querySelector('[data-runtime-record-id=runtime-1001] .window-title')?.textContent||''})")
    this._assert(result["workspaces"] = 8 && InStr(result["center"], "Control Center"), "Control Center is not a ninth workspace")
    this._assert(result["distractions"] = 0 && result["columns"] = 3, "The grid has no monitor boxes, monitor labels, or direction badges")
    this._assert(this.Host.ReadDom("(()=>{const grid=document.getElementById('workspace-grid');const bounds=grid.getBoundingClientRect();const cells=[...grid.querySelectorAll('[data-slot]')];const style=getComputedStyle(grid);const first=cells[0].getBoundingClientRect();const last=cells[8].getBoundingClientRect();return innerWidth>0&&innerHeight>0&&bounds.left===0&&bounds.top===0&&Math.abs(bounds.right-innerWidth)<2&&Math.abs(bounds.bottom-innerHeight)<2&&first.left===0&&first.top===0&&Math.abs(last.right-bounds.right)<2&&Math.abs(last.bottom-bounds.bottom)<2&&style.gridTemplateRows.split(' ').length===3&&cells.every(cell=>Math.abs(cell.getBoundingClientRect().width-bounds.width/3)<1&&Math.abs(cell.getBoundingClientRect().height-bounds.height/3)<1)})()"), "Three equal rows and columns fill the viewport with no outer gutter")
    this._assert(this.Host.ReadDom("document.querySelector('[data-slot=center] #close-button') instanceof HTMLButtonElement && document.querySelectorAll('button:not([data-slot=center] button)').length===0 && getComputedStyle(document.querySelector('[data-slot=n]')).backgroundColor==='rgb(73, 168, 74)'"), "Control Center owns all buttons and the north cell uses its workspace color")
    this._assert(result["windows"] = 9 && this.Host.ReadDom("!document.querySelector('[data-runtime-record-id=runtime-2001]')"), "Pointer-monitor cells only show windows on that monitor")
    this._assert(this.Host.ReadDom("[...document.querySelectorAll('[data-workspace-id]')].every(cell=>{const bounds=cell.getBoundingClientRect();const map=cell.querySelector('.workspace-preview').getBoundingClientRect();return ['top','left','width','height'].every(field=>Math.abs(bounds[field]-map[field])<1)})"), "Each screen map fills its workspace cell")
    this._assert(this.Host.ReadDom("(()=>{const card=document.querySelector('[data-runtime-record-id=runtime-1001]');return Math.abs(parseFloat(card.style.width)-560/960*100)<0.02&&Math.abs(parseFloat(card.style.height)-340/680*100)<0.02})()"), "Window geometry scales against the native monitor bounds")
    this._assert(this.Host.ReadDom("['close-button','journal-copy','journal-clear'].every(id=>{const control=document.getElementById(id);return control instanceof HTMLButtonElement&&!!control.getAttribute('aria-label')&&!!control.title&&!!control.querySelector('svg')&&!control.textContent.trim()})"), "The close and journal buttons use icons with names and tooltips")
    this._assert(result["active"] = 1 && result["last"] >= 1, "Active and last-active window markers remain separate")
    this._assert(InStr(result["hints"], "E") && InStr(result["hints"], "Q"), "Configured extra confirmation and back keys are visible")
    this._assert(result["title"] = 'Editor <test> & "quotes"', "Application metadata stays literal text")
    this._assert(this.GetCount >= 1, "The real JavaScript bridge reads overview state")
    if (allMonitors)
      this._checkSecondMonitor(priorForeground)
    proxyResult := this.Host.ReadDom("(()=>{let gui=false,global=false;try{void chrome.webview.hostObjects.sync.gui;gui=true}catch{}try{void chrome.webview.hostObjects.sync.global;global=true}catch{}return {gui,global}})()")
    this._assert(!proxyResult["gui"] && !proxyResult["global"], "Broad vendor GUI and global proxies are not exposed")
    this._waitFor("!document.getElementById('workspace-grid').classList.contains('actions-unavailable')", "The overview waits for an explicit live activity status")
    this.Host.ReadDom("(()=>{window.__activityGridNode=document.querySelector('#workspace-grid').firstElementChild;return true})()")
    this.Host.SendActivity(Map("sequence", 1, "busy", true, "phase", "verify", "attempt", 2, "switchingEnabled", true))
    this._waitFor("document.querySelector('#workspace-grid').getAttribute('aria-busy') === 'true' && document.getElementById('activity-status').textContent.includes('Updating workspaces')", "Busy status explains why mutations must wait")
    this._assert(this.Host.ReadDom("window.__activityGridNode === document.querySelector('#workspace-grid').firstElementChild"), "Busy activity does not rebuild the grid")
    this.Host.SendActivity(Map("sequence", 2, "busy", false, "phase", "", "attempt", 0, "switchingEnabled", true))
    this._waitFor("!document.getElementById('workspace-grid').classList.contains('actions-unavailable') && document.getElementById('activity-status').textContent === ''", "Verified idle activity restores window actions without changing the model")
    this.Host.ReadDom("(()=>{window.__renderBefore=window.WorkspaceOverview.getRenderStats();return true})()")
    this.Host._webView.Control.ExecuteScriptAsync("(()=>{const state=" jsongo.Stringify(this.Host._scopeState(this.State)) ";for(let idx=0;idx<100;idx++)window.WorkspaceOverview.receiveState(state);return true})()")
    this._waitFor("window.WorkspaceOverview.getRenderStats().frames > window.__renderBefore.frames", "Repeated state pushes are combined into a scheduled frame")
    renderStats := this.Host.ReadDom("(()=>{const current=window.WorkspaceOverview.getRenderStats();return {frames:current.frames-window.__renderBefore.frames,gridBuilds:current.gridBuilds-window.__renderBefore.gridBuilds,lastRenderMs:current.lastRenderMs}})()")
    this._assert(renderStats["frames"] = 1 && renderStats["gridBuilds"] = 0, "One hundred unchanged pushes do not rebuild the real WebView grid")
    FileAppend("PERF: overview unchangedPushes=100 frames=" renderStats["frames"] " gridBuilds=" renderStats["gridBuilds"] " renderMs=" Round(renderStats["lastRenderMs"], 2) "`n", "*")
    this._checkThumbnail()
    this._assert(this.Host.ReadDom("!document.getElementById('journal-panel').open && !!document.querySelector('[data-slot=center] #journal-panel') && document.getElementById('journal-panel').getBoundingClientRect().height > 0"), "The action journal starts collapsed inside Control Center")
    this.Host.ReadDom("document.getElementById('journal-panel').open = true")
    this.Host.ReadDom("(()=>{window.__journalGridNode=document.querySelector('#workspace-grid').firstElementChild;document.getElementById('journal-copy').focus();return true})()")
    startedAt := this.Journal.Now()
    this.Journal.Write("command.end", Map("requestId", "journal-sample", "runtimeRecordId", "runtime-1002", "sourceWorkspaceId", "workspace-1", "destinationWorkspaceId", "workspace-3", "result", "rejected", "reason", "sample-only <literal> failure"), startedAt, "error")
    this.Host.SendDiagnostics(this.Journal.GetSnapshot())
    this._waitFor("document.getElementById('journal-lines').textContent.includes('journal-sample')", "Native diagnostic records appear in the visible journal")
    this._assert(this.Host.ReadDom("window.__journalGridNode === document.querySelector('#workspace-grid').firstElementChild && document.activeElement.id === 'journal-copy'"), "Journal delivery preserves the grid and the focused control")
    this._assert(this.Host.ReadDom("document.getElementById('journal-lines').textContent.includes('<literal>') && !document.querySelector('#journal-lines literal')"), "Diagnostic messages render as text, not markup")
    this.Host.ReadDom("(()=>{Object.defineProperty(navigator,'clipboard',{value:{writeText:async text=>{window.__journalCopied=text}},configurable:true});document.getElementById('journal-copy').click();return true})()")
    this._waitFor("window.__journalCopied?.includes('journal-sample') && document.getElementById('journal-status').textContent === 'Copied'", "Copy uses the displayed journal with a test-only clipboard")
    this.Host.ReadDom("(()=>{document.getElementById('journal-clear').click();return true})()")
    this.Host.SendDiagnostics(this.Journal.GetSnapshot())
    Sleep(60)
    this._assert(this.Host.ReadDom("document.getElementById('journal-lines').textContent === ''"), "Clearing the view does not restore old records on duplicate delivery")
    this.Journal.Write("retry", Map("requestId", "journal-new", "attempt", 2))
    this.Host.SendDiagnostics(this.Journal.GetSnapshot())
    this._waitFor("document.getElementById('journal-lines').textContent.includes('journal-new') && !document.getElementById('journal-lines').textContent.includes('journal-sample')", "New records arrive after clearing without restoring old history")
    this.Host.ReadDom("(()=>{document.querySelector('[data-slot=n]').focus();return true})()")
    if (this._hasArgument("--capture")) {
      this.Host.ReadDom("document.getElementById('journal-panel').open = false")
      this._waitFor("!document.getElementById('journal-panel').open", "Capture shows the default overview without the expanded journal")
      screenshotPath := A_Temp "\Haribol-overview-smoke-" ProcessExist() ".png"
      this.Host.Capture(screenshotPath)
      FileAppend("SCREENSHOT: " screenshotPath "`n", "*")
    }
    this.Host.ReadDom("(()=>{window.__fixedCenter=document.querySelector('[data-slot=center]');window.__otherPreview=document.querySelector('[data-slot=sw] .workspace-preview');return true})()")
    pending := this.Host.ReadDom("(()=>{const card=document.querySelector('[data-runtime-record-id=runtime-1002]');const preview=document.querySelector('[data-slot=e] .workspace-preview').getBoundingClientRect();const origin=card.getBoundingClientRect();const offset=8;card.setPointerCapture=()=>{};card.releasePointerCapture=()=>{};const fire=(type,clientX,clientY)=>card.dispatchEvent(new PointerEvent(type,{bubbles:true,cancelable:true,isPrimary:true,pointerType:'mouse',pointerId:72,button:0,clientX,clientY}));const left=preview.left+380*preview.width/960+offset;const top=preview.top+290*preview.height/680+offset;fire('pointerdown',origin.left+offset,origin.top+offset);fire('pointermove',left,top);const image=document.querySelector('.drag-ghost');fire('pointerup',left,top);return !!image&&image===document.querySelector('.drag-ghost.is-pending-drop')&&card.classList.contains('is-drag-shadowed')})()")
    this._assert(pending, "The drag image stays at release and the old card does not duplicate it")
    this._waitFor("document.querySelector('[data-slot=e] [data-runtime-record-id=runtime-1002]') !== null && !document.querySelector('.drag-ghost')", "The real bridge hands the drag image to the confirmed destination card")
    this._assert(this.MoveCount = 1 && this.State["workspaces"][3]["windows"].Length = 2, "The sample assignment changes exactly once")
    resultGeometry := this.State["workspaces"][3]["windows"][2]["geometry"]
    this._assert(Abs(resultGeometry["left"] - 420) <= 1 && Abs(resultGeometry["top"] - 330) <= 1 && resultGeometry["width"] = 480 && resultGeometry["height"] = 300, "The drop carries its real position and trusted monitor context")
    this._assert(this.Host.ReadDom("window.__fixedCenter===document.querySelector('[data-slot=center]') && window.__otherPreview===document.querySelector('[data-slot=sw] .workspace-preview')"), "A workspace change keeps Control Center and unrelated previews intact")
    this.Host.SendInput("confirm", "e")
    this._waitFor("document.querySelectorAll('.is-selected-window').length === 1", "Native action entry reaches the window-selection level")
    this.Host.SendInput("confirm")
    this._waitFor("window.WorkspaceOverview !== undefined", "Overview remains available for its command reply")
    waitStarted := A_TickCount
    while (!this.FocusCount && A_TickCount - waitStarted < 3000)
      Sleep(25)
    this._assert(this.FocusCount = 1 && this.LastFocusedId = "runtime-1001", "Confirm sends one typed focus command without changing a real application window")
    this._waitFor("document.getElementById('journal-lines').textContent.includes('keyId=e') && document.getElementById('journal-lines').textContent.includes('FocusWorkspaceWindow')", "The journal records only the dispatched action key and its linked command")
    this.State["isOpen"] := true
    this.State["switchingEnabled"] := false
    this.State["lastError"] := "Workspace switching is stopped. Restore the windows or reload the app."
    this.State["modelRevision"] += 1
    this.State["commandRevision"] += 1
    this.Host.Open(this.HandleCommand.Bind(this), this.State, false, allMonitors)
    this._waitFor("document.getElementById('workspace-grid').classList.contains('actions-unavailable') && document.getElementById('message').textContent.includes('Workspace switching is stopped')", "A stopped runtime shows its reason and disables switching")
    this._assert(this.Host.ReadDom("[...document.querySelectorAll('.window-rect')].every(node => node.getAttribute('aria-disabled') === 'true')"), "Stopped window previews do not offer mutation actions")
    this.Host.SendInput("confirm")
    this._waitFor("document.querySelectorAll('.is-selected-window').length === 1", "Stopped overview still permits view-only window selection")
    this.Host.SendInput("confirm")
    this._waitFor("document.getElementById('workspace-grid').classList.contains('actions-unavailable')", "Stopped overview blocks confirmation that would focus a window")
    this._assert(this.FocusCount = 1, "Stopped confirmation cannot send another focus command")
    this._assert(this.Host.ReadDom("document.getElementById('journal-lines').textContent.includes('journal-new')"), "Closing and reopening the overview keeps the action journal")
    if (allMonitors)
      this._closeFromSecondMonitor()
    this.Close()
    this._assert(!this.Host.GetHostHwnd(), "Final cleanup destroys the real overview host")
    FileAppend("OVERVIEW SMOKE PASSED`n", "*")
  }

  _checkSecondMonitor(priorForeground) {
    peer := this.Host._peerHosts["smoke-right"]
    this._assert(peer.GetHostHwnd() && peer.GetHostHwnd() != this.Host.GetHostHwnd(), "All-monitor mode owns a separate WebView on the second monitor")
    this._assert(!DllCall("IsWindowVisible", "Ptr", peer.GetHostHwnd(), "Int") && (!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground), "The second view stays hidden without changing foreground focus")
    this._waitFor("document.querySelectorAll('.workspace-cell').length===9 && !!document.querySelector('[data-slot=n] [data-runtime-record-id=runtime-2001]')", "The second view renders its own sample window", peer)
    this._assert(peer.ReadDom("document.querySelectorAll('.window-rect').length===1 && !document.querySelector('[data-runtime-record-id=runtime-1001]')"), "The second map excludes all windows from the first monitor")
    this._assert(peer.ReadDom("(()=>{const card=document.querySelector('[data-runtime-record-id=runtime-2001]');return Math.abs(parseFloat(card.style.width)-50)<0.01&&Math.abs(parseFloat(card.style.height)-50)<0.01})()"), "The second map uses its own dimensions for scaling")
    peer._webView.Control.ExecuteScriptAsync("chrome.webview.hostObjects.GetWorkspaceOverviewState('{`"requestId`":`"peer-read`"}').then(value=>{window.__peerState=JSON.parse(value).state})")
    this._waitFor("window.__peerState?.previewMonitor.key==='smoke-right' && window.__peerState.previewMonitor.width===720 && window.__peerState.commandRevision===50", "The second view gets its own bounds and the shared command revision in replies", peer)
  }

  _sampleJpeg() {
    jpeg := "data:image/jpeg;base64,/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD5/JJOSck9TRRRWlX+JL1Etj//2Q=="
    return jpeg
  }

  _checkThumbnail() {
    jpeg := this._sampleJpeg()
    this.Host.ReadDom("(()=>{window.__thumbCard=document.querySelector('[data-runtime-record-id=runtime-1001]');window.__thumbGridBuilds=window.WorkspaceOverview.getRenderStats().gridBuilds;return true})()")
    this._assert(this.Host.SendThumbnail(1, "runtime-1001", 1, jpeg), "The host accepts an in-memory sample JPEG")
    this._waitFor("(()=>{const image=window.__thumbCard.querySelector('.window-thumbnail');return image?.complete&&image.naturalWidth===2&&image.naturalHeight===2})()", "The real WebView decodes the separate thumbnail")
    this._assert(this.Host.ReadDom("window.__thumbCard===document.querySelector('[data-runtime-record-id=runtime-1001]')&&window.__thumbGridBuilds===window.WorkspaceOverview.getRenderStats().gridBuilds"), "Image delivery neither replaces the card nor rebuilds the grid")
    this._assert(this.Host.ReadDom("!document.getElementById('thumbnail-panel').hidden&&document.getElementById('thumbnail-app').options.length===1&&document.getElementById('thumbnail-mode').value==='resize'"), "Control Center shows one thumbnail setting for the sample app")
    this.Host._webView.Control.ExecuteScriptAsync("(()=>{const mode=document.getElementById('thumbnail-mode');mode.value='off';mode.dispatchEvent(new Event('change'));return true})()")
    this._waitFor("(()=>{const mode=document.getElementById('thumbnail-mode');return mode.value==='off'&&!mode.disabled&&!document.querySelector('.window-thumbnail')&&document.getElementById('journal-lines').textContent.includes('confirmed by host state')})()", "The accepted Off policy removes the sample thumbnail")
    this._assert(this.ThumbnailModeCount = 1 && this.State["commandRevision"] = 50, "The typed app setting uses the unchanged command revision")
  }

  _runV2(allMonitors, priorForeground, openStartedAt) {
    card := "document.querySelector('[data-runtime-record-id=runtime-1001]')"
    isReady := "document.querySelectorAll('#workspace-grid [data-slot]').length===9 && !!" card
    this._waitFor(isReady " && document.getElementById('workspace-grid').dataset.session==='1'", "The isolated Svelte v2 loads a complete local overview")
    coldMs := A_TickCount - openStartedAt
    nativeView := this.Host.GetHostHwnd()
    if (allMonitors) {
      peer := this.Host._peerHosts["smoke-right"]
      peerView := peer.GetHostHwnd()
      this._waitFor("!!document.querySelector('[data-runtime-record-id=runtime-2001]') && !" card, "The v2 peer uses its own monitor map", peer)
    }
    proxyResult := this.Host.ReadDom("(()=>{let gui=false,global=false;try{void chrome.webview.hostObjects.sync.gui;gui=true}catch{}try{void chrome.webview.hostObjects.sync.global;global=true}catch{}return {gui,global}})()")
    this._assert(!proxyResult["gui"] && !proxyResult["global"], "V2 exposes no generic GUI or global proxies")
    jpeg := this._sampleJpeg()
    this.Host.ReadDom("(()=>{window.__v2Card=" card ";const bridge=window.WorkspaceOverview;const receive=bridge.receiveThumbnail.bind(bridge);window.__v2Transfer={full:0,reuse:0};bridge.receiveThumbnail=(frame)=>{if(frame.reuse)window.__v2Transfer.reuse++;else if(frame.dataUri)window.__v2Transfer.full++;return receive(frame)};return true})()")
    this._assert(this.Host.SendThumbnail(1, "runtime-1001", 1, jpeg), "V2 accepts the first image as bytes")
    visibleThumb := "(()=>{const img=" card "?.querySelector('.window-thumbnail');return img?.complete&&img.naturalWidth===2})()"
    this._waitFor(visibleThumb, "V2 decodes the first image")
    this.Host.ReadDom("(()=>{window.__v2Image=window.__v2Card.querySelector('.window-thumbnail');window.__v2Before=window.WorkspaceOverview.getThumbnailStats();return true})()")
    this.State["isOpen"] := false
    this.Host.Hide()
    this._waitFor("!document.querySelector('.window-thumbnail')", "V2 hides the parked image on close")
    this.State["isOpen"] := true
    this.State["overviewSessionId"] += 1
    this.State["modelRevision"] += 1
    this.State["commandRevision"] += 1
    warmStartedAt := A_TickCount
    this.Host.SetWarmThumbnailReader(runtimeRecordId => runtimeRecordId = "runtime-1001" ? 1 : 0)
    this.Host.CheckPreparedImage := true
    this.Host.Open(this.HandleCommand.Bind(this), this.State, false, allMonitors)
    this._assert(this.Host.PreparedImageAtShow, "The same permitted image is in the DOM before the native Show call")
    this.Host.CheckPreparedImage := false
    this._waitFor(isReady " && document.getElementById('workspace-grid').dataset.session==='2' && window.__v2Card.querySelector('.window-thumbnail')===window.__v2Image", "The opening state authorizes and reattaches the same image without a later thumbnail delivery")
    warmMs := A_TickCount - warmStartedAt
    this._assert(this.Host.GetHostHwnd() = nativeView && (!allMonitors || this.Host._peerHosts["smoke-right"].GetHostHwnd() = peerView), "V2 reuses the same WebView controllers")
    this._assert(this.Host.SendThumbnail(2, "runtime-1001", 1, jpeg), "The current host session can authorize the same generation")
    this._waitFor(visibleThumb, "The warm image is available in the reopened overview")
    imageMs := A_TickCount - warmStartedAt
    this._assert(this.Host.ReadDom("window.__v2Transfer.full===1 && window.__v2Transfer.reuse===1 && window.WorkspaceOverview.getThumbnailStats().decoded===window.__v2Before.decoded"), "No second byte transfer or decode for an unchanged frame")
    this._assert(this.Host.ReadDom("window.__v2Card===" card), "Unchanged cards keep their Svelte nodes across normal hide and open")
    bounds := this.Host._transitionBounds()
    this.Host._prepareZoomCover(bounds, this.State["activeWorkspaceId"], 0, runtimeRecordId => runtimeRecordId = "runtime-1001" ? 1 : 0)
    sample := bounds[1].Get("zoomFrame", "")
    this._assert(RegExMatch(sample, "^[1-9][0-9]{0,2}x[1-9][0-9]{0,2}:[A-Za-z0-9+/]+={0,2}$"), "The hidden renderer returns a bounded synthetic zoom map to the native host")
    this.Host._resetZoomViews(true)
    FileAppend("PERF: overview v2 coldGridMs=" coldMs " warmGridMs=" warmMs " warmImageMs=" imageMs "`n", "*")
    this.Host.ReadDom("(()=>{const source=" card ";const bounds=source.getBoundingClientRect();const x=bounds.right-3,y=bounds.top+bounds.height/2;source.setPointerCapture=()=>{};source.releasePointerCapture=()=>{};const fire=(kind,button,buttons,clientX)=>source.dispatchEvent(new PointerEvent(kind,{bubbles:true,cancelable:true,pointerId:6,isPrimary:true,pointerType:'mouse',button,buttons,clientX,clientY:y}));fire('pointerdown',2,2,x);fire('pointermove',-1,2,x+30);return true})()")
    this._waitFor("!!document.querySelector('.drag-ghost')", "Right-button drag displays a resize preview")
    this._assert(!this.ResizeCount, "Preview does not resize the real window on hover")
    this.Host.ReadDom("(()=>{const source=" card ";const bounds=source.getBoundingClientRect();source.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,cancelable:true,pointerId:6,isPrimary:true,pointerType:'mouse',button:2,buttons:0,clientX:bounds.right+27,clientY:bounds.top+bounds.height/2}));return true})()")
    this._waitFor("!document.querySelector('.drag-ghost')", "The overview hands off the resize preview after the reply")
    this._assert(this.ResizeCount = 1 && this.LastResize["monitorKey"] = "smoke-screen" && this.LastResize["left"] = 80 && this.LastResize["width"] > 560 && this.LastResize["height"] = 340, "The real bridge stages one anchored resize with the trusted monitor")
    this._assert(!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground, "V2 reopen and resize leave actual foreground focus unchanged")
    this.Host.SendThumbnail(2, "runtime-1001", 2, "")
    this._waitFor("!document.querySelector('.window-thumbnail')", "An invalidation removes the warmed preview")
    this.Host.ReadDom("(()=>{const source=document.querySelector('[data-runtime-record-id=runtime-1002]');const initial=source.getBoundingClientRect();const cell=document.querySelector('[data-slot=e]').getBoundingClientRect();source.setPointerCapture=()=>{};source.releasePointerCapture=()=>{};const fire=(kind,button,buttons,clientX,clientY)=>source.dispatchEvent(new PointerEvent(kind,{bubbles:true,cancelable:true,pointerId:7,isPrimary:true,pointerType:'mouse',button,buttons,clientX,clientY}));const x=cell.left+380*cell.width/960+8,y=cell.top+290*cell.height/680+8;fire('pointerdown',0,1,initial.left+8,initial.top+8);fire('pointermove',-1,1,x,y);window.__v2FinishMove=()=>fire('pointerup',0,0,x,y);return true})()")
    this._waitFor("!!document.querySelector('.drag-ghost')", "V2 keeps the full preview during a cross-cell move")
    this._assert(!this.MoveCount, "A cross-cell preview does not move the real window on hover")
    this.Host.ReadDom("(()=>{window.__v2FinishMove();return true})()")
    this._waitFor("!!document.querySelector('[data-slot=e] [data-runtime-record-id=runtime-1002]') && !document.querySelector('.drag-ghost') && document.getElementById('workspace-grid').dataset.draftCount==='2'", "V2 displays both edits in the shared draft, with the preview at its destination")
    this._assert(this.MoveCount = 1 && !this.ApplyCount && !this.AppliedFrames.Count, "The v2 bridge stages the left move without applying either frame")
    if (allMonitors)
      this._waitFor("document.getElementById('workspace-grid').dataset.draftCount==='2'", "The other monitor sees the same draft count", peer)
    this.RejectNextApply := true
    this.Host._webView.Control.ExecuteScriptAsync("document.getElementById('close-button').click()")
    this._waitFor("document.body.textContent.includes('Sample apply refused') && document.getElementById('workspace-grid').dataset.draftCount==='2'", "A rejected close keeps both edits in the overview")
    this._assert(this.Host._isOpen && !this.ApplyCount, "The refused apply leaves the host and its draft open")
    this.Host._webView.Control.ExecuteScriptAsync("document.getElementById('close-button').click()")
    this._waitFor("document.getElementById('workspace-grid').dataset.draftCount==='0'", "Close accepts the complete draft only after the apply reply")
    this._assert(!this.Host._isOpen && this.ApplyCount = 1 && this.AppliedFrames.Has("runtime-1001") && !this.AppliedFrames.Has("runtime-1002") && this.PendingFrames.Has("runtime-1002"), "Close applies the current workspace first and keeps the inactive frame pending")
    this.State["isOpen"] := true
    this.State["overviewSessionId"] += 1
    this.State["modelRevision"] += 1
    this.State["commandRevision"] += 1
    this.Host.Open(this.HandleCommand.Bind(this), this.State, false, allMonitors)
    this._waitFor("document.getElementById('workspace-grid').dataset.session==='3'", "The next overview can select the pending workspace")
    this.Host._webView.Control.ExecuteScriptAsync("document.querySelector('[data-slot=e] .workspace-target').click()")
    startedAt := A_TickCount
    while (this.Host._isOpen && A_TickCount - startedAt < 4000)
      Sleep(25)
    this._assert(!this.Host._isOpen && this.ApplyCount = 2 && this.AppliedFrames.Has("runtime-1002") && !this.PendingFrames.Count, "Selecting the deferred workspace applies its frame at entry")
    this.Close()
    FileAppend("OVERVIEW SMOKE PASSED`n", "*")
  }

  _closeFromSecondMonitor() {
    peer := this.Host._peerHosts["smoke-right"]
    this._waitFor("document.getElementById('message').textContent.includes('Workspace switching is stopped')", "The second view stays synchronized when switching stops", peer)
    peer._webView.Control.ExecuteScriptAsync("document.getElementById('close-button').click()")
    startedAt := A_TickCount
    while ((this.State["isOpen"] || this.Host._isOpen || peer._isOpen) && A_TickCount - startedAt < 3000)
      Sleep(25)
    this._assert(!this.State["isOpen"] && !this.Host._isOpen && !peer._isOpen, "Closing from the second view hides both views")
  }

  HandleCommand(commandName, payload, viewMonitor:=0) {
    requestId := payload.Get("requestId", "")
    if (commandName != "GetWorkspaceOverviewState" && commandName != "CloseWorkspaceOverview" && payload.Get("basedOnRevision", -1) != this.State["commandRevision"])
      throw Error("The sample command used the display revision instead of the command revision")
    switch commandName {
      case "GetWorkspaceOverviewState":
        this.GetCount += 1
      case "MoveWorkspaceWindow":
        if (this.UseOverviewV2 && payload.Get("overviewSessionId", 0) != this.State["overviewSessionId"])
          throw Error("V2 move did not include its draft session")
        movedWindow := 0
        for workspace in this.State["workspaces"] {
          for idx, windowRecord in workspace["windows"] {
            if (windowRecord["runtimeRecordId"] != payload["runtimeRecordId"])
              continue
            movedWindow := workspace["windows"].RemoveAt(idx)
            workspace["windowCount"] := workspace["windows"].Length
            break
          }
          if (IsObject(movedWindow))
            break
        }
        if (!IsObject(movedWindow))
          throw Error("Sample window is missing")
        if (payload.Has("placement")) {
          placement := payload["placement"]
          if (!(viewMonitor is Map) || placement["monitorKey"] != viewMonitor["key"] || !viewMonitor.Has("workWidth"))
            throw Error("Sample drop monitor is missing")
          movedWindow["geometry"] := Map("left", placement["left"], "top", placement["top"], "width", placement["width"], "height", placement["height"])
        }
        for workspace in this.State["workspaces"] {
          if (workspace["id"] = payload["workspaceId"]) {
            movedWindow["workspaceId"] := workspace["id"]
            workspace["windows"].Push(movedWindow)
            workspace["windowCount"] := workspace["windows"].Length
          }
        }
        this.MoveCount += 1
        this.State["modelRevision"] += 1
        this.State["commandRevision"] += 1
        if (this.UseOverviewV2)
          this._stageFixtureFrame(movedWindow)
      case "FocusWorkspaceWindow":
        this.FocusCount += 1
        this.LastFocusedId := payload["runtimeRecordId"]
        this.State["isOpen"] := false
        this.State["modelRevision"] += 1
        this.State["commandRevision"] += 1
        this.Host.Hide()
      case "ResizeWorkspaceWindow":
        resize := payload["resize"]
        sampleWindow := this.State["workspaces"][1]["windows"][1]
        if (!(viewMonitor is Map) || viewMonitor["key"] != resize["monitorKey"] || payload["overviewSessionId"] != this.State["overviewSessionId"] || payload["runtimeRecordId"] != sampleWindow["runtimeRecordId"] || payload["workspaceId"] != "workspace-1")
          throw Error("Sample resize crossed its workspace, monitor, or session")
        expected := resize["expected"]
        for field in ["left", "top", "width", "height"] {
          if (sampleWindow["geometry"][field] != expected[field])
            throw Error("The sample resize started from a stale frame")
        }
        this.LastResize := resize
        this.ResizeCount += 1
        sampleWindow["geometry"] := Map("left", resize["left"], "top", resize["top"], "width", resize["width"], "height", resize["height"])
        this.State["modelRevision"] += 1
        this._stageFixtureFrame(sampleWindow)
      case "SwitchWorkspace":
        if (this.UseOverviewV2)
          return this._applyFixtureDraft(requestId, payload["workspaceId"])
        this.State["activeWorkspaceId"] := payload["workspaceId"]
        this.State["modelRevision"] += 1
        this.State["commandRevision"] += 1
      case "CloseWorkspaceOverview":
        if (this.UseOverviewV2)
          return this._applyFixtureDraft(requestId, this.State["activeWorkspaceId"])
        this.State["isOpen"] := false
        this.State["modelRevision"] += 1
        this.State["commandRevision"] += 1
        this.Host.Hide()
      case "SetWorkspaceThumbnailMode":
        if (payload.Get("runtimeRecordId", "") != "runtime-1001" || payload.Get("thumbnailMode", "") != "off")
          throw Error("The sample app setting request is invalid")
        for workspace in this.State["workspaces"] {
          for card in workspace["windows"]
            card["thumbnailMode"] := "off"
        }
        this.ThumbnailModeCount += 1
        this.State["modelRevision"] += 1
        this.Host.SendThumbnail(1, "runtime-1001", 2, "")
      default:
        throw Error("Unknown sample command")
    }
    return Map("ok", true, "requestId", requestId, "modelRevision", this.State["modelRevision"], "state", this.State)
  }

  _stageFixtureFrame(windowRecord) {
    this.DraftTargets[windowRecord["runtimeRecordId"]] := Map("workspaceId", windowRecord["workspaceId"], "geometry", windowRecord["geometry"].Clone())
    this.State["draftCount"] := this.DraftTargets.Count
    this.Host.SendState(this.State)
  }

  _applyFixtureDraft(requestId, workspaceId) {
    this.State["modelRevision"] += 1
    if (this.RejectNextApply) {
      this.RejectNextApply := false
      return Map("ok", false, "requestId", requestId, "modelRevision", this.State["modelRevision"], "state", this.State, "error", Map("message", "Sample apply refused"))
    }
    for runtimeId, target in this.DraftTargets
      this.PendingFrames[runtimeId] := target
    this.DraftTargets.Clear()
    completed := []
    for runtimeId, target in this.PendingFrames {
      if (target["workspaceId"] = workspaceId) {
        completed.Push(runtimeId)
        this.AppliedFrames[runtimeId] := target["geometry"]
      }
    }
    for runtimeId in completed
      this.PendingFrames.Delete(runtimeId)
    this.ApplyCount += 1
    this.State["draftCount"] := 0
    this.State["activeWorkspaceId"] := workspaceId
    this.State["commandRevision"] += 1
    this.State["isOpen"] := false
    this.Host.Hide()
    return Map("ok", true, "requestId", requestId, "modelRevision", this.State["modelRevision"], "state", this.State)
  }

  Close() {
    if (IsObject(this.Host))
      this.Host.Close()
  }

  OnExit(*) {
    this.Close()
  }

  OnUnhandledError(error, mode) {
    try FileAppend("FAIL: Unhandled overview smoke error: " error.Message "`n", "*")
    this.Close()
    ExitApp(1)
    return true
  }

  _hasArgument(argument) {
    for providedArgument in A_Args {
      if (providedArgument = argument)
        return true
    }
    return false
  }

  _waitFor(expression, description, viewHost:=0) {
    viewHost := IsObject(viewHost) ? viewHost : this.Host
    startedAt := A_TickCount
    while (A_TickCount - startedAt < 10000) {
      try {
        if (viewHost.ReadDom("({ready:!!(" expression ")})")["ready"]) {
          this._assert(true, description)
          return
        }
      }
      Sleep(50)
    }
    throw Error(description " timed out")
  }

  _assert(condition, description) {
    if (!condition)
      throw Error(description)
    FileAppend("PASS: " description "`n", "*")
  }

  _createState() {
    slots := ["n", "ne", "e", "se", "s", "sw", "w", "nw"]
    badges := ["⬆️", "↗️", "➡️", "↘️", "⬇️", "↙️", "⬅️", "↖️"]
    colors := ["#49A84A", "#8DA63E", "#D48A33", "#D25B42", "#C84C61", "#8556B4", "#3D70C4", "#3F97A2"]
    workspaces := []
    for idx, slot in slots {
      windowRecord := Map("runtimeRecordId", "runtime-" (1000 + idx), "workspaceId", "workspace-" idx, "title", idx = 1 ? 'Editor <test> & "quotes"' : "Sample window " idx,
        "appName", "Sample App", "thumbnailMode", "resize", "thumbnailAppId", "sample-app", "color", colors[idx], "icon", "", "geometry", Map("left", 80, "top", 80, "width", 560, "height", 340),
        "isActive", idx = 1, "isLastActive", idx != 1, "unsupported", idx = 6, "canPlace", idx != 6, "needsIdentityRule", idx = 3,
        "identityReason", idx = 3 ? "Several sample windows match" : "Stable sample identity", "sessionLabel", idx = 3 ? "1 of 2" : "", "saveStatus", idx = 3 ? "Not saved - define identity" : "Stable identity")
      windows := [windowRecord]
      if (idx = 1) {
        secondWindow := windowRecord.Clone()
        secondWindow["runtimeRecordId"] := "runtime-1002"
        secondWindow["title"] := "Second editor"
        secondWindow["geometry"] := Map("left", 700, "top", 100, "width", 480, "height", 300)
        secondWindow["isActive"] := false
        windows.Push(secondWindow)
        rightWindow := secondWindow.Clone()
        rightWindow["runtimeRecordId"] := "runtime-2001"
        rightWindow["title"] := "Second screen"
        rightWindow["geometry"] := Map("left", 1400, "top", 100, "width", 360, "height", 220)
        windows.Push(rightWindow)
      }
      if (idx = 2)
        windowRecord["runtimeRecordId"] := "runtime-1010"
      workspaces.Push(Map("id", "workspace-" idx, "slot", slot, "badge", badges[idx], "directionLabel", "Sample " slot, "label", badges[idx], "color", colors[idx], "layoutName", "freeform",
        "windowCount", windows.Length, "isActive", idx = 1, "hasUnsupported", idx = 6, "windows", windows))
    }
    return Map("modelRevision", 1, "commandRevision", 50, "overviewSessionId", 1, "isOpen", true, "switchingEnabled", true, "thumbnailCaptureAvailable", true, "activeWorkspaceId", "workspace-1", "activeWindowRuntimeId", "runtime-1001", "workspaces", workspaces,
      "moveSnap", Map("enabled", false, "distance", 10, "neighborEnabled", false, "neighborDistance", 20),
      "monitors", [Map("key", "smoke-screen", "left", 40, "top", 40, "width", 960, "height", 640, "primary", true), Map("key", "smoke-right", "left", 1300, "top", 50, "width", 720, "height", 400)],
      "input", Map("confirmKeys", ["Enter", "E"], "backKeys", ["Escape", "Q"], "ownedCodes", ["KeyW", "KeyA", "KeyS", "KeyD", "Enter", "Escape", "KeyE", "KeyQ"]), "lastError", "")
  }
}
