class DeviceInputBindings {
  __New(store, isActionAvailable) {
    this.store := store
    this.isActionAvailable := isActionAvailable
    this.target := Map()
    this.bindings := Map()
    this.enabled := false
    this.pendingActions := []
    this.lastStatus := "Actions are off."
    this.loadError := ""
    try {
      root := this.store.Load()
      if (!(root is Map) || root.Get("schemaVersion", 0) != 1 || !(root.Get("target", 0) is Map) || !(root.Get("bindings", 0) is Map))
        throw Error("Invalid device bindings file")
      target := root["target"]
      if (target.Count) {
        for field in ["path", "usbInstanceId", "firmware"] {
          if (Type(target.Get(field, 0)) != "String" || target[field] = "")
            throw Error("Missing or invalid device identity in bindings file: " field)
        }
      }
      for key, action in root["bindings"] {
        if (!this.IsTrigger(key) || !this._validAction(action))
          throw Error("Invalid device binding: " key)
      }
      if (!target.Count && root["bindings"].Count)
        throw Error("Bindings have no device identity")
      this.target := target
      this.bindings := root["bindings"]
    } catch Error as err {
      this.loadError := err.Message
      this.lastStatus := "Cannot load bindings. " err.Message
    }
  }

  static ControlLabel(key) {
    if (RegExMatch(key, "^K20\.Button([0-9]+)\.(press|release)$", &buttonMatch))
      return "Button " buttonMatch[1] (buttonMatch[2] = "release" ? " released" : "")
    return key = "K20.WheelPositive.step" ? "Wheel +" : "Wheel -"
  }

  static ActionName(action) {
    return action is Map ? action["name"] : RegExReplace(action, "\(.*$", "")
  }

  static ActionText(action) {
    return action is Map ? action["name"] " " jsongo.Stringify(action["params"]) : action
  }

  _validAction(action) {
    if (Type(action) = "String")
      return Trim(action) != "" && !RegExMatch(action, "[\r\n]")
    if (!(action is Map) || Type(action.Get("name", 0)) != "String" || !RegExMatch(action["name"], "^[A-Za-z_][A-Za-z0-9_]*$") || !(action.Get("params", 0) is Array))
      return false
    for value in action["params"] {
      if (IsObject(value))
        return false
    }
    return true
  }

  IsTrigger(key) {
    return RegExMatch(key, "^K20\.(Button(0[1-9]|1[0-9])\.(press|release)|Wheel(Positive|Negative)\.step)$") != 0
  }

  Matches(mode) {
    return this.target.Count && this.target["path"] = mode.targetPath && this.target["usbInstanceId"] = mode.usbInstanceId && this.target["firmware"] = mode.firmware
  }

  SaveBinding(mode, key, action) {
    this.Disable("Assignments changed. Click Start when ready.")
    if (this.loadError != "")
      throw Error("Fix the bindings file before saving: " this.loadError)
    if (!this.IsTrigger(key))
      throw Error("Select a K20 control event")
    clearing := Type(action) = "String" && action = ""
    if (!clearing && (!this._validAction(action) || !this.isActionAvailable.Call(DeviceInputBindings.ActionName(action))))
      throw Error("Choose an available Haribol action")
    if (this.target.Count && !this.Matches(mode))
      throw Error("Saved bindings belong to another device, USB port, or firmware. Reconnect the saved K20 before editing them.")
    target := Map("path", mode.targetPath, "usbInstanceId", mode.usbInstanceId, "firmware", mode.firmware)
    if (target["path"] = "" || target["usbInstanceId"] = "" || !RegExMatch(target["firmware"], "^HUION_T21h_[0-9]{6}$"))
      throw Error("Check the selected K20 firmware first")
    bindings := this.bindings.Clone()
    if (clearing) {
      if (bindings.Has(key))
        bindings.Delete(key)
    } else {
      bindings[key] := action
    }
    this.store.Save(target, bindings)
    this.target := target
    this.bindings := bindings
  }

  Enable(mode) {
    if (this.loadError != "" || !this.Matches(mode) || !this.bindings.Count)
      throw Error("Save bindings for the checked K20 before enabling actions")
    for key, action in this.bindings {
      if (!this.isActionAvailable.Call(DeviceInputBindings.ActionName(action)))
        throw Error("Action is not available: " DeviceInputBindings.ActionName(action))
    }
    this.pendingActions := []
    this.enabled := true
    this.lastStatus := "Saved K20 actions are active."
  }

  Disable(reason) {
    this.enabled := false
    this.pendingActions := []
    this.lastStatus := reason
  }

  Queue(control, mode) {
    if (!this.enabled || control.synthetic || !this.Matches(mode) || control.path != mode.targetPath)
      return
    key := control.controlId "." control.state
    if (!this.bindings.Has(key))
      return
    if (this.pendingActions.Length >= 128) {
      this.Disable("Action queue is full. Actions stopped; enable them again when ready.")
      return
    }
    this.pendingActions.Push({key: key, action: this.bindings[key], tick: control.tick})
  }

  TakeNext(mode, tick) {
    if (!this.enabled)
      return 0
    if (!this.Matches(mode)) {
      this.Disable("The checked device changed. Actions stopped.")
      return 0
    }
    if (!this.pendingActions.Length)
      return 0
    request := this.pendingActions.RemoveAt(1)
    if (tick - request.tick > 1000) {
      this.Disable("An input action expired. Actions stopped; enable them again when ready.")
      return 0
    }
    return request
  }
}
