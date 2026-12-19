; List the top-level windows in z-order, top first. It gives the same windows in the same order as WinGetList(), also for the current DetectHiddenWindows setting.
; WinGetList() took 25 to 35 ms for 430 windows, and one workspace switch needs the list several times. EnumWindows with a callback takes less than 1 ms.
class WindowsSyntheticWorkspaceWindowList {
  static DWMWA_CLOAKED := 14
  static _callback := 0

  static Read() {
    if (!this._callback)
      this._callback := CallbackCreate(WindowsSyntheticWorkspaceWindowListAdd, "Fast", 2)
    handles := []
    ; The callback gets the array through lParam: a timer can interrupt it and read a list of its own.
    DllCall("EnumWindows", "Ptr", this._callback, "Ptr", ObjPtr(handles))
    if (!handles.Length)
      return WinGetList()
    if (A_DetectHiddenWindows)
      return handles
    shown := []
    for windowHwnd in handles {
      if (!DllCall("IsWindowVisible", "Ptr", windowHwnd))
        continue
      result := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", this.DWMWA_CLOAKED, "UInt*", &cloaked := 0, "UInt", 4, "Int")
      if (result = 0 && cloaked)
        continue
      shown.Push(windowHwnd)
    }
    return shown
  }

  ; Map of window handle to its place in the z-order, from 1 at the top.
  static ReadRanks() {
    ranks := Map()
    for stackRank, windowHwnd in this.Read()
      ranks[windowHwnd] := stackRank
    return ranks
  }
}

WindowsSyntheticWorkspaceWindowListAdd(windowHwnd, listPointer) {
  ObjFromPtrAddRef(listPointer).Push(windowHwnd)
  return 1
}
