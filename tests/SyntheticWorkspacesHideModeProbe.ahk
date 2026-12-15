#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn All, StdOut

; Compare cover, offscreen, minimize and alpha hiding on test-owned windows that belong to a separate child process.
; Usage: SyntheticWorkspacesHideModeProbe.ahk --cli [--count 30] [--rounds 5]
; The probe shows small test windows and one small cover near the bottom-right corner of the primary monitor. Run it only with desktop-test approval.
; It does not start Haribol, hooks, input or the workspace engine, and it does not touch user windows.

if (A_Args.Length >= 4 && A_Args[1] = "--child") {
  RunHideModeProbeChild(Integer(A_Args[2]), A_Args[3], Integer(A_Args[4]))
} else if (A_Args.Length >= 1 && A_Args[1] = "--cli") {
  probeCount := 30
  probeRounds := 5
  idx := 2
  while (idx < A_Args.Length) {
    if (A_Args[idx] = "--count")
      probeCount := Integer(A_Args[idx + 1])
    else if (A_Args[idx] = "--rounds")
      probeRounds := Integer(A_Args[idx + 1])
    idx += 2
  }
  try {
    RunHideModeProbe(Max(2, probeCount), Max(1, probeRounds))
    FileAppend("PASS: hide mode probe finished; only test-owned windows were changed`n", "*", "UTF-8")
    ExitApp(0)
  } catch Any as probeFailure {
    FileAppend("FAIL: " probeFailure.Message " at " probeFailure.File ":" probeFailure.Line "`n" probeFailure.Stack "`n", "**", "UTF-8")
    ExitApp(1)
  }
} else {
  ExitApp(2)
}

RunHideModeProbeChild(windowCount, handoffPath, parentPid) {
  global hideModeProbeGuis := []
  MonitorGetWorkArea(MonitorGetPrimary(), &areaLeft, &areaTop, &areaRight, &areaBottom)
  windowWidth := 220
  windowHeight := 160
  baseLeft := areaRight - windowWidth - 60 - (windowCount - 1) * 8
  baseTop := areaBottom - windowHeight - 60 - (windowCount - 1) * 6
  handoffText := ""
  loop windowCount {
    probeGui := Gui("+Resize -DPIScale", "Haribol hide probe " A_Index)
    probeGui.BackColor := Format("{:06X}", Random(0x303030, 0xD0D0D0))
    probeGui.Show("NA x" (baseLeft + (A_Index - 1) * 8) " y" (baseTop + (A_Index - 1) * 6) " w" windowWidth " h" windowHeight)
    hideModeProbeGuis.Push(probeGui)
    handoffText .= probeGui.Hwnd "`n"
  }
  FileAppend(handoffText, handoffPath ".tmp", "UTF-8")
  FileMove(handoffPath ".tmp", handoffPath, true)
  deadline := A_TickCount + 180000
  SetTimer(() => (!ProcessExist(parentPid) || A_TickCount > deadline) ? ExitApp(0) : 0, 250)
  Persistent()
}

RunHideModeProbe(windowCount, rounds) {
  foreground := DllCall("GetForegroundWindow", "Ptr")
  parentPid := DllCall("GetCurrentProcessId", "UInt")
  handoffPath := A_Temp "\haribol-hide-probe-" parentPid ".txt"
  try FileDelete(handoffPath)
  Run('"' A_AhkPath '" /ErrorStdOut "' A_ScriptFullPath '" --child ' windowCount ' "' handoffPath '" ' parentPid, , , &childPid)
  probe := ""
  try {
    deadline := A_TickCount + 15000
    while (!FileExist(handoffPath) && A_TickCount < deadline)
      Sleep(20)
    Require(FileExist(handoffPath), "the child process did not report its windows")
    hwnds := []
    for line in StrSplit(Trim(FileRead(handoffPath, "UTF-8"), "`r`n "), "`n")
      hwnds.Push(Integer(Trim(line, "`r ")))
    Require(hwnds.Length = windowCount, "expected " windowCount " child windows, got " hwnds.Length)
    for windowHwnd in hwnds
      Require(WinGetPID("ahk_id " windowHwnd) = childPid, "a test window does not belong to the child process")
    Sleep(500)
    probe := HideModeProbe(hwnds, rounds)
    probe.Run()
    probe.Report()
  } finally {
    if (IsObject(probe))
      probe.Close()
    try ProcessClose(childPid)
    try FileDelete(handoffPath)
  }
  if (DllCall("GetForegroundWindow", "Ptr") != foreground)
    FileAppend("WARN: foreground window changed during the probe; this can also be user input`n", "*", "UTF-8")
}

