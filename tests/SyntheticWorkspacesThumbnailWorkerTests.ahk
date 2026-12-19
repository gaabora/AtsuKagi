#Requires AutoHotkey v2.0
#SingleInstance Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\ThumbnailCaptureWorker.ahk

if (A_Args.Length = 1 && A_Args[1] = "--thumbnail-pipe-fixture")
  ExitApp(ServeThumbnailPipeFixture())
if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesThumbnailWorkerTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesThumbnailWorkerTests)

; The fixture helper is this script in serve mode. The request PID selects the reply.
class SyntheticThumbnailPipeFixtureWorker extends WindowsSyntheticWorkspaceThumbnailCaptureWorker {
  static Modes := Map("valid", 1, "wrong-size", 2, "trailing", 3, "refused", 4, "truncated", 5, "oversize", 6, "stall", 7, "exit", 8)

  __New() {
    super.__New(A_AhkPath)
  }

  StartMode(mode, onResult) => this.Start(1, SyntheticThumbnailPipeFixtureWorker.Modes[mode], onResult)

  _commandLine() {
    return Format('"{}" /ErrorStdOut "{}" --thumbnail-pipe-fixture', A_AhkPath, A_ScriptFullPath)
  }
}

class SyntheticWorkspacesThumbnailWorkerTests {
  T01_AsynchronousValidPacketAndOneHelperForManyRequests() {
    worker := SyntheticThumbnailPipeFixtureWorker()
    replies := []
    try {
      Yunit.Assert(worker.Available() && worker.StartMode("valid", image => replies.Push(image)))
      Yunit.Assert(!replies.Length, "Start never completes inline")
      Yunit.Assert(!worker.StartMode("valid", image => replies.Push(image)), "one request at a time")
      Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1))
      Yunit.Assert(SubStr(replies[1], 1, 23) = "data:image/jpeg;base64," && StrLen(replies[1]) > 23)
      Yunit.Assert(!worker.Busy())
      Yunit.Assert(worker.StartMode("valid", image => replies.Push(image)) && WaitForThumbnailWorkerTest(() => replies.Length = 2) && replies[2] = replies[1])
      Yunit.Assert(worker.SessionStarts = 1, "the second request reuses the running helper")
    } finally worker.Shutdown()
  }

  T02_RejectsWrongSizesRefusalsAndBrokenReplies() {
    worker := SyntheticThumbnailPipeFixtureWorker()
    try {
      for mode in ["wrong-size", "trailing", "refused", "truncated", "oversize", "exit"] {
        replies := []
        Yunit.Assert(worker.StartMode(mode, image => replies.Push(image)), mode)
        Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1 && !worker.Busy()), mode)
        Yunit.Assert(replies[1] = "", mode)
      }
      replies := []
      Yunit.Assert(worker.StartMode("valid", image => replies.Push(image)) && WaitForThumbnailWorkerTest(() => replies.Length = 1) && replies[1] != "", "a new helper starts after a broken reply")
    } finally worker.Shutdown()
  }

  T03_TimeoutStopsOnlyTheOwnedProcess() {
    worker := SyntheticThumbnailPipeFixtureWorker()
    replies := []
    startTime := A_TickCount
    try {
      Yunit.Assert(worker.StartMode("stall", image => replies.Push(image)))
      Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1 && !worker.Busy(), 3000))
      Yunit.Assert(replies[1] = "" && A_TickCount - startTime >= 1300 && A_TickCount - startTime < 3000)
    } finally worker.Shutdown()
  }

  T04_CancelSuppressesTheReplyAndKeepsTheHelper() {
    worker := SyntheticThumbnailPipeFixtureWorker()
    replies := []
    try {
      Yunit.Assert(worker.StartMode("valid", image => replies.Push(image)))
      worker.Cancel()
      Yunit.Assert(worker.Busy(), "the request stays busy until its reply arrives")
      Yunit.Assert(WaitForThumbnailWorkerTest(() => !worker.Busy()))
      Yunit.Assert(!replies.Length, "cancel does not publish an image or error")
      Yunit.Assert(worker.StartMode("valid", image => replies.Push(image)))
      Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1) && replies[1] != "" && worker.SessionStarts = 1)
    } finally worker.Shutdown()
  }

  T05_RejectsAnUntrustedOrMissingHelperAndInvalidTarget() {
    missing := WindowsSyntheticWorkspaceThumbnailCaptureWorker(A_Temp "\missing-Haribol-thumbnail-helper.exe")
    relative := WindowsSyntheticWorkspaceThumbnailCaptureWorker("ThumbnailCaptureHelper.exe")
    worker := SyntheticThumbnailPipeFixtureWorker()
    replies := []
    Yunit.Assert(!relative.Available() && !missing.Available())
    Yunit.Assert(!missing.Start(1, 1, image => replies.Push(image)))
    Yunit.Assert(!worker.Start(0, 1, image => replies.Push(image)))
    Yunit.Assert(!worker.Start(1, 0, image => replies.Push(image)))
    Yunit.Assert(!worker.Start(1, 1, Map()))
    Yunit.Assert(!replies.Length && !worker.Busy() && !worker.SessionStarts)
  }

  ; An exe that was built in the repository has no helper beside it. It took no image at all before.
  T07_ACompiledHaribolFindsTheHelperOfThePluginFolder() {
    directory := A_Temp "\haribol-helper-test-" DllCall("GetCurrentProcessId", "UInt")
    pluginDirectory := directory "\plugins\SyntheticWorkspaces\Windows"
    name := "\ThumbnailCaptureHelper.exe"
    find := (isCompiled) => WindowsSyntheticWorkspaceThumbnailCaptureWorker.FindHelper(directory, isCompiled)
    DirCreate(pluginDirectory)
    try {
      Yunit.Assert(find(true) = directory name, "without any helper the place beside the exe is the answer")
      FileAppend("", pluginDirectory name)
      Yunit.Assert(find(true) = pluginDirectory name && find(false) = pluginDirectory name)
      FileAppend("", directory name)
      Yunit.Assert(find(true) = directory name && find(false) = pluginDirectory name, "a helper beside the exe comes first")
    } finally DirDelete(directory, true)
  }

  T06_ShutdownStopsTheHelperAndTheNextRequestStartsANewOne() {
    worker := SyntheticThumbnailPipeFixtureWorker()
    replies := []
    try {
      Yunit.Assert(worker.StartMode("valid", image => replies.Push(image)) && WaitForThumbnailWorkerTest(() => replies.Length = 1))
      helperPid := worker._session.processId
      worker.Shutdown()
      Yunit.Assert(WaitForThumbnailWorkerTest(() => !ProcessExist(helperPid)), "the helper exits")
      Yunit.Assert(worker.StartMode("valid", image => replies.Push(image)) && WaitForThumbnailWorkerTest(() => replies.Length = 2) && worker.SessionStarts = 2)
    } finally worker.Shutdown()
  }
}

