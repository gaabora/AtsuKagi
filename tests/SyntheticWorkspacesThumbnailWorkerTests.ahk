#Requires AutoHotkey v2.0
#SingleInstance Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\ThumbnailCaptureWorker.ahk

if (A_Args.Length = 2 && A_Args[1] = "--thumbnail-pipe-fixture")
  ExitApp(WriteThumbnailPipeFixture(A_Args[2]))
if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesThumbnailWorkerTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesThumbnailWorkerTests)

class SyntheticThumbnailPipeFixtureWorker extends WindowsSyntheticWorkspaceThumbnailCaptureWorker {
  __New(mode) {
    super.__New(A_AhkPath)
    this.Mode := mode
  }

  _commandLine(windowHwnd, processId) {
    return Format('"{}" /ErrorStdOut "{}" --thumbnail-pipe-fixture {}', A_AhkPath, A_ScriptFullPath, this.Mode)
  }
}

class SyntheticWorkspacesThumbnailWorkerTests {
  T01_AsynchronousValidPacketAndOneChild() {
    worker := SyntheticThumbnailPipeFixtureWorker("valid")
    replies := []
    try {
      Yunit.Assert(worker.Available() && worker.Start(1, 1, image => replies.Push(image)))
      Yunit.Assert(!replies.Length, "Start never completes inline")
      Yunit.Assert(!worker.Start(1, 1, image => replies.Push(image)))
      Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1))
      Yunit.Assert(SubStr(replies[1], 1, 23) = "data:image/jpeg;base64," && StrLen(replies[1]) > 23)
      Yunit.Assert(!worker.Busy())
    } finally worker.Cancel()
  }

  T02_RejectsWrongSizesNonzeroExitAndTrailingBytes() {
    for mode in ["wrong-size", "trailing", "nonzero", "truncated", "oversize"] {
      worker := SyntheticThumbnailPipeFixtureWorker(mode)
      replies := []
      try {
        Yunit.Assert(worker.Start(1, 1, image => replies.Push(image)), mode)
        Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1 && !worker.Busy()), mode)
        Yunit.Assert(replies[1] = "", mode)
      } finally worker.Cancel()
    }
  }

  T03_TimeoutStopsOnlyTheOwnedProcess() {
    worker := SyntheticThumbnailPipeFixtureWorker("stall")
    replies := []
    startTime := A_TickCount
    try {
      Yunit.Assert(worker.Start(1, 1, image => replies.Push(image)))
      Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1 && !worker.Busy(), 3000))
      Yunit.Assert(replies[1] = "" && A_TickCount - startTime >= 1300 && A_TickCount - startTime < 3000)
    } finally worker.Cancel()
  }

  T04_CancelSuppressesTheReplyAndAllowsReuse() {
    worker := SyntheticThumbnailPipeFixtureWorker("stall")
    replies := []
    try {
      Yunit.Assert(worker.Start(1, 1, image => replies.Push(image)))
      Yunit.Assert(WaitForThumbnailWorkerTest(() => worker.Busy() && worker._lease.pending))
      worker.Cancel()
      Yunit.Assert(WaitForThumbnailWorkerTest(() => !worker.Busy()))
      Yunit.Assert(!replies.Length, "cancel does not publish an image or error")
      worker.Mode := "valid"
      Yunit.Assert(worker.Start(1, 1, image => replies.Push(image)))
      Yunit.Assert(WaitForThumbnailWorkerTest(() => replies.Length = 1) && replies[1] != "")
    } finally worker.Cancel()
  }

  T05_RejectsAnUntrustedOrMissingHelperAndInvalidTarget() {
    missing := WindowsSyntheticWorkspaceThumbnailCaptureWorker(A_Temp "\missing-Haribol-thumbnail-helper.exe")
    relative := WindowsSyntheticWorkspaceThumbnailCaptureWorker("ThumbnailCaptureHelper.exe")
    worker := SyntheticThumbnailPipeFixtureWorker("valid")
    replies := []
    Yunit.Assert(!relative.Available() && !missing.Available())
    Yunit.Assert(!missing.Start(1, 1, image => replies.Push(image)))
    Yunit.Assert(!worker.Start(0, 1, image => replies.Push(image)))
    Yunit.Assert(!worker.Start(1, 0, image => replies.Push(image)))
    Yunit.Assert(!worker.Start(1, 1, Map()))
    Yunit.Assert(!replies.Length && !worker.Busy())
  }
}

WaitForThumbnailWorkerTest(check, timeout:=2500) {
  started := A_TickCount
  while (!check.Call() && A_TickCount - started < timeout)
    Sleep(10)
  return check.Call()
}

WriteThumbnailPipeFixture(mode) {
  if (mode = "stall") {
    Sleep(4000)
    return 17
  }
  ; SOI, one small frame, one scan, sample entropy, EOI. No live image.
  jpeg := [0xFF, 0xD8, 0xFF, 0xC0, 0, 11, 8, 0, 1, 0, 1, 1, 1, 0x11, 0, 0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 63, 0, 0, 0xFF, 0xD9]
  if (mode = "oversize")
    payload := Buffer(12 + 262145, 0)
  else {
    payload := Buffer(12 + jpeg.Length + (mode = "trailing" ? 1 : 0), 0)
    NumPut("UInt", 0x314D4854, "UShort", mode = "wrong-size" ? 2 : 1, "UShort", 1, "UInt", jpeg.Length, payload)
    for idx, value in jpeg
      NumPut("UChar", value, payload, 11 + idx)
  }
  output := DllCall("GetStdHandle", "Int", -11, "Ptr")
  byteCount := payload.Size - (mode = "truncated" ? 1 : 0)
  total := 0
  while (total < byteCount) {
    written := 0
    if (!DllCall("WriteFile", "Ptr", output, "Ptr", payload.Ptr + total, "UInt", byteCount - total, "UInt*", &written, "Ptr", 0, "Int") || !written)
      return 23
    total += written
  }
  return mode = "nonzero" ? 19 : 0
}