class HideModeProbe {
  static SWP_NOSIZE := 0x1
  static SWP_NOMOVE := 0x2
  static SWP_NOZORDER := 0x4
  static SWP_NOACTIVATE := 0x10
  static SWP_NOOWNERZORDER := 0x200
  static SWP_ASYNCWINDOWPOS := 0x4000
  static GW_HWNDPREV := 3
  static DWMWA_TRANSITIONS_FORCEDISABLED := 3
  static WS_EX_LAYERED := 0x80000
  static LWA_ALPHA := 0x2

  __New(hwnds, rounds) {
    this.Hwnds := hwnds
    this.Rounds := rounds
    this.GroupA := []
    this.GroupB := []
    for windowHwnd in hwnds {
      if (Mod(A_Index, 2))
        this.GroupA.Push(windowHwnd)
      else
        this.GroupB.Push(windowHwnd)
    }
    DllCall("QueryPerformanceFrequency", "Int64*", &frequency := 0)
    this.Frequency := frequency
    this.Target := Map()
    for windowHwnd in hwnds
      this.Target[windowHwnd] := this.ReadRect(windowHwnd)
    this.OffLeft := SysGet(76) + SysGet(78) + 200
    this.Cover := ""
    this.Results := Map()
    this.Failures := Map()
    this.TransitionsChanged := false
    this.OriginalExStyles := Map()
  }

  Run() {
    this.Log("Cover mode: " this.GroupA.Length " visible and " this.GroupB.Length " hidden windows, " this.Rounds " rounds")
    this.RunCoverMode()
    this.Log("Offscreen mode")
    this.RunOffscreenMode()
    this.Log("Minimize mode: first with native animations, then with DWMWA_TRANSITIONS_FORCEDISABLED. Watch the test windows.")
    this.RunMinimizeMode()
    this.Log("Alpha mode: hidden windows get a layered style with zero alpha")
    this.RunAlphaMode()
  }

  RunCoverMode() {
    this.CreateCover()
    Require(this.CoverSwitch(this.GroupA, this.GroupB, "cover.prepare"), "could not prepare the cover stack")
    loop this.Rounds {
      this.CoverSwitch(this.GroupB, this.GroupA, "cover.switch")
      this.CoverDisturb(this.GroupA, this.GroupB)
      this.CoverSwitch(this.GroupA, this.GroupB, "cover.switch")
      Sleep(100)
    }
    this.Cover.Destroy()
    this.Cover := ""
  }

  CreateCover() {
    coverLeft := 100000
    coverTop := 100000
    coverRight := -100000
    coverBottom := -100000
    for windowHwnd, rect in this.Target {
      coverLeft := Min(coverLeft, rect["left"])
      coverTop := Min(coverTop, rect["top"])
      coverRight := Max(coverRight, rect["left"] + rect["width"])
      coverBottom := Max(coverBottom, rect["top"] + rect["height"])
    }
    this.Cover := Gui("-Caption +ToolWindow -DPIScale +E0x08000000")
    this.Cover.BackColor := "3D70C4"
    this.Cover.Show("NA x" (coverLeft - 20) " y" (coverTop - 20) " w" (coverRight - coverLeft + 40) " h" (coverBottom - coverTop + 40))
  }

