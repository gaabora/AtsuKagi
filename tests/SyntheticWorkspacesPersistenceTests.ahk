#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspacePersistence.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesPersistenceTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesPersistenceTests)

CloneSyntheticPersistenceTestValue(value) {
  if (value is Map) {
    cloned := Map()
    for fieldName, fieldValue in value
      cloned[fieldName] := CloneSyntheticPersistenceTestValue(fieldValue)
    return cloned
  }
  if (value is Array) {
    cloned := []
    for item in value
      cloned.Push(CloneSyntheticPersistenceTestValue(item))
    return cloned
  }
  return value
}

SyntheticPersistenceTestValuesEqual(firstValue, secondValue) {
  if (firstValue is Map) {
    if (!(secondValue is Map) || firstValue.Count != secondValue.Count)
      return false
    for fieldName, fieldValue in firstValue {
      if (!secondValue.Has(fieldName) || !SyntheticPersistenceTestValuesEqual(fieldValue, secondValue[fieldName]))
        return false
    }
    return true
  }
  if (IsNumber(firstValue) && IsNumber(secondValue))
    return Abs(firstValue - secondValue) < 0.00001
  return firstValue = secondValue
}

AssertSyntheticPersistenceHasNoRuntimeIdentity(value) {
  global Yunit
  if (value is Map) {
    for fieldName, fieldValue in value {
      Yunit.assert(!RegExMatch(fieldName, "i)^(hwnd|pid|runtimeRecordId|rootOwnerHwnd|ownerHwnd|popupHwnd)$"), "export must not contain runtime identity keys")
      AssertSyntheticPersistenceHasNoRuntimeIdentity(fieldValue)
    }
  } else if (value is Array) {
    for item in value
      AssertSyntheticPersistenceHasNoRuntimeIdentity(item)
  } else if (Type(value) = "String") {
    Yunit.assert(!RegExMatch(value, "^runtime-\d+$"), "saved references must use profile IDs instead of runtime IDs")
  }
}

FindSyntheticPersistenceTestProfile(state, profileId) {
  for profile in state["windowProfiles"] {
    if (profile["id"] = profileId)
      return profile
  }
  return 0
}

class SyntheticPersistenceStoreDouble {
  __New(state) {
    this.Current := SyntheticWorkspaceStateSchema.Validate(state)
    this.LastError := ""
    this.Pending := 0
    this.SaveCount := 0
    this.ScheduleCount := 0
    this.FlushCount := 0
    this.CloseCount := 0
    this.ReopenCount := 0
    this.Closed := false
    this.FailSave := false
    this.HasLoaded := true
    this.WriteBlocked := false
  }

  SaveNow(candidate, preservePendingOnFailure:=false) {
    this.SaveCount += 1
    if (this.FailSave || this.Closed) {
      if (!preservePendingOnFailure)
        this.Pending := 0
      this.LastError := this.Closed ? "Test store is closed" : "Test disk write failed"
      return false
    }
    this.Pending := 0
    this.Current := SyntheticWorkspaceStateSchema.Validate(candidate)
    this.LastError := ""
    return true
  }

  ScheduleSave(candidate) {
    this.ScheduleCount += 1
    if (this.Closed) {
      this.LastError := "Test store is closed"
      return false
    }
    this.Pending := SyntheticWorkspaceStateSchema.Validate(candidate)
    this.LastError := ""
    return true
  }

  ScheduleCapture(callback) {
    this.ScheduleCount += 1
    if (this.Closed)
      return false
    this.Pending := callback
    return true
  }

  Flush() {
    this.FlushCount += 1
    if (IsObject(this.Pending) && HasMethod(this.Pending, "Call"))
      return this.SaveNow(this.Pending.Call())
    return this.Pending is Map ? this.SaveNow(this.Pending) : true
  }

  Close() {
    this.CloseCount += 1
    this.Closed := true
    this.Pending := 0
    return true
  }

  Reopen() {
    if (this.Closed)
      this.ReopenCount += 1
    this.Closed := false
    return true
  }
}

class SyntheticPersistenceHandoffDouble {
  __New() {
    this.Text := 0
    this.StartTimes := Map()
    this.DeleteCount := 0
  }

  ReadText() => this.Text
  WriteText(text) {
    this.Text := text
    return true
  }
  Delete() {
    this.DeleteCount += 1
    this.Text := 0
    return true
  }
  ReadProcessStartTime(processId) => this.StartTimes.Get(processId, "start-" processId)
}

; Make both test windows VS Code windows with these titles.
SetSyntheticPersistenceCodeWindows(fixture, editorTitle, browserTitle) {
  for windowHwnd, windowTitle in Map(fixture.EditorHwnd, editorTitle, fixture.BrowserHwnd, browserTitle) {
    snapshot := fixture.Snapshots.SnapshotsByHwnd[windowHwnd]
    snapshot["executablePath"] := "C:\Apps\Code.exe"
    snapshot["executableName"] := "Code.exe"
    snapshot["windowClass"] := "Chrome_WidgetWin_1"
    snapshot["appUserModelId"] := "Microsoft.VisualStudioCode"
    snapshot["title"] := windowTitle
  }
}

class SyntheticPersistenceMonitorDouble {
  __New() {
    this.Primary := Map("key", "monitor-a", "primary", true, "left", 0, "top", 0, "right", 1000, "bottom", 800,
      "workLeft", 0, "workTop", 0, "workRight", 1000, "workBottom", 800)
  }

  ReadMonitors() {
    return [CloneSyntheticPersistenceTestValue(this.Primary)]
  }

  GetFallbackMonitorKey(monitors) {
    return "monitor-a"
  }
}

class SyntheticPersistenceSnapshotDouble {
  __New(monitorBackend, hwndBase:=1000, reverseOrder:=false, sameApp:=false) {
    this.Monitors := monitorBackend
    this.SnapshotsByHwnd := Map()
    this.Order := reverseOrder ? [hwndBase + 2, hwndBase + 1] : [hwndBase + 1, hwndBase + 2]
    this.AddWindow(hwndBase + 1, "Editor", 100)
    this.AddWindow(hwndBase + 2, sameApp ? "Editor" : "Browser", 500)
  }

