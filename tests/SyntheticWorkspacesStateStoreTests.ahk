#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceStateStore.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\StateFileBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesStateStoreTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesStateStoreTests)

class SyntheticWorkspaceStateStoreFakeBackend {
  __New() {
    this.Text := 0
    this.Writes := []
    this.WriteFails := false
    this.ReadFails := false
    this.Closed := false
    this.NowMs := 0
    this.Callback := 0
    this.DeadlineMs := 0
  }

  ReadText() {
    if (this.ReadFails)
      throw Error("Test read failed.")
    return this.Text
  }

  WriteAtomic(text) {
    if (this.WriteFails)
      throw Error("Test save failed.")
    this.Text := text
    this.Writes.Push(text)
    return true
  }

  Schedule(callback, delayMs) {
    this.Callback := callback
    this.DeadlineMs := this.NowMs + delayMs
  }

  CancelScheduled() {
    this.Callback := 0
    this.DeadlineMs := 0
  }

  Advance(delayMs) {
    this.NowMs += delayMs
    if (IsObject(this.Callback) && this.NowMs >= this.DeadlineMs) {
      callback := this.Callback
      this.Callback := 0
      callback.Call()
    }
  }

  Close() {
    this.CancelScheduled()
    this.Closed := true
  }

  Reopen() {
    this.CancelScheduled()
    this.Closed := false
  }
}

class SyntheticWorkspaceStateFileFixture {
  __New() {
    this.Directory := A_Temp "\Haribol-StateStore-" ProcessExist() "-" A_TickCount "-" Random(1, 0x7FFFFFFF)
    DirCreate(this.Directory)
    this.Path := this.Directory "\synthetic-workspaces.json"
    this.Backend := WindowsSyntheticWorkspaceStateFileBackend(this.Path)
  }

  Close() {
    this.Backend.Close()
    if (DirExist(this.Directory))
      DirDelete(this.Directory, true)
  }
}

