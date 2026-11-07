class WindowsMetricsCommand {
  __New(path, args) {
    this._reader := 0
    this._process := 0
    this._output := Buffer(1048576)
    this._length := 0
    this._startedAt := DllCall("GetTickCount64", "UInt64")
    writer := 0
    nullHandle := 0
    security := Buffer(A_PtrSize = 8 ? 24 : 12, 0)
    NumPut("UInt", security.Size, security)
    NumPut("Int", true, security, 2 * A_PtrSize)
    try {
      reader := 0
      if !DllCall("CreatePipe", "Ptr*", &reader, "Ptr*", &writer, "Ptr", security, "UInt", 0)
        throw OSError()
      this._reader := reader
      if !DllCall("SetHandleInformation", "Ptr", reader, "UInt", 1, "UInt", 0)
        throw OSError()
      nullHandle := DllCall("CreateFileW", "WStr", "NUL", "UInt", 0xC0000000, "UInt", 3, "Ptr", security, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
      if (nullHandle = -1)
        throw OSError()

      startup := Buffer(A_PtrSize = 8 ? 104 : 68, 0)
      NumPut("UInt", startup.Size, startup)
      NumPut("UInt", 0x100, startup, A_PtrSize = 8 ? 60 : 44) ; STARTF_USESTDHANDLES
      NumPut("Ptr", nullHandle, "Ptr", writer, "Ptr", nullHandle, startup, startup.Size - 3 * A_PtrSize)
      info := Buffer(2 * A_PtrSize + 8, 0)
      command := '"' path '" ' args
      commandLine := Buffer(StrPut(command, "UTF-16") * 2)
      StrPut(command, commandLine, "UTF-16")
      if !DllCall("CreateProcessW", "WStr", path, "Ptr", commandLine, "Ptr", 0, "Ptr", 0, "Int", true, "UInt", 0x08000000, "Ptr", 0, "Ptr", 0, "Ptr", startup, "Ptr", info)
        throw OSError()
      this._process := NumGet(info, 0, "Ptr")
      DllCall("CloseHandle", "Ptr", NumGet(info, A_PtrSize, "Ptr"))
    } catch Error as failure {
      this.Close()
      throw failure
    } finally {
      if writer
        DllCall("CloseHandle", "Ptr", writer)
      if (nullHandle && nullHandle != -1)
        DllCall("CloseHandle", "Ptr", nullHandle)
    }
  }

  Poll() {
    state := DllCall("WaitForSingleObject", "Ptr", this._process, "UInt", 0, "UInt")
    if (state = 0xFFFFFFFF)
      throw OSError()
    if (state != 0 && DllCall("GetTickCount64", "UInt64") - this._startedAt > 15000)
      throw Error("smartctl timed out")

    available := 0
    if !DllCall("PeekNamedPipe", "Ptr", this._reader, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt*", &available, "Ptr", 0) && A_LastError != 109
      throw OSError()
    if available {
      if (this._length + available > this._output.Size)
        throw Error("smartctl output is too large")
      received := 0
      if !DllCall("ReadFile", "Ptr", this._reader, "Ptr", this._output.Ptr + this._length, "UInt", available, "UInt*", &received, "Ptr", 0)
        throw OSError()
      this._length += received
    }
    if (state != 0)
      return false

    exitCode := 0
    if !DllCall("GetExitCodeProcess", "Ptr", this._process, "UInt*", &exitCode)
      throw OSError()
    return {exitCode: exitCode, output: this._length ? StrGet(this._output, this._length, "UTF-8") : ""}
  }

  Close() {
    if this._process {
      if (DllCall("WaitForSingleObject", "Ptr", this._process, "UInt", 0, "UInt") = 258)
        DllCall("TerminateProcess", "Ptr", this._process, "UInt", 1)
      DllCall("CloseHandle", "Ptr", this._process)
      this._process := 0
    }
    if this._reader {
      DllCall("CloseHandle", "Ptr", this._reader)
      this._reader := 0
    }
  }
}
