class DeviceInputBindings {
  __New(store, isActionAvailable) {
    this.store := store
    this.isActionAvailable := isActionAvailable
    this.target := Map()
    this.bindings := Map()
    this.devices := Map()
    this.enabled := false
    this.enabledSources := Map()
    this.pendingActions := []
    this.lastStatus := "Actions are off."
    this.loadError := ""
    try {
      root := this.store.Load()
      if (!(root is Map))
        throw Error("Invalid device bindings file")
      if (root.Get("schemaVersion", 0) = 1) {
        target := root.Get("target", 0)
        if (!(target is Map) || !(root.Get("bindings", 0) is Map))
          throw Error("Invalid K20 bindings file")
        if (target.Count) {
          converted := Map("path", target["path"], "id", target["usbInstanceId"], "profile", "k20", "layout", target["firmware"])
          this.devices[StrUpper(converted["path"])] := Map("target", converted, "bindings", root["bindings"])
        } else if (root["bindings"].Count) {
          throw Error("Bindings have no device identity")
        }
      } else if (root.Get("schemaVersion", 0) = 2 && root.Get("devices", 0) is Map) {
        this.devices := root["devices"]
      } else {
        throw Error("Invalid device bindings file version")
      }
      for pathKey, record in this.devices {
        if (!(record is Map) || !this._validTarget(record.Get("target", 0)) || !(record.Get("bindings", 0) is Map))
          throw Error("Invalid saved device")
        if (pathKey != StrUpper(record["target"]["path"]))
          throw Error("Saved device path does not match")
        for key, action in record["bindings"] {
          if (!this.IsTrigger(key) || !this._validAction(action))
            throw Error("Invalid device binding: " key)
        }
        HidUserProfile.Validate(record.Get("profile", HidUserProfile.Empty()))
      }
    } catch Error as err {
      this.devices := Map()
      this.loadError := err.Message
      this.lastStatus := "Cannot load bindings. " err.Message
    }
  }

  static ControlLabel(key) {
    if (RegExMatch(key, "^K20\.Button([0-9]+)\.(press|release)$", &buttonMatch))
      return "Button " buttonMatch[1] (buttonMatch[2] = "release" ? " released" : "")
    if (RegExMatch(key, "^K20\.Wheel(Positive|Negative)\.step$", &wheelMatch))
      return wheelMatch[1] = "Positive" ? "Wheel +" : "Wheel -"
    if (RegExMatch(key, "^Mouse\.Button([1-5])\.(press|release)$", &mouseMatch))
      return "Mouse button " mouseMatch[1] (mouseMatch[2] = "release" ? " released" : "")
    if (RegExMatch(key, "^Mouse\.(HorizontalWheel|Wheel)(Positive|Negative)\.step$", &mouseWheelMatch))
      return (mouseWheelMatch[1] = "Wheel" ? "Wheel" : "Horizontal wheel") (mouseWheelMatch[2] = "Positive" ? " +" : " -")
    if (RegExMatch(key, "^HID\.R([0-9A-F]+)\.P([0-9A-F]+)\.L([0-9A-F]+)\.U([0-9A-F]+)(.*)$", &hidMatch)) {
      page := Integer("0x" hidMatch[2])
      usage := Integer("0x" hidMatch[4])
      mediaNames := Map(0xB0, "Play", 0xB1, "Pause", 0xB5, "Next track", 0xB6, "Previous track", 0xB7, "Stop", 0xCD, "Play / pause", 0xE2, "Mute", 0xE9, "Volume up", 0xEA, "Volume down")
      axes := Map(0x30, "X axis", 0x31, "Y axis", 0x32, "Z axis", 0x33, "X rotation", 0x34, "Y rotation", 0x35, "Z rotation", 0x36, "Slider", 0x37, "Dial", 0x38, "Wheel", 0x39, "Hat switch")
      name := page = 9 ? "Button " usage : page = 12 ? mediaNames.Get(usage, "Media control " usage) : page = 1 ? axes.Get(usage, "Control " hidMatch[4]) : "Control " hidMatch[4]
      return name (InStr(hidMatch[5], ".Positive") ? " +" : InStr(hidMatch[5], ".Negative") ? " -" : InStr(hidMatch[5], ".release") ? " released" : "")
    }
    return key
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
    if (RegExMatch(key, "^(Custom\.[A-Za-z][A-Za-z0-9_]*|Axis\.[A-Za-z][A-Za-z0-9_]*)(\.(Positive|Negative))?\.(press|release|step)$"))
      return true
    return RegExMatch(key, "^(K20\.(Button(0[1-9]|1[0-9])\.(press|release)|Wheel(Positive|Negative)\.step)|Key\.SC[0-9A-F]{4}\.VK[0-9A-F]{2}\.E[0-3]\.(press|release)|Mouse\.(Button[1-5]\.(press|release)|(HorizontalWheel|Wheel)(Positive|Negative)\.step)|HID\.R[0-9A-F]{2}\.P[0-9A-F]{4}\.L[0-9A-F]{4}\.U[0-9A-F]{4}\.(press|release|(Positive|Negative)\.step))$") != 0
  }

  SelectPath(path) {
    record := this.devices.Get(StrUpper(path), Map("target", Map(), "bindings", Map()))
    this.target := record["target"]
    this.bindings := record["bindings"]
  }