  AddWindow(windowHwnd, appName, left) {
    this.SnapshotsByHwnd[windowHwnd] := Map(
      "hwnd", windowHwnd, "pid", windowHwnd + 10000, "ownerHwnd", 0, "rootOwnerHwnd", windowHwnd,
      "executablePath", "C:\Apps\" appName ".exe", "executableName", appName ".exe", "windowClass", appName "Window",
      "appUserModelId", "Example." appName, "appUserModelIdAvailable", true, "title", appName " document",
      "classification", "managed", "classificationReason", "Test root window", "metadataReadable", true,
      "geometry", Map("left", left, "top", 80, "width", 400, "height", 300), "monitor", this.Monitors.Primary,
      "visible", true, "minimized", false, "maximized", false, "fullscreen", false, "topmost", false, "resizable", true,
      "cloaked", false, "responsive", true, "stackIndex", windowHwnd
    )
  }

  ReadTopLevelWindowSnapshots() {
    snapshots := []
    for windowHwnd in this.Order {
      if (this.SnapshotsByHwnd.Has(windowHwnd))
        snapshots.Push(this.ReadWindowSnapshot(windowHwnd))
    }
    return snapshots
  }

  ReadWindowSnapshot(windowHwnd) {
    return this.SnapshotsByHwnd.Has(windowHwnd) ? CloneSyntheticPersistenceTestValue(this.SnapshotsByHwnd[windowHwnd]) : 0
  }

  ReadReconciliationWindowSnapshots(knownHidden:=0) {
    return this.ReadTopLevelWindowSnapshots()
  }

  Close() {
    return true
  }
}

class SyntheticPersistenceEventDouble {
  Start(eventCallback, reconciliationCallback) {
    this._eventCallback := eventCallback
    this._reconciliationCallback := reconciliationCallback
    return true
  }

  Stop() {
    return true
  }

  SetReconciliationPaused(paused) {
    return true
  }

  RequestReconciliation() {
    return true
  }

  Emit(eventType, windowHwnd) {
    return this._eventCallback.Call(Map("type", eventType, "hwnd", windowHwnd, "eventTime", 1234))
  }
}

class SyntheticPersistencePlacementDouble {
  __New(snapshotBackend) {
    this.Snapshots := snapshotBackend
    this.ForegroundHwnd := snapshotBackend.Order[1]
    this.VerifyResults := []
    this.RollbackCount := 0
    this.LastPlan := 0
    this._priorSnapshots := Map()
  }

  Start() {
    return true
  }

  ApplyPlan(plan) {
    this.LastPlan := plan
    for windowPlan in plan["windows"] {
      windowHwnd := windowPlan["hwnd"]
      snapshot := this.Snapshots.SnapshotsByHwnd[windowHwnd]
      if (!this._priorSnapshots.Has(windowHwnd))
        this._priorSnapshots[windowHwnd] := CloneSyntheticPersistenceTestValue(snapshot)
      for fieldName in ["geometry", "topmost", "minimized"] {
        if (windowPlan.Get("apply" StrTitle(fieldName), false))
          snapshot[fieldName] := CloneSyntheticPersistenceTestValue(windowPlan["target"][fieldName])
      }
    }
    if (!plan.Get("preserveForeground", false))
      this.ForegroundHwnd := plan.Get("focusHwnd", 0)
    return Map("success", true, "unsafeStack", false, "reason", "")
  }

  VerifyPlan(plan) {
    return this.VerifyResults.Length ? this.VerifyResults.RemoveAt(1) : true
  }

  VerifyStackPlan(plan) {
    return true
  }

  RollbackPlan(plan) {
    this.RollbackCount += 1
    for windowHwnd, snapshot in this._priorSnapshots
      this.Snapshots.SnapshotsByHwnd[windowHwnd] := CloneSyntheticPersistenceTestValue(snapshot)
    this._priorSnapshots := Map()
    return true
  }

  CommitPlan(plan) {
    this._priorSnapshots := Map()
  }

  EmergencyRestore(records) {
    return true
  }

  RepairRecoveredUnsupported(records) {
    return []
  }

  GetForegroundHwnd() {
    return this.ForegroundHwnd
  }

  IsInternalWindow(windowHwnd) {
    return false
  }

  Close() {
    return true
  }
}

class SyntheticPersistenceFixture {
  __New(state:=0, hwndBase:=1000, reverseOrder:=false, sameApp:=false, enableTiles:=false, handoff:=0, prepare:=0) {
    if (!(state is Map))
      state := SyntheticWorkspaceStateSchema.CreateDefault()
    this.Store := SyntheticPersistenceStoreDouble(state)
    this.Persistence := SyntheticWorkspacePersistence(this.Store)
    this.Persistence.HandoffBackend := handoff
    this.Model := SyntheticWorkspaceStateSchema.ToModel(state)
    this.Monitors := SyntheticPersistenceMonitorDouble()
    this.Snapshots := SyntheticPersistenceSnapshotDouble(this.Monitors, hwndBase, reverseOrder, sameApp)
    this.Events := SyntheticPersistenceEventDouble()
    this.Placement := SyntheticPersistencePlacementDouble(this.Snapshots)
    this.Runtime := SyntheticWorkspaceRuntime(this.Model, this.Snapshots, 0, this.Events, this.Placement, this.Monitors, this.Persistence)
    this.Runtime.TilingEnabled := enableTiles
    this.EditorHwnd := hwndBase + 1
    this.BrowserHwnd := hwndBase + 2
    this.SourceWorkspaceId := state["slotMap"]["n"]
    this.DestinationWorkspaceId := state["slotMap"]["e"]
    if (HasMethod(prepare))
      prepare.Call(this)
    this.Runtime.Start()
  }

  Stop() {
    if (this.Runtime.IsRunning())
      this.Runtime.Stop()
  }
}

