class AKInputRouter {
  static MODIFIER_KEYS := ["alt", "ctrl", "shift", "win", "lalt", "ralt", "lctrl", "rctrl", "lshift", "rshift", "lwin", "rwin"]
  __New(dispatchCallback, capsSession:=0) {
    if (!IsObject(dispatchCallback) || !HasMethod(dispatchCallback, "Call"))
      throw TypeError("Input router requires an action dispatcher")
    this._dispatchCallback := dispatchCallback
    this._capsSession := capsSession
    this._enabled := true
    this._blockedReasons := Map()
    this._contexts := []
    this._nextContextToken := 1
    this._heldKeys := Map()
    this._keyOrder := Map()
    this._nextKeyOrder := 1
    this._releaseGuards := Map()
    this._pendingBinding := 0
    this._releaseBindings := Map()
    this._committedBindings := Map()
    this._overviewOpen := false
    this._openingKeys := Map()
  }

  static NormalizeKeyId(keyId) {
    keyId := StrLower(Trim("" keyId))
    aliases := Map("sc011", "w", "sc01e", "a", "sc01f", "s", "sc020", "d", "sc039", "space", "sc03a", "capslock", "vk14", "capslock", "vk57", "w", "vk41", "a", "vk53", "s", "vk44", "d", "vk20", "space", "vka2", "lctrl", "vka3", "rctrl", "vka4", "lalt", "vka5", "ralt", "vka0", "lshift", "vka1", "rshift", "vk5b", "lwin", "vk5c", "rwin", "control", "ctrl", "lcontrol", "lctrl", "rcontrol", "rctrl", "return", "enter", "esc", "escape")
    return aliases.Get(keyId, keyId)
  }

  SetCapsSession(capsSession) {
    this.Cancel("session-replaced")
    this._capsSession := capsSession
  }

  SetEnabled(enabled) {
    this._enabled := !!enabled
    if (!this._enabled)
      this.Cancel("disabled")
  }

  SetBlocked(reason, blocked) {
    if (blocked) {
      this._blockedReasons[reason] := true
      this.Cancel(reason)
    } else if (this._blockedReasons.Has(reason))
      this._blockedReasons.Delete(reason)
  }

  SetTransientBlocked(reason, blocked) {
    if (blocked) {
      this._blockedReasons[reason] := true
      this.SuspendLogicalInput(reason)
    } else {
      if (this._blockedReasons.Has(reason))
        this._blockedReasons.Delete(reason)
      if (this._overviewOpen)
        this.SetOverviewOpen(true, this.GetHeldSnapshot())
    }
  }

  SuspendLogicalInput(reason:="") {
    if (IsObject(this._capsSession))
      this._capsSession.Cancel(reason)
    this._pendingBinding := 0
    this._releaseBindings := Map()
    this._committedBindings := Map()
    if (this._overviewOpen)
      this.SetOverviewOpen(true, this.GetHeldSnapshot())
  }

  PushContext(contextId, bindings:=0, activeWhen:=0) {
    if (Type(contextId) != "String" || contextId = "")
      throw ValueError("Input context requires an ID")
    if (!IsObject(bindings))
      bindings := []
    if (!(bindings is Array))
      throw TypeError("Input bindings must be an Array")
    if (contextId = "hotkey-recording")
      this.Cancel("hotkey-recording")
    contextToken := this._nextContextToken
    this._nextContextToken += 1
    normalizedBindings := []
    for idx, binding in bindings
      normalizedBindings.Push(this._normalizeBinding(binding, contextToken, idx, contextId))
    this._contexts.Push(Map("id", contextId, "token", contextToken, "bindings", normalizedBindings, "activeWhen", activeWhen))
    this._pendingBinding := 0
    this._releaseBindings := Map()
    this._committedBindings := Map()
    return contextToken
  }

  PopContext(contextTokenOrId) {
    idx := this._contexts.Length
    while (idx >= 1) {
      context := this._contexts[idx]
      if (context["token"] = contextTokenOrId || context["id"] = contextTokenOrId) {
        this._contexts.RemoveAt(idx)
        this._clearBindingStateForContext(context["token"])
        return true
      }
      idx -= 1
    }
    return false
  }

