#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn All, StdOut
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewTransitionLayer.ahk

; Exercise the native composition device without showing a window, changing focus, or reading screen pixels.
if (A_Args.Length != 1 || A_Args[1] != "--cli")
  ExitApp(2)
try {
  CheckHiddenTransition()
  FileAppend("PASS: hidden transition targets, compositor animations, and cleanup" Chr(10), "*")
  ExitApp(0)
} catch Any as smokeFailure {
  FileAppend("FAIL: " smokeFailure.Message " at " smokeFailure.File ":" smokeFailure.Line Chr(10) smokeFailure.Stack Chr(10), "**")
  ExitApp(1)
}

CheckHiddenTransition() {
  foreground := DllCall("GetForegroundWindow", "Ptr")
  bounds := [Map("left", 0, "top", 0, "width", 8, "height", 8, "zoomFrame", "2x1:AP8A//8AAP8="),
    Map("left", 8, "top", 0, "width", 8, "height", 8, "zoomFrame", "invalid", "transitionColor", "#3D70C4")]
  DllCall("QueryPerformanceFrequency", "Int64*", &frequency := 0)
  DllCall("QueryPerformanceCounter", "Int64*", &started := 0)
  layer := WindowsSyntheticWorkspaceOverviewTransitionLayer(bounds)
  DllCall("QueryPerformanceCounter", "Int64*", &prepared := 0)
  handles := layer.GetHwnds()
  try {
    Require(handles.Length = 2 && handles[1] != handles[2], "expected two distinct targets")
    for windowHwnd in handles {
      Require(DllCall("IsWindow", "Ptr", windowHwnd) && !DllCall("IsWindowVisible", "Ptr", windowHwnd), "a test target became visible")
      flags := DllCall("GetWindowLongW", "Ptr", windowHwnd, "Int", -20, "UInt")
      Require((flags & 0x082800A0) = 0x082800A0, "target needs no-activate, no-redirection, layered, tool and transparent styles")
    }
    Require(!layer.GetAnchor() && !layer.GetCoverageReady(), "a hidden target must never claim coverage")
    DllCall("QueryPerformanceCounter", "Int64*", &beforeCurve := 0)
    Require(layer.Animate(0, 255, 40) && layer._blackAt > 0, "compositor did not accept the incoming curve")
    DllCall("QueryPerformanceCounter", "Int64*", &afterCurve := 0)
    FileAppend(Format("Hidden targets: prepare {:.1f} ms; fade-in commit {:.1f} ms", 1000 * (prepared - started) / frequency, 1000 * (afterCurve - beforeCurve) / frequency) Chr(10), "*")
    Require(!layer.GetCoverageReady(), "a committed hidden target must never claim coverage")
    Require(layer.Animate(255, 0, 40) && !layer._blackAt, "compositor did not accept the outgoing curve")
    Require(layer.Animate(0, 255, 0) && layer._blackAt > 0, "zero-duration black must still have a compositor fence")
    deadline := A_TickCount + 500
    while (!layer._pastBlackFrame() && A_TickCount < deadline)
      Sleep(10)
    Require(layer._pastBlackFrame() && !layer.GetCoverageReady(), "the native clock must pass the fence without claiming coverage of a hidden target")
    Require(layer.Animate(255, 0, 0) && !layer._blackAt, "zero-duration reveal must reset the fence")
    Require(!layer.Animate(-1, 255, 40) && !layer.Animate(255, 0, -1), "invalid animations must be rejected")
    Require(!layer.RepairAfterFocus(0) && !layer.RepairAfterFocus(handles[1]), "a hidden target must refuse focus repair")
  } finally {
    layer.Close()
    layer.Close()
  }
  for windowHwnd in handles
    Require(!DllCall("IsWindow", "Ptr", windowHwnd), "target leaked after cleanup")
  Require(!layer.GetHwnds().Length && !layer.GetAnchor() && !layer.GetCoverageReady() && !layer.Animate(255, 0, 20), "a closed layer must stay inert")
  failed := false
  try SyntheticPartialTransitionLayer(bounds)
  catch Error
    failed := true
  Require(failed && SyntheticPartialTransitionLayer.FirstHwnd && !DllCall("IsWindow", "Ptr", SyntheticPartialTransitionLayer.FirstHwnd), "partial construction leaked its first target")
  Require(DllCall("GetForegroundWindow", "Ptr") = foreground, "foreground changed during the hidden test")
}

class SyntheticPartialTransitionLayer extends WindowsSyntheticWorkspaceOverviewTransitionLayer {
  static FirstHwnd := 0

  _addTarget(bounds) {
    if (this._windows.Length)
      throw Error("Injected second target failure")
    super._addTarget(bounds)
    SyntheticPartialTransitionLayer.FirstHwnd := this.GetHwnds()[1]
  }
}

Require(condition, message) {
  if (!condition)
    throw Error(message)
}
