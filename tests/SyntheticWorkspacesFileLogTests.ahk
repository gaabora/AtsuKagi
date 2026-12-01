#Requires AutoHotkey v2.0
#SingleInstance Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\DiagnosticsFileBackend.ahk

if (A_Args.Length >= 2 && A_Args[1] = "--exit-child") {
  exitWriter := WindowsSyntheticWorkspaceDiagnosticsFileBackend(A_Args[2])
  exitJournal := SyntheticWorkspaceDiagnostics(exitWriter.Now.Bind(exitWriter))
  exitJournal.OnRecord := exitWriter.Queue.Bind(exitWriter)
  exitJournal.Write("session.start")
  exitJournal.Write("command.end", Map("requestId", "exit-child"))
  ExitApp(0)
}

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesFileLogTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesFileLogTests)

class SyntheticFileLogManualBackend extends WindowsSyntheticWorkspaceDiagnosticsFileBackend {
  _schedule(delayMs) {
    this._scheduled := true
    this.DelayMs := delayMs
  }
}

class SyntheticFileLogPartialBackend extends SyntheticFileLogManualBackend {
  ShortWrite := true
  _appendBytes(dataBytes, offset) {
    if (this.ShortWrite) {
      this.ShortWrite := false
      prefix := Buffer(17)
      DllCall("RtlMoveMemory", "Ptr", prefix, "Ptr", dataBytes.Ptr + offset, "UPtr", prefix.Size)
      return super._appendBytes(prefix, 0)
    }
    return super._appendBytes(dataBytes, offset)
  }
}

class SyntheticFileLogFixture {
  __New() {
    this.Directory := A_Temp "\Haribol-FileLog-" ProcessExist() "-" A_TickCount "-" Random(1, 0x7FFFFFFF)
    this.Writers := []
  }
  Close() {
    for writer in this.Writers
      writer.Close()
  }
  Writer(writerClass:=SyntheticFileLogManualBackend) {
    writer := writerClass(this.Directory)
    this.Writers.Push(writer)
    return writer
  }
  Journal(writer) {
    journal := SyntheticWorkspaceDiagnostics(writer.Now.Bind(writer))
    journal.OnRecord := writer.Queue.Bind(writer)
    return journal
  }
  ReadRecords(writer) {
    records := []
    for line in StrSplit(Trim(FileRead(writer.Path, "UTF-8"), "`r`n"), "`n")
      records.Push(jsongo.Parse(line))
    return records
  }
}