  ShouldConsume(keyId, isDown, physicalSnapshot:=0) {
    keyId := AKInputRouter.NormalizeKeyId(keyId)
    if (this._releaseGuards.Has(keyId))
      return true
    if (!isDown || this._isBlocked() || this._keyOrder.Get(keyId, 0) > 0)
      return false
    heldSnapshot := this._getEventSnapshot(physicalSnapshot, keyId, true)
    systemBinding := this._selectBinding(keyId, heldSnapshot, true, true)
    if (IsObject(systemBinding))
      return this._bindingConsumes(systemBinding)
    if (IsObject(this._capsSession)) {
      if (keyId = "capslock" && !this.IsSessionActive())
        return this._capsSession.CanStart(heldSnapshot)
      if ((this.IsSessionActive() || !this._overviewOpen) && this._capsSession.CanConsume(keyId, true, heldSnapshot))
        return true
    }
    binding := this._selectBinding(keyId, heldSnapshot, true)
    return IsObject(binding) && this._bindingConsumes(binding)
  }

  HandleKey(keyId, isDown, nowMs, physicalSnapshot:=0, nativeConsumed:=false) {
    keyId := AKInputRouter.NormalizeKeyId(keyId)
    eligible := this.ShouldConsume(keyId, isDown, physicalSnapshot)
    consumed := !!nativeConsumed || eligible
    repeated := !!isDown && this._keyOrder.Get(keyId, 0) > 0
    priorGuard := this._releaseGuards.Get(keyId, "")
    this._seedPhysicalSnapshot(physicalSnapshot, keyId)
    this._setHeld(keyId, isDown)
    if (nativeConsumed && !eligible) {
      if (isDown)
        this._releaseGuards[keyId] := "drain"
      else if (this._releaseGuards.Has(keyId))
        this._releaseGuards.Delete(keyId)
      this._repairOpeningKeys()
      return true
    }
    if (repeated) {
      if (!this._isBlocked() && priorGuard != "caps" && priorGuard != "drain")
        this._handleGeneric(keyId, true, nowMs, true)
      return consumed
    }
    if (!isDown && this._releaseGuards.Has(keyId))
      this._releaseGuards.Delete(keyId)
    if (this._isBlocked())
      return consumed
    systemBinding := this._selectBinding(keyId, this._heldKeys, true, true)
    useCapsSession := IsObject(this._capsSession) && !IsObject(systemBinding) && ((keyId = "capslock" && consumed) || priorGuard = "caps"
      || (consumed && (this.IsSessionActive() || !this._overviewOpen) && this._capsSession.CanConsume(keyId, !!isDown, this._getEventSnapshot(physicalSnapshot, keyId, !!isDown))))
    if (isDown && consumed)
      this._releaseGuards[keyId] := useCapsSession ? "caps" : "context"
    try {
      if (useCapsSession) {
        actions := this._capsSession.HandleKey(keyId, !!isDown, nowMs, this.GetHeldSnapshot())
        this._dispatchActions(actions)
      } else {
        if (IsObject(this._capsSession))
          this._capsSession.ObservePassThrough(keyId, !!isDown)
        this._handleGeneric(keyId, !!isDown, nowMs)
      }
    } catch Error as dispatchError {
      this.Cancel("dispatch-error")
      throw dispatchError
    } finally {
      this._repairOpeningKeys()
    }
    return consumed
  }

  ObservePassThrough(keyId, isDown, nowMs:=0, physicalSnapshot:=0) {
    keyId := AKInputRouter.NormalizeKeyId(keyId)
    if (this._releaseGuards.Has(keyId))
      return false
    repeated := !!isDown && this._keyOrder.Get(keyId, 0) > 0
    this._setHeld(keyId, isDown)
    if (IsObject(this._capsSession))
      this._capsSession.ObservePassThrough(keyId, !!isDown)
    if (!this._isBlocked() && !repeated) {
      try {
        if (!isDown && IsObject(this._capsSession) && HasMethod(this._capsSession, "ObserveModifierRelease"))
          this._dispatchActions(this._capsSession.ObserveModifierRelease(this.GetHeldSnapshot()))
        this._handleGeneric(keyId, !!isDown, nowMs, false, physicalSnapshot is Map ? this._getEventSnapshot(physicalSnapshot, keyId, !!isDown) : 0)
      }
      catch Error as dispatchError {
        this.Cancel("dispatch-error")
        throw dispatchError
      }
    }
    this._repairOpeningKeys()
    return true
  }

