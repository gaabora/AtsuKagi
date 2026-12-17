#Requires AutoHotkey v2.0
#Include ..\..\..\lib\AtomicFile.ahk

class WindowsSyntheticWorkspaceStateFileBackend {
  __New(path) {
    if (Type(path) != "String" || path = "")
      throw ValueError("The workspace state file path is required.")
    SplitPath(path, , &directory)
    if (directory = "")
      throw ValueError("The workspace state file needs a full path.")
    this.Path := path
    this.LastRecoveryPath := ""
    this._scheduledCallback := 0
    this._closed := false
  }

  ReadText() {
    this._requireOpen()
    attributes := DllCall("Kernel32\GetFileAttributesW", "WStr", this.Path, "UInt")
    if (attributes = 0xFFFFFFFF) {
      errorCode := A_LastError
      if (errorCode = 2 || errorCode = 3)
        return 0
      throw OSError(errorCode, "GetFileAttributesW", this.Path)
    }
    return FileRead(this.Path, "UTF-8")
  }

  WriteAtomic(text) {
    this._requireOpen()
    if (Type(text) != "String")
      throw TypeError("Workspace state text must be a string.")
    this.LastRecoveryPath := ""
    failedPath := ""
    try AtomicFile.WriteText(this.Path, text, "UTF-8-RAW", &failedPath)
    finally this.LastRecoveryPath := failedPath
    return true
  }

  Schedule(callback, delayMs) {
    this._requireOpen()
    this.CancelScheduled()
    this._scheduledCallback := callback
    SetTimer(callback, -delayMs)
  }

  CancelScheduled() {
    if (IsObject(this._scheduledCallback))
      SetTimer(this._scheduledCallback, 0)
    this._scheduledCallback := 0
  }

  Close() {
    this.CancelScheduled()
    this._closed := true
  }

  Reopen() {
    this.CancelScheduled()
    this._closed := false
  }

  _requireOpen() {
    if (this._closed)
      throw Error("The workspace state file backend is closed.")
  }
}

; The one-shot restart hand-off file beside the state file. See SyntheticWorkspacePersistence.WriteHandoff.
class WindowsSyntheticWorkspaceHandoffFileBackend {
  __New(path) {
    if (Type(path) != "String" || path = "")
      throw ValueError("The hand-off file path is required.")
    this.Path := path
  }

  ReadText() {
    if (!FileExist(this.Path))
      return 0
    return FileRead(this.Path, "UTF-8")
  }

  WriteText(text) {
    AtomicFile.WriteText(this.Path, text, "UTF-8-RAW")
    return true
  }

  Delete() {
    if (FileExist(this.Path))
      FileDelete(this.Path)
    return true
  }

  ; Return the process creation time as text, or "" when it cannot be read. A reused PID has a different start time.
  ReadProcessStartTime(processId) {
    processHandle := DllCall("Kernel32\OpenProcess", "UInt", 0x1000, "Int", false, "UInt", processId, "Ptr")
    if (!processHandle)
      return ""
    try {
      if (!DllCall("Kernel32\GetProcessTimes", "Ptr", processHandle, "Int64*", &created := 0, "Int64*", &exited := 0, "Int64*", &kernelTime := 0, "Int64*", &userTime := 0, "Int"))
        return ""
      return created ? String(created) : ""
    } finally DllCall("Kernel32\CloseHandle", "Ptr", processHandle)
  }
}