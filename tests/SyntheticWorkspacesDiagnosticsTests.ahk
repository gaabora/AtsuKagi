#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceDiagnostics.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesDiagnosticsTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesDiagnosticsTests)

class SyntheticWorkspacesDiagnosticsTests {
  T01_JournalKeepsOnlyTheLastThreeHundredEntries() {
    journal := SyntheticWorkspaceDiagnostics(() => 1000)
    loop 305
      journal.Write("command.end", Map("requestId", "request-" A_Index))
    snapshot := journal.GetSnapshot()
    Yunit.Assert(snapshot["sequence"] = 305 && snapshot["entries"].Length = 300 && snapshot["dropped"] = 5, "journal memory must stay bounded")
    Yunit.Assert(snapshot["entries"][1]["sequence"] = 6 && snapshot["entries"][300]["sequence"] = 305, "entries must retain their original sequence after trimming")
  }

  T02_ElapsedTimeUsesTheInjectedMonotonicClock() {
    clockState := Map("now", 100)
    journal := SyntheticWorkspaceDiagnostics(() => clockState["now"])
    startedAt := journal.Now()
    clockState["now"] := 287
    journal.Write("apply.end", Map("success", true), startedAt)
    entry := journal.GetSnapshot()["entries"][1]
    Yunit.Assert(entry["timeMs"] = 287 && entry["elapsedMs"] = 187, "phase duration must use the same injected clock")
  }

  T03_MissingOrFailedClockKeepsUnknownTimeAndTheEvent() {
    for clock in [0, () => Integer("failed diagnostic clock"), () => "wrong clock value"] {
      journal := SyntheticWorkspaceDiagnostics(clock)
      journal.Write("failure", Map("reason", "verification failed"), 100, "error")
      entry := journal.GetSnapshot()["entries"][1]
      Yunit.Assert(entry["timeMs"] = -1 && entry["elapsedMs"] = -1 && entry["level"] = "error", "a clock failure must not discard the error or invent a duration")
    }
  }

  T04_FailedNotificationCannotChangeTheStoredResult() {
    journal := SyntheticWorkspaceDiagnostics(() => 100)
    journal.OnChanged := () => Integer("failed journal notification")
    Yunit.Assert(journal.Write("commit", Map("committed", true)) = 1 && journal.GetSnapshot()["entries"].Length = 1, "a failed observer must not escape the journal or remove its committed entry")
  }

  T05_SnapshotsAndInputDetailsDoNotShareMutableMaps() {
    journal := SyntheticWorkspaceDiagnostics(() => 100)
    details := Map("sourceWorkspaceId", "workspace-1", "destinationWorkspaceId", "workspace-3")
    journal.Write("operation.end", details)
    details["sourceWorkspaceId"] := "changed-input"
    snapshot := journal.GetSnapshot()
    snapshot["entries"][1]["details"]["destinationWorkspaceId"] := "changed-output"
    snapshot["entries"].Push(Map())
    stored := journal.GetSnapshot()["entries"]
    Yunit.Assert(stored.Length = 1 && stored[1]["details"]["sourceWorkspaceId"] = "workspace-1" && stored[1]["details"]["destinationWorkspaceId"] = "workspace-3", "journal input and snapshots must be detached")
  }

  T06_JournalDropsPrivateFieldsAndMasksPrivateText() {
    journal := SyntheticWorkspaceDiagnostics(() => 100)
    journal.Write("failure", Map("runtimeRecordId", "runtime-4", "reason", "stack failed at C:\Private\window.ahk hwnd=123 pid=456 handle=0x789 ahk_id 99999", "title", "Secret document", "hwnd", 123, "plan", Map()))
    details := journal.GetSnapshot()["entries"][1]["details"]
    Yunit.Assert(details.Count = 2 && details["runtimeRecordId"] = "runtime-4", "only safe scalar diagnostic fields may enter the bridge")
    Yunit.Assert(!InStr(details["reason"], "Private") && !RegExMatch(details["reason"], "123|456|789|99999"), "free text must not contain paths or native identifiers")
  }

  T07_JournalBoundsTextAndDoesNotAcceptArbitraryStages() {
    journal := SyntheticWorkspaceDiagnostics(() => 100)
    journal.Write("failure", Map("reason", Format("{:0600}", 1) "`r`nnext"))
    Yunit.Assert(StrLen(journal.GetSnapshot()["entries"][1]["details"]["reason"]) <= 512, "one entry must not contain unbounded text")
    journal.Write("arbitrary stage with spaces", Map())
    Yunit.Assert(journal.GetSnapshot()["sequence"] = 1, "invalid stages must not create journal records")
  }

  T08_AClockThatMovesBackwardsCannotProduceNegativeDurations() {
    journal := SyntheticWorkspaceDiagnostics(() => 50)
    journal.Write("operation.end", Map(), 100)
    Yunit.Assert(journal.GetSnapshot()["entries"][1]["elapsedMs"] = -1, "a backward clock must report unknown elapsed time")
  }

  T09_PathsWithSpacesCannotLeavePrivateSuffixes() {
    for reason in ['Cannot write "C:\Private Folder\secret.json"', "Cannot write C:\Private Folder\secret.json", "Cannot read \\server\Private Folder\secret.json"] {
      safeReason := SyntheticWorkspaceDiagnostics.SafeText(reason)
      Yunit.Assert(InStr(safeReason, "Cannot") && !InStr(safeReason, "Private") && !InStr(safeReason, "secret") && !InStr(safeReason, "server"), "free text must remove the whole private path, including spaces")
    }
  }

  T10_NonErrorThrowsCannotEscapeDiagnosticCallbacks() {
    journal := SyntheticWorkspaceDiagnostics(ThrowSyntheticWorkspaceDiagnosticValue)
    journal.OnChanged := ThrowSyntheticWorkspaceDiagnosticValue
    journal.Write("failure", Map("reason", "test failure"))
    snapshot := journal.GetSnapshot()
    Yunit.Assert(snapshot["sequence"] = 1 && snapshot["entries"][1]["elapsedMs"] = -1, "arbitrary thrown values must not break the operation that records diagnostics")
  }

  T11_RecordObserverIsDetachedAndIndependentOfViewNotifications() {
    journal := SyntheticWorkspaceDiagnostics(() => 100)
    records := []
    journal.OnRecord := (entry) => records.Push(entry)
    journal.OnChanged := ThrowSyntheticWorkspaceDiagnosticValue
    journal.Write("command.start", Map("requestId", "direct-record"))
    records[1]["details"]["requestId"] := "changed"
    Yunit.Assert(journal.GetSnapshot()["entries"][1]["details"]["requestId"] = "direct-record", "a file sink must not change the in-memory journal")
    journal.OnRecord := ThrowSyntheticWorkspaceDiagnosticValue
    journal.OnChanged := () => records.Push(true)
    journal.Write("command.end")
    Yunit.Assert(records.Length = 2 && journal.GetSnapshot()["sequence"] = 2, "failed file output must not prevent UI notifications or change the operation")
  }
}

ThrowSyntheticWorkspaceDiagnosticValue(*) {
  throw Map("test", "diagnostic callback failure")
}