  RepairPhysicalState(physicalSnapshot, nowMs) {
    if (!(physicalSnapshot is Map))
      throw TypeError("Physical input state must be a Map")
    normalizedSnapshot := this._normalizeSnapshot(physicalSnapshot)
    if (this.IsSessionActive()) {
      prefixHeld := HasMethod(this._capsSession, "IsPrefixHeld") ? this._capsSession.IsPrefixHeld(normalizedSnapshot) : normalizedSnapshot.Has("capslock")
      if (!prefixHeld)
        this._capsSession.Cancel("missed-prefix-up")
    }
    releasedKeys := []
    for keyId in this._heldKeys {
      if (!normalizedSnapshot.Has(keyId))
        releasedKeys.Push(keyId)
    }
    for keyId in releasedKeys {
      wasGuarded := this._releaseGuards.Has(keyId)
      if (wasGuarded)
        this._releaseGuards.Delete(keyId)
      this._setHeld(keyId, false)
      if (keyId != "capslock" && this.IsSessionActive() && wasGuarded)
        this._capsSession.HandleKey(keyId, false, nowMs, this.GetHeldSnapshot())
      else if (IsObject(this._capsSession))
        this._capsSession.ObservePassThrough(keyId, false)
    }
    for keyId in normalizedSnapshot {
      if (!this._heldKeys.Has(keyId)) {
        this._heldKeys[keyId] := true
        this._keyOrder[keyId] := 0
      }
    }
    if (IsObject(this._pendingBinding) && !this._bindingMatches(this._pendingBinding["binding"], this._heldKeys))
      this._pendingBinding := 0
    for runtimeId, binding in this._releaseBindings.Clone() {
      releaseKey := binding["prefixKey"] != "" ? binding["prefixKey"] : binding["requiredSuffixKeys"][1]
      if (!this._isHeld(releaseKey, this._heldKeys))
        this._releaseBindings.Delete(runtimeId)
    }
    for runtimeId, binding in this._committedBindings.Clone() {
      if (!this._bindingMatches(binding, this._heldKeys))
        this._committedBindings.Delete(runtimeId)
    }
    this._repairOpeningKeys()
    return releasedKeys.Length
  }

  Tick(nowMs, physicalSnapshot:=0) {
    if (this._isBlocked())
      return
    heldSnapshot := physicalSnapshot is Map ? this._normalizeSnapshot(physicalSnapshot) : this.GetHeldSnapshot()
    try {
      if (this.IsSessionActive())
        this._dispatchActions(this._capsSession.Tick(nowMs, heldSnapshot))
      pending := this._pendingBinding
      if (IsObject(pending) && nowMs >= pending["deadline"] && this._contextExists(pending["binding"]["contextToken"]) && this._bindingMatches(pending["binding"], heldSnapshot)) {
        this._pendingBinding := 0
        this._committedBindings[pending["binding"]["runtimeId"]] := pending["binding"]
        this._dispatchActions([pending["binding"]["action"]])
      }
    } catch Error as dispatchError {
      this.Cancel("dispatch-error")
      throw dispatchError
    }
  }

  Cancel(reason:="") {
    if (IsObject(this._capsSession))
      this._capsSession.Cancel(reason)
    this._pendingBinding := 0
    this._releaseBindings := Map()
    this._committedBindings := Map()
    this._openingKeys := Map()
    this._overviewOpen := false
    idx := this._contexts.Length
    while (idx >= 1) {
      contextId := this._contexts[idx]["id"]
      if (InStr(contextId, "overview-") = 1 || contextId = "window-drag")
        this._contexts.RemoveAt(idx)
      idx -= 1
    }
  }