  CoverSwitch(visibleGroup, hiddenGroup, name) {
    flags := HideModeProbe.SWP_NOMOVE | HideModeProbe.SWP_NOSIZE | HideModeProbe.SWP_NOACTIVATE | HideModeProbe.SWP_NOOWNERZORDER | HideModeProbe.SWP_ASYNCWINDOWPOS
    started := this.Now()
    for windowHwnd in hiddenGroup
      DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", this.Cover.Hwnd, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", flags)
    for windowHwnd in visibleGroup
      DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", flags)
    this.Record(name ".post", this.Ms(started))
    if (this.WaitUntil(() => this.CoverStackIs(visibleGroup, hiddenGroup))) {
      this.Record(name ".verified", this.Ms(started))
      return true
    }
    this.Fail(name ".verified")
    return false
  }

  ; Simulate an app that raises its own window while its workspace is inactive.
  CoverDisturb(hiddenGroup, visibleGroup) {
    intruder := hiddenGroup[1]
    DllCall("SetWindowPos", "Ptr", intruder, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", HideModeProbe.SWP_NOMOVE | HideModeProbe.SWP_NOSIZE | HideModeProbe.SWP_NOACTIVATE)
    if (this.CoverStackIs(visibleGroup, hiddenGroup)) {
      this.Fail("cover.raise.not-visible")
      return
    }
    this.Record("cover.raise.visible-above-cover", 1)
    started := this.Now()
    DllCall("SetWindowPos", "Ptr", intruder, "Ptr", this.Cover.Hwnd, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", HideModeProbe.SWP_NOMOVE | HideModeProbe.SWP_NOSIZE | HideModeProbe.SWP_NOACTIVATE | HideModeProbe.SWP_NOOWNERZORDER | HideModeProbe.SWP_ASYNCWINDOWPOS)
    if (this.WaitUntil(() => this.CoverStackIs(visibleGroup, hiddenGroup)))
      this.Record("cover.repair.verified", this.Ms(started))
    else
      this.Fail("cover.repair.verified")
  }

  CoverStackIs(visibleGroup, hiddenGroup) {
    above := Map()
    windowHwnd := DllCall("GetWindow", "Ptr", this.Cover.Hwnd, "UInt", HideModeProbe.GW_HWNDPREV, "Ptr")
    while (windowHwnd) {
      above[windowHwnd] := true
      windowHwnd := DllCall("GetWindow", "Ptr", windowHwnd, "UInt", HideModeProbe.GW_HWNDPREV, "Ptr")
    }
    for windowHwnd in visibleGroup {
      if (!above.Has(windowHwnd))
        return false
    }
    for windowHwnd in hiddenGroup {
      if (above.Has(windowHwnd))
        return false
    }
    return true
  }

  RunOffscreenMode() {
    this.AsyncSwitch(this.GroupA, this.GroupB, "offscreen.prepare")
    loop this.Rounds {
      this.EditHidden(this.GroupB, A_Index)
      this.DeferSwitch(this.GroupB, this.GroupA, "offscreen.defer.switch")
      this.OffscreenDisturb(this.GroupA)
      this.DeferSwitch(this.GroupA, this.GroupB, "offscreen.defer.switch")
      Sleep(100)
    }
    loop this.Rounds {
      this.AsyncSwitch(this.GroupB, this.GroupA, "offscreen.async.switch")
      this.AsyncSwitch(this.GroupA, this.GroupB, "offscreen.async.switch")
      Sleep(100)
    }
  }

  ; Change the size of hidden windows, like an overview resize of an inactive workspace.
  EditHidden(hiddenGroup, round) {
    flags := HideModeProbe.SWP_NOZORDER | HideModeProbe.SWP_NOACTIVATE | HideModeProbe.SWP_NOOWNERZORDER | HideModeProbe.SWP_ASYNCWINDOWPOS
    started := this.Now()
    for windowHwnd in hiddenGroup {
      this.Target[windowHwnd]["width"] += Mod(round, 2) ? 40 : -40
      rect := this.OffscreenRect(windowHwnd)
      DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", rect["left"], "Int", rect["top"], "Int", rect["width"], "Int", rect["height"], "UInt", flags)
    }
    if (this.WaitUntil(() => this.RectsAre([], hiddenGroup)))
      this.Record("offscreen.edit-hidden.verified", this.Ms(started))
    else
      this.Fail("offscreen.edit-hidden.verified")
  }

  DeferSwitch(visibleGroup, hiddenGroup, name) {
    flags := HideModeProbe.SWP_NOZORDER | HideModeProbe.SWP_NOACTIVATE | HideModeProbe.SWP_NOOWNERZORDER
    started := this.Now()
    deferHandle := DllCall("BeginDeferWindowPos", "Int", visibleGroup.Length + hiddenGroup.Length, "Ptr")
    Require(deferHandle, "BeginDeferWindowPos failed")
    for windowHwnd in visibleGroup {
      rect := this.Target[windowHwnd]
      deferHandle := DllCall("DeferWindowPos", "Ptr", deferHandle, "Ptr", windowHwnd, "Ptr", 0, "Int", rect["left"], "Int", rect["top"], "Int", rect["width"], "Int", rect["height"], "UInt", flags, "Ptr")
      Require(deferHandle, "DeferWindowPos failed")
    }
    for windowHwnd in hiddenGroup {
      rect := this.OffscreenRect(windowHwnd)
      deferHandle := DllCall("DeferWindowPos", "Ptr", deferHandle, "Ptr", windowHwnd, "Ptr", 0, "Int", rect["left"], "Int", rect["top"], "Int", rect["width"], "Int", rect["height"], "UInt", flags, "Ptr")
      Require(deferHandle, "DeferWindowPos failed")
    }
    Require(DllCall("EndDeferWindowPos", "Ptr", deferHandle), "EndDeferWindowPos failed")
    this.Record(name ".post", this.Ms(started))
    if (this.WaitUntil(() => this.RectsAre(visibleGroup, hiddenGroup)))
      this.Record(name ".verified", this.Ms(started))
    else
      this.Fail(name ".verified")
  }

  AsyncSwitch(visibleGroup, hiddenGroup, name) {
    flags := HideModeProbe.SWP_NOZORDER | HideModeProbe.SWP_NOACTIVATE | HideModeProbe.SWP_NOOWNERZORDER | HideModeProbe.SWP_ASYNCWINDOWPOS
    started := this.Now()
    for windowHwnd in visibleGroup {
      rect := this.Target[windowHwnd]
      DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", rect["left"], "Int", rect["top"], "Int", rect["width"], "Int", rect["height"], "UInt", flags)
    }
    for windowHwnd in hiddenGroup {
      rect := this.OffscreenRect(windowHwnd)
      DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", rect["left"], "Int", rect["top"], "Int", rect["width"], "Int", rect["height"], "UInt", flags)
    }
    this.Record(name ".post", this.Ms(started))
    if (this.WaitUntil(() => this.RectsAre(visibleGroup, hiddenGroup)))
      this.Record(name ".verified", this.Ms(started))
    else
      this.Fail(name ".verified")
  }

  ; The same app raise as in cover mode. An offscreen window stays out of view.
  OffscreenDisturb(hiddenGroup) {
    intruder := hiddenGroup[1]
    DllCall("SetWindowPos", "Ptr", intruder, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", HideModeProbe.SWP_NOMOVE | HideModeProbe.SWP_NOSIZE | HideModeProbe.SWP_NOACTIVATE)
    rect := this.ReadRect(intruder)
    if (rect["left"] >= SysGet(76) + SysGet(78))
      this.Record("offscreen.raise.still-hidden", 1)
    else
      this.Fail("offscreen.raise.still-hidden")
  }

  RunMinimizeMode() {
    this.AsyncSwitch(this.GroupA.Clone(), [], "minimize.prepare")
    for windowHwnd in this.GroupB {
      rect := this.Target[windowHwnd]
      DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", rect["left"], "Int", rect["top"], "Int", rect["width"], "Int", rect["height"], "UInt", HideModeProbe.SWP_NOZORDER | HideModeProbe.SWP_NOACTIVATE)
      DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 7)
    }
    this.WaitUntil(() => this.MinimizedAre(this.GroupA, this.GroupB))
    Sleep(500)
    loop this.Rounds {
      this.MinimizeSwitch(this.GroupB, this.GroupA, "minimize.animated")
      Sleep(500)
      this.MinimizeSwitch(this.GroupA, this.GroupB, "minimize.animated")
      Sleep(500)
    }
    this.SetTransitionsDisabled(true)
    Sleep(500)
    loop this.Rounds {
      this.MinimizeSwitch(this.GroupB, this.GroupA, "minimize.no-transitions")
      Sleep(500)
      this.MinimizeSwitch(this.GroupA, this.GroupB, "minimize.no-transitions")
      Sleep(500)
    }
  }

  MinimizeSwitch(visibleGroup, hiddenGroup, name) {
    started := this.Now()
    for windowHwnd in hiddenGroup
      DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 7)
    for windowHwnd in visibleGroup
      DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 4)
    this.Record(name ".post", this.Ms(started))
    if (this.WaitUntil(() => this.MinimizedAre(visibleGroup, hiddenGroup)))
      this.Record(name ".verified", this.Ms(started))
    else
      this.Fail(name ".verified")
  }

  RunAlphaMode() {
    for windowHwnd in this.GroupB
      DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 4)
    Require(this.WaitUntil(() => this.MinimizedAre(this.Hwnds, [])), "could not restore minimized test windows")
    this.OriginalExStyles := Map()
    for windowHwnd in this.Hwnds {
      exStyle := DllCall("GetWindowLongPtrW", "Ptr", windowHwnd, "Int", -20, "Ptr")
      this.OriginalExStyles[windowHwnd] := exStyle
      DllCall("SetWindowLongPtrW", "Ptr", windowHwnd, "Int", -20, "Ptr", exStyle | HideModeProbe.WS_EX_LAYERED, "Ptr")
    }
    this.AlphaSwitch(this.GroupA, this.GroupB, "alpha.prepare")
    this.AlphaHitTest(this.GroupB[this.GroupB.Length])
    loop this.Rounds {
      this.AlphaSwitch(this.GroupB, this.GroupA, "alpha.switch")
      this.AlphaSwitch(this.GroupA, this.GroupB, "alpha.switch")
      Sleep(100)
    }
  }

  AlphaSwitch(visibleGroup, hiddenGroup, name) {
    started := this.Now()
    for windowHwnd in hiddenGroup
      DllCall("SetLayeredWindowAttributes", "Ptr", windowHwnd, "UInt", 0, "UChar", 0, "UInt", HideModeProbe.LWA_ALPHA)
    for windowHwnd in visibleGroup
      DllCall("SetLayeredWindowAttributes", "Ptr", windowHwnd, "UInt", 0, "UChar", 255, "UInt", HideModeProbe.LWA_ALPHA)
    this.Record(name ".post", this.Ms(started))
    if (this.WaitUntil(() => this.AlphaIs(visibleGroup, 255) && this.AlphaIs(hiddenGroup, 0)))
      this.Record(name ".verified", this.Ms(started))
    else
      this.Fail(name ".verified")
  }

  AlphaIs(group, expected) {
    for windowHwnd in group {
      if (!DllCall("GetLayeredWindowAttributes", "Ptr", windowHwnd, "UInt*", &colorKey := 0, "UChar*", &alpha := 0, "UInt*", &layeredFlags := 0) || alpha != expected)
        return false
    }
    return true
  }

  ; A transparent window that still takes mouse clicks would block the visible workspace.
  AlphaHitTest(hiddenHwnd) {
    rect := this.ReadRect(hiddenHwnd)
    centerX := rect["left"] + rect["width"] // 2
    centerY := rect["top"] + rect["height"] // 2
    pointHwnd := DllCall("WindowFromPoint", "Int64", (centerY << 32) | (centerX & 0xFFFFFFFF), "Ptr")
    rootHwnd := DllCall("GetAncestor", "Ptr", pointHwnd, "UInt", 2, "Ptr")
    this.Log("ALPHA: hidden window takes mouse input=" (rootHwnd = hiddenHwnd ? 1 : 0))
  }

  MinimizedAre(visibleGroup, hiddenGroup) {
    for windowHwnd in visibleGroup {
      if (DllCall("IsIconic", "Ptr", windowHwnd))
        return false
    }
    for windowHwnd in hiddenGroup {
      if (!DllCall("IsIconic", "Ptr", windowHwnd))
        return false
    }
    return true
  }

  ; Check that the attribute can be set on windows of another process. A zero HRESULT does not prove that every app animation stops.
  SetTransitionsDisabled(disabled) {
    failedCount := 0
    lastResult := 0
    attributeValue := disabled ? 1 : 0
    for windowHwnd in this.Hwnds {
      lastResult := DllCall("Dwmapi\DwmSetWindowAttribute", "Ptr", windowHwnd, "UInt", HideModeProbe.DWMWA_TRANSITIONS_FORCEDISABLED, "Int*", &attributeValue, "UInt", 4, "Int")
      if (lastResult != 0)
        failedCount += 1
    }
    this.TransitionsChanged := disabled
    this.Log(Format("DWM: transitions disabled={} on {} foreign windows, failed={}, last HRESULT=0x{:08X}", disabled, this.Hwnds.Length, failedCount, lastResult & 0xFFFFFFFF))
  }

  RectsAre(visibleGroup, hiddenGroup) {
    for windowHwnd in visibleGroup {
      if (!this.SameRect(this.ReadRect(windowHwnd), this.Target[windowHwnd]))
        return false
    }
    for windowHwnd in hiddenGroup {
      if (!this.SameRect(this.ReadRect(windowHwnd), this.OffscreenRect(windowHwnd)))
        return false
    }
    return true
  }

  OffscreenRect(windowHwnd) {
    rect := this.Target[windowHwnd]
    return Map("left", this.OffLeft, "top", rect["top"], "width", rect["width"], "height", rect["height"])
  }

  SameRect(actual, expected) {
    return actual["left"] = expected["left"] && actual["top"] = expected["top"] && actual["width"] = expected["width"] && actual["height"] = expected["height"]
  }

  ReadRect(windowHwnd) {
    rectBuffer := Buffer(16, 0)
    Require(DllCall("GetWindowRect", "Ptr", windowHwnd, "Ptr", rectBuffer), "GetWindowRect failed")
    left := NumGet(rectBuffer, 0, "Int")
    top := NumGet(rectBuffer, 4, "Int")
    return Map("left", left, "top", top, "width", NumGet(rectBuffer, 8, "Int") - left, "height", NumGet(rectBuffer, 12, "Int") - top)
  }

  WaitUntil(predicate, timeoutMs := 3000) {
    deadline := A_TickCount + timeoutMs
    loop {
      if (predicate())
        return true
      if (A_TickCount > deadline)
        return false
      Sleep(0)
    }
  }

  Now() {
    DllCall("QueryPerformanceCounter", "Int64*", &counter := 0)
    return counter
  }

  Ms(started) => (this.Now() - started) * 1000 / this.Frequency

  Record(name, value) {
    if (!this.Results.Has(name))
      this.Results[name] := []
    this.Results[name].Push(value)
  }

  Fail(name) {
    this.Failures[name] := this.Failures.Get(name, 0) + 1
  }

  Log(text) {
    FileAppend(text "`n", "*", "UTF-8")
  }

  Report() {
    for name, values in this.Results {
      total := 0
      maxValue := 0
      for value in values {
        total += value
        maxValue := Max(maxValue, value)
      }
      this.Log(Format("RESULT: {} n={} avg={:.2f} max={:.2f}", name, values.Length, total / values.Length, maxValue))
    }
    for name, failedCount in this.Failures
      this.Log("TIMEOUT: " name " count=" failedCount)
  }

  Close() {
    if (IsObject(this.Cover))
      this.Cover.Destroy()
    this.Cover := ""
    if (this.TransitionsChanged)
      this.SetTransitionsDisabled(false)
    for windowHwnd, exStyle in this.OriginalExStyles {
      if (DllCall("IsWindow", "Ptr", windowHwnd))
        DllCall("SetWindowLongPtrW", "Ptr", windowHwnd, "Int", -20, "Ptr", exStyle, "Ptr")
    }
    this.OriginalExStyles := Map()
  }
}

Require(condition, message) {
  if (!condition)
    throw Error(message)
}
