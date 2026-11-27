#Include ../lib/jsongo.ahk

class WindowsDeviceInputBindingStore {
  __New(path) {
    this.path := path
  }

  Load() {
    if (!FileExist(this.path))
      return Map("schemaVersion", 1, "target", Map(), "bindings", Map())
    return jsongo.Parse(FileRead(this.path, "UTF-8"))
  }

  Save(target, bindings) {
    text := jsongo.Stringify(Map("schemaVersion", 1, "target", target, "bindings", bindings), , 2)
    pendingPath := this.path ".pending"
    pendingFile := FileOpen(pendingPath, "w", "UTF-8-RAW")
    if (!pendingFile)
      throw Error("Cannot write device bindings: " pendingPath)
    try pendingFile.Write(text)
    finally pendingFile.Close()
    ; Keep the old file if writing or replacement fails. Keep failed pending data for diagnosis.
    if (!DllCall("Kernel32\MoveFileExW", "WStr", pendingPath, "WStr", this.path, "UInt", 0x9, "Int"))
      throw OSError(A_LastError, "MoveFileExW", this.path)
  }
}
