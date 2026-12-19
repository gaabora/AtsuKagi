#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\lib\jsongo.ahk

; Live self-test of Haribol on the real desktop. CHANGES THE SCREEN AND RESTARTS HARIBOL. Run it only with the user's OK, and warn the user before each run.
; Drag phases act on whatever card is under the pointer, and the place phase moves the user's windows: use them only when the user asked for it. Screenshots go to %TEMP%\HaribolSelfTest.
; Usage: SyntheticWorkspacesLiveSelfTest.ahk --desktop <phase> [arguments]
;   cmd <command>      send a self-test command to Haribol: overview-toggle, overview-show, overview-hide, switch:<slot>
;   restart            close Haribol (normal exit) and start it with --self-test; wait until it is ready
;   front              activate the test windows so that their cards are on top
;   windows            start a child process with two test windows (magenta A, cyan B)
;   close-windows      close the test windows
;   open               open the overview with the self-test command and take a screenshot
;   key <keys>         send keys (AutoHotkey Send syntax), then take a screenshot
;   drag x1 y1 x2 y2   left-button drag in screen pixels, then take a screenshot
;   rdrag x1 y1 x2 y2  right-button drag (the overview resize gesture), then take a screenshot
;   dblclick x y       double-click, then take a screenshot
;   shot <name>        take a screenshot
;   find <rrggbb>      print the screen box of pixels with this color (to find a test card)
;   cards              print each card of the open overview with its screen box and center (from the state Haribol writes)
;   check              print the test window rectangles and the log of this Haribol session
;   place <slot> <exe> <title regex>  move every top window of this process whose title matches to the workspace of the slot (the user asked for it; no mouse, no screenshot)
if (A_Args.Length < 2 || A_Args[1] != "--desktop")
  ExitApp(2)

global SelfTest_Root := A_ScriptDir "\.."
global SelfTest_Shots := A_Temp "\HaribolSelfTest"
global SelfTest_Flag := A_Temp "\HaribolSelfTest\windows.flag"
DirCreate(SelfTest_Shots)
CoordMode("Mouse", "Screen")
CoordMode("Pixel", "Screen")
SendMode("Input")
; Haribol hook hotkeys ignore input from other scripts at level 0.
SendLevel(1)
DetectHiddenWindows(false)

Out(text) => FileAppend(text "`n", "*")

phase := A_Args[2]
try {
  switch phase {
    case "restart": SelfTest_Restart()
    case "windows": SelfTest_StartWindows()
    case "host-windows": SelfTest_HostWindows()
    case "close-windows": SelfTest_CloseWindows()
    case "front":
      ; Put the test windows above the user's windows, so their cards are on top in the overview.
      for title in ["HaribolSelfTest B", "HaribolSelfTest A"] {
        try WinActivate(title)
        Sleep(300)
      }
      SelfTest_PrintWindows()
    case "open": SelfTest_Open()
    case "cmd":
      Out((SelfTest_Command(A_Args[3]) ? "PASS" : "FAIL") ": command " A_Args[3])
      Sleep(1200)
      Out("shot " SelfTest_Shot("cmd"))
    case "key":
      Send(A_Args[3])
      Sleep(900)
      Out("shot " SelfTest_Shot("key"))
    case "drag": SelfTest_Drag("L")
    case "dblclick": SelfTest_DoubleClick()
    case "rdrag": SelfTest_Drag("R")
    case "shot":
      Out("shot " SelfTest_Shot(A_Args.Length >= 3 ? A_Args[3] : "shot"))
    case "find": SelfTest_Find(A_Args[3])
    case "check": SelfTest_Check()
    case "cards": SelfTest_Cards()
    case "place": SelfTest_Place(A_Args[3], A_Args[4], A_Args.Length >= 5 ? A_Args[5] : "")
    default:
      Out("FAIL: unknown phase " phase)
      ExitApp(2)
  }
} catch Error as selfTestError {
  Out("FAIL: " selfTestError.Message " at " selfTestError.Line)
  ExitApp(1)
}
ExitApp(0)