class SyntheticWorkspacesPersistenceTests {
  T01_AssignmentSlotsGeometryAndFocusSurviveFreshRuntime() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    fresh := 0
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      oldRuntimeId := editor.RuntimeRecordId
      fixture.Runtime.MoveWindowAndSwitchWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]["geometry"] := Map("left", 250, "top", 200, "width", 500, "height", 400)
      fixture.Events.Emit("geometry", fixture.EditorHwnd)
      fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
      fixture.Model.SwapSlots("n", "w")
      Yunit.assert(fixture.Persistence.Save(true), "committed runtime state must save")
      saved := CloneSyntheticPersistenceTestValue(fixture.Store.Current)
      savedProfile := FindSyntheticPersistenceTestProfile(saved, editor.MatchedProfileId)
      expectedNormalized := Map("left", 0.25, "top", 0.25, "width", 0.5, "height", 0.5)
      Yunit.assert(savedProfile["workspaceId"] = fixture.DestinationWorkspaceId, "the profile must save its workspace assignment")
      Yunit.assert(SyntheticPersistenceTestValuesEqual(savedProfile["placementsByMonitor"]["monitor-a"], expectedNormalized), "freeform placement must save as a normalized rectangle")
      AssertSyntheticPersistenceHasNoRuntimeIdentity(saved)
      fresh := SyntheticPersistenceFixture(saved, 2000, true)
      restored := fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd)
      Yunit.assert(restored.Hwnd != editor.Hwnd && restored.Pid != editor.Pid && restored.RuntimeRecordId != oldRuntimeId, "restart must use new OS and session IDs")
      Yunit.assert(restored.WorkspaceId = fixture.DestinationWorkspaceId && restored.MatchedProfileId = editor.MatchedProfileId, "stable identity must restore assignment after restart")
      Yunit.assert(fresh.Model.GetWorkspaceIdForSlot("w") = fixture.SourceWorkspaceId, "the swapped slot map must survive restart")
      liveFrame := fresh.Snapshots.SnapshotsByHwnd[fresh.EditorHwnd]["geometry"]
      Yunit.assert(!SyntheticPersistenceTestValuesEqual(restored.State.Desired["placement"]["normalized"], expectedNormalized), "startup must not replay old geometry")
      Yunit.assert(SyntheticPersistenceTestValuesEqual(restored.State.Desired["geometry"], liveFrame), "live placement must seed the new runtime record")
      focusHistory := fresh.Model.GetWorkspace(fixture.DestinationWorkspaceId).FocusHistory
      Yunit.assert(focusHistory.Length && focusHistory[1] = restored.RuntimeRecordId, "saved profile focus must resolve to the new runtime record")
    } finally {
      if (IsObject(fresh))
        fresh.Stop()
      fixture.Stop()
    }
  }

  T02b_RestartHandoffKeepsTheWorkspaceOfSameAppWindows() {
    global Yunit
    handoff := SyntheticPersistenceHandoffDouble()
    fixture := SyntheticPersistenceFixture(0, 1000, false, true, false, handoff)
    fresh := 0
    try {
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      fixture.Stop()
      Yunit.assert(Type(handoff.Text) = "String" && InStr(handoff.Text, "hwnd"), "a normal stop writes the hand-off")
      AssertSyntheticPersistenceHasNoRuntimeIdentity(fixture.Store.Current)
      handoff.DeleteCount := 0
      fresh := SyntheticPersistenceFixture(fixture.Store.Current, 1000, false, true, false, handoff)
      editor := fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd)
      other := fresh.Runtime.Cache.GetByHwnd(fresh.BrowserHwnd)
      Yunit.assert(editor.WorkspaceId = fixture.DestinationWorkspaceId && editor.HandoffRestored, "the same live window gets its workspace back")
      Yunit.assert(other.WorkspaceId = fixture.SourceWorkspaceId, "the other copy keeps its own workspace")
      Yunit.assert(handoff.Text = 0 && handoff.DeleteCount = 1, "the hand-off is read once and deleted")
    } finally {
      if (IsObject(fresh))
        fresh.Stop()
      fixture.Stop()
    }
  }

  T02b2_RestartHandoffWithoutAnEntryForALiveWindowStillStarts() {
    global Yunit
    handoff := SyntheticPersistenceHandoffDouble()
    fixture := SyntheticPersistenceFixture(0, 1000, false, true, false, handoff)
    fresh := 0
    try {
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      fixture.Stop()
      ; Keep only the editor: the other live window opened after the exit, so the file has no entry for it.
      codec := SyntheticWorkspaceStateJsonCodec()
      saved := codec.Parse(handoff.Text)
      kept := []
      for entry in saved["windows"] {
        if (entry["hwnd"] = fixture.EditorHwnd)
          kept.Push(entry)
      }
      saved["windows"] := kept
      handoff.Text := codec.Stringify(saved)
      fresh := SyntheticPersistenceFixture(fixture.Store.Current, 1000, false, true, false, handoff)
      Yunit.assert(fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd).WorkspaceId = fixture.DestinationWorkspaceId, "the window in the hand-off gets its workspace back")
      Yunit.assert(IsObject(fresh.Runtime.Cache.GetByHwnd(fresh.BrowserHwnd)), "a live window without an entry does not stop the startup")
    } finally {
      if (IsObject(fresh))
        fresh.Stop()
      fixture.Stop()
    }
  }

  T02b3_RestartHandoffFrameWinsOverAnOlderDesiredFrame() {
    global Yunit
    handoff := SyntheticPersistenceHandoffDouble()
    fixture := SyntheticPersistenceFixture(0, 1000, false, true, false, handoff)
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      newer := Map("monitorKey", "monitor-new", "normalized", Map("left", 0.1, "top", 0.1, "width", 0.6, "height", 0.9))
      editor.State.Desired["placement"] := Map("monitorKey", "monitor-old", "normalized", Map("left", 0, "top", 0, "width", 0.5, "height", 0.5))
      editor.State.Desired["geometry"] := Map("left", 0, "top", 0, "width", 100, "height", 100)
      entry := Map("hwnd", editor.Hwnd, "pid", editor.Pid, "processStart", "start-" editor.Pid, "windowClass", editor.WindowClass,
        "executableName", editor.ExecutableName, "workspaceId", editor.WorkspaceId, "placement", newer)
      Yunit.assert(fixture.Persistence._applyHandoff(editor, entry), "the same live window takes the hand-off")
      Yunit.assert(editor.State.Desired["placement"]["monitorKey"] = "monitor-new" && !editor.State.Desired.Has("geometry"), "the hand-off frame replaces an older desired frame")
    } finally fixture.Stop()
  }

  T02c_RestartHandoffRefusesAReusedHandleAndAnOldFile() {
    global Yunit
    handoff := SyntheticPersistenceHandoffDouble()
    fixture := SyntheticPersistenceFixture(0, 1000, false, true, false, handoff)
    fresh := 0
    try {
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      fixture.Stop()
      saved := handoff.Text
      ; The same HWND and PID now belong to a new process.
      handoff.StartTimes[fixture.EditorHwnd + 10000] := "start-new"
      fresh := SyntheticPersistenceFixture(fixture.Store.Current, 1000, false, true, false, handoff)
      Yunit.assert(fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd).WorkspaceId = fixture.SourceWorkspaceId, "a different process start time is not the same window")
      fresh.Stop()
      handoff.StartTimes := Map()
      handoff.Text := RegExReplace(saved, '"writtenAt": ?"\d{14}"', '"writtenAt": "20000101000000"')
      fresh := SyntheticPersistenceFixture(fixture.Store.Current, 1000, false, true, false, handoff)
      Yunit.assert(fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd).WorkspaceId = fixture.SourceWorkspaceId, "an old hand-off is ignored")
    } finally {
      if (IsObject(fresh))
        fresh.Stop()
      fixture.Stop()
    }
  }

  T02d_TitleKeyReadsTheFolderAndCleansTheTitle() {
    global Yunit
    dot := Chr(0x25CF)
    Yunit.assert(SyntheticWorkspaceWindowTitleKey.Read("Code.exe", dot " main.ts - Haribol! - Visual Studio Code") = "Haribol!", "VS Code gives the folder")
    Yunit.assert(SyntheticWorkspaceWindowTitleKey.Read("code.exe", "Haribol! - Visual Studio Code [Administrator]") = "Haribol!", "a window without an editor gives the folder")
    Yunit.assert(SyntheticWorkspaceWindowTitleKey.Read("Code.exe", "Visual Studio Code") = "", "the app name alone has no key")
    Yunit.assert(SyntheticWorkspaceWindowTitleKey.Read("vivaldi.exe", "(3) Inbox - Mail - Vivaldi") = "Inbox - Mail", "other apps lose the app name and the counter")
    Yunit.assert(SyntheticWorkspaceWindowTitleKey.Read("notepad.exe", "Untitled") = "", "a title with one part has no key")
  }

  T02e_TitleKeyRestoresSameAppWindowsAfterRestart() {
    global Yunit
    prepare := (fixture) => SetSyntheticPersistenceCodeWindows(fixture, "main.ts - alpha - Visual Studio Code", Chr(0x25CF) " notes.md - beta - Visual Studio Code")
    fixture := SyntheticPersistenceFixture(0, 1000, false, true, false, 0, prepare)
    fresh := 0
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(editor.IdentitySaveEligible && editor.TitleProfileId != "", "a unique folder key gives a stable identity")
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      Yunit.assert(fixture.Persistence.Save(true), "the state saves")
      saved := CloneSyntheticPersistenceTestValue(fixture.Store.Current)
      AssertSyntheticPersistenceHasNoRuntimeIdentity(saved)
      keys := Map()
      for profile in saved["windowProfiles"] {
        if (profile["match"].Has("title"))
          keys[profile["match"]["title"]["value"]] := profile["workspaceId"]
      }
      Yunit.assert(keys.Get("alpha", "") = fixture.DestinationWorkspaceId && keys.Get("beta", "") = fixture.SourceWorkspaceId, "each folder saves its workspace")
      ; After a restart VS Code shows another file of the same folder.
      freshPrepare := (freshFixture) => SetSyntheticPersistenceCodeWindows(freshFixture, "other.ts - alpha - Visual Studio Code", "beta - Visual Studio Code")
      fresh := SyntheticPersistenceFixture(saved, 2000, true, true, false, 0, freshPrepare)
      Yunit.assert(fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd).WorkspaceId = fixture.DestinationWorkspaceId, "the alpha window returns to its workspace")
      Yunit.assert(fresh.Runtime.Cache.GetByHwnd(fresh.BrowserHwnd).WorkspaceId = fixture.SourceWorkspaceId, "the beta window stays")
    } finally {
      if (IsObject(fresh))
        fresh.Stop()
      fixture.Stop()
    }
  }

  T02f_TitleKeyNeverMovesAKnownWindowOrGuessesASharedKey() {
    global Yunit
    prepare := (fixture) => SetSyntheticPersistenceCodeWindows(fixture, "a.ts - alpha - Visual Studio Code", "b.ts - beta - Visual Studio Code")
    fixture := SyntheticPersistenceFixture(0, 1000, false, true, false, 0, prepare)
    try {
      ; A saved profile for the gamma folder is on another workspace.
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.BrowserHwnd)
      fixture.Snapshots.SnapshotsByHwnd[fixture.BrowserHwnd]["title"] := "b.ts - gamma - Visual Studio Code"
      fixture.Runtime.Refresh()
      Yunit.assert(fixture.Persistence.Save(true), "the state saves")
      fixture.Snapshots.SnapshotsByHwnd[fixture.BrowserHwnd]["title"] := "b.ts - delta - Visual Studio Code"
      fixture.Runtime.Refresh()
      fixture.Runtime.MoveWindowToWorkspace(fixture.SourceWorkspaceId, fixture.BrowserHwnd)
      Yunit.assert(fixture.Persistence.Save(true), "the state saves")
      gammaWorkspaceId := ""
      for profile in fixture.Store.Current["windowProfiles"] {
        if (profile["match"].Has("title") && profile["match"]["title"]["value"] = "gamma")
          gammaWorkspaceId := profile["workspaceId"]
      }
      Yunit.assert(gammaWorkspaceId = fixture.DestinationWorkspaceId, "the gamma folder is saved on the other workspace")
      ; The alpha window opens the gamma folder. Its title changes, but it stays where it is.
      fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]["title"] := "c.ts - gamma - Visual Studio Code"
      fixture.Runtime.Refresh()
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(editor.WorkspaceId = fixture.SourceWorkspaceId, "a title change must not move a window with a known identity")
      ; Two windows with the same folder are not told apart.
      fixture.Snapshots.SnapshotsByHwnd[fixture.BrowserHwnd]["title"] := "d.ts - gamma - Visual Studio Code"
      fixture.Runtime.Refresh()
      Yunit.assert(!fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd).IdentitySaveEligible && !fixture.Runtime.Cache.GetByHwnd(fixture.BrowserHwnd).IdentitySaveEligible, "a shared key gives no identity")
    } finally fixture.Stop()
  }

  T02_SameAppAmbiguousMoveRemainsSessionOnly() {
    global Yunit
    fixture := SyntheticPersistenceFixture(0, 1000, false, true)
    try {
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(editor.WorkspaceId = fixture.DestinationWorkspaceId && editor.NeedsIdentityRule && !editor.IdentitySaveEligible, "an ambiguous root may move for this session only")
      Yunit.assert(fixture.Persistence.Save(true), "other valid state may still save")
      Yunit.assert(fixture.Store.Current["windowProfiles"].Length = 0, "ambiguous same-app roots must not get guessed automatic profiles")
      Yunit.assert(editor.IdentitySessionLabel != "", "ambiguous same-app roots need a visible session label")
    } finally fixture.Stop()
  }

  T03_MissingMonitorPlacementStaysInSavedProfile() {
    global Yunit
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    missingPlacement := Map("left", 0.1, "top", 0.2, "width", 0.4, "height", 0.5)
    profile := Map("id", "saved-editor", "source", "user", "priority", 100, "identityConfirmed", false,
      "match", Map("executableName", "Editor.exe"), "workspaceId", state["slotMap"]["e"],
      "placementsByMonitor", Map("missing-monitor", missingPlacement), "visuals", Map())
    state["windowProfiles"].Push(profile)
    fixture := SyntheticPersistenceFixture(state)
    try {
      fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
      Yunit.assert(fixture.Persistence.Save(true), "projection must remain valid saved state")
      savedProfile := FindSyntheticPersistenceTestProfile(fixture.Store.Current, "saved-editor")
      Yunit.assert(SyntheticPersistenceTestValuesEqual(savedProfile["placementsByMonitor"]["missing-monitor"], missingPlacement), "a temporary monitor projection must not replace its saved monitor placement")
      record := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(record.State.Desired["placement"]["monitorKey"] = "monitor-a", "the live desired state uses the monitor observed at startup")
    } finally fixture.Stop()
  }

  T05_DiskFailureDoesNotRollBackSuccessfulSwitch() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    try {
      Yunit.assert(fixture.Persistence.Save(true), "the prior state must save")
      fixture.Store.FailSave := true
      Yunit.assert(fixture.Runtime.MoveWindowAndSwitchWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd), "a disk error must not turn a verified workspace switch into an apply error")
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(editor.WorkspaceId = fixture.DestinationWorkspaceId && fixture.Model.GetActiveWorkspaceId() = fixture.DestinationWorkspaceId, "the successful switch must stay committed after disk failure")
      ; The switch schedules its save, so the disk write happens after the overview exit.
      Yunit.assert(fixture.Store.ScheduleCount > 0 && !fixture.Store.Flush(), "the scheduled save reaches the failing disk")
      Yunit.assert(fixture.Placement.RollbackCount = 0 && fixture.Persistence.LastError != "", "disk failure needs diagnostics, not window rollback")
      fixture.Store.FailSave := false
      Yunit.assert(fixture.Persistence.Save(true), "the current committed state must save when the disk works again")
    } finally fixture.Stop()
  }

  T06_SlotSwapSavesImmediately() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    try {
      baselineSaveCount := fixture.Store.SaveCount
      fixture.Model.SwapSlots("n", "e")
      Yunit.assert(fixture.Store.SaveCount = baselineSaveCount + 1, "a slot swap must use an immediate save")
      Yunit.assert(fixture.Store.Current["slotMap"]["e"] = fixture.SourceWorkspaceId, "the immediate save must contain the new slot mapping")
    } finally fixture.Stop()
  }

  T07_GeometryEventUsesQueuedSaveAndCloseFlushesIt() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    try {
      baselineSaveCount := fixture.Store.SaveCount
      baselineScheduleCount := fixture.Store.ScheduleCount
      fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]["geometry"] := Map("left", 200, "top", 160, "width", 500, "height", 400)
      fixture.Events.Emit("geometry", fixture.EditorHwnd)
      Yunit.assert(fixture.Store.ScheduleCount > baselineScheduleCount && fixture.Store.SaveCount = baselineSaveCount, "a geometry event must queue state instead of writing immediately")
      Yunit.assert(IsObject(fixture.Store.Pending) && HasMethod(fixture.Store.Pending, "Call"), "geometry capture itself must wait for the queued save")
      fixture.Runtime.Stop()
      Yunit.assert(fixture.Store.FlushCount = 1 && fixture.Store.CloseCount = 1, "runtime stop must flush and close its state store")
      editorProfile := FindSyntheticPersistenceTestProfile(fixture.Store.Current, "window-profile-1")
      expectedNormalized := Map("left", 0.2, "top", 0.2, "width", 0.5, "height", 0.5)
      Yunit.assert(SyntheticPersistenceTestValuesEqual(editorProfile["placementsByMonitor"]["monitor-a"], expectedNormalized), "cleanup must save the final normalized geometry before clearing the cache")
    } finally fixture.Stop()
  }

  T08_ReusedHwndWithNewProcessGetsNewSessionRecord() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    try {
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      oldRecord := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      oldRecord.State.Desired["staleIdentityMarker"] := true
      replacement := fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]
      replacement["pid"] += 999
      replacement["executablePath"] := "C:\Apps\Replacement.exe"
      replacement["executableName"] := "Replacement.exe"
      replacement["windowClass"] := "ReplacementWindow"
      replacement["appUserModelId"] := "Example.Replacement"
      replacement["title"] := "A new application"
      fixture.Events.Emit("create", fixture.EditorHwnd)
      newRecord := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(newRecord.RuntimeRecordId != oldRecord.RuntimeRecordId, "a reused HWND with a new PID must get a new session record")
      Yunit.assert(newRecord.WorkspaceId = fixture.SourceWorkspaceId, "a new application must not inherit the old HWND assignment")
      Yunit.assert(!newRecord.State.Desired.Has("staleIdentityMarker") && !newRecord.State.Pending.Count, "a reused HWND must not inherit old desired or pending state")
      Yunit.assert(newRecord.MatchedProfileId != oldRecord.MatchedProfileId, "a new application must not inherit the old profile")
    } finally fixture.Stop()
  }

  T10_LaterBornInactiveProfileRestoresThroughNormalTransaction() {
    global Yunit
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    normalized := Map("left", 0.2, "top", 0.25, "width", 0.4, "height", 0.5)
    state["windowProfiles"].Push(Map("id", "late-app", "source", "user", "priority", 100, "identityConfirmed", false,
      "match", Map("executableName", "Late.exe"), "workspaceId", state["slotMap"]["e"],
      "placementsByMonitor", Map("monitor-a", normalized), "visuals", Map()))
    fixture := SyntheticPersistenceFixture(state)
    try {
      arrivals := []
      fixture.Runtime.OnWindowArrivedElsewhere := (record) => arrivals.Push(record.Hwnd)
      fixture.Snapshots.AddWindow(1003, "Late", 600)
      fixture.Snapshots.Order.Push(1003)
      fixture.Events.Emit("create", 1003)
      fixture.Runtime.Reconcile()
      record := fixture.Runtime.Cache.GetByHwnd(1003)
      Yunit.assert(record.WorkspaceId = fixture.DestinationWorkspaceId && record.MatchedProfileId = "late-app", "a later-born window must restore its saved inactive assignment")
      Yunit.assert(arrivals.Length = 1 && arrivals[1] = 1003, "the user hears that a pinned window opened on another workspace")
      Yunit.assert(fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId, "restoring an inactive profile must not switch the active workspace")
      inactivePlanned := false
      if (fixture.Placement.LastPlan is Map) {
        for windowPlan in fixture.Placement.LastPlan["windows"] {
          if (windowPlan["hwnd"] = 1003 && windowPlan["role"] = "inactive")
            inactivePlanned := true
        }
      }
      Yunit.assert(inactivePlanned, "a later-born inactive profile must enter a verified stack transaction, even without an older committed plan")
      fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
      expectedGeometry := Map("left", 200, "top", 200, "width", 400, "height", 400)
      Yunit.assert(SyntheticPersistenceTestValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1003]["geometry"], expectedGeometry), "activating the later-born profile must apply its saved normalized placement")
    } finally fixture.Stop()
  }

  ; A new window with only an automatic profile opens on the active workspace, not where an older window of the same app was.
  T10b_LaterBornWindowWithAnAutomaticProfileStaysOnTheActiveWorkspace() {
    global Yunit
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["windowProfiles"].Push(Map("id", "late-auto", "source", "auto", "priority", 0, "identityConfirmed", false,
      "match", Map("executableName", "Late.exe"), "workspaceId", state["slotMap"]["e"],
      "placementsByMonitor", Map(), "visuals", Map()))
    fixture := SyntheticPersistenceFixture(state)
    try {
      arrivals := []
      fixture.Runtime.OnWindowArrivedElsewhere := (record) => arrivals.Push(record.Hwnd)
      fixture.Snapshots.AddWindow(1003, "Late", 600)
      fixture.Snapshots.Order.Push(1003)
      fixture.Events.Emit("create", 1003)
      fixture.Runtime.Reconcile()
      record := fixture.Runtime.Cache.GetByHwnd(1003)
      Yunit.assert(record.MatchedProfileId = "late-auto" && record.WorkspaceId = fixture.SourceWorkspaceId && !arrivals.Length, "the new window stays where it opened, with no notice")
      Yunit.assert(fixture.Persistence.Save(true) && FindSyntheticPersistenceTestProfile(fixture.Store.Current, "late-auto")["workspaceId"] = fixture.SourceWorkspaceId, "the profile follows the new window")
    } finally fixture.Stop()
  }

  T10c_LaterBornWindowOfAPinnedAppGoesToItsWorkspaceWithANotice() {
    global Yunit
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["appVisualRules"].Push(Map("id", "pin-app-1", "priority", 0, "match", Map("executablePath", "c:\apps\late.exe"), "visuals", Map(), "pinnedWorkspaceId", state["slotMap"]["e"]))
    fixture := SyntheticPersistenceFixture(state)
    try {
      arrivals := []
      fixture.Runtime.OnWindowArrivedElsewhere := (record) => arrivals.Push(record.Hwnd)
      fixture.Snapshots.AddWindow(1003, "Late", 600)
      fixture.Snapshots.SnapshotsByHwnd[1003]["executablePath"] := "C:\Apps\Late.exe"
      fixture.Snapshots.SnapshotsByHwnd[1003]["classification"] := "ignored"
      fixture.Snapshots.Order.Push(1003)
      fixture.Events.Emit("create", 1003)
      fixture.Runtime.Reconcile()
      record := fixture.Runtime.Cache.GetByHwnd(1003)
      Yunit.assert(IsObject(record) && record.Classification = "ignored" && record.WorkspaceId != fixture.DestinationWorkspaceId && !arrivals.Length, "a window that is still hidden waits")
      fixture.Snapshots.SnapshotsByHwnd[1003]["classification"] := "managed"
      fixture.Events.Emit("show", 1003)
      fixture.Runtime.Reconcile()
      Yunit.assert(record.ExecutablePath = "C:\Apps\Late.exe", "the test window has the pinned program path")
      Yunit.assert(record.WorkspaceId = fixture.DestinationWorkspaceId && arrivals.Length = 1 && fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId, "the pinned app opens on its workspace, the user gets a notice, and the workspace does not switch")
      fixture.Runtime.Reconcile()
      Yunit.assert(arrivals.Length = 1 && record.WorkspaceId = fixture.DestinationWorkspaceId, "the pin is checked once per window")
    } finally fixture.Stop()
  }

  T11_StopAndStartAgainReopensSavingAndSlotCallback() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    try {
      fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      profileId := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd).MatchedProfileId
      fixture.Runtime.Stop()
      Yunit.assert(fixture.Store.Closed, "stop must close the store")
      Yunit.assert(fixture.Runtime.Start(), "the same runtime must start again after stop")
      Yunit.assert(!fixture.Store.Closed && fixture.Store.ReopenCount = 1, "start must reopen the closed store")
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(editor.MatchedProfileId = profileId && editor.WorkspaceId = fixture.DestinationWorkspaceId, "restart of the same runtime must restore its saved assignment")
      baselineSaveCount := fixture.Store.SaveCount
      fixture.Model.SwapSlots("n", "e")
      Yunit.assert(fixture.Store.SaveCount = baselineSaveCount + 1 && fixture.Persistence.LastError = "", "restart must restore the slot-change save callback")
      Yunit.assert(fixture.Store.Current["slotMap"]["e"] = fixture.SourceWorkspaceId, "the reopened store must receive changed slots")
    } finally fixture.Stop()
  }

  T12_ProfileChangeUsesNewAssignmentAndPlacementAfterManualMove() {
    global Yunit
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    firstNormalized := Map("left", 0.1, "top", 0.1, "width", 0.3, "height", 0.4)
    secondNormalized := Map("left", 0.5, "top", 0.25, "width", 0.3, "height", 0.5)
    state["windowProfiles"].Push(Map("id", "project-one", "source", "user", "priority", 100, "identityConfirmed", false,
      "match", Map("executableName", "Editor.exe", "title", Map("mode", "contains", "value", "Project One")),
      "workspaceId", state["slotMap"]["n"], "placementsByMonitor", Map("monitor-a", firstNormalized), "visuals", Map()))
    state["windowProfiles"].Push(Map("id", "project-two", "source", "user", "priority", 100, "identityConfirmed", false,
      "match", Map("executableName", "Editor.exe", "title", Map("mode", "contains", "value", "Project Two")),
      "workspaceId", state["slotMap"]["e"], "placementsByMonitor", Map("monitor-a", secondNormalized), "visuals", Map()))
    fixture := SyntheticPersistenceFixture(state)
    try {
      fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]["title"] := "Project One - Editor"
      fixture.Events.Emit("title", fixture.EditorHwnd)
      fixture.Runtime.Reconcile()
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(editor.MatchedProfileId = "project-one", "the first explicit project must become the stable profile")
      manualWorkspaceId := fixture.Model.GetWorkspaceIdForSlot("s")
      fixture.Runtime.MoveWindowToWorkspace(manualWorkspaceId, fixture.EditorHwnd)
      Yunit.assert(editor.WorkspaceId = manualWorkspaceId && editor.IdentitySessionChanged, "the first project must have a manual session assignment before its title changes")
      fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]["title"] := "Project Two - Editor"
      fixture.Events.Emit("title", fixture.EditorHwnd)
      fixture.Runtime.Reconcile()
      Yunit.assert(editor.MatchedProfileId = "project-two" && editor.WorkspaceId = fixture.DestinationWorkspaceId, "a real profile change must use the new profile assignment despite the old manual move")
      Yunit.assert(SyntheticPersistenceTestValuesEqual(editor.State.Desired["placement"]["normalized"], secondNormalized), "a real profile change must replace old desired placement with the new profile placement")
      fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
      expectedGeometry := Map("left", 500, "top", 200, "width", 300, "height", 400)
      Yunit.assert(SyntheticPersistenceTestValuesEqual(fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]["geometry"], expectedGeometry), "the new project must use its own saved geometry")
      Yunit.assert(fixture.Persistence.Save(true), "the new committed profile state must save")
      savedSecond := FindSyntheticPersistenceTestProfile(fixture.Store.Current, "project-two")
      Yunit.assert(savedSecond["workspaceId"] = fixture.DestinationWorkspaceId && SyntheticPersistenceTestValuesEqual(savedSecond["placementsByMonitor"]["monitor-a"], secondNormalized), "the new profile must not be overwritten with old assignment or geometry")
    } finally fixture.Stop()
  }

  T13_NewAmbiguityClearsOldUniqueProfileVisuals() {
    global Yunit
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["windowProfiles"].Push(Map("id", "unique-editor", "source", "user", "priority", 100, "identityConfirmed", false,
      "match", Map("executableName", "Editor.exe"), "workspaceId", state["slotMap"]["n"],
      "placementsByMonitor", Map(), "visuals", Map("customTitle", "Saved editor title", "color", "123456")))
    fixture := SyntheticPersistenceFixture(state)
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      Yunit.assert(editor.DisplayTitle = "Saved editor title" && editor.BaseColor = "123456", "the initially unique profile must apply its own visuals")
      fixture.Snapshots.AddWindow(1003, "Editor", 600)
      fixture.Snapshots.Order.Push(1003)
      fixture.Events.Emit("create", 1003)
      Yunit.assert(editor.MatchedProfileId = "" && editor.NeedsIdentityRule, "a second same-app root must make the old profile ambiguous")
      Yunit.assert(editor.DisplayTitle = editor.Title && editor.BaseColor = "", "new ambiguity must clear stale unique-profile title and color on the old record without a new snapshot")
    } finally fixture.Stop()
  }

  T14_SplitAndStandaloneFramesSurviveFreshHandlesWithFeatureOptIn() {
    fixture := SyntheticPersistenceFixture(0, 1000, false, false, true)
    fresh := 0
    disabled := 0
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      browser := fixture.Runtime.Cache.GetByHwnd(fixture.BrowserHwnd)
      workspaceId := fixture.SourceWorkspaceId
      standalone := editor.State.Observed["geometry"].Clone()
      root := Map("axis", "x", "share", 625, "first", Map("windowId", editor.RuntimeRecordId), "second", Map("windowId", browser.RuntimeRecordId))
      layouts := Map(workspaceId, Map("monitor-a", Map("enabled", true, "root", root)))
      Yunit.assert(fixture.Runtime.ApplyOverviewDraft(workspaceId, Map(), "", true, 0, layouts))
      Yunit.assert(fixture.Store.Flush(), "the scheduled save writes the layout")
      saved := fixture.Store.Current
      AssertSyntheticPersistenceHasNoRuntimeIdentity(saved)
      tree := saved["workspaces"][1]["layoutsByMonitor"]["monitor-a"]["tileTree"]
      Yunit.assert(tree["first"]["windowId"] = editor.MatchedProfileId && tree["share"] = 625)
      fresh := SyntheticPersistenceFixture(saved, 2000, true, false, true)
      freshEditor := fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd)
      freshTree := fresh.Runtime.GetOverviewTileRoot(workspaceId, "monitor-a")
      Yunit.assert(freshEditor.RuntimeRecordId != editor.RuntimeRecordId && freshTree["first"]["windowId"] = freshEditor.RuntimeRecordId)
      Yunit.assert(SyntheticPersistenceTestValuesEqual(standalone, freshEditor.State.Observed["geometry"]), "startup must not replay the saved tile")
      fresh.Runtime.SwitchWorkspace(fresh.DestinationWorkspaceId)
      fresh.Runtime.SwitchWorkspace(workspaceId)
      Yunit.assert(freshEditor.State.Observed["geometry"]["width"] = 625 && freshEditor.State.Observed["geometry"]["height"] = 800)
      Yunit.assert(SyntheticPersistenceTestValuesEqual(standalone, fresh.Runtime.GetOverviewFloatingFrame(freshEditor.RuntimeRecordId, "monitor-a")))
      disabled := SyntheticPersistenceFixture(saved, 3000, true)
      disabledEditor := disabled.Runtime.Cache.GetByHwnd(disabled.EditorHwnd)
      Yunit.assert(disabled.Runtime.GetOverviewTileRoot(workspaceId, "monitor-a") = 0 && SyntheticPersistenceTestValuesEqual(standalone, disabledEditor.State.Observed["geometry"]))
    } finally {
      if (IsObject(disabled))
        disabled.Stop()
      if (IsObject(fresh))
        fresh.Stop()
      fixture.Stop()
    }
  }

  T15_OutlineColorSurvivesFreshHandlesAndResetsWithoutChangingPlacement() {
    fixture := SyntheticPersistenceFixture()
    fresh := 0
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      lastPlan := fixture.Placement.LastPlan
      Yunit.assert(fixture.Persistence.SaveOutlineColor(editor, "#12abEf"))
      Yunit.assert(editor.OutlineColorOverride == "#12ABEF" && !editor.HasSessionOutlineColor)
      Yunit.assert(!fixture.Persistence.SaveOutlineColor(editor, "#12abef"), "choosing a saved color twice is a no-op")
      saved := fixture.Store.Current
      profile := FindSyntheticPersistenceTestProfile(saved, editor.MatchedProfileId)
      Yunit.assert(profile["visuals"]["outlineColor"] == "12ABEF" && fixture.Placement.LastPlan = lastPlan)
      fresh := SyntheticPersistenceFixture(saved, 2000, true)
      freshEditor := fresh.Runtime.Cache.GetByHwnd(fresh.EditorHwnd)
      Yunit.assert(freshEditor.OutlineColorOverride == "#12ABEF" && freshEditor.RuntimeRecordId != editor.RuntimeRecordId)
      Yunit.assert(fresh.Persistence.SaveOutlineColor(freshEditor, "") && freshEditor.OutlineColorOverride = "")
      Yunit.assert(!FindSyntheticPersistenceTestProfile(fresh.Store.Current, freshEditor.MatchedProfileId)["visuals"].Has("outlineColor"))
      fresh.Persistence.ResolveWindows()
      Yunit.assert(freshEditor.OutlineColorOverride = "" && freshEditor.BaseColor = "")
    } finally {
      if (IsObject(fresh))
        fresh.Stop()
      fixture.Stop()
    }
  }

  T16_AmbiguousOutlineIsPrivateToTheRecordAndNeverSavesImplicitly() {
    fixture := SyntheticPersistenceFixture(0, 1000, false, true)
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      other := fixture.Runtime.Cache.GetByHwnd(fixture.BrowserHwnd)
      writes := fixture.Store.SaveCount
      Yunit.assert(fixture.Persistence.SaveOutlineColor(editor, "#00ABCD"))
      Yunit.assert(fixture.Store.SaveCount = writes && other.OutlineColorOverride = "" && editor.HasSessionOutlineColor)
      fixture.Persistence.ResolveWindows()
      Yunit.assert(editor.OutlineColorOverride == "#00ABCD")
      fixture.Snapshots.SnapshotsByHwnd.Delete(fixture.BrowserHwnd)
      fixture.Events.Emit("destroy", fixture.BrowserHwnd)
      Yunit.assert(editor.IdentitySaveEligible && editor.OutlineColorOverride == "#00ABCD")
      Yunit.assert(fixture.Persistence.Save(true))
      profile := FindSyntheticPersistenceTestProfile(fixture.Store.Current, editor.MatchedProfileId)
      Yunit.assert(!profile["visuals"].Has("outlineColor"), "a session color must not be copied to disk by a normal save")
      Yunit.assert(fixture.Persistence.SaveOutlineColor(editor, "#00ABCD") && !editor.HasSessionOutlineColor, "only an explicit new choice saves the now unique window")
      Yunit.assert(FindSyntheticPersistenceTestProfile(fixture.Store.Current, editor.MatchedProfileId)["visuals"]["outlineColor"] == "00ABCD")
    } finally fixture.Stop()
  }

  T17_FailedAndInvalidOutlineEditsKeepTheOldColorAndPendingSave() {
    fixture := SyntheticPersistenceFixture()
    try {
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      fixture.Persistence.SaveOutlineColor(editor, "#123456")
      Yunit.assert(fixture.Persistence.Save() && IsObject(fixture.Store.Pending))
      fixture.Store.FailSave := true
      for invalidColor in ["#ABCDEF", 123456, "red", "#12345678", "#123456" Chr(10)] {
        rejected := false
        try fixture.Persistence.SaveOutlineColor(editor, invalidColor)
        catch Error
          rejected := true
        Yunit.assert(rejected && editor.OutlineColorOverride == "#123456" && IsObject(fixture.Store.Pending))
      }
      Yunit.assert(FindSyntheticPersistenceTestProfile(fixture.Store.Current, editor.MatchedProfileId)["visuals"]["outlineColor"] == "123456")
      fixture.Store.FailSave := false
      fixture.Store.WriteBlocked := true
      rejected := false
      try fixture.Persistence.SaveOutlineColor(editor, "")
      catch Error
        rejected := true
      Yunit.assert(rejected && editor.OutlineColorOverride == "#123456" && IsObject(fixture.Store.Pending))
    } finally fixture.Stop()
  }

  T18_OutlineRechecksLiveUniquenessAndRejectsRemovedRecord() {
    fixture := SyntheticPersistenceFixture()
    try {
      cache := fixture.Runtime.Cache
      editor := cache.GetByHwnd(fixture.EditorHwnd)
      fixture.Persistence.SaveOutlineColor(editor, "#111111")
      writes := fixture.Store.SaveCount
      fixture.Snapshots.AddWindow(1003, "Editor", 600)
      duplicate := cache.Upsert(fixture.Snapshots.ReadWindowSnapshot(1003), editor.WorkspaceId)
      Yunit.assert(editor.IdentitySaveEligible, "the older match still says unique before the next identity pass")
      Yunit.assert(fixture.Persistence.SaveOutlineColor(editor, "#222222") && editor.HasSessionOutlineColor)
      Yunit.assert(fixture.Store.SaveCount = writes && FindSyntheticPersistenceTestProfile(fixture.Store.Current, editor.MatchedProfileId)["visuals"]["outlineColor"] == "111111")
      fixture.Persistence.ResolveWindows()
      Yunit.assert(editor.OutlineColorOverride == "#222222" && duplicate.OutlineColorOverride = "")
      nextSnapshot := fixture.Snapshots.ReadWindowSnapshot(fixture.EditorHwnd)
      nextSnapshot["pid"] += 123
      replacement := cache.Upsert(nextSnapshot, fixture.SourceWorkspaceId)
      rejected := false
      try fixture.Persistence.SaveOutlineColor(editor, "#333333")
      catch Error
        rejected := true
      Yunit.assert(rejected && replacement.RuntimeRecordId != editor.RuntimeRecordId && replacement.OutlineColorOverride = "" && fixture.Store.SaveCount = writes)
    } finally fixture.Stop()
  }
}
