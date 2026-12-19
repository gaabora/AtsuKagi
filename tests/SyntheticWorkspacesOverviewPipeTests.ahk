#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessPipe.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

AssertOverviewPipe(condition, label) {
  if (!condition)
    throw Error(label)
  FileAppend("PASS: " label "`n", "*")
}

guid := Buffer(16)
guidText := Buffer(78)
DllCall("ole32\CoCreateGuid", "Ptr", guid)
DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", guidText, "Int", 39)
pipeName := "HaribolOverview" Trim(StrGet(guidText), "{}")
server := WindowsSyntheticOverviewProcessPipe(pipeName, true, ProcessExist())
client := 0
try {
  AssertOverviewPipe(!server.Poll().Length, "Polling without a connected peer does not wait")
  client := WindowsSyntheticOverviewProcessPipe(pipeName, false, ProcessExist())
  AssertOverviewPipe(server.CheckPeer() && client.CheckPeer(), "Both pipe endpoints check the peer PID")
  AssertOverviewPipe(client.Send("state", Map("text", "Привет 🌿", "revision", 2)), "UTF-8 packet can be queued")
  client.Poll()
  packets := server.Poll()
  AssertOverviewPipe(packets.Length = 1 && packets[1]["payload"]["text"] = "Привет 🌿", "Message boundaries and Unicode survive transport")
  AssertOverviewPipe(server.Send("reply", Map("accepted", true)), "Reverse direction uses the same local pipe")
  server.Poll()
  AssertOverviewPipe(client.Poll()[1]["kind"] = "reply", "The client reads an independent reply")
  Loop WindowsSyntheticOverviewProcessPipe.MaxQueued
    AssertOverviewPipe(client.Send("ping", Map("sequence", A_Index)), "Bounded queue accepts packet " A_Index)
  client.Queue := []
  client.Send("state", Map("revision", 1)), client.Send("ping", Map()), client.Send("state", Map("revision", 2))
  AssertOverviewPipe(client.Queue.Length = 2 && client.Queue[2].Kind = "state", "A newer state takes the place of one that still waits")
  client.Send("reply", Map()), client.Send("state", Map("revision", 3))
  AssertOverviewPipe(client.Queue.Length = 4 && client.Queue[4].Kind = "state", "A state does not pass a reply")
  client.Queue := []
  Loop WindowsSyntheticOverviewProcessPipe.MaxQueued
    client.Send("ping", Map("sequence", A_Index))
  AssertOverviewPipe(!client.Send("ping", Map()), "A full queue refuses more work without dropping an old command")
  AssertOverviewPipe(!server.Send("invalid.command", Map()), "Transport refuses an invalid message kind")
  server.ExpectedPid := ProcessExist() + 1
  rejected := false
  try server.CheckPeer()
  catch Error
    rejected := true
  AssertOverviewPipe(rejected && !server.Handle, "A wrong peer PID closes the channel")
  client.Close()
  AssertOverviewPipe(!client.Send("ping", Map()) && !client.Poll().Length, "Closed transport cannot revive")
} catch Error as testError {
  FileAppend("FAIL: " testError.Message "`n", "*")
  ExitApp(1)
} finally {
  server.Close()
  if (IsObject(client))
    client.Close()
}
ExitApp()
