class DeviceInputSessions {
  __New(backend, k20Mode, bindings, onControl, onError) {
    this.backend := backend
    this.k20Mode := k20Mode
    this.bindings := bindings
    this.onControl := onControl
    this.onError := onError
    this.active := Map()
  }

  Start(device) {
    pathKey := StrUpper(device.path)
    if (this.active.Has(pathKey)) {
      this.active[pathKey].armPending := true
      return this.active[pathKey]
    }
    identity := this.backend.ReadIdentity(device.path)
    parser := 0
    try {
      definition := this.bindings ? this.bindings.GetProfile(device.path) : HidUserProfile.Empty()
      userProfile := HidUserProfile(definition)
      isK20 := this.k20Mode.IsCandidate(device)
      route := device.rawAvailable ? "raw" : "direct"
      profileId := StrLower(device.kind)
      layout := device.ids ":" device.kind ":" device.usagePage ":" device.usage
      if (isK20) {
        route := "direct"
        if (this.k20Mode.restoreRequired)
          this.k20Mode.ResumeReading(device)
        else
          this.k20Mode.EnableRaw(device)
        if (!this.backend.hidBackend.HasReader(device.path))
          throw Error(this.k20Mode.status)
        source := Map("path", device.path, "id", this.k20Mode.usbInstanceId, "profile", "k20", "layout", this.k20Mode.firmware)
        profile := K20InputProfile(device.path)
        description := source["layout"]
      } else {
        if (!device.rawAvailable || (device.kind != "Keyboard" && device.kind != "Mouse")) {
          parser := WindowsHidReportParser(device.path, true)
          layout .= ":" parser.signature
          profileId := "hid"
        }
        source := Map("path", device.path, "id", identity["id"], "profile", profileId, "layout", layout)
        profile := DeviceInputProfile(device.path)
        description := parser ? parser.description : layout
        if (route = "direct" && !this.backend.hidBackend.StartReading(device.path))
          throw Error("Cannot read " device.name ". Open Diagnostics to see the read error.")
      }
      session := {source: source, device: device, identity: identity, groupId: identity["group"], route: route, profile: profile, parser: parser, user: userProfile}
      session.k20 := isK20
      session.description := description
      session.lastReport := 0
      session.rawReports := []
      session.lastValue := ""
      session.invalidProfile := definition["fields"].Length && definition.Get("match", "") != description
      session.requiresProfile := parser && !parser.bindable && !definition["fields"].Length && !definition["axes"].Length
      session.armPending := true
      this.active[pathKey] := session
      return session
    } catch Error as err {
      if (parser)
        parser.Close()
      this.backend.hidBackend.StopReading("Input start failed", device.path)
      throw err
    }
  }

  Stop(path := "", reason := "Device input stopped") {
    for pathKey, session in this.active.Clone() {
      if (path != "" && pathKey != StrUpper(path))
        continue
      this.active.Delete(pathKey)
      if (this.bindings)
        this.bindings.Disable(reason, pathKey)
      for control in session.profile.Reset(A_TickCount, reason)
        this.onControl.Call(control, session.source)
      for control in session.user.Reset(session.source["path"], A_TickCount, reason)
        this.onControl.Call(control, session.source)
      if (session.parser)
        session.parser.Close()
      this.backend.hidBackend.StopReading(reason, pathKey)
    }
  }

  Observe(event, entry) {
    if (!entry)
      return false
    pathKey := StrUpper(entry.device.path)
    if (!this.active.Has(pathKey))
      return false
    session := this.active[pathKey]
    if ((event.kind = "Direct HID") != (session.route = "direct"))
      return true
    try {
      event.path := entry.device.path
      if (event.HasOwnProp("reportData")) {
        session.lastReport := event.reportData
        session.rawReports.Push(event.tick " | " event.details)
        if (session.rawReports.Length > 120)
          session.rawReports.RemoveAt(1)
      }
      if (session.invalidProfile)
        return true
      if (session.k20) {
        controls := session.profile.Decode(event.reportData, event.tick)
        if (!controls)
          return false
      } else {
        parsed := 0
        if (session.parser) {
          if (session.user.definition["fields"].Length)
            parsed := session.user.Decode(event.reportData)
          else
            parsed := session.parser.Decode(event.reportData, event.reportLength)
        }
        controls := session.profile.Decode(event, parsed)
      }
      for control in controls {
        if (control.state = "value")
          session.lastValue := control.controlId
        for mapped in session.user.ApplyAxes(control)
          this.onControl.Call(mapped, session.source)
      }
      return true
    } catch Error as err {
      this.Stop(pathKey, "Input format error")
      this.onError.Call(pathKey, err.Message)
      return true
    }
  }

  Sources() {
    sources := Map()
    for pathKey, session in this.active
      sources[pathKey] := session.source
    return sources
  }

  Arm() {
    if (!this.bindings || A_IsSuspended)
      return
    for pathKey, session in this.active {
      if (!session.armPending || session.invalidProfile || session.requiresProfile)
        continue
      held := session.k20 ? session.profile.buttons : session.profile.held.Count
      if (held || session.user.held.Count)
        continue
      session.armPending := false
      record := this.bindings.devices.Get(pathKey, Map("bindings", Map()))
      if (!record["bindings"].Count)
        continue
      try this.bindings.Enable(session.source)
      catch Error as err
        this.onError.Call(pathKey, err.Message)
    }
  }

  Disarm() {
    for pathKey, session in this.active
      session.armPending := false
  }

  Refresh(devices) {
    for pathKey, session in this.active.Clone() {
      if (!devices.Has(pathKey) || devices[pathKey].identity["id"] != session.identity["id"] || devices[pathKey].identity["group"] != session.groupId || (session.route = "direct" && !this.backend.hidBackend.HasReader(pathKey)))
        this.Stop(pathKey, "Input disconnected")
    }
  }
}