WaitForThumbnailWorkerTest(check, timeout:=2500) {
  started := A_TickCount
  while (!check.Call() && A_TickCount - started < timeout)
    Sleep(10)
  return check.Call()
}

ServeThumbnailPipeFixture() {
  input := DllCall("GetStdHandle", "Int", -10, "Ptr")
  output := DllCall("GetStdHandle", "Int", -11, "Ptr")
  request := Buffer(16, 0)
  loop {
    if (!ReadThumbnailFixtureBytes(input, request, 16))
      return 0
    if (NumGet(request, "UInt") != 0x31514854)
      return 2
    mode := NumGet(request, 4, "UInt")
    if (mode = 7) {
      Sleep(4000)
      return 17
    }
    if (mode = 8)
      return 0
    if (mode = 4) {
      refusal := Buffer(12, 0)
      NumPut("UInt", 0x31584854, "UShort", 0, "UShort", 0, "UInt", 3, refusal)
      if (!WriteThumbnailFixtureBytes(output, refusal, 12))
        return 23
      continue
    }
    ; SOI, one small frame, one scan, sample entropy, EOI. No live image.
    jpeg := [0xFF, 0xD8, 0xFF, 0xC0, 0, 11, 8, 0, 1, 0, 1, 1, 1, 0x11, 0, 0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 63, 0, 0, 0xFF, 0xD9]
    bodySize := jpeg.Length + (mode = 3 ? 1 : 0)
    payload := Buffer(12 + bodySize, 0)
    NumPut("UInt", 0x314D4854, "UShort", mode = 2 ? 2 : 1, "UShort", 1, "UInt", mode = 6 ? 262145 : bodySize, payload)
    for idx, value in jpeg
      NumPut("UChar", value, payload, 11 + idx)
    if (mode = 5) {
      WriteThumbnailFixtureBytes(output, payload, payload.Size - 1)
      return 0
    }
    if (!WriteThumbnailFixtureBytes(output, payload, payload.Size))
      return 23
  }
}

ReadThumbnailFixtureBytes(handle, buffer, byteCount) {
  total := 0
  while (total < byteCount) {
    read := 0
    if (!DllCall("ReadFile", "Ptr", handle, "Ptr", buffer.Ptr + total, "UInt", byteCount - total, "UInt*", &read, "Ptr", 0, "Int") || !read)
      return false
    total += read
  }
  return true
}

WriteThumbnailFixtureBytes(handle, buffer, byteCount) {
  total := 0
  while (total < byteCount) {
    written := 0
    if (!DllCall("WriteFile", "Ptr", handle, "Ptr", buffer.Ptr + total, "UInt", byteCount - total, "UInt*", &written, "Ptr", 0, "Int") || !written)
      return false
    total += written
  }
  return true
}