class SyntheticWorkspacesStateStoreTests {
  T01_MissingFileLoadsEightDefaultsWithoutWriting() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    Yunit.Assert(store.Load(), "a missing state file must load valid defaults")
    state := store.Current
    Yunit.Assert(state["slotMap"].Count = 8 && state["activeWorkspaceId"] = "workspace-1", "default state must map exactly eight workspaces")
    Yunit.Assert(store.HasLoaded && !store.WriteBlocked && !backend.Writes.Length, "load must not write a new default file")
    store.Close()
  }

  T02_ValidLoadReplacesOnlyTheCompleteCandidate() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    candidate := CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")
    backend.Text := jsongo.Stringify(candidate)
    store := SyntheticWorkspaceStateStore(backend)
    Yunit.Assert(store.Load() && store.Current["activeWorkspaceId"] = "workspace-2", "valid JSON must load the complete workspace state")
    backend.Text := '{"schemaVersion":1}'
    Yunit.Assert(!store.Load() && store.Current["activeWorkspaceId"] = "workspace-2", "an incomplete candidate must keep the previous valid state")
    store.Close()
  }

  T03_InvalidJsonKeepsThePriorStateAndBlocksOverwrite() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3"))
    backend.Text := "{"
    Yunit.Assert(!store.Load() && store.Current["activeWorkspaceId"] = "workspace-3", "broken JSON must not replace valid memory")
    Yunit.Assert(store.WriteBlocked && store.LastError != "", "broken source must report an error and block automatic overwrite")
    Yunit.Assert(!store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-4")) && backend.Text = "{", "a later save must not silently erase the broken source")
    store.Close()
  }

  T04_InvalidReferencesKeepThePriorState() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    candidate := CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")
    candidate["slotMap"]["n"] := "missing-workspace"
    backend.Text := jsongo.Stringify(candidate)
    Yunit.Assert(!store.Load() && store.Current["activeWorkspaceId"] = "workspace-1", "invalid references must not publish any part of a candidate")
    store.Close()
  }

  T05_UnsupportedSchemaVersionDoesNotGuessAMigration() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    candidate := CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")
    candidate["schemaVersion"] := 2
    backend.Text := jsongo.Stringify(candidate)
    store := SyntheticWorkspaceStateStore(backend)
    Yunit.Assert(!store.Load() && store.WriteBlocked && store.LastError != "", "a later schema version must fail clearly")
    Yunit.Assert(store.Current["schemaVersion"] = 1 && !backend.Writes.Length, "version failure must leave valid default memory and the file unchanged")
    store.Close()
  }

  T06_SaveAndPublishedStateDoNotShareMutableData() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    candidate := CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")
    Yunit.Assert(store.SaveNow(candidate), "a valid complete candidate must save")
    candidate["activeWorkspaceId"] := "workspace-3"
    snapshot := store.Current
    snapshot["activeWorkspaceId"] := "workspace-4"
    Yunit.Assert(store.Current["activeWorkspaceId"] = "workspace-2", "caller changes must not alter saved state memory")
    Yunit.Assert(jsongo.Parse(backend.Text)["activeWorkspaceId"] = "workspace-2", "caller changes must not alter saved JSON")
    store.Close()
  }

  T07_FailedSaveKeepsTheOldFileAndMemory() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    previousText := backend.Text
    backend.WriteFails := true
    Yunit.Assert(!store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")), "a failed backend write must report failure")
    Yunit.Assert(backend.Text = previousText && store.Current["activeWorkspaceId"] = "workspace-2", "a failed write must keep both prior file and memory")
    Yunit.Assert(store.LastError = "Test save failed.", "the write error must be available without a popup")
    store.Close()
  }

  T08_RapidChangesSaveOnlyTheLatestDetachedCandidate() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    backend.Advance(100)
    candidate := CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")
    store.ScheduleSave(candidate)
    candidate["activeWorkspaceId"] := "workspace-4"
    backend.Advance(249)
    Yunit.Assert(!backend.Writes.Length && store.HasPendingSave, "each valid change must restart the 250 ms delay")
    backend.Advance(1)
    Yunit.Assert(backend.Writes.Length = 1 && store.Current["activeWorkspaceId"] = "workspace-3", "one delayed save must use the newest detached candidate")
    Yunit.Assert(!store.HasPendingSave, "a completed timer must clear pending state")
    store.Close()
  }

  T09_ImmediateSaveCancelsOlderQueuedState() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    Yunit.Assert(store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")), "a committed action must save immediately")
    backend.Advance(1000)
    Yunit.Assert(backend.Writes.Length = 1 && store.Current["activeWorkspaceId"] = "workspace-3", "an old debounce callback must not overwrite a later immediate save")
    store.Close()
  }

  T10_TimerWriteFailureStaysInLastError() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    backend.WriteFails := true
    backend.Advance(250)
    Yunit.Assert(store.LastError = "Test save failed." && !store.HasPendingSave, "timer errors must stay in status without escaping the callback")
    Yunit.Assert(store.Current["activeWorkspaceId"] = "workspace-1" && !backend.Writes.Length, "a failed timer must not publish unsaved state")
    store.Close()
  }

  T11_CloseCancelsPendingWorkAndIsSafeTwice() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    Yunit.Assert(store.Close() && store.Close(), "close must be safe when called twice")
    backend.Advance(1000)
    Yunit.Assert(backend.Closed && !backend.Writes.Length && !store.HasPendingSave, "close must cancel the timer and release the backend")
    Yunit.Assert(!store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")), "a closed store must not save")
  }

  T12_CorrectedSourceAndExplicitReloadUnblockSaving() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    backend.Text := "{"
    store := SyntheticWorkspaceStateStore(backend)
    Yunit.Assert(!store.Load(), "invalid initial JSON must fail")
    backend.Text := jsongo.Stringify(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    Yunit.Assert(store.Load() && !store.WriteBlocked && store.LastError = "", "a valid explicit reload must clear the write block")
    Yunit.Assert(store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")), "saving must work after a valid reload")
    store.Close()
  }

  T13_InvalidSaveNeverTouchesTheFile() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    candidate := CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")
    candidate["activeWorkspaceId"] := "missing-workspace"
    Yunit.Assert(!store.SaveNow(candidate) && !store.ScheduleSave(candidate), "invalid complete states must fail before any write or timer")
    Yunit.Assert(!backend.Writes.Length && !IsObject(backend.Callback), "invalid candidates must not reach the backend")
    store.Close()
  }

  T14_FlushWritesThePendingStateImmediately() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    Yunit.Assert(store.Flush() && backend.Writes.Length = 1 && !store.HasPendingSave, "orderly shutdown can flush the latest queued state")
    backend.Advance(1000)
    Yunit.Assert(backend.Writes.Length = 1, "flush must cancel the old timer")
    store.Close()
  }

  T15_ReadFailureDoesNotTurnAnUnreadableFileIntoDefaults() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    backend.ReadFails := true
    Yunit.Assert(!store.Load() && store.Current["activeWorkspaceId"] = "workspace-2", "read errors must keep the previous valid state")
    Yunit.Assert(store.WriteBlocked && store.LastError = "Test read failed.", "unreadable source must stay protected from overwrite")
    store.Close()
  }

  T16_SaveBeforeTheFirstLoadIsBlocked() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    backend.Text := "{"
    store := SyntheticWorkspaceStateStore(backend)
    Yunit.Assert(!store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")) && backend.Text = "{", "the first save must not bypass source validation")
    store.Close()
  }

  T17_CodecRestoresTheSharedJsonErrorMode() {
    previousSilent := jsongo.silent_error
    jsongo.silent_error := true
    try {
      backend := SyntheticWorkspaceStateStoreFakeBackend()
      backend.Text := "{"
      store := SyntheticWorkspaceStateStore(backend)
      Yunit.Assert(!store.Load() && jsongo.silent_error, "JSON parse errors must throw locally and restore the shared parser mode")
      backend.Text := 0
      store.Load()
      Yunit.Assert(store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")) && jsongo.silent_error, "JSON writes must restore the shared parser mode")
      store.Close()
    } finally {
      jsongo.silent_error := previousSilent
    }
  }

  T18_PortableStoreHasNoNativeFileOrTimerCalls() {
    source := FileRead(A_ScriptDir "\..\plugins\SyntheticWorkspaces\WorkspaceStateStore.ahk")
    Yunit.Assert(!RegExMatch(source, "i)\b(?:DllCall|FileRead|FileOpen|FileAppend|FileMove|FileDelete|SetTimer|WinGet\w*)\b"), "portable persistence must use only its backend and codec")
  }

  T19_NativeAtomicCreateAndReplaceKeepExactUtf8Text() {
    fixture := SyntheticWorkspaceStateFileFixture()
    try {
      Yunit.Assert(fixture.Backend.ReadText() = 0, "a missing native file must be distinct from an empty file")
      firstText := '{"label":"Русский 日本語","value":1}'
      secondText := '{"label":"Новый 🙂","value":2}'
      fixture.Backend.WriteAtomic(firstText)
      Yunit.Assert(fixture.Backend.ReadText() = firstText, "initial atomic move must preserve Unicode text")
      fixture.Backend.WriteAtomic(secondText)
      Yunit.Assert(fixture.Backend.ReadText() = secondText, "atomic replacement must publish the complete second text")
      rawBytes := FileRead(fixture.Path, "RAW")
      Yunit.Assert(rawBytes.Size = StrPut(secondText, "UTF-8") - 1 && NumGet(rawBytes, 0, "UChar") = 123, "the final file must use exact UTF-8 bytes without a BOM")
      artifactCount := 0
      fileCount := 0
      loop files fixture.Directory "\*" {
        fileCount += 1
        if (A_LoopFileFullPath != fixture.Path)
          artifactCount += 1
      }
      Yunit.Assert(fileCount = 1 && artifactCount = 0, "successful saves must leave only the state file, without temporary or backup files")
    } finally {
      fixture.Close()
    }
  }

  T20_NativeLockedFileKeepsTheOldValidJson() {
    fixture := SyntheticWorkspaceStateFileFixture()
    lockedFile := 0
    try {
      previousText := jsongo.Stringify(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
      fixture.Backend.WriteAtomic(previousText)
      lockedFile := FileOpen(fixture.Path, "r -wd", "UTF-8")
      caughtFailure := false
      try fixture.Backend.WriteAtomic(jsongo.Stringify(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")))
      catch Error
        caughtFailure := true
      lockedFile.Close()
      lockedFile := 0
      Yunit.Assert(caughtFailure && fixture.Backend.ReadText() = previousText, "a sharing violation must keep the old file byte for byte")
      Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(jsongo.Parse(fixture.Backend.ReadText()))["activeWorkspaceId"] = "workspace-2", "the previous file must still contain valid JSON and references")
      Yunit.Assert(fixture.Backend.LastRecoveryPath != "" && FileExist(fixture.Backend.LastRecoveryPath), "failed output must remain available as a named recovery file")
      fixture.Backend.WriteAtomic(jsongo.Stringify(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")))
      Yunit.Assert(jsongo.Parse(fixture.Backend.ReadText())["activeWorkspaceId"] = "workspace-3", "saving must recover after the lock is released")
    } finally {
      if (IsObject(lockedFile))
        lockedFile.Close()
      fixture.Close()
    }
  }

  T21_NativeTimerIsCancelledAndClosedSafely() {
    fixture := SyntheticWorkspaceStateFileFixture()
    counter := Map("calls", 0)
    callback := () => counter["calls"] += 1
    try {
      fixture.Backend.Schedule(callback, 20)
      fixture.Backend.CancelScheduled()
      Sleep(60)
      Yunit.Assert(counter["calls"] = 0, "cancel must stop the native debounce timer")
      fixture.Backend.Schedule(callback, 20)
      Sleep(60)
      Yunit.Assert(counter["calls"] = 1, "the native debounce timer must run once")
      fixture.Backend.Schedule(callback, 20)
      fixture.Backend.Close()
      fixture.Backend.Close()
      Sleep(60)
      Yunit.Assert(counter["calls"] = 1, "close must stop every queued native callback")
    } finally {
      fixture.Close()
    }
  }

  T22_ReopenKeepsTheLoadedStateAndAllowsANewSave() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3"))
    store.Close()
    backend.Text := "{"
    Yunit.Assert(store.Reopen() && store.Current["activeWorkspaceId"] = "workspace-2", "reopen must keep valid memory without loading an external change")
    Yunit.Assert(!backend.Closed && !store.HasPendingSave, "reopen must start with an open backend and no old timer")
    Yunit.Assert(store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-4")), "saving must work after stop and start")
    backend.Advance(1000)
    Yunit.Assert(backend.Writes.Length = 2 && store.Current["activeWorkspaceId"] = "workspace-4", "a cancelled old timer must not return after reopen")
    store.Close()
  }

  T23_ReopenDoesNotRemoveAnInvalidSourceWriteBlock() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    backend.Text := "{"
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.Close()
    Yunit.Assert(store.Reopen() && store.WriteBlocked, "reopen must keep the invalid-source write guard")
    Yunit.Assert(!store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2")) && backend.Text = "{", "stop and start must not bypass validation of a broken source")
    store.Close()
  }

  T24_NativeBackendReopensForASecondLifecycle() {
    fixture := SyntheticWorkspaceStateFileFixture()
    try {
      fixture.Backend.WriteAtomic("first")
      fixture.Backend.Close()
      fixture.Backend.Reopen()
      Yunit.Assert(fixture.Backend.ReadText() = "first", "native reopen must keep the prior state file")
      fixture.Backend.WriteAtomic("second")
      Yunit.Assert(fixture.Backend.ReadText() = "second", "native writes must work after a complete close and reopen")
    } finally {
      fixture.Close()
    }
  }

  T25_QueueingAnotherSaveDoesNotHideTheLastWriteError() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    backend.WriteFails := true
    store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-2"))
    backend.Advance(250)
    Yunit.Assert(store.LastError = "Test save failed.", "a timer failure must remain visible")
    backend.WriteFails := false
    Yunit.Assert(store.ScheduleSave(CreateSyntheticWorkspaceStateStoreCandidate("workspace-3")), "another valid state can queue a retry")
    Yunit.Assert(store.LastError = "Test save failed.", "queueing work is not a completed disk write and must not clear its error")
    backend.Advance(250)
    Yunit.Assert(store.LastError = "" && store.Current["activeWorkspaceId"] = "workspace-3", "only a successful write can clear the old disk error")
    store.Close()
  }

  T26_CaptureWorkIsCombinedBeforeCandidateConstruction() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    captures := Map("count", 0, "workspaceId", "workspace-2")
    loop 100
      Yunit.Assert(store.ScheduleCapture(() => CaptureSyntheticWorkspaceTestState(captures)))
    Yunit.Assert(!captures["count"] && store.HasPendingSave && !backend.Writes.Length, "a save burst must not construct any candidate inline")
    captures["workspaceId"] := "workspace-3"
    backend.Advance(250)
    Yunit.Assert(captures["count"] = 1 && backend.Writes.Length = 1 && store.Current["activeWorkspaceId"] = "workspace-3", "one timer must capture and validate the latest committed state")
    store.Close()
  }

  T27_FailedAppearanceWriteKeepsTheDeferredCapture() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    captures := Map("count", 0, "workspaceId", "workspace-2")
    store.ScheduleCapture(() => CaptureSyntheticWorkspaceTestState(captures))
    backend.WriteFails := true
    Yunit.Assert(!store.SaveNow(CreateSyntheticWorkspaceStateStoreCandidate("workspace-4"), true) && store.HasPendingSave, "a failed explicit edit must keep the previous capture request")
    backend.WriteFails := false
    backend.Advance(250)
    Yunit.Assert(captures["count"] = 1 && store.Current["activeWorkspaceId"] = "workspace-2", "the retained capture must still save after the failed edit")
    store.Close()
  }

  T28_BusyCaptureWaitsAndCloseCancelsIt() {
    backend := SyntheticWorkspaceStateStoreFakeBackend()
    store := SyntheticWorkspaceStateStore(backend)
    store.Load()
    store.ScheduleCapture(() => 0)
    backend.Advance(250)
    Yunit.Assert(store.HasPendingSave && IsObject(backend.Callback) && !backend.Writes.Length, "a busy capture must not write or lose its request")
    store.Close()
    backend.Advance(1000)
    Yunit.Assert(!store.HasPendingSave && !backend.Writes.Length, "close must cancel deferred capture and its retry")
  }

}

CreateSyntheticWorkspaceStateStoreCandidate(activeWorkspaceId) {
  candidate := SyntheticWorkspaceStateSchema.CreateDefault()
  candidate["activeWorkspaceId"] := activeWorkspaceId
  return candidate
}

CaptureSyntheticWorkspaceTestState(captures) {
  captures["count"] += 1
  return CreateSyntheticWorkspaceStateStoreCandidate(captures["workspaceId"])
}