class SyntheticWorkspacesFileLogTests {
  Begin() {
    this.Fixture := SyntheticFileLogFixture()
  }
  End() {
    this.Fixture.Close()
  }
  T01_EachRunGetsANewFileAndKeepsEarlierContent() {
    first := this.Fixture.Writer()
    firstJournal := this.Fixture.Journal(first)
    firstJournal.Write("session.start")
    Yunit.Assert(first.PendingCount = 1, "recording must queue the first entry")
    Yunit.Assert(first.Close())
    original := FileRead(first.Path, "UTF-8")
    second := this.Fixture.Writer()
    second.SessionId := first.SessionId
    this.Fixture.Journal(second).Write("session.start")
    Yunit.Assert(second.Close() && second.Path != first.Path, "even a filename collision must create a new file")
    Yunit.Assert(FileRead(first.Path, "UTF-8") = original && this.Fixture.ReadRecords(second)[1]["session"] != first.SessionId, "a later run must not change an earlier log")
  }
  T02_FileReceivesAllRecordsWithoutSettingsOrOverview() {
    writer := this.Fixture.Writer()
    journal := this.Fixture.Journal(writer)
    journal.OnChanged := (*) => Integer("failed UI callback")
    loop 305
      journal.Write("command.end", Map("requestId", "request-" A_Index))
    Yunit.Assert(!FileExist(writer.Path) && writer.DelayMs = 100, "recording must only queue work and combine timer writes")
    Yunit.Assert(writer.Close())
    records := this.Fixture.ReadRecords(writer)
    Yunit.Assert(records.Length = 305 && journal.GetSnapshot()["entries"].Length = 300, "file history must not depend on the 300-row UI limit")
    Yunit.Assert(records[1]["sequence"] = 1 && records[305]["sequence"] = 305, "file records must retain their diagnostic sequence")
  }
  T03_LockedFileRetriesWithoutThrowingOrLosingRecords() {
    writer := this.Fixture.Writer()
    journal := this.Fixture.Journal(writer)
    journal.Write("command.start")
    writer.Flush()
    lockFile := FileOpen(writer.Path, "r-rwd")
    try {
      journal.Write("command.end")
      failures := []
      writer.OnFailure := (message) => failures.Push(message)
      Yunit.Assert(!writer.Flush() && writer.PendingCount && writer.LastError != "" && writer.DelayMs = 1000, "an exclusive reader must defer file output, not show an error dialog")
      writer.Flush()
      Yunit.Assert(failures.Length = 1, "the same blocked-file error must not flood the app log")
    } finally lockFile.Close()
    Yunit.Assert(writer.Flush() && writer.LastError = "" && this.Fixture.ReadRecords(writer).Length = 2, "unlocking must write the queued record once")
  }
  T04_SharedReaderCanStayOpenWhileTheLogGrows() {
    writer := this.Fixture.Writer()
    journal := this.Fixture.Journal(writer)
    journal.Write("session.start")
    writer.Flush()
    reader := FileOpen(writer.Path, "r")
    try {
      journal.Write("command.start")
      Yunit.Assert(writer.Flush() && this.Fixture.ReadRecords(writer).Length = 2, "ordinary live readers must not block append")
    } finally reader.Close()
  }
  T05_UnicodeTimingAndPrivacySurviveFileEncoding() {
    writer := this.Fixture.Writer()
    journal := this.Fixture.Journal(writer)
    journal.Write("command.end", Map("appName", "Пример.exe", "reason", "Failure at C:\Private Folder\secret.txt", "title", "Secret title", "hwnd", 123), journal.Now() - 25)
    writer.Close()
    record := this.Fixture.ReadRecords(writer)[1]
    Yunit.Assert(record["details"]["appName"] = "Пример.exe" && record["elapsedMs"] >= 25 && RegExMatch(record["utc"], "^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$"), "UTF-8, UTC milliseconds, and elapsed time must survive output")
    text := FileRead(writer.Path, "UTF-8")
    Yunit.Assert(!InStr(text, "Private") && !InStr(text, "Secret title") && !record["details"].Has("hwnd"), "file output must keep the same private-field filter as the journal")
  }
  T06_PartialAppendResumesAtTheFirstUnwrittenByte() {
    writer := this.Fixture.Writer(SyntheticFileLogPartialBackend)
    this.Fixture.Journal(writer).Write("command.end", Map("appName", "Пример.exe"))
    Yunit.Assert(!writer.Flush() && writer.PendingCount, "a short write must retain its remaining bytes")
    Yunit.Assert(writer.Flush() && this.Fixture.ReadRecords(writer).Length = 1, "retry must complete the original JSON line without duplicating its prefix")
  }
  T07_QueueOverflowIsBoundedAndLeavesAGapRecord() {
    writer := this.Fixture.Writer()
    journal := this.Fixture.Journal(writer)
    loop WindowsSyntheticWorkspaceDiagnosticsFileBackend.MAX_QUEUED + 3
      journal.Write("command.start")
    Yunit.Assert(writer._queue.Length = 4096 && writer.Dropped = 3, "a blocked output queue must have a fixed memory bound")
    Yunit.Assert(writer.Close())
    records := this.Fixture.ReadRecords(writer)
    Yunit.Assert(records.Length = 4097 && records[4097]["stage"] = "log.gap" && records[4097]["details"]["count"] = 3, "queue loss must be visible in the resulting file")
  }
  T08_RealTimerWritesAndCloseCancelsLaterCallbacks() {
    writer := this.Fixture.Writer(WindowsSyntheticWorkspaceDiagnosticsFileBackend)
    journal := this.Fixture.Journal(writer)
    journal.Write("session.start")
    Sleep(180)
    Yunit.Assert(FileExist(writer.Path) && this.Fixture.ReadRecords(writer).Length = 1, "the independent native timer must write without a GUI")
    journal.Write("session.end")
    Yunit.Assert(writer.Close() && !writer._scheduled)
    before := FileRead(writer.Path, "UTF-8")
    journal.Write("command.start")
    Sleep(130)
    Yunit.Assert(FileRead(writer.Path, "UTF-8") = before && !writer.PendingCount, "a closed logger must reject new records and cancel its timer")
  }

  T09_ProcessExitFlushesWithoutCancellingExit() {
    childDirectory := this.Fixture.Directory "\child"
    command := '"' A_AhkPath '" /ErrorStdOut=UTF-8 /include "' A_ScriptDir '\CliWarnings.ahk" "' A_ScriptFullPath '" --exit-child "' childDirectory '"'
    Run(command, A_ScriptDir, "Hide", &childPid)
    startedAt := A_TickCount
    while (ProcessExist(childPid) && A_TickCount - startedAt < 3000)
      Sleep(20)
    childStillRunning := !!ProcessExist(childPid)
    if (childStillRunning)
      ProcessClose(childPid)
    Yunit.Assert(!childStillRunning, "the logger exit callback must never cancel process exit")
    files := []
    loop files childDirectory "\*.jsonl"
      files.Push(A_LoopFileFullPath)
    Yunit.Assert(files.Length = 1 && InStr(FileRead(files[1], "UTF-8"), "exit-child"), "normal process exit must flush queued records without a GUI")
  }
}