; Haribol accepts these commands only when it was started with --self-test (the restart phase does that).
SelfTest_Command(command) {
  haribolPid := SelfTest_HaribolPid()
  DetectHiddenWindows(true)
  mainHwnd := WinExist("ahk_class AutoHotkey ahk_pid " haribolPid)
  DetectHiddenWindows(false)
  if (!mainHwnd)
    return false
  text := Buffer(StrPut(command, "UTF-16") * 2, 0)
  StrPut(command, text, "UTF-16")
  data := Buffer(3 * A_PtrSize, 0)
  NumPut("UPtr", 0x48534654, data, 0)
  NumPut("UInt", text.Size, data, A_PtrSize)
  NumPut("Ptr", text.Ptr, data, 2 * A_PtrSize)
  result := DllCall("SendMessageTimeoutW", "Ptr", mainHwnd, "UInt", 0x4A, "Ptr", A_ScriptHwnd, "Ptr", data, "UInt", 2, "UInt", 3000, "Ptr*", &answer := 0, "Ptr")
  return result && answer = 1
}

SelfTest_HaribolPid() {
  for proc in ComObjGet("winmgmts:").ExecQuery("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name LIKE 'AutoHotkey%'") {
    if (InStr(proc.CommandLine, "Haribol!.ahk"))
      return proc.ProcessId
  }
  return 0
}

SelfTest_LatestLog() {
  latest := "", latestTime := "0"
  loop files SelfTest_Root "\logs\synthetic-workspaces-*.jsonl" {
    if (latest = "" || StrCompare(A_LoopFileTimeModified, latestTime) > 0)
      latest := A_LoopFileFullPath, latestTime := A_LoopFileTimeModified
  }
  return latest
}

SelfTest_Restart() {
  oldPid := SelfTest_HaribolPid()
  if (oldPid) {
    ; WM_CLOSE on the hidden main script window runs ExitApp, so OnExit writes the hand-off and restores the windows.
    DetectHiddenWindows(true)
    mainHwnd := WinExist("ahk_class AutoHotkey ahk_pid " oldPid)
    if (mainHwnd)
      PostMessage(0x10, 0, 0,, "ahk_id " mainHwnd)
    DetectHiddenWindows(false)
    exitStartedAt := A_TickCount
    if (ProcessWaitClose(oldPid, 60)) {
      Out("FAIL: Haribol " oldPid " did not exit in 60 s; it was not killed")
      ExitApp(1)
    }
    Out("PASS: Haribol " oldPid " exited normally in " (A_TickCount - exitStartedAt) " ms")
  }
  ; Keep a copy of the restart hand-off: the new Haribol reads and deletes it.
  try FileCopy(SelfTest_Root "\synthetic-workspaces.handoff.json", SelfTest_Shots "\handoff.json", true)
  before := SelfTest_LatestLog()
  Run('"' A_AhkPath '" "' SelfTest_Root '\Haribol!.ahk" --self-test', SelfTest_Root,, &newPid)
  startedAt := A_TickCount
  ready := false
  while (A_TickCount - startedAt < 60000) {
    Sleep(500)
    logPath := SelfTest_LatestLog()
    if (logPath = before || !FileExist(logPath))
      continue
    logText := FileRead(logPath, "UTF-8")
    if (InStr(logText, "Workspace services are ready")) {
      ready := true
      break
    }
    if (RegExMatch(logText, '"where":"[^"]*', &failure)) {
      Out("FAIL: startup failed: " failure[0])
      break
    }
  }
  Out((ready ? "PASS" : "FAIL") ": Haribol " newPid " ready in " (A_TickCount - startedAt) " ms, log " SelfTest_LatestLog())
  ; Leave time for the hidden overview prewarm.
  Sleep(6000)
}

SelfTest_StartWindows() {
  FileAppend("", SelfTest_Flag)
  Run('"' A_AhkPath '" "' A_ScriptFullPath '" --desktop host-windows', A_ScriptDir,, &childPid)
  deadline := A_TickCount + 5000
  while (A_TickCount < deadline && !(WinExist("HaribolSelfTest A") && WinExist("HaribolSelfTest B")))
    Sleep(50)
  Out("PASS: test windows in process " childPid ": A=" WinExist("HaribolSelfTest A") " B=" WinExist("HaribolSelfTest B"))
  Sleep(1500)
  SelfTest_PrintWindows()
}

