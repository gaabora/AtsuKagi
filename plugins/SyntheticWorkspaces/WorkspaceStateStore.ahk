#Requires AutoHotkey v2.0
#Include WorkspaceStateSchema.ahk
#Include ..\..\lib\jsongo.ahk

class SyntheticWorkspaceStateStore {
  __New(backend, codec:=0) {
    this._backend := backend
    this._codec := IsObject(codec) ? codec : SyntheticWorkspaceStateJsonCodec()
    this._current := SyntheticWorkspaceStateSchema.CreateDefault()
    this._pending := 0
    this._pendingCapture := 0
    this._saveCallback := ObjBindMethod(this, "_savePending")
    this._closed := false
    this._saving := false
    this.HasLoaded := false
    this.WriteBlocked := true
    this.LastError := ""
  }

  Current {
    get => SyntheticWorkspaceStateSchema.Validate(this._current)
  }

  HasPendingSave {
    get => IsObject(this._pending) || IsObject(this._pendingCapture)
  }

  Load() {
    try {
      this._requireOpen()
      this._cancelPending()
      sourceText := this._backend.ReadText()
      candidate := Type(sourceText) = "Integer" && sourceText = 0 ? SyntheticWorkspaceStateSchema.CreateDefault() : this._codec.Parse(sourceText)
      validated := SyntheticWorkspaceStateSchema.Validate(candidate)
      this._current := validated
      this.HasLoaded := true
      this.WriteBlocked := false
      this.LastError := ""
      return true
    } catch Error as caughtError {
      this.WriteBlocked := true
      this.LastError := caughtError.Message
      return false
    }
  }

  SaveNow(candidate, preservePendingOnFailure:=false) {
    if (this._saving)
      return false
    priorPending := this._pending
    priorCapture := this._pendingCapture
    this._saving := true
    try {
      this._requireOpen()
      this._cancelPending()
      this._requireWritable()
      validated := SyntheticWorkspaceStateSchema.Validate(candidate)
      outputText := this._codec.Stringify(validated)
      this._backend.WriteAtomic(outputText)
      this._current := validated
      this.LastError := ""
      return true
    } catch Error as caughtError {
      if (preservePendingOnFailure && (IsObject(priorPending) || IsObject(priorCapture)) && !this._closed) {
        this._pending := priorPending
        this._pendingCapture := priorCapture
        try this._backend.Schedule(this._saveCallback, 250)
      }
      this.LastError := caughtError.Message
      return false
    } finally this._saving := false
  }

  ScheduleSave(candidate, delayMs:=250) {
    if (this._saving)
      return false
    try {
      this._requireOpen()
      this._requireWritable()
      if (Type(delayMs) != "Integer" || delayMs < 1)
        throw ValueError("The workspace save delay must be a positive integer.")
      validated := SyntheticWorkspaceStateSchema.Validate(candidate)
      this._backend.CancelScheduled()
      this._pendingCapture := 0
      this._pending := validated
      this._backend.Schedule(this._saveCallback, delayMs)
      return true
    } catch Error as caughtError {
      this.LastError := caughtError.Message
      return false
    }
  }

  ScheduleCapture(callback, delayMs:=250) {
    if (this._saving)
      return false
    try {
      this._requireOpen()
      this._requireWritable()
      if (!IsObject(callback) || !HasMethod(callback, "Call") || Type(delayMs) != "Integer" || delayMs < 1)
        throw ValueError("The deferred workspace capture requires a callback and a positive delay.")
      this._backend.CancelScheduled()
      this._pending := 0
      this._pendingCapture := callback
      this._backend.Schedule(this._saveCallback, delayMs)
      return true
    } catch Error as caughtError {
      this.LastError := caughtError.Message
      return false
    }
  }

  Flush() {
    if (IsObject(this._pendingCapture)) {
      try {
        candidate := this._pendingCapture.Call()
        if (!IsObject(candidate)) {
          this._backend.Schedule(this._saveCallback, 250)
          return false
        }
        return this.SaveNow(candidate)
      } catch Error as caughtError {
        this._cancelPending()
        this.LastError := caughtError.Message
        return false
      }
    }
    if (this.HasPendingSave)
      return this.SaveNow(this._pending)
    return !this._closed
  }

  Reopen() {
    if (!this._closed)
      return true
    try {
      if (HasMethod(this._backend, "Reopen"))
        this._backend.Reopen()
      this._pending := 0
      this._pendingCapture := 0
      this._closed := false
      return true
    } catch Error as caughtError {
      this.LastError := caughtError.Message
      return false
    }
  }

  Close() {
    if (this._closed)
      return true
    this._closed := true
    try {
      this._cancelPending()
      this._backend.Close()
      return true
    } catch Error as caughtError {
      this.LastError := caughtError.Message
      return false
    }
  }

  _savePending() {
    if (!this._closed && !this._saving && this.HasPendingSave)
      this.Flush()
  }

  _cancelPending() {
    this._backend.CancelScheduled()
    this._pending := 0
    this._pendingCapture := 0
  }

  _requireOpen() {
    if (this._closed)
      throw Error("The workspace state store is closed.")
  }

  _requireWritable() {
    if (!this.HasLoaded || this.WriteBlocked)
      throw Error("Workspace state is not writable. Correct the state file and load it again.")
  }
}

class SyntheticWorkspaceStateJsonCodec {
  Parse(sourceText) {
    previousSilent := jsongo.silent_error
    try {
      jsongo.silent_error := false
      return jsongo.Parse(sourceText)
    } finally {
      jsongo.silent_error := previousSilent
    }
  }

  Stringify(candidate) {
    previousSilent := jsongo.silent_error
    try {
      jsongo.silent_error := false
      return jsongo.Stringify(candidate, , 2)
    } finally {
      jsongo.silent_error := previousSilent
    }
  }
}
