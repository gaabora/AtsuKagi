class WindowsSyntheticWorkspaceThumbnailCaptureWorker {
  static MaxPacketBytes := 12 + 262144
  static CaptureTimeoutMs := 1500

  __New(helperPath:="") {
    if (helperPath = "")
      helperPath := A_ScriptDir (A_IsCompiled ? "" : "\plugins\SyntheticWorkspaces\Windows") "\ThumbnailCaptureHelper.exe"
    isLocalExe := RegExMatch(helperPath, 'i)^[A-Z]:\\[^"]+\.exe$')
    attributes := isLocalExe ? FileExist(helperPath) : ""
    this._helperPath := attributes != "" && !InStr(attributes, "D") ? helperPath : ""
    this._lease := 0
  }

  Available() {
    return this._helperPath != ""
  }

  Busy() {
    return IsObject(this._lease)
  }

  Start(windowHwnd, processId, onResult) {
    if (!this.Available() || Type(windowHwnd) != "Integer" || windowHwnd < 1 || Type(processId) != "Integer" || processId < 1 || processId > 0xFFFFFFFF || !HasMethod(onResult, "Call"))
      return false
    previousCritical := A_IsCritical
    Critical "On"
    try {
      if (this._lease)
        return false
      lease := {
        readHandle: 0, writeHandle: 0, nullHandle: 0, eventHandle: 0, processHandle: 0,
        overlapped: Buffer(3 * A_PtrSize + 8, 0), packet: Buffer(WindowsSyntheticWorkspaceThumbnailCaptureWorker.MaxPacketBytes + 1),
        bytes: 0, pending: false, eof: false, cancelling: false, callback: onResult, timer: this._poll.Bind(this), onExit: this._onExit.Bind(this),
        deadline: this._now() + WindowsSyntheticWorkspaceThumbnailCaptureWorker.CaptureTimeoutMs
      }
      this._lease := lease
      if (!this._openPipe(lease) || !this._startHelper(lease, this._commandLine(windowHwnd, processId))) {
        this._cancelLease(lease)
        return false
      }
      this._closeHandle(lease.writeHandle)
      lease.writeHandle := 0
      this._closeHandle(lease.nullHandle)
      lease.nullHandle := 0
      OnExit(lease.onExit)
      SetTimer(lease.timer, 15)
      return true
    } catch {
      if (IsSet(lease))
        this._cancelLease(lease)
      return false
    } finally Critical previousCritical
  }

  Cancel() {
    previousCritical := A_IsCritical
    Critical "On"
    try {
      if (this._lease)
        this._cancelLease(this._lease)
    } finally Critical previousCritical
  }

  _openPipe(lease) {
    guid := Buffer(16, 0)
    guidText := Buffer(78, 0)
    if (DllCall("Ole32\CoCreateGuid", "Ptr", guid, "Int") != 0 || !DllCall("Ole32\StringFromGUID2", "Ptr", guid, "Ptr", guidText, "Int", 39, "Int"))
      return false
    pipeName := "\\.\pipe\Haribol.Thumbnail." StrGet(guidText, "UTF-16")
    ; Inbound, overlapped, first instance, byte mode, local clients only.
    lease.readHandle := DllCall("CreateNamedPipeW", "Str", pipeName, "UInt", 0x40080001, "UInt", 8, "UInt", 1, "UInt", 0, "UInt", 65536, "UInt", 0, "Ptr", 0, "Ptr")
    if (lease.readHandle = -1)
      return false
    lease.eventHandle := DllCall("CreateEventW", "Ptr", 0, "Int", true, "Int", false, "Ptr", 0, "Ptr")
    if (!lease.eventHandle)
      return false
    NumPut("Ptr", lease.eventHandle, lease.overlapped, 2 * A_PtrSize + 8)

    security := Buffer(3 * A_PtrSize, 0)
    NumPut("UInt", security.Size, security, 0)
    NumPut("Int", true, security, 2 * A_PtrSize)
    ; Identification-only context. The connected writer must be local and ours.
    lease.writeHandle := DllCall("CreateFileW", "Str", pipeName, "UInt", 0x40000000, "UInt", 0, "Ptr", security, "UInt", 3, "UInt", 0x00110080, "Ptr", 0, "Ptr")
    if (lease.writeHandle = -1)
      return false
    if (!DllCall("ConnectNamedPipe", "Ptr", lease.readHandle, "Ptr", lease.overlapped, "Int")) {
      pipeError := A_LastError
      lease.pending := pipeError = 997
      if (pipeError != 535)
        return false
    }

    clientPid := 0
    if (!DllCall("GetNamedPipeClientProcessId", "Ptr", lease.readHandle, "UInt*", &clientPid, "Int") || clientPid != DllCall("GetCurrentProcessId", "UInt"))
      return false
    lease.nullHandle := DllCall("CreateFileW", "Str", "NUL", "UInt", 0xC0000000, "UInt", 3, "Ptr", security, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
    return lease.nullHandle != -1
  }

  _startHelper(lease, commandLine) {
    attributeSize := 0
    DllCall("InitializeProcThreadAttributeList", "Ptr", 0, "UInt", 1, "UInt", 0, "UPtr*", &attributeSize, "Int")
    if (!attributeSize)
      return false
    attributes := Buffer(attributeSize, 0)
    if (!DllCall("InitializeProcThreadAttributeList", "Ptr", attributes, "UInt", 1, "UInt", 0, "UPtr*", &attributeSize, "Int"))
      return false
    try {
      handles := Buffer(2 * A_PtrSize, 0)
      NumPut("Ptr", lease.writeHandle, "Ptr", lease.nullHandle, handles)
      if (!DllCall("UpdateProcThreadAttribute", "Ptr", attributes, "UInt", 0, "UPtr", 0x20002, "Ptr", handles, "UPtr", handles.Size, "Ptr", 0, "Ptr", 0, "Int"))
        return false

      startupInfoSize := A_PtrSize = 8 ? 104 : 68
      startup := Buffer(startupInfoSize + A_PtrSize, 0)
      NumPut("UInt", startup.Size, startup)
      NumPut("UInt", 0x100, startup, A_PtrSize = 8 ? 60 : 44)
      NumPut("Ptr", lease.nullHandle, "Ptr", lease.writeHandle, "Ptr", lease.nullHandle, startup, A_PtrSize = 8 ? 80 : 56)
      NumPut("Ptr", attributes.Ptr, startup, startupInfoSize)
      processInfo := Buffer(2 * A_PtrSize + 8, 0)
      writableCommand := Buffer(StrPut(commandLine, "UTF-16") * 2)
      StrPut(commandLine, writableCommand, "UTF-16")
      ; STARTUPINFOEX with only stdout and NUL inherited. No console.
      if (!DllCall("CreateProcessW", "Str", this._helperPath, "Ptr", writableCommand, "Ptr", 0, "Ptr", 0, "Int", true, "UInt", 0x08080000, "Ptr", 0, "Ptr", 0, "Ptr", startup, "Ptr", processInfo, "Int"))
        return false
      lease.processHandle := NumGet(processInfo, "Ptr")
      this._closeHandle(NumGet(processInfo, A_PtrSize, "Ptr"))
      return true
    } finally DllCall("DeleteProcThreadAttributeList", "Ptr", attributes)
  }

  _commandLine(windowHwnd, processId) {
    return Format('"{}" {:d} {:d}', this._helperPath, windowHwnd, processId)
  }

  _poll() {
    previousCritical := A_IsCritical
    Critical "On"
    try {
      lease := this._lease
      if (!lease)
        return
      if (lease.cancelling) {
        this._drainCancelledLease(lease)
        return
      }
      try {
        result := this._now() >= lease.deadline ? -1 : this._readAvailable(lease)
        if (result > 0) {
          processStatus := this._waitStatus(lease.processHandle)
          if (processStatus = 0) {
            exitCode := 0
            exited := DllCall("GetExitCodeProcess", "Ptr", lease.processHandle, "UInt*", &exitCode, "Int")
            callback := lease.callback
            dataUri := exited && exitCode = 0 ? this._getImage(lease.packet, lease.bytes) : ""
            this._release(lease)
          } else if (processStatus != 258)
            result := -1
        }
        if (result < 0) {
          callback := lease.callback
          dataUri := ""
          this._cancelLease(lease)
        }
      } catch {
        callback := lease.callback
        dataUri := ""
        this._cancelLease(lease)
      }
      ; The callback only queues the result. Cancel cannot interleave with delivery.
      if (IsSet(callback))
        try callback.Call(dataUri)
    } finally Critical previousCritical
  }

  _readAvailable(lease) {
    if (lease.eof)
      return 1
    ; A single poll does a bounded number of read completions. Never wait here.
    loop 8 {
      readReady := false
      if (!lease.pending) {
        DllCall("ResetEvent", "Ptr", lease.eventHandle, "Int")
        readReady := DllCall("ReadFile", "Ptr", lease.readHandle, "Ptr", lease.packet.Ptr + lease.bytes, "UInt", lease.packet.Size - lease.bytes, "Ptr", 0, "Ptr", lease.overlapped, "Int")
        if (!readReady && A_LastError != 997)
          return this._readError(lease, A_LastError)
        lease.pending := true
      }
      if (!readReady) {
        eventStatus := this._waitStatus(lease.eventHandle)
        if (eventStatus != 0)
          return eventStatus = 258 ? 0 : -1
      }
      byteCount := 0
      complete := DllCall("GetOverlappedResult", "Ptr", lease.readHandle, "Ptr", lease.overlapped, "UInt*", &byteCount, "Int", false, "Int")
      if (!complete) {
        readError := A_LastError
        if (readError = 996)
          return 0
        lease.pending := false
        return this._readError(lease, readError)
      }
      lease.pending := false
      lease.bytes += byteCount
      if (!byteCount || lease.bytes > WindowsSyntheticWorkspaceThumbnailCaptureWorker.MaxPacketBytes)
        return -1
    }
    return 0
  }

  _readError(lease, errorCode) {
    if (errorCode != 109)
      return -1
    lease.eof := true
    return 1
  }

  _getImage(packet, packetSize) {
    if (packetSize < 16 || packetSize > packet.Size || packetSize > WindowsSyntheticWorkspaceThumbnailCaptureWorker.MaxPacketBytes || NumGet(packet, "UInt") != 0x314D4854)
      return ""
    width := NumGet(packet, 4, "UShort")
    height := NumGet(packet, 6, "UShort")
    if (!width || width > 1280 || !height || height > 720 || NumGet(packet, 8, "UInt") != packetSize - 12 || !this._matchesJpeg(packet, packetSize, width, height))
      return ""
    characterCount := 0
    if (!DllCall("Crypt32\CryptBinaryToStringW", "Ptr", packet.Ptr + 12, "UInt", packetSize - 12, "UInt", 0x40000001, "Ptr", 0, "UInt*", &characterCount, "Int"))
      return ""
    encoded := Buffer(2 * characterCount, 0)
    if (!DllCall("Crypt32\CryptBinaryToStringW", "Ptr", packet.Ptr + 12, "UInt", packetSize - 12, "UInt", 0x40000001, "Ptr", encoded, "UInt*", &characterCount, "Int"))
      return ""
    return "data:image/jpeg;base64," StrGet(encoded, "UTF-16")
  }

  _matchesJpeg(packet, packetSize, width, height) {
    ; The SOF dimensions must match THM1. This also bounds the decoder's allocation.
    if (NumGet(packet, 12, "UShort") != 0xD8FF || NumGet(packet, packetSize - 2, "UShort") != 0xD9FF)
      return false
    offset := 14
    foundFrame := false
    while (offset + 3 < packetSize) {
      if (NumGet(packet, offset++, "UChar") != 0xFF)
        return false
      while (offset < packetSize && NumGet(packet, offset, "UChar") = 0xFF)
        offset += 1
      if (offset + 2 >= packetSize)
        return false
      marker := NumGet(packet, offset++, "UChar")
      segmentSize := 256 * NumGet(packet, offset, "UChar") + NumGet(packet, offset + 1, "UChar")
      if (segmentSize < 2 || offset + segmentSize > packetSize - 2)
        return false
      if (marker = 0xDA)
        return foundFrame && offset + segmentSize < packetSize - 2
      if (marker = 0xC0 || marker = 0xC1 || marker = 0xC2) {
        if (foundFrame || segmentSize < 11)
          return false
        components := NumGet(packet, offset + 7, "UChar")
        if (NumGet(packet, offset + 2, "UChar") != 8 || (components != 1 && components != 3) || segmentSize != 8 + 3 * components)
          return false
        jpegHeight := 256 * NumGet(packet, offset + 3, "UChar") + NumGet(packet, offset + 4, "UChar")
        jpegWidth := 256 * NumGet(packet, offset + 5, "UChar") + NumGet(packet, offset + 6, "UChar")
        if (jpegWidth != width || jpegHeight != height)
          return false
        foundFrame := true
      } else if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xCC)
        return false
      offset += segmentSize
    }
    return false
  }

  _cancelLease(lease) {
    if (!lease.cancelling) {
      lease.cancelling := true
      lease.callback := 0
      this._closeHandle(lease.writeHandle)
      lease.writeHandle := 0
      this._closeHandle(lease.nullHandle)
      lease.nullHandle := 0
      if (lease.pending)
        DllCall("CancelIoEx", "Ptr", lease.readHandle, "Ptr", lease.overlapped, "Int")
      if (lease.processHandle && this._waitStatus(lease.processHandle) = 258)
        DllCall("TerminateProcess", "Ptr", lease.processHandle, "UInt", 1, "Int")
    }
    if (!this._drainCancelledLease(lease))
      SetTimer(lease.timer, 15)
  }

  _drainCancelledLease(lease) {
    ; Keep the read buffer and OVERLAPPED alive until Windows signals completion.
    if ((lease.pending && this._waitStatus(lease.eventHandle) != 0) || (lease.processHandle && this._waitStatus(lease.processHandle) != 0))
      return false
    this._release(lease)
    return true
  }

  _release(lease) {
    SetTimer(lease.timer, 0)
    OnExit(lease.onExit, 0)
    this._closeHandle(lease.readHandle)
    this._closeHandle(lease.eventHandle)
    this._closeHandle(lease.processHandle)
    this._lease := 0
  }

  _closeHandle(handle) {
    if (handle && handle != -1)
      DllCall("CloseHandle", "Ptr", handle, "Int")
  }

  _waitStatus(handle) {
    return DllCall("WaitForSingleObject", "Ptr", handle, "UInt", 0, "UInt")
  }

  _now() {
    return DllCall("GetTickCount64", "UInt64")
  }

  _onExit(*) {
    this.Cancel()
  }
}
