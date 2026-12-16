#Requires AutoHotkey v2.0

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
    temporaryPath := ""
    backupPath := ""
    fileHandle := -1
    succeeded := false
    try {
      temporary := this._createTemporary()
      temporaryPath := temporary["path"]
      fileHandle := temporary["handle"]
      temporaryFile := FileOpen(fileHandle, "h", "UTF-8-RAW")
      byteCount := StrPut(text, "UTF-8") - 1
      utf8Buffer := Buffer(byteCount + 1, 0)
      StrPut(text, utf8Buffer, "UTF-8")
      if (temporaryFile.RawWrite(utf8Buffer, byteCount) != byteCount)
        throw Error("The workspace temporary file write was incomplete.")
      temporaryFile.Read(0)
      if (!DllCall("Kernel32\FlushFileBuffers", "Ptr", fileHandle, "Int"))
        throw OSError(A_LastError, "FlushFileBuffers", temporaryPath)
      temporaryFile := 0
      if (!DllCall("Kernel32\CloseHandle", "Ptr", fileHandle, "Int"))
        throw OSError(A_LastError, "CloseHandle", temporaryPath)
      fileHandle := -1
      if (FileExist(this.Path)) {
        backupPath := temporaryPath ".previous"
        if (!DllCall("Kernel32\ReplaceFileW", "WStr", this.Path, "WStr", temporaryPath, "WStr", backupPath, "UInt", 0, "Ptr", 0, "Ptr", 0, "Int")) {
          errorCode := A_LastError
          this._restoreBackup(backupPath)
          throw OSError(errorCode, "ReplaceFileW", this.Path)
        }
      } else if (!DllCall("Kernel32\MoveFileExW", "WStr", temporaryPath, "WStr", this.Path, "UInt", 0x8, "Int"))
        throw OSError(A_LastError, "MoveFileExW", this.Path)
      succeeded := true
      return true
    } finally {
      if (fileHandle != -1)
        DllCall("Kernel32\CloseHandle", "Ptr", fileHandle, "Int")
      if (succeeded) {
        if (backupPath != "" && FileExist(backupPath))
          try FileDelete(backupPath)
      } else {
        if (backupPath != "" && FileExist(backupPath))
          this.LastRecoveryPath := backupPath
        else if (temporaryPath != "" && FileExist(temporaryPath))
          this.LastRecoveryPath := temporaryPath
      }
    }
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

  _createTemporary() {
    loop 10 {
      temporaryPath := this.Path "." ProcessExist() "." A_TickCount "." Random(1, 0x7FFFFFFF) ".tmp"
      fileHandle := DllCall("Kernel32\CreateFileW", "WStr", temporaryPath, "UInt", 0x40000000, "UInt", 0, "Ptr", 0, "UInt", 1, "UInt", 0x80, "Ptr", 0, "Ptr")
      if (fileHandle != -1)
        return Map("path", temporaryPath, "handle", fileHandle)
      errorCode := A_LastError
      if (errorCode != 80 && errorCode != 183)
        throw OSError(errorCode, "CreateFileW", temporaryPath)
    }
    throw Error("Cannot create a unique workspace temporary file.")
  }

  _restoreBackup(backupPath) {
    if (!FileExist(backupPath) || FileExist(this.Path))
      return
    if (!DllCall("Kernel32\MoveFileExW", "WStr", backupPath, "WStr", this.Path, "UInt", 0x8, "Int")) {
      this.LastRecoveryPath := backupPath
      throw OSError(A_LastError, "MoveFileExW restore", this.Path)
    }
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
    temporaryPath := this.Path ".tmp"
    if (FileExist(temporaryPath))
      FileDelete(temporaryPath)
    FileAppend(text, temporaryPath, "UTF-8-RAW")
    FileMove(temporaryPath, this.Path, true)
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