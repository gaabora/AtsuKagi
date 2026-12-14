class WindowsSyntheticWorkspaceInputBackend {
  static WM_WTSSESSION_CHANGE := 0x02B1
  static WTS_SESSION_LOCK := 7
  static WTS_SESSION_UNLOCK := 8
  static NOTIFY_FOR_THIS_SESSION := 0
  static KEY_NAMES := Map("capslock", "sc03A", "w", "sc011", "a", "sc01E", "s", "sc01F", "d", "sc020", "space", "sc039", "lalt", "LAlt", "ralt", "RAlt", "lctrl", "LCtrl", "rctrl", "RCtrl", "lshift", "LShift", "rshift", "RShift", "lwin", "LWin", "rwin", "RWin")
  static SUPPRESSED_KEYS := ["capslock", "w", "a", "s", "d", "space", "lalt", "ralt", "lctrl", "rctrl"]
  static ALTERNATE_OBSERVED_KEYS := Map("w", true, "a", true, "s", true, "d", true, "lalt", true, "ralt", true, "lctrl", true, "rctrl", true, "lshift", true, "rshift", true, "lwin", true, "rwin", true)
  static KEY_IDS_BY_SCAN := Map(0x03A, "capslock", 0x011, "w", 0x01E, "a", 0x01F, "s", 0x020, "d", 0x039, "space", 0x038, "lalt", 0x138, "ralt", 0x01D, "lctrl", 0x11D, "rctrl", 0x02A, "lshift", 0x036, "rshift", 0x15B, "lwin", 0x15C, "rwin")

  __New(router, blockedCallback:=0) {
    for methodName in ["ShouldConsume", "HandleKey", "ObservePassThrough", "RepairPhysicalState", "Tick", "Cancel", "HasReleaseGuards", "IsSessionActive", "GetHeldSnapshot"] {
      if (!IsObject(router) || !HasMethod(router, methodName))
        throw TypeError("Input router is missing a required method", -1, methodName)
    }
    this.Router := router
    this._keyNames := WindowsSyntheticWorkspaceInputBackend.KEY_NAMES.Clone()
    this._keyIdsByScan := WindowsSyntheticWorkspaceInputBackend.KEY_IDS_BY_SCAN.Clone()
    this._additionalKeyIds := []
    this._registeredKeyIds := Map()
    this._blockedCallback := blockedCallback
    this._acceptingInput := false
    this._isStarted := false
    this._stopPending := false
    this._sessionLocked := false
    this._lastBlocked := false
    this._hotkeyRegistrations := []
    this._pendingNativeDowns := Map()
    this._missingSinceByKey := Map()
    this._inputObserver := 0
    this._observedKeys := Map()
    this._sessionNotificationRegistered := false
    this._sessionMessageRegistered := false
    this._timerCallback := this._onTimer.Bind(this)
    this._sessionCallback := this._onSessionChange.Bind(this)
    this._observerDownCallback := this._onObservedKeyDown.Bind(this)
    this._observerUpCallback := this._onObservedKeyUp.Bind(this)
    this.LastCallbackError := ""
    this.OnStopped := 0
    this.OnGuardsDrained := 0
    this._hadReleaseGuards := false
  }

  Start() {
    if (this._acceptingInput)
      return false
    this._acceptingInput := true
    this._stopPending := false
    this._lastBlocked := false
    this.LastCallbackError := ""
    if (this._isStarted) {
      this._seedExistingPhysicalKeys(this.GetPhysicalSnapshot())
      this._syncObserver()
      return true
    }
    try {
      this._registerHotkeys()
      OnMessage(WindowsSyntheticWorkspaceInputBackend.WM_WTSSESSION_CHANGE, this._sessionCallback)
      this._sessionMessageRegistered := true
      if (!DllCall("Wtsapi32\WTSRegisterSessionNotification", "Ptr", A_ScriptHwnd, "UInt", WindowsSyntheticWorkspaceInputBackend.NOTIFY_FOR_THIS_SESSION))
        throw OSError(A_LastError, "WTSRegisterSessionNotification")
      this._sessionNotificationRegistered := true
      this._seedExistingPhysicalKeys(this.GetPhysicalSnapshot())
      this._isStarted := true
      this._syncObserver()
      SetTimer(this._timerCallback, 25)
      return true
    } catch Error as startError {
      this._acceptingInput := false
      this._cleanup()
      throw startError
    }
  }

  Stop() {
    if (!this._isStarted && !this._acceptingInput)
      return false
    this._acceptingInput := false
    this.Router.Cancel("backend-stop")
    this._stopObserver()
    this._stopPending := this.HasReleaseGuards()
    if (!this._stopPending)
      this._finishStop()
    return true
  }

  Close() {
    hadResources := this._isStarted || this._acceptingInput || this._hotkeyRegistrations.Length
    this._acceptingInput := false
    try this.Router.Cancel("backend-close")
    this._cleanup()
    return !!hadResources
  }

  IsRunning() {
    return this._acceptingInput
  }

  HasReleaseGuards() {
    return this._pendingNativeDowns.Count > 0 || this.Router.HasReleaseGuards()
  }

  GetPendingNativeKeys() {
    return this._pendingNativeDowns.Clone()
  }

  GetPhysicalSnapshot() {
    snapshot := Map()
    for keyId, physicalName in this._keyNames
      snapshot[keyId] := !!GetKeyState(physicalName, "P")
    return snapshot
  }

  ConfigureContextKeys(keyIds) {
    for keyId in keyIds {
      if (this._keyNames.Has(keyId))
        continue
      physicalName := this._resolveContextKey(keyId)
      this._keyNames[keyId] := physicalName
      scanCode := GetKeySC(physicalName)
      if (scanCode)
        this._keyIdsByScan[scanCode] := keyId
      this._additionalKeyIds.Push(keyId)
      if (this._isStarted)
        this._registerKey(keyId)
    }
  }

  _resolveContextKey(keyId) {
    letterScans := Map("q", 0x010, "w", 0x011, "e", 0x012, "r", 0x013, "t", 0x014, "y", 0x015, "u", 0x016, "i", 0x017, "o", 0x018, "p", 0x019, "a", 0x01E, "s", 0x01F, "d", 0x020, "f", 0x021, "g", 0x022, "h", 0x023, "j", 0x024, "k", 0x025, "l", 0x026, "z", 0x02C, "x", 0x02D, "c", 0x02E, "v", 0x02F, "b", 0x030, "n", 0x031, "m", 0x032)
    if (letterScans.Has(keyId))
      return Format("sc{:03X}", letterScans[keyId])
    if (RegExMatch(keyId, "^[0-9]$"))
      return Format("sc{:03X}", keyId = "0" ? 0x00B : Integer(keyId) + 1)
    namedKeys := Map("enter", "Enter", "escape", "Escape", "tab", "Tab", "backspace", "Backspace", "delete", "Delete", "insert", "Insert", "home", "Home", "end", "End", "pgup", "PgUp", "pgdn", "PgDn", "up", "Up", "down", "Down", "left", "Left", "right", "Right")
    if (namedKeys.Has(keyId))
      return namedKeys[keyId]
    if (RegExMatch(keyId, "^f([1-9]|1[0-9]|2[0-4])$"))
      return StrUpper(keyId)
    throw ValueError("Unsupported overview input key", -1, keyId)
  }

  GetBindingKeyId(keyText) {
    keyText := StrLower(keyText)
    for keyId, physicalName in this._keyNames {
      if (keyText = keyId || keyText = StrLower(physicalName))
        return keyId
      if (RegExMatch(keyText, "^vk[0-9a-f]{2}$") && Integer("0x" SubStr(keyText, 3)) = GetKeyVK(physicalName))
        return keyId
    }
    return keyText
  }

  __Delete() {
    try this.Close()
  }

  _registerHotkeys() {
    for keyId in WindowsSyntheticWorkspaceInputBackend.SUPPRESSED_KEYS
      this._registerKey(keyId)
    for keyId in this._additionalKeyIds
      this._registerKey(keyId)
  }

  _registerKey(keyId) {
    if (!this._registeredKeyIds.Has(keyId)) {
      physicalName := this._keyNames[keyId]
      for isDown in [true, false] {
        hotkeyName := "*" physicalName (isDown ? "" : " up")
        predicate := this._shouldOwn.Bind(this, keyId, isDown)
        callback := this._onManagedKey.Bind(this, keyId, isDown)
        HotIf(predicate)
        try Hotkey(hotkeyName, callback, "On I0 S B0 T1")
        finally HotIf()
        this._hotkeyRegistrations.Push(Map("name", hotkeyName, "predicate", predicate, "callback", callback))
      }
      this._registeredKeyIds[keyId] := true
    }
  }

  _shouldOwn(keyId, isDown, *) {
    if (!this._isStarted)
      return false
    try {
      if (this._pendingNativeDowns.Has(keyId))
        return true
      physicalSnapshot := this.GetPhysicalSnapshot()
      if (!this._acceptingInput || this._isBlocked() || this._lastBlocked)
        return this.Router.ShouldConsume(keyId, false, physicalSnapshot)
      shouldConsume := this.Router.ShouldConsume(keyId, isDown, physicalSnapshot)
      if (isDown && shouldConsume)
        this._pendingNativeDowns[keyId] := true
      return shouldConsume
    } catch Error as callbackError {
      this.LastCallbackError := callbackError.Message
      return false
    }
  }

  _onManagedKey(keyId, isDown, *) {
    if (!this._isStarted)
      return
    try {
      isBlocked := this._isBlocked() || this._lastBlocked
      if (isBlocked)
        this._cancelTransientInput("input-blocked")
      if (this._missingSinceByKey.Has(keyId))
        this._missingSinceByKey.Delete(keyId)
      physicalSnapshot := this.GetPhysicalSnapshot()
      ; A delayed native down can drain after blocking, but must not start a new gesture.
      if (!isDown || (this._acceptingInput && !isBlocked) || !this.Router.ShouldConsume(keyId, true, physicalSnapshot)) {
        this.Router.HandleKey(keyId, isDown, A_TickCount, physicalSnapshot, true)
        if (this._pendingNativeDowns.Has(keyId))
          this._pendingNativeDowns.Delete(keyId)
      }
      this._syncObserver()
      this._completePendingStop()
    } catch Error as callbackError {
      this._failCallback(callbackError)
    }
  }

  _onTimer() {
    if (!this._isStarted)
      return
    try {
      isBlocked := this._isBlocked()
      if (isBlocked && !this._lastBlocked)
        this._cancelTransientInput("input-blocked")
      physicalSnapshot := this.GetPhysicalSnapshot()
      if (!isBlocked && this._lastBlocked)
        this._seedExistingPhysicalKeys(physicalSnapshot)
      this._lastBlocked := isBlocked
      nowMs := A_TickCount
      repairedSnapshot := this._filterRepairSnapshot(physicalSnapshot, nowMs)
      this.Router.RepairPhysicalState(repairedSnapshot, nowMs)
      if (this._acceptingInput && !isBlocked)
        this.Router.Tick(nowMs, physicalSnapshot)
      this._syncObserver()
      this._completePendingStop()
    } catch Error as callbackError {
      this._failCallback(callbackError)
    }
  }

  _filterRepairSnapshot(physicalSnapshot, nowMs) {
    repairedSnapshot := physicalSnapshot.Clone()
    heldSnapshot := this.Router.GetHeldSnapshot()
    for keyId in this._pendingNativeDowns
      heldSnapshot[keyId] := true
    for keyId, isDown in heldSnapshot {
      if (!isDown || physicalSnapshot.Get(keyId, false)) {
        if (this._missingSinceByKey.Has(keyId))
          this._missingSinceByKey.Delete(keyId)
        continue
      }
      if (!this._missingSinceByKey.Has(keyId))
        this._missingSinceByKey[keyId] := nowMs
      if (nowMs - this._missingSinceByKey[keyId] < 50)
        repairedSnapshot[keyId] := true
      else if (this._pendingNativeDowns.Has(keyId))
        this._pendingNativeDowns.Delete(keyId)
    }
    return repairedSnapshot
  }

  _isBlocked() {
    if (this._sessionLocked || A_IsSuspended)
      return true
    return IsObject(this._blockedCallback) && !!this._blockedCallback.Call()
  }

  _seedExistingPhysicalKeys(physicalSnapshot) {
    canBlockRouter := HasMethod(this.Router, "SetBlocked")
    transientBlock := HasMethod(this.Router, "SetTransientBlocked")
    if (canBlockRouter)
      transientBlock ? this.Router.SetTransientBlocked("backend-seed", true) : this.Router.SetBlocked("backend-seed", true)
    try {
      for keyId, isDown in physicalSnapshot {
        if (isDown && !this.Router.ShouldConsume(keyId, false, physicalSnapshot))
          this.Router.ObservePassThrough(keyId, true, A_TickCount)
      }
    } finally {
      if (canBlockRouter)
        transientBlock ? this.Router.SetTransientBlocked("backend-seed", false) : this.Router.SetBlocked("backend-seed", false)
    }
  }

  _cancelTransientInput(reason) {
    if (HasMethod(this.Router, "SuspendLogicalInput"))
      this.Router.SuspendLogicalInput(reason)
    else
      this.Router.Cancel(reason)
  }

  _syncObserver() {
    canObserve := this._acceptingInput && !this._isBlocked()
    fullObserver := canObserve && this._needsObserver(false)
    if (!canObserve || (!fullObserver && !this._hasAlternateModifier())) {
      this._stopObserver()
      return
    }
    if (IsObject(this._inputObserver)) {
      if (this._observerFull != fullObserver)
        this._configureObserverNotifications(this._inputObserver, fullObserver)
      return
    }
    observer := InputHook("V L0 I1")
    this._configureObserverNotifications(observer, fullObserver)
    observer.OnKeyDown := this._observerDownCallback
    observer.OnKeyUp := this._observerUpCallback
    observer.Start()
    this._inputObserver := observer
  }

  _configureObserverNotifications(observer, fullObserver) {
    observer.KeyOpt("{All}", fullObserver ? "N" : "-N")
    if (!fullObserver) {
      keys := WindowsSyntheticWorkspaceInputBackend.ALTERNATE_OBSERVED_KEYS
      names := ""
      for keyId in keys
        names .= "{" this._keyNames[keyId] "}"
      observer.KeyOpt(names, "N")
      for keyId in this._observedKeys.Clone() {
        if (!keys.Has(keyId))
          this._observedKeys.Delete(keyId)
      }
    }
    this._observerFull := fullObserver
  }

  _stopObserver() {
    if (IsObject(this._inputObserver)) {
      try this._inputObserver.Stop()
    }
    this._inputObserver := 0
    this._observedKeys := Map()
  }

  _onObservedKeyDown(inputHook, virtualKey, scanCode) {
    try {
      if (!this._acceptingInput || !this._needsObserver() || this._isBlocked())
        return
      keyId := this._getObservedKeyId(virtualKey, scanCode)
      physicalSnapshot := this._keyIdsByScan.Has(scanCode) ? this.GetPhysicalSnapshot() : 0
      if (physicalSnapshot is Map && this.Router.ShouldConsume(keyId, true, physicalSnapshot))
        return
      if (this._observedKeys.Has(keyId))
        return
      this._observedKeys[keyId] := true
      this.Router.ObservePassThrough(keyId, true, A_TickCount, physicalSnapshot)
    }
    catch Error as callbackError
      this._failCallback(callbackError)
  }

  _onObservedKeyUp(inputHook, virtualKey, scanCode) {
    if (!this._isStarted)
      return
    try {
      keyId := this._getObservedKeyId(virtualKey, scanCode)
      isManaged := this._keyIdsByScan.Has(scanCode)
      if (isManaged && this.Router.ShouldConsume(keyId, false, this.GetPhysicalSnapshot()))
        return
      if (!isManaged && !this._observedKeys.Has(keyId))
        return
      if (this._observedKeys.Has(keyId))
        this._observedKeys.Delete(keyId)
      this.Router.ObservePassThrough(keyId, false, A_TickCount)
    }
    catch Error as callbackError
      this._failCallback(callbackError)
  }

  _getObservedKeyId(virtualKey, scanCode) {
    if (this._keyIdsByScan.Has(scanCode))
      return this._keyIdsByScan[scanCode]
    if ((virtualKey >= 0x41 && virtualKey <= 0x5A) || (virtualKey >= 0x30 && virtualKey <= 0x39))
      return StrLower(Chr(virtualKey))
    keyName := GetKeyName(Format("vk{:02X}sc{:03X}", virtualKey, scanCode))
    return keyName != "" ? StrLower(keyName) : Format("vk{:02x}", virtualKey)
  }

  _hasAlternateModifier() => HasMethod(this.Router, "HasAlternateWorkspaceModifier") && this.Router.HasAlternateWorkspaceModifier()

  _needsObserver(includeAlternate:=true) {
    if (this.Router.IsSessionActive())
      return true
    if (includeAlternate && this._hasAlternateModifier())
      return true
    if (!HasMethod(this.Router, "GetActiveContext"))
      return false
    activeContext := this.Router.GetActiveContext()
    if (InStr(activeContext, "overview-") = 1 || activeContext = "window-drag")
      return true
    if (!HasMethod(this.Router, "GetMappingsSnapshot"))
      return false
    for context in this.Router.GetMappingsSnapshot()["contexts"] {
      if (InStr(context["id"], "overview-") = 1 || context["id"] = "window-drag")
        return true
    }
    return false
  }

  _onSessionChange(changeType, sessionId, messageNumber, windowHwnd) {
    if (windowHwnd != A_ScriptHwnd)
      return
    if (changeType = WindowsSyntheticWorkspaceInputBackend.WTS_SESSION_LOCK) {
      this._sessionLocked := true
      try this._cancelTransientInput("session-lock")
      this._stopObserver()
    } else if (changeType = WindowsSyntheticWorkspaceInputBackend.WTS_SESSION_UNLOCK)
      this._sessionLocked := false
  }

  _completePendingStop() {
    hasGuards := this.HasReleaseGuards()
    guardsDrained := this._hadReleaseGuards && !hasGuards
    this._hadReleaseGuards := hasGuards
    if (guardsDrained && !this._stopPending && IsObject(this.OnGuardsDrained))
      this.OnGuardsDrained.Call()
    if (this._stopPending && !hasGuards)
      this._finishStop()
  }

  _finishStop() {
    this._cleanup()
    if (IsObject(this.OnStopped)) {
      try this.OnStopped.Call()
      catch Error as callbackError
        this.LastCallbackError := callbackError.Message
    }
  }

  _failCallback(callbackError) {
    this.LastCallbackError := callbackError.Message
    this._acceptingInput := false
    try this.Router.Cancel("backend-error")
    this._stopObserver()
    this._stopPending := this.HasReleaseGuards()
    if (!this._stopPending)
      this._finishStop()
  }

  _cleanup() {
    this._acceptingInput := false
    this._stopPending := false
    this._isStarted := false
    try SetTimer(this._timerCallback, 0)
    this._stopObserver()
    for registration in this._hotkeyRegistrations {
      HotIf(registration["predicate"])
      try Hotkey(registration["name"], "Off")
      finally HotIf()
    }
    this._hotkeyRegistrations := []
    this._registeredKeyIds := Map()
    this._pendingNativeDowns := Map()
    if (this._sessionNotificationRegistered) {
      try DllCall("Wtsapi32\WTSUnRegisterSessionNotification", "Ptr", A_ScriptHwnd)
      this._sessionNotificationRegistered := false
    }
    if (this._sessionMessageRegistered) {
      try OnMessage(WindowsSyntheticWorkspaceInputBackend.WM_WTSSESSION_CHANGE, this._sessionCallback, 0)
      this._sessionMessageRegistered := false
    }
    this._missingSinceByKey := Map()
    this._sessionLocked := false
    this._lastBlocked := false
    this._hadReleaseGuards := false
  }
}