; The child process: two plain windows in strong colors, alive until the flag file is gone or 15 minutes pass.
SelfTest_HostWindows() {
  windowA := Gui("+Resize", "HaribolSelfTest A")
  windowA.BackColor := "FF00FF"
  windowA.Add("Text", "cFFFFFF", "Haribol self-test window A")
  windowA.Show("x200 y200 w520 h360")
  windowB := Gui("+Resize", "HaribolSelfTest B")
  windowB.BackColor := "00FFFF"
  windowB.Add("Text", "c000000", "Haribol self-test window B")
  windowB.Show("x780 y260 w480 h320")
  startedAt := A_TickCount
  while (FileExist(SelfTest_Flag) && A_TickCount - startedAt < 900000)
    Sleep(250)
  ExitApp(0)
}

SelfTest_CloseWindows() {
  try FileDelete(SelfTest_Flag)
  Sleep(800)
  Out("PASS: test windows closed: A=" WinExist("HaribolSelfTest A") " B=" WinExist("HaribolSelfTest B"))
}

SelfTest_PrintWindows() {
  for title in ["HaribolSelfTest A", "HaribolSelfTest B"] {
    if (!(windowHwnd := WinExist(title))) {
      DetectHiddenWindows(true)
      windowHwnd := WinExist(title)
      DetectHiddenWindows(false)
    }
    if (!windowHwnd) {
      Out("window " title ": missing")
      continue
    }
    WinGetPos(&left, &top, &width, &height, "ahk_id " windowHwnd)
    Out(Format("window {}: x={} y={} w={} h={} visible={} minimized={}", title, left, top, width, height, DllCall("IsWindowVisible", "Ptr", windowHwnd), WinGetMinMax("ahk_id " windowHwnd) = -1))
  }
}

SelfTest_Open() {
  logPath := SelfTest_LatestLog()
  sizeBefore := FileGetSize(logPath)
  startedAt := A_TickCount
  ; The input layer reads the physical key state, so a synthetic Alt+CapsLock does nothing. Use the self-test command.
  if (!SelfTest_Command("overview-show"))
    Out("FAIL: Haribol did not accept the self-test command (start it with --self-test)")
  viewHwnd := 0
  while (A_TickCount - startedAt < 8000 && !(viewHwnd := WinExist("Haribol! - Workspaces")))
    Sleep(25)
  shownMs := A_TickCount - startedAt
  Sleep(1200)
  shot := SelfTest_Shot("open")
  Out((viewHwnd ? "PASS" : "FAIL") ": overview window visible after " shownMs " ms")
  if (viewHwnd) {
    WinGetPos(&left, &top, &width, &height, "ahk_id " viewHwnd)
    Out(Format("overview rect x={} y={} w={} h={}", left, top, width, height))
  }
  loop MonitorGetCount() {
    MonitorGet(A_Index, &monitorLeft, &monitorTop, &monitorRight, &monitorBottom)
    Out(Format("monitor {} x={} y={} w={} h={}", A_Index, monitorLeft, monitorTop, monitorRight - monitorLeft, monitorBottom - monitorTop))
  }
  Out("shot " shot)
  SelfTest_PrintLogSince(logPath, sizeBefore)
}

