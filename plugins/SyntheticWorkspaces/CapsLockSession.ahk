class SyntheticWorkspaceCapsLockSession {
  static STABLE_MS := 100
  static DIRECTION_BITS := Map("w", 1, "d", 2, "s", 4, "a", 8)
  static DIRECTION_SLOTS := Map(1, "n", 3, "ne", 2, "e", 6, "se", 4, "s", 12, "sw", 8, "w", 9, "nw")
  static LEGACY_FAMILIES := Map("lalt", "alt", "ralt", "alt", "lctrl", "ctrl", "rctrl", "ctrl")

  __New(options:=0) {
    if (!IsObject(options))
      options := Map()
    if (!(options is Map))
      throw TypeError("CapsLock session options must be a Map")
    this.SwitchMode := options.Get("switchMode", "while-held")
    modifier := options.Get("modifier", "capslock")
    this.Modifier := modifier = "alt-shift" || modifier = "ctrl-alt" ? modifier : "capslock"
    this.OnDiagnostic := options.Get("onDiagnostic", 0)
    if (this.SwitchMode != "while-held" && this.SwitchMode != "on-release")
      throw ValueError("Unknown workspace switch mode", -1, this.SwitchMode)
    this._actions := Map("tap", options.Get("tapAction", "SwitchKeyboardLayout()"), "alt", options.Get("altAction", "SwitchSelectedTextCase()"), "ctrl", options.Get("ctrlAction", "SwitchSelectedTextLayout()"), "overview", options.Get("overviewAction", "ToggleSyntheticWorkspaceOverview()"))
    this._legacyActions := options.Get("legacyActions", Map()).Clone()
    this._feedbackAction := options.Get("feedbackAction", "")
    this._workspaceActions := Map()
    if (options.Has("workspaceActions")) {
      if (!(options["workspaceActions"] is Map))
        throw TypeError("Workspace actions must be a Map")
      this._workspaceActions := options["workspaceActions"].Clone()
    } else {
      for directionMask, slotId in SyntheticWorkspaceCapsLockSession.DIRECTION_SLOTS
        this._workspaceActions[slotId] := "SwitchSyntheticWorkspace(" slotId ")"
    }
    this.LastFeedback := ""
    this.Cancel()
  }

  CanStart(heldSnapshot) {
    this._requireSnapshot(heldSnapshot)
    if (this._hasShiftOrWin(heldSnapshot))
      return false
    altDown := this._familyIsDown("alt", heldSnapshot)
    ctrlDown := this._familyIsDown("ctrl", heldSnapshot)
    if (altDown && !ctrlDown && this._preheldLegacyAction("alt", heldSnapshot) = "")
      return false
    if (ctrlDown && !altDown && this._preheldLegacyAction("ctrl", heldSnapshot) = "")
      return false
    return true
  }

  CanConsume(keyId, isDown, heldSnapshot) {
    this._requireSnapshot(heldSnapshot)
    keyId := StrLower(keyId)
    if (keyId = "capslock")
      return this._active || (isDown && this.CanStart(heldSnapshot))
    if (this._alternateActive || !this._active)
      return isDown && SyntheticWorkspaceCapsLockSession.DIRECTION_BITS.Has(keyId) && this._workspaceActions.Count && this._alternateHeld(heldSnapshot)
        && !this._ignoredPreheldSuffixes.Has(keyId)
    if (!isDown)
      return this._pressedKeys.Has(keyId)
    if (this._pressedKeys.Has(keyId))
      return true
    if (this._ignoredPreheldSuffixes.Has(keyId))
      return false
    if (SyntheticWorkspaceCapsLockSession.DIRECTION_BITS.Has(keyId))
      return this.Modifier = "capslock" && this._workspaceActions.Count > 0
    if (keyId = "space")
      return this._actions["overview"] != "" || this._sessionMode = "direction"
    if (SyntheticWorkspaceCapsLockSession.LEGACY_FAMILIES.Has(keyId))
      return this._canAcceptLegacy(keyId, heldSnapshot)
    return false
  }

  HandleKey(keyId, isDown, nowMs, heldSnapshot) {
    this._requireSnapshot(heldSnapshot)
    keyId := StrLower(keyId)
    if (keyId = "capslock") {
      if (isDown)
        return this._alternateActive || this._active || !this.CanStart(heldSnapshot) ? [] : this._start(heldSnapshot)
      if (this._alternateActive)
        return []
      return this._releaseCaps()
    }
    if (!this._active && isDown && this.CanConsume(keyId, true, heldSnapshot)) {
      this.Cancel()
      this.LastFeedback := ""
      this._active := true
      this._alternateActive := true
      for directionKey in SyntheticWorkspaceCapsLockSession.DIRECTION_BITS {
        if (directionKey != keyId && heldSnapshot.Get(directionKey, false))
          this._ignoredPreheldSuffixes[directionKey] := true
      }
    }
    if (!this._active)
      return []
    if (!isDown) {
      this._removeMapKey(this._ignoredPreheldSuffixes, keyId)
      this._removeMapKey(this._preheldLegacyKeys, keyId)
      this._removeMapKey(this._pressedKeys, keyId)
      if (SyntheticWorkspaceCapsLockSession.DIRECTION_BITS.Has(keyId) && this._sessionMode = "direction") {
        this._heldDirectionMask &= ~SyntheticWorkspaceCapsLockSession.DIRECTION_BITS[keyId]
        this._updateDirection(nowMs)
      }
      return []
    }
    if (this._pressedKeys.Has(keyId))
      return []
    if (!this.CanConsume(keyId, true, heldSnapshot)) {
      this.ObservePassThrough(keyId, true)
      return []
    }
    this._pressedKeys[keyId] := true
    if (this._isActionLocked)
      return []
    if (SyntheticWorkspaceCapsLockSession.DIRECTION_BITS.Has(keyId)) {
      if (this._sessionMode = "") {
        this._sessionMode := "direction"
        this._traceGesture("start")
      }
      if (this._sessionMode = "direction") {
        this._tapCancelled := true
        this._heldDirectionMask |= SyntheticWorkspaceCapsLockSession.DIRECTION_BITS[keyId]
        this._updateDirection(nowMs)
      }
      return []
    }
    if (keyId = "space") {
      this._tapCancelled := true
      if (this._sessionMode != "")
        return []
      this._sessionMode := "space"
      this._isActionLocked := true
      return this._oneAction(this._actions["overview"])
    }
    if (SyntheticWorkspaceCapsLockSession.LEGACY_FAMILIES.Has(keyId))
      return this._acceptLegacy(SyntheticWorkspaceCapsLockSession.LEGACY_FAMILIES[keyId], keyId)
    return []
  }

  Tick(nowMs, heldSnapshot) {
    this._requireSnapshot(heldSnapshot)
    if (!this._active || this._sessionMode != "direction" || this.SwitchMode != "while-held" || !this._pendingDirectionMask || nowMs < this._pendingDeadline)
      return []
    if (!this.IsPrefixHeld(heldSnapshot) || this._physicalDirectionMask(heldSnapshot) != this._pendingDirectionMask) {
      this._clearPending()
      return []
    }
    directionMask := this._pendingDirectionMask
    this._clearPending()
    if (!this._directionGestureArmed || this._currentValidDirectionMask != directionMask)
      return []
    this._directionGestureArmed := false
    return this._workspaceAction(directionMask)
  }

  ObservePassThrough(keyId, isDown) {
    if (!this._active)
      return
    keyId := StrLower(keyId)
    if (!isDown) {
      this._removeMapKey(this._ignoredPreheldSuffixes, keyId)
      this._removeMapKey(this._preheldLegacyKeys, keyId)
      return
    }
    if (!this._isModifier(keyId) && keyId != "capslock" && !this._ignoredPreheldSuffixes.Has(keyId))
      this._tapCancelled := true
  }

  Cancel(reason:="") {
    if (reason != "" && this.HasOwnProp("_sessionMode") && this._sessionMode = "direction")
      this._traceGesture("cancel", "", reason)
    this._active := false
    this._alternateActive := false
    this._sessionMode := ""
    this._tapCancelled := false
    this._isActionLocked := false
    this._legacyBlocked := false
    this._directionGestureArmed := true
    this._heldDirectionMask := 0
    this._currentValidDirectionMask := 0
    this._lastValidDirectionMask := 0
    this._ignoredPreheldSuffixes := Map()
    this._preheldLegacyKeys := Map()
    this._pressedKeys := Map()
    this._clearPending()
  }

  IsActive() {
    return this._active
  }

  IsPrefixHeld(heldSnapshot) => this._alternateActive ? this._alternateHeld(heldSnapshot) : heldSnapshot.Get("capslock", false)

  ObserveModifierRelease(heldSnapshot) => this._alternateActive && !this._alternateHeld(heldSnapshot) ? this._releaseCaps() : []

  _alternateHeld(heldSnapshot) {
    if (this.Modifier = "capslock" || heldSnapshot.Get("capslock", false) || heldSnapshot.Get("lwin", false) || heldSnapshot.Get("rwin", false))
      return false
    shiftDown := heldSnapshot.Get("lshift", false) || heldSnapshot.Get("rshift", false)
    ctrlDown := this._familyIsDown("ctrl", heldSnapshot)
    if (this.Modifier = "alt-shift")
      return this._familyIsDown("alt", heldSnapshot) && shiftDown && !ctrlDown
    ; Right Alt may be AltGr plus a synthetic Ctrl. Do not steal its text input.
    return heldSnapshot.Get("lalt", false) && ctrlDown && !shiftDown
  }

  GetStateSnapshot() {
    return Map("active", this._active, "sessionMode", this._sessionMode, "tapCancelled", this._tapCancelled, "isActionLocked", this._isActionLocked, "directionGestureArmed", this._directionGestureArmed, "heldDirectionMask", this._heldDirectionMask, "currentValidDirectionMask", this._currentValidDirectionMask, "lastValidDirectionMask", this._lastValidDirectionMask, "pendingDirectionMask", this._pendingDirectionMask, "pendingDeadline", this._pendingDeadline, "ignoredPreheldSuffixes", this._ignoredPreheldSuffixes.Clone(), "lastFeedback", this.LastFeedback, "workspaceActions", this._workspaceActions.Clone(), "actions", this._actions.Clone())
  }

  _start(heldSnapshot) {
    this.Cancel()
    this.LastFeedback := ""
    this._active := true
    this._pressedKeys["capslock"] := true
    for keyId in ["w", "a", "s", "d", "space"] {
      if (heldSnapshot.Get(keyId, false))
        this._ignoredPreheldSuffixes[keyId] := true
    }
    for keyId, legacyFamily in SyntheticWorkspaceCapsLockSession.LEGACY_FAMILIES {
      if (heldSnapshot.Get(keyId, false))
        this._preheldLegacyKeys[keyId] := true
    }
    altDown := this._familyIsDown("alt", heldSnapshot)
    ctrlDown := this._familyIsDown("ctrl", heldSnapshot)
    if (altDown && ctrlDown) {
      this._legacyBlocked := true
      this._tapCancelled := true
      return []
    }
    if (altDown)
      return this._acceptLegacy("alt", this._firstPreheldLegacyKey("alt", heldSnapshot))
    if (ctrlDown)
      return this._acceptLegacy("ctrl", this._firstPreheldLegacyKey("ctrl", heldSnapshot))
    return []
  }

  _releaseCaps() {
    if (!this._active)
      return []
    actions := []
    if (this._sessionMode = "direction" && this.SwitchMode = "on-release" && this._lastValidDirectionMask)
      actions := this._workspaceAction(this._lastValidDirectionMask)
    else if (this._sessionMode = "" && !this._tapCancelled)
      actions := this._oneAction(this._actions["tap"])
    if (this._sessionMode = "direction" && !this._lastValidDirectionMask) {
      this.LastFeedback := "No valid workspace direction"
      actions := this._oneAction(this._feedbackAction)
    }
    this.Cancel()
    return actions
  }

  _updateDirection(nowMs) {
    directionMask := this._heldDirectionMask
    if (!directionMask) {
      this._directionGestureArmed := true
      this._currentValidDirectionMask := 0
      this._clearPending()
      return
    }
    if (!SyntheticWorkspaceCapsLockSession.DIRECTION_SLOTS.Has(directionMask)) {
      this._currentValidDirectionMask := 0
      this._clearPending()
      return
    }
    this._currentValidDirectionMask := directionMask
    this._lastValidDirectionMask := directionMask
    if (this.SwitchMode != "while-held" || !this._directionGestureArmed || this._pendingDirectionMask = directionMask)
      return
    this._pendingDirectionMask := directionMask
    this._pendingDeadline := nowMs + SyntheticWorkspaceCapsLockSession.STABLE_MS
  }

  _canAcceptLegacy(keyId, heldSnapshot) {
    if (this._isActionLocked || this._sessionMode != "" || this._legacyBlocked || this._preheldLegacyKeys.Has(keyId) || this._hasShiftOrWin(heldSnapshot))
      return false
    legacyFamily := SyntheticWorkspaceCapsLockSession.LEGACY_FAMILIES[keyId]
    otherFamily := legacyFamily = "alt" ? "ctrl" : "alt"
    return this._legacyAction(legacyFamily, keyId) != "" && !this._familyIsDown(otherFamily, heldSnapshot)
  }

  _acceptLegacy(legacyFamily, keyId:="") {
    this._sessionMode := "legacy"
    this._tapCancelled := true
    this._isActionLocked := true
    return this._oneAction(this._legacyAction(legacyFamily, keyId))
  }

  _legacyAction(legacyFamily, keyId) {
    return this._legacyActions.Get(keyId, this._actions[legacyFamily])
  }

  _preheldLegacyAction(legacyFamily, heldSnapshot) {
    return this._legacyAction(legacyFamily, this._firstPreheldLegacyKey(legacyFamily, heldSnapshot))
  }

  _firstPreheldLegacyKey(legacyFamily, heldSnapshot) {
    for keyId in legacyFamily = "alt" ? ["lalt", "ralt"] : ["lctrl", "rctrl"] {
      if (heldSnapshot.Get(keyId, false))
        return keyId
    }
    return ""
  }

  _physicalDirectionMask(heldSnapshot) {
    directionMask := 0
    for keyId, directionBit in SyntheticWorkspaceCapsLockSession.DIRECTION_BITS {
      if (!this._ignoredPreheldSuffixes.Has(keyId) && heldSnapshot.Get(keyId, false))
        directionMask |= directionBit
    }
    return directionMask
  }

  _workspaceAction(directionMask) {
    slotId := SyntheticWorkspaceCapsLockSession.DIRECTION_SLOTS.Get(directionMask, "")
    this._traceGesture("matched", slotId)
    return this._oneAction(this._workspaceActions.Get(slotId, ""))
  }

  _traceGesture(result, slotId:="", reason:="") {
    if (IsObject(this.OnDiagnostic))
      try this.OnDiagnostic.Call(Map("operation", this.Modifier, "result", result, "slotId", slotId, "reason", reason))
  }

  _oneAction(actionString) {
    return actionString = "" ? [] : [actionString]
  }

  _clearPending() {
    this._pendingDirectionMask := 0
    this._pendingDeadline := 0
  }

  _familyIsDown(legacyFamily, heldSnapshot) {
    return legacyFamily = "alt" ? !!heldSnapshot.Get("lalt", false) || !!heldSnapshot.Get("ralt", false) : !!heldSnapshot.Get("lctrl", false) || !!heldSnapshot.Get("rctrl", false)
  }

  _hasShiftOrWin(heldSnapshot) {
    return heldSnapshot.Get("lshift", false) || heldSnapshot.Get("rshift", false) || heldSnapshot.Get("lwin", false) || heldSnapshot.Get("rwin", false)
  }

  _isModifier(keyId) {
    return SyntheticWorkspaceCapsLockSession.LEGACY_FAMILIES.Has(keyId) || keyId = "lshift" || keyId = "rshift" || keyId = "lwin" || keyId = "rwin"
  }

  _removeMapKey(targetMap, keyId) {
    if (targetMap.Has(keyId))
      targetMap.Delete(keyId)
  }

  _requireSnapshot(heldSnapshot) {
    if (!(heldSnapshot is Map))
      throw TypeError("Held-key snapshot must be a Map")
  }
}
