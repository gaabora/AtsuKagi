; Starts one ThumbnailCaptureHelper.exe in serve mode and keeps it while captures continue.
; Each Start sends one request and gets one reply. The helper stops after IdleMs without a request, on a timeout, on a protocol error, or at exit.
class WindowsSyntheticWorkspaceThumbnailCaptureWorker {
  static MaxPacketBytes := 12 + 262144
  static CaptureTimeoutMs := 1500
  static IdleMs := 10000

  __New(helperPath:="") {
    if (helperPath = "")
      helperPath := WindowsSyntheticWorkspaceThumbnailCaptureWorker.FindHelper(A_ScriptDir, A_IsCompiled)
    isLocalExe := RegExMatch(helperPath, 'i)^[A-Z]:\\[^"]+\.exe$')
    attributes := isLocalExe ? FileExist(helperPath) : ""
    this._helperPath := attributes != "" && !InStr(attributes, "D") ? helperPath : ""
    this._session := 0
    this._job := 0
    this._idleTimer := this._onIdle.Bind(this)
    this._onExitCallback := this._onExit.Bind(this)
    ; Number of helper processes started. Diagnostic and test use only.
    this.SessionStarts := 0
  }

  ; The helper of the plugin folder. A compiled Haribol first looks beside itself; an exe that was built in the repository has the helper only in the plugin folder.
  static FindHelper(directory, isCompiled) {
    pluginPath := directory "\plugins\SyntheticWorkspaces\Windows\ThumbnailCaptureHelper.exe"
    besidePath := directory "\ThumbnailCaptureHelper.exe"
    return isCompiled && (FileExist(besidePath) || !FileExist(pluginPath)) ? besidePath : pluginPath
  }

  Available() {
    return this._helperPath != ""
  }

  ; True while a request waits for its reply, also after Cancel.
  Busy() {
    return IsObject(this._job)
  }

  Start(windowHwnd, processId, onResult) {
    if (!this.Available() || Type(windowHwnd) != "Integer" || windowHwnd < 1 || Type(processId) != "Integer" || processId < 1 || processId > 0xFFFFFFFF || !HasMethod(onResult, "Call"))
      return false
    previousCritical := A_IsCritical
    Critical "On"
    try {
      if (IsObject(this._job))
        return false
      if (!IsObject(this._session) && !this._openSession())
        return false
      SetTimer(this._idleTimer, 0)
      session := this._session
      request := Buffer(16, 0)
      NumPut("UInt", 0x31514854, "UInt", processId, "UInt64", windowHwnd, request)
      written := 0
      if (!DllCall("WriteFile", "Ptr", session.requestHandle, "Ptr", request, "UInt", 16, "UInt*", &written, "Ptr", 0, "Int") || written != 16) {
        this._closeSession(session)
        return false
      }
      session.bytes := 0
      this._job := {callback: onResult, cancelled: false, deadline: this._now() + WindowsSyntheticWorkspaceThumbnailCaptureWorker.CaptureTimeoutMs}
      SetTimer(session.timer, 15)
      return true
    } catch {
      if (IsObject(this._session))
        this._closeSession(this._session)
      this._job := 0
      return false
    } finally Critical previousCritical
  }

  ; Drop the reply of the current request. The helper keeps running, so Busy stays true until the reply or the timeout.
  Cancel() {
    previousCritical := A_IsCritical
    Critical "On"
    try {
      if (IsObject(this._job)) {
        this._job.cancelled := true
        this._job.callback := 0
      }
    } finally Critical previousCritical
  }

  ; Stop the helper now. A pending reply is dropped.
  Shutdown() {
    previousCritical := A_IsCritical
    Critical "On"
    try {
      SetTimer(this._idleTimer, 0)
      if (IsObject(this._session))
        this._closeSession(this._session)
      this._job := 0
    } finally Critical previousCritical
  }

  _openSession() {
    session := {
      readHandle: 0, writeHandle: 0, nullHandle: 0, eventHandle: 0, processHandle: 0, requestHandle: 0, requestReadHandle: 0, processId: 0,
      overlapped: Buffer(3 * A_PtrSize + 8, 0), packet: Buffer(WindowsSyntheticWorkspaceThumbnailCaptureWorker.MaxPacketBytes + 1),
      bytes: 0, pending: false, closing: false
    }
    session.timer := this._poll.Bind(this, session)
    this._session := session
    if (!this._openPipe(session) || !this._openRequestPipe(session) || !this._startHelper(session, this._commandLine())) {
      this._closeSession(session)
      return false
    }
    this._closeHandle(session.writeHandle)
    session.writeHandle := 0
    this._closeHandle(session.nullHandle)
    session.nullHandle := 0
    this._closeHandle(session.requestReadHandle)
    session.requestReadHandle := 0
    this.SessionStarts += 1
    OnExit(this._onExitCallback)
    return true
  }

