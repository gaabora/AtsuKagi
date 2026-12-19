#Include ..\..\..\lib\jsongo.ahk

class WindowsSyntheticOverviewProcessPipe {
  static MaxBytes := 1048576
  static MaxQueued := 16
  ; Only the newest of these packets matters. A newer one takes the place of one that still waits.
  static NEWEST_ONLY := Map("state", true, "activity", true, "diagnostics", true, "report", true)
  ; A newer packet may pass only these. A command, a reply, an open or a hide keeps its place between the packets around it.
  static PASSABLE := Map("thumbnail", true, "ping", true, "pong", true, "alive", true)

  __New(pipeName, server, expectedPid:=0) {
    if (!RegExMatch(pipeName, "^HaribolOverview[0-9A-Fa-f-]{36}$"))
      throw ValueError("Invalid overview pipe name")
    this.Handle := 0
    this.Server := server
    this.ExpectedPid := expectedPid
    this.Connected := false
    this.Queue := []
    this.Path := "\\.\pipe\" pipeName
    if (server) {
      this.Handle := DllCall("CreateNamedPipeW", "Str", this.Path, "UInt", 0x80003, "UInt", 15, "UInt", 1, "UInt", 1048576, "UInt", 1048576, "UInt", 0, "Ptr", 0, "Ptr")
      if (this.Handle = -1) {
        this.Handle := 0
        throw Error("Cannot create overview pipe")
      }
      DllCall("ConnectNamedPipe", "Ptr", this.Handle, "Ptr", 0)
    } else {
      this.Handle := DllCall("CreateFileW", "Str", this.Path, "UInt", 0xC0000000, "UInt", 0, "Ptr", 0, "UInt", 3, "UInt", 0x00110000, "Ptr", 0, "Ptr")
      if (this.Handle = -1) {
        this.Handle := 0
        throw Error("Cannot connect overview pipe")
      }
      mode := 3
      if (!DllCall("SetNamedPipeHandleState", "Ptr", this.Handle, "UInt*", &mode, "Ptr", 0, "Ptr", 0)) {
        this.Close()
        throw Error("Cannot set overview pipe mode")
      }
    }
  }

  CheckPeer() {
    if (!this.Handle || !this.ExpectedPid)
      return false
    peerPid := 0
    functionName := this.Server ? "GetNamedPipeClientProcessId" : "GetNamedPipeServerProcessId"
    if (!DllCall(functionName, "Ptr", this.Handle, "UInt*", &peerPid)) {
      if (this.Connected) {
        this.Close()
        throw Error("Overview peer disconnected")
      }
      return false
    }
    if (peerPid != this.ExpectedPid) {
      this.Close()
      throw Error("Unexpected overview pipe peer")
    }
    this.Connected := true
    return true
  }

  Send(kind, payload) {
    if (!this.Handle || !RegExMatch(kind, "^[a-z-]{1,32}$") || !(payload is Map))
      return false
    if (this.Queue.Length >= WindowsSyntheticOverviewProcessPipe.MaxQueued && !this._findReplaceable(kind))
      return false
    packet := jsongo.Stringify(Map("version", 1, "kind", kind, "payload", payload))
    bytes := StrPut(packet, "UTF-8") - 1
    if (bytes < 1 || bytes > WindowsSyntheticOverviewProcessPipe.MaxBytes)
      return false
    packetBuffer := Buffer(bytes + 1)
    StrPut(packet, packetBuffer, "UTF-8")
    ; A timer must not write or change the queue between these lines.
    previousCritical := Critical("On")
    try {
      if (replaced := this._findReplaceable(kind))
        this.Queue.RemoveAt(replaced)
      this.Queue.Push({Kind: kind, Data: packetBuffer, Bytes: bytes})
    } finally Critical(previousCritical)
    return true
  }

  ; The waiting packet that a new packet of this kind makes useless, or 0. A packet before a command, a reply, an open or a hide keeps its place.
  _findReplaceable(kind) {
    if (!WindowsSyntheticOverviewProcessPipe.NEWEST_ONLY.Has(kind))
      return 0
    idx := this.Queue.Length
    while (idx >= 1) {
      waitingKind := this.Queue[idx].Kind
      if (waitingKind = kind)
        return idx
      if (!WindowsSyntheticOverviewProcessPipe.NEWEST_ONLY.Has(waitingKind) && !WindowsSyntheticOverviewProcessPipe.PASSABLE.Has(waitingKind))
        return 0
      idx -= 1
    }
    return 0
  }

  Poll() {
    packets := []
    if (!this.CheckPeer())
      return packets
    ; Message mode and NOWAIT prevent either side from waiting for the other process.
    previousCritical := Critical("On")
    try this._writeQueued()
    finally Critical(previousCritical)
    return this._readPackets(packets)
  }

  _writeQueued() {
    loop 4 {
      if (!this.Queue.Length)
        break
      packet := this.Queue[1]
      written := 0
      if (!DllCall("WriteFile", "Ptr", this.Handle, "Ptr", packet.Data, "UInt", packet.Bytes, "UInt*", &written, "Ptr", 0)) {
        this.Close()
        throw Error("Overview pipe write failed")
      }
      if (!written)
        break
      if (written != packet.Bytes) {
        this.Close()
        throw Error("Partial overview packet")
      }
      this.Queue.RemoveAt(1)
    }
  }

  _readPackets(packets) {
    loop 4 {
      available := 0, messageBytes := 0
      if (!DllCall("PeekNamedPipe", "Ptr", this.Handle, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt*", &available, "UInt*", &messageBytes)) {
        this.Close()
        throw Error("Overview pipe disconnected")
      }
      if (!available)
        break
      if (messageBytes < 1 || messageBytes > WindowsSyntheticOverviewProcessPipe.MaxBytes) {
        this.Close()
        throw Error("Invalid overview packet size")
      }
      packetBuffer := Buffer(messageBytes)
      readBytes := 0
      if (!DllCall("ReadFile", "Ptr", this.Handle, "Ptr", packetBuffer, "UInt", messageBytes, "UInt*", &readBytes, "Ptr", 0) || readBytes != messageBytes)
        throw Error("Incomplete overview packet")
      previousSilent := jsongo.silent_error
      try {
        jsongo.silent_error := false
        packet := jsongo.Parse(StrGet(packetBuffer, messageBytes, "UTF-8"))
      } finally jsongo.silent_error := previousSilent
      if (!(packet is Map) || packet.Count != 3 || packet.Get("version", 0) !== 1 || !RegExMatch(packet.Get("kind", ""), "^[a-z-]{1,32}$") || !(packet.Get("payload", 0) is Map))
        throw Error("Invalid overview packet")
      packets.Push(packet)
    }
    return packets
  }

  Close() {
    if (this.Handle)
      DllCall("CloseHandle", "Ptr", this.Handle)
    this.Handle := 0
    this.Connected := false
    this.Queue := []
  }

  __Delete() => this.Close()
}
