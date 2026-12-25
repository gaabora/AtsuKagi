#Requires AutoHotkey v2.0
#SingleInstance Ignore
#NoTrayIcon
; Moves windows of programs that run as administrator, for Workspaces. Haribol runs without admin rights, and Windows does not let it move these windows (UIPI).
; A scheduled task with the highest rights starts the copy of this script in C:\Program Files\Haribol; WorkspaceWindows starts the task. See plugins/Workspaces/AGENTS.md.
; It includes no other file: it runs with admin rights, and only an admin can change files in that folder.
; It takes one message, WM_COPYDATA with "hwnd|left|top|width|height|flags", and only calls SetWindowPos with move flags. It does nothing else.
; It ends when Haribol has been gone for a minute.
OnError((thrown, *) => (FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " AdminMover: " thrown.Message " line " thrown.Line "`n", A_Temp "\haribol-admin-mover.log", "UTF-8"), ExitApp(1)))

; NOSIZE, NOMOVE, NOZORDER, NOACTIVATE, FRAMECHANGED, NOOWNERZORDER, NOSENDCHANGING, ASYNCWINDOWPOS. Never a change of the z-order, never the focus.
MOVE_FLAGS := 0x4637
receiver := Gui(, "Haribol admin mover")
; Windows lets a program without admin rights send WM_COPYDATA to this window only after this call.
DllCall("ChangeWindowMessageFilterEx", "Ptr", receiver.Hwnd, "UInt", 0x4A, "UInt", 1, "Ptr", 0)
OnMessage(0x4A, OnCopyData)
missingSince := 0
SetTimer(CheckHaribol, 10000)

OnCopyData(wParam, lParam, msg, windowHwnd) {
  if (windowHwnd != receiver.Hwnd)
    return
  part := StrSplit(StrGet(NumGet(lParam, 2 * A_PtrSize, "Ptr"), NumGet(lParam, A_PtrSize, "UInt") // 2, "UTF-16"), "|")
  if (part.Length != 6)
    return 0
  return DllCall("SetWindowPos", "Ptr", Integer(part[1]), "Ptr", 0, "Int", Integer(part[2]), "Int", Integer(part[3]), "Int", Integer(part[4]), "Int", Integer(part[5]), "UInt", Integer(part[6]) & MOVE_FLAGS | 0x14)
}

CheckHaribol() {
  global missingSince
  DetectHiddenWindows(true)
  SetTitleMatchMode(2)
  if (WinExist("\Haribol!.ahk ahk_class AutoHotkey"))
    missingSince := 0
  else if (!missingSince)
    missingSince := A_TickCount
  else if (A_TickCount - missingSince > 60000)
    ExitApp(0)
}