  _validTarget(target) {
    if (!(target is Map))
      return false
    for field in ["path", "id", "profile", "layout"] {
      if (Type(target.Get(field, 0)) != "String" || target[field] = "")
        return false
    }
    return true
  }

  Matches(source) {
    target := this.devices.Get(StrUpper(source.Get("path", "")), Map()).Get("target", Map())
    if (!target.Count || !this._validTarget(source))
      return false
    for field in ["path", "id", "profile", "layout"] {
      if (target[field] != source[field])
        return false
    }
    return true
  }

  SaveBinding(source, key, action) {
    this.Disable("Assignments changed. Click Start when ready.")
    if (this.loadError != "")
      throw Error("Fix the bindings file before saving: " this.loadError)
    if (!this.IsTrigger(key))
      throw Error("Press a device button or turn a wheel first")
    clearing := Type(action) = "String" && action = ""
    if (!clearing && (!this._validAction(action) || !this.isActionAvailable.Call(DeviceInputBindings.ActionName(action))))
      throw Error("Choose an available Haribol action")
    if (!this._validTarget(source))
      throw Error("Start the selected device first")
    if (this.target.Count && !this.Matches(source))
      throw Error("The saved device identity or input format changed. Reconnect it to its previous port.")
    target := source.Clone()
    bindings := this.bindings.Clone()
    if (clearing) {
      if (bindings.Has(key))
        bindings.Delete(key)
    } else {
      bindings[key] := action
    }
    devices := this.devices.Clone()
    devices[StrUpper(target["path"])] := Map("target", target, "bindings", bindings, "profile", this.GetProfile(target["path"]))
    this.store.Save(devices)
    this.devices := devices
    this.target := target
    this.bindings := bindings
  }

  Enable(source) {
    bindings := this.devices.Get(StrUpper(source["path"]), Map("bindings", Map()))["bindings"]
    if (this.loadError != "" || !this.Matches(source) || !bindings.Count)
      throw Error("Save an assignment for the selected device before starting actions")
    for key, action in bindings {
      if (!this.isActionAvailable.Call(DeviceInputBindings.ActionName(action)))
        throw Error("Action is not available: " DeviceInputBindings.ActionName(action))
    }
    this.enabledSources[StrUpper(source["path"])] := source.Clone()
    this.enabled := true
    this.lastStatus := "Running. Your device assignments are active."
  }

  Disable(reason, path := "") {
    if (path = "") {
      this.enabledSources := Map()
      this.pendingActions := []
    } else {
      pathKey := StrUpper(path)
      if (this.enabledSources.Has(pathKey))
        this.enabledSources.Delete(pathKey)
      remaining := []
      for request in this.pendingActions {
        if (StrUpper(request.source["path"]) != pathKey)
          remaining.Push(request)
      }
      this.pendingActions := remaining
    }
    this.enabled := this.enabledSources.Count > 0
    this.lastStatus := reason
  }

  Queue(control, source) {
    pathKey := StrUpper(source.Get("path", ""))
    if (!this.enabledSources.Has(pathKey) || control.synthetic || !this.Matches(source) || control.path != source["path"])
      return
    key := control.controlId "." control.state
    bindings := this.devices[pathKey]["bindings"]
    if (!bindings.Has(key))
      return
    if (this.pendingActions.Length >= 128) {
      this.Disable("Action queue is full. Actions stopped; enable them again when ready.")
      return
    }
    this.pendingActions.Push({key: key, action: bindings[key], source: source.Clone(), tick: control.tick})
  }

  TakeNext(sources, tick) {
    if (!this.enabled)
      return 0
    if (!this.pendingActions.Length)
      return 0
    request := this.pendingActions.RemoveAt(1)
    pathKey := StrUpper(request.source["path"])
    if (!sources.Has(pathKey) || !this.enabledSources.Has(pathKey) || !this.Matches(sources[pathKey])) {
      this.Disable("A device changed. Its actions stopped.", pathKey)
      return 0
    }
    if (tick - request.tick > 1000) {
      this.Disable("An input action expired. Actions stopped; enable them again when ready.")
      return 0
    }
    return request
  }

  GetProfile(path) {
    return this.devices.Get(StrUpper(path), Map()).Get("profile", HidUserProfile.Empty())
  }

  SaveProfile(source, definition) {
    if (this.loadError != "")
      throw Error("Cannot save the profile. " this.loadError)
    if (!this._validTarget(source))
      throw Error("Start the input and check its saved identity first")
    HidUserProfile.Validate(definition)
    pathKey := StrUpper(source["path"])
    if (this.devices.Has(pathKey) && !this.Matches(source))
      throw Error("The saved device identity changed")
    this.Disable("Profile changed. Click Start to use it.", pathKey)
    record := this.devices.Get(pathKey, Map("target", source.Clone(), "bindings", Map())).Clone()
    bindings := record["bindings"].Clone()
    labels := HidUserProfile(definition)
    for key in bindings.Clone() {
      if ((InStr(key, "Custom.") = 1 || InStr(key, "Axis.") = 1) && labels.Label(key) = "")
        bindings.Delete(key)
    }
    record["bindings"] := bindings
    record["profile"] := definition
    devices := this.devices.Clone()
    devices[pathKey] := record
    this.store.Save(devices)
    this.devices := devices
    this.SelectPath(pathKey)
  }
}