SelfTest_Drag(button) {
  x1 := Integer(A_Args[3]), y1 := Integer(A_Args[4]), x2 := Integer(A_Args[5]), y2 := Integer(A_Args[6])
  logPath := SelfTest_LatestLog()
  sizeBefore := FileGetSize(logPath)
  ; The WebView takes a press at the last pointer position it saw. Move in small steps first, so it sees the start point.
  MouseMove(x1 + 20, y1 + 20, 0)
  Sleep(60)
  loop 4 {
    MouseMove(x1 + 20 - 5 * A_Index, y1 + 20 - 5 * A_Index, 0)
    Sleep(30)
  }
  Sleep(150)
  if (A_Args.Length >= 7 && A_Args[7] = "alt")
    Send("{Alt down}")
  Click(button " Down")
  steps := 20
  loop steps {
    MouseMove(x1 + (x2 - x1) * A_Index // steps, y1 + (y2 - y1) * A_Index // steps, 0)
    Sleep(15)
  }
  Sleep(150)
  Click(button " Up")
  if (A_Args.Length >= 7 && A_Args[7] = "alt")
    Send("{Alt up}")
  Sleep(1000)
  Out("shot " SelfTest_Shot(button = "L" ? "drag" : "resize"))
  SelfTest_PrintLogSince(logPath, sizeBefore)
}

; Two left clicks at one point, quickly enough for a double-click.
SelfTest_DoubleClick() {
  x := Integer(A_Args[3]), y := Integer(A_Args[4])
  logPath := SelfTest_LatestLog()
  sizeBefore := FileGetSize(logPath)
  MouseMove(x + 20, y + 20, 0)
  Sleep(60)
  loop 4 {
    MouseMove(x + 20 - 5 * A_Index, y + 20 - 5 * A_Index, 0)
    Sleep(30)
  }
  Sleep(150)
  Click()
  Sleep(60)
  Click()
  Sleep(1000)
  Out("shot " SelfTest_Shot("dblclick"))
  SelfTest_PrintLogSince(logPath, sizeBefore)
}

SelfTest_Find(color) {
  target := Integer("0x" color)
  minX := 99999, minY := 99999, maxX := -99999, maxY := -99999, hits := 0
  left := SysGet(76), top := SysGet(77), width := SysGet(78), height := SysGet(79)
  y := top
  while (y < top + height) {
    x := left
    while (x < left + width) {
      if (PixelGetColor(x, y) = target) {
        hits += 1
        minX := Min(minX, x), minY := Min(minY, y), maxX := Max(maxX, x), maxY := Max(maxY, y)
      }
      x += 20
    }
    y += 20
  }
  Out(hits ? Format("found {} samples box x={}..{} y={}..{} center={},{}", hits, minX, maxX, minY, maxY, (minX + maxX) // 2, (minY + maxY) // 2) : "not found")
}

SelfTest_Check() {
  SelfTest_PrintWindows()
  logPath := SelfTest_LatestLog()
  Out("log " logPath)
  SelfTest_PrintLogSince(logPath, 0, true)
}

; Print the log rows that matter: overview, commands, refusals, placement problems, failures.
SelfTest_ReadLogSince(logPath, offset) => SubStr(FileRead(logPath, "UTF-8"), offset + 1)

SelfTest_PrintLogSince(logPath, offset, summary:=false) {
  text := FileRead(logPath, "UTF-8")
  text := SubStr(text, offset + 1)
  counts := Map()
  for line in StrSplit(text, "`n", "`r") {
    if (!RegExMatch(line, '"stage":"([^"]+)"', &stageMatch))
      continue
    stage := stageMatch[1]
    counts[stage] := counts.Get(stage, 0) + 1
    level := RegExMatch(line, '"level":"([^"]+)"', &levelMatch) ? levelMatch[1] : ""
    if (summary && level != "warning" && level != "error" && level != "warn" && !InStr(stage, "refus") && !InStr(stage, "partial") && !InStr(stage, "failure"))
      continue
    if (!summary && !RegExMatch(stage, "^(overview\.|command|operation\.|placement|failure|refresh\.cached-miss)") && level = "debug")
      continue
    Out("log " SubStr(line, 1, 400))
  }
  if (summary) {
    names := ""
    for stage, count in counts
      names .= stage "=" count " "
    Out("log stages: " names)
    Out("switching off: " (InStr(text, '"switchingEnabled":0') ? "YES" : "no"))
  }
}

; Save the whole virtual screen as PNG with GDI+.
SelfTest_Shot(name) {
  static counter := 0
  counter += 1
  path := SelfTest_Shots "\" FormatTime(, "HHmmss") "-" counter "-" name ".png"
  left := SysGet(76), top := SysGet(77), width := SysGet(78), height := SysGet(79)
  screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
  memoryDc := DllCall("CreateCompatibleDC", "Ptr", screenDc, "Ptr")
  bitmap := DllCall("CreateCompatibleBitmap", "Ptr", screenDc, "Int", width, "Int", height, "Ptr")
  previous := DllCall("SelectObject", "Ptr", memoryDc, "Ptr", bitmap, "Ptr")
  DllCall("BitBlt", "Ptr", memoryDc, "Int", 0, "Int", 0, "Int", width, "Int", height, "Ptr", screenDc, "Int", left, "Int", top, "UInt", 0x40CC0020)
  DllCall("SelectObject", "Ptr", memoryDc, "Ptr", previous)
  module := DllCall("LoadLibrary", "Str", "gdiplus", "Ptr")
  input := Buffer(24, 0)
  NumPut("UInt", 1, input)
  DllCall("gdiplus\GdiplusStartup", "Ptr*", &token := 0, "Ptr", input, "Ptr", 0)
  DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", bitmap, "Ptr", 0, "Ptr*", &image := 0)
  encoder := Buffer(16)
  DllCall("ole32\CLSIDFromString", "WStr", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", encoder)
  DllCall("gdiplus\GdipSaveImageToFile", "Ptr", image, "WStr", path, "Ptr", encoder, "Ptr", 0)
  DllCall("gdiplus\GdipDisposeImage", "Ptr", image)
  DllCall("gdiplus\GdiplusShutdown", "Ptr", token)
  DllCall("DeleteObject", "Ptr", bitmap)
  DllCall("DeleteDC", "Ptr", memoryDc)
  DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDc)
  return path
}

; Ask Haribol for its last overview state and print where each card is on the screen.
; A cell is one ninth of the monitor, and a card is its window frame scaled down by 3 inside that cell.
SelfTest_Cards() {
  path := A_Temp "\HaribolSelfTest\state.json"
  try FileDelete(path)
  if (!SelfTest_Command("dump")) {
    Out("FAIL: Haribol did not accept the dump command")
    return
  }
  deadline := A_TickCount + 3000
  while (!FileExist(path) && A_TickCount < deadline)
    Sleep(50)
  Sleep(200)
  state := jsongo.Parse(FileRead(path, "UTF-8"))
  if (!state.Has("workspaces")) {
    Out("FAIL: no overview state")
    return
  }
  monitor := state.Get("monitor", 0)
  MonitorGet(1, &monitorLeft, &monitorTop, &monitorRight, &monitorBottom)
  monitorWidth := monitorRight - monitorLeft, monitorHeight := monitorBottom - monitorTop
  columns := Map("nw", 0, "w", 0, "sw", 0, "n", 1, "s", 1, "ne", 2, "e", 2, "se", 2)
  rows := Map("nw", 0, "n", 0, "ne", 0, "w", 1, "e", 1, "sw", 2, "s", 2, "se", 2)
  for workspace in state["workspaces"] {
    slot := workspace.Get("slot", workspace.Get("direction", ""))
    if (!columns.Has(slot))
      continue
    cellLeft := monitorLeft + columns[slot] * monitorWidth / 3, cellTop := monitorTop + rows[slot] * monitorHeight / 3
    tiled := workspace.Get("tiledMonitorKeys", []).Length ? " tiled" : ""
    Out(Format("workspace {} slot={} cell=({},{}){} windows={}", workspace["id"], slot, Round(cellLeft), Round(cellTop), tiled, workspace["windows"].Length))
    for window in workspace["windows"] {
      frame := window["geometry"]
      left := cellLeft + (frame["left"] - monitorLeft) / 3, top := cellTop + (frame["top"] - monitorTop) / 3
      width := frame["width"] / 3, height := frame["height"] / 3
      Out(Format("  card {} [{}] box=({},{} {}x{}) center=({},{}) place={} resize={} max={} {}", window["runtimeRecordId"], SubStr(window.Get("appName", ""), 1, 20),
        Round(left), Round(top), Round(width), Round(height), Round(left + width / 2), Round(top + height / 2),
        window.Get("canPlace", 0), window.Get("canResize", 0), window.Get("maximized", 0), SubStr(window.Get("title", ""), 1, 40)))
    }
  }
}
; Move the matching windows with the test-only move command. Each window is moved one at a time, after the last move ends.
SelfTest_Place(slot, exe, pattern) {
  moved := 0
  for windowHwnd in WinGetList("ahk_exe " exe) {
    try title := WinGetTitle(windowHwnd)
    catch
      continue
    if (title = "" || (pattern != "" && !RegExMatch(title, pattern)))
      continue
    logPath := SelfTest_LatestLog()
    sizeBefore := FileGetSize(logPath)
    if (!SelfTest_Command("move:" slot ":" windowHwnd)) {
      Out("FAIL: Haribol did not take the command for " title)
      return
    }
    ; Wait for the end of this move in the log, so that the next move never meets a busy runtime.
    result := "TIMEOUT"
    loop 100 {
      Sleep(100)
      text := SelfTest_ReadLogSince(logPath, sizeBefore)
      if (InStr(text, "self-test.move")) {
        result := "REFUSED"
        break
      }
      if (RegExMatch(text, '"success":(\d)[^\n]*"stage":"operation\.end"', &endMatch)) {
        result := endMatch[1] = "1" ? "PASS" : "FAIL"
        break
      }
    }
    Out(result ": move to " slot " " exe " | " title)
    moved += result = "PASS"
    if (result = "TIMEOUT")
      return
  }
  if (!moved)
    Out("FAIL: no window of " exe " matches " pattern)
}