  SetOverviewOpen(overviewOpen, openingKeys:=0) {
    this._overviewOpen := !!overviewOpen
    this._openingKeys := Map()
    if (!this._overviewOpen) {
      idx := this._contexts.Length
      while (idx >= 1) {
        if (InStr(this._contexts[idx]["id"], "overview-") = 1) {
          this._clearBindingStateForContext(this._contexts[idx]["token"])
          this._contexts.RemoveAt(idx)
        }
        idx -= 1
      }
      return
    }
    if (!(openingKeys is Array)) {
      openingKeys := []
      for keyId in this._heldKeys
        openingKeys.Push(keyId)
    }
    for keyId in openingKeys {
      keyId := AKInputRouter.NormalizeKeyId(keyId)
      if (this._heldKeys.Has(keyId))
        this._openingKeys[keyId] := true
    }
  }

  HasReleaseGuards() {
    return this._releaseGuards.Count > 0
  }

  IsSessionActive() {
    return IsObject(this._capsSession) && this._capsSession.IsActive()
  }

  HasAlternateWorkspaceModifier() {
    return IsObject(this._capsSession) && this._capsSession.HasProp("Modifier") && this._capsSession.Modifier != "capslock"
  }

  GetHeldSnapshot() {
    return this._heldKeys.Clone()
  }

  GetHeldMask() {
    heldMask := 0
    for idx, keyId in ["capslock", "w", "d", "s", "a", "space", "lalt", "ralt", "lctrl", "rctrl", "lshift", "rshift", "lwin", "rwin"] {
      if (this._heldKeys.Has(keyId))
        heldMask |= 1 << (idx - 1)
    }
    return heldMask
  }

  IsKeyDown(keyId) {
    return this._isHeld(AKInputRouter.NormalizeKeyId(keyId), this._heldKeys)
  }

  GetActiveContext() {
    if (!this._enabled)
      return "disabled"
    for reason in this._blockedReasons
      return reason
    if (this._isBlocked())
      return "hotkey-recording"
    if (this.IsSessionActive())
      return "workspace-layer"
    selectedContext := ""
    selectedPriority := -1
    for context in this._contexts {
      if (IsObject(context["activeWhen"]) && !context["activeWhen"].Call())
        continue
      priority := this._contextPriority(context["id"])
      if (priority >= selectedPriority) {
        selectedPriority := priority
        selectedContext := context["id"]
      }
    }
    return selectedContext
  }

  GetMappingsSnapshot() {
    sessionState := IsObject(this._capsSession) && HasMethod(this._capsSession, "GetStateSnapshot") ? this._capsSession.GetStateSnapshot() : Map()
    return Map("activeContext", this.GetActiveContext(), "contexts", this._cloneValue(this._contexts), "held", this.GetHeldSnapshot(), "heldMask", this.GetHeldMask(), "releaseGuards", this._releaseGuards.Clone(), "overviewOpen", this._overviewOpen, "openingKeys", this._openingKeys.Clone(), "session", sessionState)
  }

  _handleGeneric(keyId, isDown, nowMs, repeated:=false, heldSnapshot:=0) {
    if (!isDown) {
      for runtimeId, binding in this._releaseBindings.Clone() {
        releaseKey := binding["prefixKey"] != "" ? binding["prefixKey"] : keyId
        if (keyId = releaseKey && this._bindingContainsKey(binding, keyId) && this._contextExists(binding["contextToken"])) {
          this._releaseBindings.Delete(runtimeId)
          this._dispatchActions([binding["action"]])
        }
      }
    }
    for runtimeId, binding in this._committedBindings.Clone() {
      if (!this._bindingMatches(binding, this._heldKeys))
        this._committedBindings.Delete(runtimeId)
    }
    binding := this._selectBinding(keyId, heldSnapshot is Map ? heldSnapshot : this._heldKeys, false)
    if (!IsObject(binding)) {
      this._pendingBinding := 0
      return
    }
    runtimeId := binding["runtimeId"]
    if (repeated && (!binding["repeat"] || !this._committedBindings.Has(runtimeId)))
      return
    if (binding["trigger"] = "release") {
      if (isDown)
        this._releaseBindings[runtimeId] := binding
    } else if (binding["trigger"] = "stable-hold") {
      if (!this._committedBindings.Has(runtimeId) && (!IsObject(this._pendingBinding) || this._pendingBinding["binding"]["runtimeId"] != runtimeId))
        this._pendingBinding := Map("binding", binding, "deadline", nowMs + binding["stableMs"])
    } else if (isDown && (!this._committedBindings.Has(runtimeId) || binding["repeat"])) {
      this._pendingBinding := 0
      this._committedBindings[runtimeId] := binding
      this._dispatchActions([binding["action"]])
    }
  }

