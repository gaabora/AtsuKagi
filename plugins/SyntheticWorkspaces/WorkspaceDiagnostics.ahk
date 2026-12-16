class SyntheticWorkspaceDiagnostics {
  static MAX_ENTRIES := 300
  static FIELDS := Map("requestId", true, "command", true, "transactionId", true, "operation", true, "action", true, "keyId", true,
    "runtimeRecordId", true, "sourceWorkspaceId", true, "destinationWorkspaceId", true, "actualWorkspaceId", true, "activeWorkspaceId", true,
    "sourceSlot", true, "destinationSlot", true, "slotId", true, "result", true, "reason", true, "errorCode", true, "reasonCode", true,
    "attempt", true, "windowCount", true, "count", true, "pendingCount", true, "success", true, "committed", true, "switchingEnabled", true,
    "excludedCount", true, "retainedCount", true, "zeroFrameCount", true,
    "requestedRevision", true, "currentRevision", true, "replayed", true, "appName", true, "windowClass", true, "property", true, "event", true, "expected", true, "actual", true, "where", true)

  __New(clock:=0) {
    this.Clock := clock
    this.OnChanged := 0
    this.OnRecord := 0
    this._entries := []
    this._sequence := 0
    this._dropped := 0
  }

  Now() {
    try {
      if (IsObject(this.Clock) && HasMethod(this.Clock, "Call")) {
        nowMs := this.Clock.Call()
        if (Type(nowMs) = "Integer" && nowMs >= 0)
          return nowMs
      }
    } catch Any {
      return -1
    }
    return -1
  }

  Write(stage, details:=0, startedAt:=-1, level:="debug") {
    try {
      if (Type(stage) != "String" || !RegExMatch(stage, "^[a-z][a-z0-9.-]{0,63}$"))
        return this._sequence
      nowMs := this.Now()
      safeDetails := Map()
      if (details is Map) {
        for fieldName, value in details {
          if (!SyntheticWorkspaceDiagnostics.FIELDS.Has(fieldName))
            continue
          if (Type(value) = "String")
            safeDetails[fieldName] := SyntheticWorkspaceDiagnostics.SafeText(value)
          else if (Type(value) = "Integer" || Type(value) = "Float")
            safeDetails[fieldName] := value
        }
      }
      elapsedMs := Type(startedAt) = "Integer" && startedAt >= 0 && nowMs >= startedAt ? nowMs - startedAt : -1
      this._sequence += 1
      this._entries.Push(Map("sequence", this._sequence, "timeMs", nowMs, "stage", stage, "level", level = "error" ? "error" : "debug", "elapsedMs", elapsedMs, "details", safeDetails))
      if (this._entries.Length > SyntheticWorkspaceDiagnostics.MAX_ENTRIES) {
        this._entries.RemoveAt(1)
        this._dropped += 1
      }
      if (IsObject(this.OnRecord)) {
        detached := this._entries[this._entries.Length].Clone()
        detached["details"] := safeDetails.Clone()
        try this.OnRecord.Call(detached)
        catch Any {
        }
      }
      if (IsObject(this.OnChanged))
        this.OnChanged.Call()
    } catch Any {
    }
    return this._sequence
  }

  GetSnapshot() {
    entries := []
    for entry in this._entries {
      detached := entry.Clone()
      detached["details"] := entry["details"].Clone()
      entries.Push(detached)
    }
    return Map("sequence", this._sequence, "nowMs", this.Now(), "entries", entries, "dropped", this._dropped)
  }

  static SafeText(value) {
    value := RegExReplace(SubStr(value, 1, 2048), "[\r\n\t]+", " ")
    pathPosition := RegExMatch(value, "i)(?:\b[A-Z]:[\\/]|\\\\)")
    if (pathPosition)
      value := SubStr(value, 1, pathPosition - 1) "<path removed>"
    value := RegExReplace(value, "i)\b(?:hwnd|pid|handle)\s*[=:]\s*(?:0x[0-9a-f]+|[0-9]+)", "<native-id>")
    value := RegExReplace(value, "i)\bahk_id\s+(?:0x[0-9a-f]+|[0-9]+)", "<native-id>")
    return SubStr(value, 1, 512)
  }
}
