#Include ..\WorkspaceDiagnostics.ahk
#Include ..\..\..\lib\jsongo.ahk

class WindowsSyntheticWorkspaceDiagnosticsFileBackend {
  static MAX_QUEUED := 4096

  __New(directory) {
    pathLength := DllCall("GetFullPathNameW", "Str", directory, "UInt", 0, "Ptr", 0, "Ptr", 0, "UInt")
    pathBytes := Buffer(Max(1, pathLength) * 2)
    resolved := pathLength && DllCall("GetFullPathNameW", "Str", directory, "UInt", pathLength, "Ptr", pathBytes, "Ptr", 0, "UInt")
    this.Directory := resolved ? StrGet(pathBytes) : ""
    this.SessionId := FormatTime(A_NowUTC, "yyyy-MM-dd_HH-mm-ss") "-" Format("{:08X}", Random(0, 0x7FFFFFFF))
    this.Path := this.Directory "\synthetic-workspaces-" this.SessionId ".jsonl"
    this.LastError := ""
    this.OnFailure := 0
    this.Dropped := 0
    this._queue := []
    this._gapCount := 0
    this._pendingBytes := 0
    this._offset := 0
    this._created := false
    this._flushing := false
    this._closed := false
    this._scheduled := false
    this._flushCallback := this.Flush.Bind(this)
    this._exitCallback := this._onExit.Bind(this)
    OnExit(this._exitCallback)
  }

  Now() => DllCall("Kernel32\GetTickCount64", "UInt64")

  PendingCount {
    get => this._queue.Length + (IsObject(this._pendingBytes) ? 1 : 0) + (this._gapCount ? 1 : 0)
  }

  Queue(entry) {
    if (this._closed)
      return false
    if (this._queue.Length >= WindowsSyntheticWorkspaceDiagnosticsFileBackend.MAX_QUEUED) {
      this.Dropped += 1
      this._gapCount += 1
      return false
    }
    this._queue.Push(Map("utc", this._utcTimestamp(), "sequence", entry["sequence"], "timeMs", entry["timeMs"], "stage", entry["stage"],
      "level", entry["level"], "elapsedMs", entry["elapsedMs"], "details", entry["details"].Clone()))
    if (!this._scheduled)
      this._schedule(this.LastError != "" ? 1000 : 100)
    return true
  }

  Flush(*) {
    this._scheduled := false
    if (this._closed || this._flushing)
      return false
    if (!this.PendingCount)
      return true
    this._flushing := true
    try {
      if (!this._created)
        this._createFile()
      if (!IsObject(this._pendingBytes))
        this._prepareBatch()
      result := this._appendBytes(this._pendingBytes, this._offset)
      this._offset += result["written"]
      if (result["error"] || this._offset != this._pendingBytes.Size)
        throw Error("File log write is incomplete (Windows error " result["error"] ").")
      this._pendingBytes := 0
      this._offset := 0
      this.LastError := ""
      if (this.PendingCount)
        this._schedule(100)
      return true
    } catch Any as writeError {
      message := writeError is Error ? SyntheticWorkspaceDiagnostics.SafeText(writeError.Message) : "File log write failed."
      changed := this.LastError != message
      this.LastError := message
      this._schedule(1000)
      if (changed && IsObject(this.OnFailure)) {
        try this.OnFailure.Call(message)
        catch Any {
        }
      }
      return false
    } finally this._flushing := false
  }

  Close(*) {
    if (this._closed)
      return !this.PendingCount
    flushed := true
    while (this.PendingCount) {
      if (!this.Flush()) {
        flushed := false
        break
      }
    }
    this._closed := true
    SetTimer(this._flushCallback, 0)
    this._scheduled := false
    OnExit(this._exitCallback, 0)
    return flushed && !this.PendingCount
  }

  _onExit(*) {
    this.Close()
    return 0
  }

  _schedule(delayMs) {
    this._scheduled := true
    SetTimer(this._flushCallback, -delayMs)
  }

  _prepareBatch() {
    records := []
    batchCount := Min(128, this._queue.Length)
    loop batchCount
      records.Push(this._queue[A_Index])
    gapCount := this._queue.Length = batchCount ? this._gapCount : 0
    if (gapCount) {
      records.Push(Map("utc", this._utcTimestamp(), "sequence", 0, "timeMs", this.Now(), "stage", "log.gap", "level", "error", "elapsedMs", -1,
        "details", Map("count", gapCount, "reason", "File log queue was full; these records were not saved.")))
    }
    text := ""
    for record in records {
      record["session"] := this.SessionId
      text .= jsongo.Stringify(record) "`n"
    }
    byteCount := StrPut(text, "UTF-8") - 1
    encodedBytes := Buffer(byteCount + 1)
    StrPut(text, encodedBytes, "UTF-8")
    encodedBytes.Size := byteCount
    this._pendingBytes := encodedBytes
    this._offset := 0
    if (batchCount)
      this._queue.RemoveAt(1, batchCount)
    this._gapCount -= gapCount
  }

  _createFile() {
    if (this.Directory = "")
      throw Error("The file log directory could not be resolved.")
    DirCreate(this.Directory)
    baseSession := this.SessionId
    loop 100 {
      candidateSession := baseSession (A_Index = 1 ? "" : "-" A_Index)
      candidatePath := this.Directory "\synthetic-workspaces-" candidateSession ".jsonl"
      ; CREATE_NEW never overwrites a previous run. Sharing permits live readers.
      fileHandle := DllCall("CreateFileW", "Str", candidatePath, "UInt", 0x4, "UInt", 7, "Ptr", 0, "UInt", 1, "UInt", 0x80, "Ptr", 0, "Ptr")
      if (fileHandle != -1) {
        DllCall("CloseHandle", "Ptr", fileHandle)
        this.Path := candidatePath
        this.SessionId := candidateSession
        this._created := true
        return
      }
      errorCode := A_LastError
      if (errorCode != 80 && errorCode != 183)
        throw OSError(errorCode)
    }
    throw Error("Cannot create a unique file log.")
  }

  _appendBytes(buffer, offset) {
    fileHandle := DllCall("CreateFileW", "Str", this.Path, "UInt", 0x4, "UInt", 7, "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
    if (fileHandle = -1)
      throw OSError(A_LastError)
    try {
      written := 0
      succeeded := DllCall("WriteFile", "Ptr", fileHandle, "Ptr", buffer.Ptr + offset, "UInt", buffer.Size - offset, "UInt*", &written, "Ptr", 0)
      return Map("written", written, "error", succeeded ? 0 : A_LastError)
    } finally DllCall("CloseHandle", "Ptr", fileHandle)
  }

  _utcTimestamp() {
    systemTime := Buffer(16)
    DllCall("GetSystemTime", "Ptr", systemTime)
    return Format("{:04}-{:02}-{:02}T{:02}:{:02}:{:02}.{:03}Z", NumGet(systemTime, 0, "UShort"), NumGet(systemTime, 2, "UShort"),
      NumGet(systemTime, 6, "UShort"), NumGet(systemTime, 8, "UShort"), NumGet(systemTime, 10, "UShort"), NumGet(systemTime, 12, "UShort"), NumGet(systemTime, 14, "UShort"))
  }
}