  _selectBinding(keyId, heldSnapshot, allowPartial, systemOnly:=false) {
    selectedBinding := 0
    selectedPriority := -1
    selectedSpecificity := -1
    for context in this._contexts {
      if (IsObject(context["activeWhen"]) && !context["activeWhen"].Call())
        continue
      if (systemOnly && context["id"] != "workspace-system")
        continue
      if (this._openingKeys.Count && InStr(context["id"], "overview-") = 1)
        continue
      priority := this._contextPriority(context["id"])
      for binding in context["bindings"] {
        if (!this._bindingContainsKey(binding, keyId))
          continue
        if (keyId = binding["prefixKey"] && !binding.Get("consumePrefix", false))
          continue
        if (!this._bindingMatches(binding, heldSnapshot, allowPartial, keyId))
          continue
        specificity := binding["requiredSuffixKeys"].Length + (binding["prefixKey"] != "")
        sameContext := IsObject(selectedBinding) && selectedBinding["contextToken"] = context["token"]
        if (priority > selectedPriority || (priority = selectedPriority && (!sameContext || specificity > selectedSpecificity))) {
          selectedBinding := binding
          selectedPriority := priority
          selectedSpecificity := specificity
        }
      }
    }
    return selectedBinding
  }

  _bindingMatches(binding, heldSnapshot, allowPartial:=false, eventKey:="") {
    if (binding.Get("withoutModifiers", false)) {
      for modifierKey in AKInputRouter.MODIFIER_KEYS {
        if (heldSnapshot.Get(modifierKey, false))
          return false
      }
    }
    ; exactModifiers: these modifier families ("alt", "ctrl", "shift", "win") are held, and no other family is held.
    if (binding.Has("exactModifiers")) {
      for family in ["alt", "ctrl", "shift", "win"] {
        wanted := false
        for modifierKey in binding["exactModifiers"]
          wanted := wanted || modifierKey = family
        if (this._isHeld(family, heldSnapshot) != wanted)
          return false
      }
    }
    prefixKey := binding["prefixKey"]
    if (prefixKey != "" && !this._isHeld(prefixKey, heldSnapshot))
      return false
    for keyId in binding["requiredSuffixKeys"] {
      if (!allowPartial && !this._isHeld(keyId, heldSnapshot))
        return false
      if (this._isHeld(keyId, heldSnapshot) && keyId != eventKey && prefixKey != "" && this._keyOrder.Get(keyId, 0) <= this._keyOrder.Get(prefixKey, 0))
        return false
    }
    return true
  }

  _bindingContainsKey(binding, keyId) {
    if (binding["prefixKey"] = keyId)
      return true
    for suffixKey in binding["requiredSuffixKeys"] {
      if (suffixKey = keyId)
        return true
    }
    return false
  }

  _bindingConsumes(binding) {
    return binding["consume"] && !binding["passThrough"]
  }

  _normalizeBinding(binding, contextToken, bindingIndex, contextId) {
    if (!(binding is Map))
      throw TypeError("Input binding must be a Map")
    normalized := binding.Clone()
    suffixKeys := binding.Get("requiredSuffixKeys", binding.Has("key") ? [binding["key"]] : [])
    if (!(suffixKeys is Array) || !suffixKeys.Length)
      throw ValueError("Input binding requires suffix keys")
    normalized["requiredSuffixKeys"] := []
    for keyId in suffixKeys
      normalized["requiredSuffixKeys"].Push(AKInputRouter.NormalizeKeyId(keyId))
    normalized["prefixKey"] := AKInputRouter.NormalizeKeyId(binding.Get("prefixKey", ""))
    normalized["trigger"] := binding.Get("trigger", "down")
    if (normalized["trigger"] != "down" && normalized["trigger"] != "release" && normalized["trigger"] != "stable-hold")
      throw ValueError("Unknown input binding trigger")
    normalized["stableMs"] := binding.Get("stableMs", 100)
    normalized["consume"] := !!binding.Get("consume", true)
    normalized["passThrough"] := !!binding.Get("passThrough", false)
    normalized["repeat"] := !!binding.Get("repeat", false)
    normalized["action"] := binding.Get("action", "")
    normalized["contextToken"] := contextToken
    normalized["contextId"] := contextId
    normalized["runtimeId"] := contextToken ":" bindingIndex
    return normalized
  }