  _openPipe(session) {
    guid := Buffer(16, 0)
    guidText := Buffer(78, 0)
    if (DllCall("Ole32\CoCreateGuid", "Ptr", guid, "Int") != 0 || !DllCall("Ole32\StringFromGUID2", "Ptr", guid, "Ptr", guidText, "Int", 39, "Int"))
      return false
    pipeName := "\\.\pipe\Haribol.Thumbnail." StrGet(guidText, "UTF-16")
    ; Inbound, overlapped, first instance, byte mode, local clients only.
    session.readHandle := DllCall("CreateNamedPipeW", "Str", pipeName, "UInt", 0x40080001, "UInt", 8, "UInt", 1, "UInt", 0, "UInt", 65536, "UInt", 0, "Ptr", 0, "Ptr")
    if (session.readHandle = -1)
      return false
    session.eventHandle := DllCall("CreateEventW", "Ptr", 0, "Int", true, "Int", false, "Ptr", 0, "Ptr")
    if (!session.eventHandle)
      return false
    NumPut("Ptr", session.eventHandle, session.overlapped, 2 * A_PtrSize + 8)

    security := this._inheritableSecurity()
    ; Identification-only context. The connected writer must be local and ours.
    session.writeHandle := DllCall("CreateFileW", "Str", pipeName, "UInt", 0x40000000, "UInt", 0, "Ptr", security, "UInt", 3, "UInt", 0x00110080, "Ptr", 0, "Ptr")
    if (session.writeHandle = -1)
      return false
    if (!DllCall("ConnectNamedPipe", "Ptr", session.readHandle, "Ptr", session.overlapped, "Int")) {
      pipeError := A_LastError
      session.pending := pipeError = 997
      if (pipeError != 535)
        return false
    }

    clientPid := 0
    if (!DllCall("GetNamedPipeClientProcessId", "Ptr", session.readHandle, "UInt*", &clientPid, "Int") || clientPid != DllCall("GetCurrentProcessId", "UInt"))
      return false
    session.nullHandle := DllCall("CreateFileW", "Str", "NUL", "UInt", 0xC0000000, "UInt", 3, "Ptr", security, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
    return session.nullHandle != -1
  }

  ; Anonymous pipe for requests. Only the read side is inherited by the helper.
  _openRequestPipe(session) {
    readHandle := 0
    writeHandle := 0
    if (!DllCall("CreatePipe", "Ptr*", &readHandle, "Ptr*", &writeHandle, "Ptr", this._inheritableSecurity(), "UInt", 4096, "Int"))
      return false
    session.requestReadHandle := readHandle
    session.requestHandle := writeHandle
    return !!DllCall("SetHandleInformation", "Ptr", writeHandle, "UInt", 1, "UInt", 0, "Int")
  }

  _inheritableSecurity() {
    security := Buffer(3 * A_PtrSize, 0)
    NumPut("UInt", security.Size, security, 0)
    NumPut("Int", true, security, 2 * A_PtrSize)
    return security
  }

  _startHelper(session, commandLine) {
    attributeSize := 0
    DllCall("InitializeProcThreadAttributeList", "Ptr", 0, "UInt", 1, "UInt", 0, "UPtr*", &attributeSize, "Int")
    if (!attributeSize)
      return false
    attributes := Buffer(attributeSize, 0)
    if (!DllCall("InitializeProcThreadAttributeList", "Ptr", attributes, "UInt", 1, "UInt", 0, "UPtr*", &attributeSize, "Int"))
      return false
    try {
      handles := Buffer(3 * A_PtrSize, 0)
      NumPut("Ptr", session.requestReadHandle, "Ptr", session.writeHandle, "Ptr", session.nullHandle, handles)
      if (!DllCall("UpdateProcThreadAttribute", "Ptr", attributes, "UInt", 0, "UPtr", 0x20002, "Ptr", handles, "UPtr", handles.Size, "Ptr", 0, "Ptr", 0, "Int"))
        return false

      startupInfoSize := A_PtrSize = 8 ? 104 : 68
      startup := Buffer(startupInfoSize + A_PtrSize, 0)
      NumPut("UInt", startup.Size, startup)
      NumPut("UInt", 0x100, startup, A_PtrSize = 8 ? 60 : 44)
      NumPut("Ptr", session.requestReadHandle, "Ptr", session.writeHandle, "Ptr", session.nullHandle, startup, A_PtrSize = 8 ? 80 : 56)
      NumPut("Ptr", attributes.Ptr, startup, startupInfoSize)
      processInfo := Buffer(2 * A_PtrSize + 8, 0)
      writableCommand := Buffer(StrPut(commandLine, "UTF-16") * 2)
      StrPut(commandLine, writableCommand, "UTF-16")
      ; STARTUPINFOEX with only the request pipe, the reply pipe, and NUL inherited. No console.
      if (!DllCall("CreateProcessW", "Str", this._helperPath, "Ptr", writableCommand, "Ptr", 0, "Ptr", 0, "Int", true, "UInt", 0x08080000, "Ptr", 0, "Ptr", 0, "Ptr", startup, "Ptr", processInfo, "Int"))
        return false
      session.processHandle := NumGet(processInfo, "Ptr")
      session.processId := NumGet(processInfo, 2 * A_PtrSize, "UInt")
      this._closeHandle(NumGet(processInfo, A_PtrSize, "Ptr"))
      return true
    } finally DllCall("DeleteProcThreadAttributeList", "Ptr", attributes)
  }

  _commandLine() {
    return Format('"{}" --serve', this._helperPath)
  }

  _poll(session) {
    previousCritical := A_IsCritical
    Critical "On"
    try {
      if (session.closing) {
        this._drainClosingSession(session)
        return
      }
      if (this._session != session || !IsObject(this._job)) {
        SetTimer(session.timer, 0)
        return
      }
      job := this._job
      try {
        result := this._now() >= job.deadline ? -1 : this._readAvailable(session)
        if (result > 0)
          dataUri := this._getImage(session.packet, session.bytes)
      } catch
        result := -1
      if (result = 0)
        return
      SetTimer(session.timer, 0)
      this._job := 0
      if (result < 0) {
        dataUri := ""
        this._closeSession(session)
      } else
        SetTimer(this._idleTimer, -WindowsSyntheticWorkspaceThumbnailCaptureWorker.IdleMs)
      ; The callback only queues the result. Cancel cannot interleave with delivery.
      if (!job.cancelled && HasMethod(job.callback, "Call"))
        try job.callback.Call(dataUri)
    } finally Critical previousCritical
  }

  ; Returns 1 when one whole reply is in the packet, 0 when more bytes are due, and -1 on a protocol or pipe error.
  _readAvailable(session) {
    ; A single poll does a bounded number of read completions. Never wait here.
    loop 8 {
      if (session.bytes >= 12) {
        expected := this._replySize(session.packet)
        if (expected < 0 || session.bytes > expected)
          return -1
        if (session.bytes = expected)
          return 1
      }
      readReady := false
      if (!session.pending) {
        DllCall("ResetEvent", "Ptr", session.eventHandle, "Int")
        readSize := session.bytes >= 12 ? this._replySize(session.packet) - session.bytes : 12 - session.bytes
        readReady := DllCall("ReadFile", "Ptr", session.readHandle, "Ptr", session.packet.Ptr + session.bytes, "UInt", readSize, "Ptr", 0, "Ptr", session.overlapped, "Int")
        if (!readReady && A_LastError != 997)
          return -1
        session.pending := true
      }
      if (!readReady) {
        eventStatus := this._waitStatus(session.eventHandle)
        if (eventStatus != 0)
          return eventStatus = 258 ? 0 : -1
      }
      byteCount := 0
      complete := DllCall("GetOverlappedResult", "Ptr", session.readHandle, "Ptr", session.overlapped, "UInt*", &byteCount, "Int", false, "Int")
      if (!complete) {
        if (A_LastError = 996)
          return 0
        session.pending := false
        return -1
      }
      session.pending := false
      session.bytes += byteCount
      if (!byteCount)
        return -1
    }
    return 0
  }

  ; THM1 is a header and JPEG bytes. THX1 is a refusal header with no bytes. Anything else is a protocol error.
  _replySize(packet) {
    magic := NumGet(packet, "UInt")
    if (magic = 0x31584854)
      return 12
    if (magic != 0x314D4854)
      return -1
    byteCount := NumGet(packet, 8, "UInt")
    return byteCount < 4 || byteCount > WindowsSyntheticWorkspaceThumbnailCaptureWorker.MaxPacketBytes - 12 ? -1 : 12 + byteCount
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

  _onIdle() {
    if (!IsObject(this._job) && IsObject(this._session))
      this.Shutdown()
  }

  ; Close the request pipe, stop the owned helper, and release handles after Windows finishes the pending read.
  _closeSession(session) {
    if (this._session = session)
      this._session := 0
    if (!session.closing) {
      session.closing := true
      for name in ["requestHandle", "requestReadHandle", "writeHandle", "nullHandle"] {
        this._closeHandle(session.%name%)
        session.%name% := 0
      }
      if (session.pending)
        DllCall("CancelIoEx", "Ptr", session.readHandle, "Ptr", session.overlapped, "Int")
      if (session.processHandle && this._waitStatus(session.processHandle) = 258)
        DllCall("TerminateProcess", "Ptr", session.processHandle, "UInt", 1, "Int")
    }
    if (!this._drainClosingSession(session))
      SetTimer(session.timer, 15)
  }

  _drainClosingSession(session) {
    ; Keep the read buffer and OVERLAPPED alive until Windows signals completion.
    if ((session.pending && this._waitStatus(session.eventHandle) != 0) || (session.processHandle && this._waitStatus(session.processHandle) != 0))
      return false
    SetTimer(session.timer, 0)
    this._closeHandle(session.readHandle)
    this._closeHandle(session.eventHandle)
    this._closeHandle(session.processHandle)
    session.readHandle := session.eventHandle := session.processHandle := 0
    if (!IsObject(this._session))
      OnExit(this._onExitCallback, 0)
    return true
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
    this.Shutdown()
  }
}