  _isBlocked() {
    if (!this._enabled || this._blockedReasons.Count)
      return true
    for context in this._contexts {
      if (context["id"] = "hotkey-recording")
        return true
    }
    return false
  }

  _contextPriority(contextId) {
    return contextId = "workspace-system" ? 3 : contextId = "workspace-layer" ? 2 : 1
  }

  _contextExists(contextToken) {
    for context in this._contexts {
      if (context["token"] = contextToken)
        return true
    }
    return false
  }

  _clearBindingStateForContext(contextToken) {
    if (IsObject(this._pendingBinding) && this._pendingBinding["binding"]["contextToken"] = contextToken)
      this._pendingBinding := 0
    for runtimeId, binding in this._releaseBindings.Clone() {
      if (binding["contextToken"] = contextToken)
        this._releaseBindings.Delete(runtimeId)
    }
    for runtimeId, binding in this._committedBindings.Clone() {
      if (binding["contextToken"] = contextToken)
        this._committedBindings.Delete(runtimeId)
    }
  }

  _seedPhysicalSnapshot(physicalSnapshot, eventKey) {
    if (!(physicalSnapshot is Map))
      return
    snapshot := this._normalizeSnapshot(physicalSnapshot)
    for keyId in snapshot {
      if (keyId != eventKey && !this._heldKeys.Has(keyId)) {
        this._heldKeys[keyId] := true
        this._keyOrder[keyId] := 0
      }
    }
  }

  _getEventSnapshot(physicalSnapshot, keyId, isDown) {
    snapshot := physicalSnapshot is Map ? this._normalizeSnapshot(physicalSnapshot) : this.GetHeldSnapshot()
    if (isDown)
      snapshot[keyId] := true
    else if (snapshot.Has(keyId))
      snapshot.Delete(keyId)
    return snapshot
  }

  _normalizeSnapshot(snapshot) {
    normalized := Map()
    for keyId, isDown in snapshot {
      if (isDown)
        normalized[AKInputRouter.NormalizeKeyId(keyId)] := true
    }
    return normalized
  }

  _setHeld(keyId, isDown) {
    if (isDown) {
      if (!this._heldKeys.Has(keyId) || this._keyOrder.Get(keyId, 0) = 0) {
        this._heldKeys[keyId] := true
        this._keyOrder[keyId] := this._nextKeyOrder
        this._nextKeyOrder += 1
      }
    } else {
      if (this._heldKeys.Has(keyId))
        this._heldKeys.Delete(keyId)
      if (this._keyOrder.Has(keyId))
        this._keyOrder.Delete(keyId)
    }
  }

  _isHeld(keyId, heldSnapshot) {
    if (keyId = "alt" || keyId = "ctrl" || keyId = "shift" || keyId = "win")
      return heldSnapshot.Has(keyId) || heldSnapshot.Has("l" keyId) || heldSnapshot.Has("r" keyId)
    return heldSnapshot.Has(keyId)
  }

  _repairOpeningKeys() {
    for keyId in this._openingKeys.Clone() {
      if (!this._heldKeys.Has(keyId))
        this._openingKeys.Delete(keyId)
    }
  }

  _dispatchActions(actions) {
    if (!(actions is Array))
      throw TypeError("Input session actions must be an Array")
    for action in actions {
      if (action != "")
        this._dispatchCallback.Call(action)
    }
  }

  _cloneValue(value) {
    if (value is Map) {
      cloned := Map()
      for keyName, item in value
        cloned[keyName] := this._cloneValue(item)
      return cloned
    }
    if (value is Array) {
      cloned := []
      for item in value
        cloned.Push(this._cloneValue(item))
      return cloned
    }
    return value
  }
}
