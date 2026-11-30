class DeviceInputProtection {
  __New() {
    this.primaryPaths := Map()
    this.targetPaths := Map()
    this.primaryGroup := ""
    this.targetGroup := ""
    this.expected := [0x75, 0x76, 0x77]
    this.position := 1
    this.pressed := 0
    this.confirmedAt := 0
    this.startedAt := 0
    this.status := "Choose and check a separate main keyboard."
  }

  Begin(primaryGroup, targetGroup, devices, remote, tick) {
    this.Clear()
    if (remote)
      throw Error("Check the main keyboard in the local Windows session.")
    if (primaryGroup = "" || primaryGroup = targetGroup)
      throw Error("The main keyboard must be a different physical device.")
    for pathKey, device in devices {
      identity := device.identity
      if (identity["group"] = targetGroup && identity["known"] && identity.Get("physical", false))
        this.targetPaths[pathKey] := identity["id"]
      if (identity["group"] = primaryGroup && device.kind = "Keyboard" && identity["known"] && identity.Get("physical", false))
        this.primaryPaths[pathKey] := identity["id"]
    }
    if (!this.targetPaths.Count || !this.primaryPaths.Count)
      throw Error("A checked local keyboard and a known physical target are required.")
    this.primaryGroup := primaryGroup
    this.targetGroup := targetGroup
    this.startedAt := tick
    this.status := "On the main keyboard, press and release F6, then F7, then F8."
  }

  Observe(device, event) {
    pathKey := StrUpper(device.path)
    if (!this.startedAt || !this.primaryPaths.Has(pathKey))
      return
    if (!this._matchesIdentity(device, this.primaryPaths[pathKey], this.primaryGroup, true)) {
      this.Clear("Main keyboard lost or changed. Input blocking must be released.")
      return
    }
    if (this.confirmedAt || event.kind != "Keyboard")
      return
    if (event.tick < this.startedAt || event.tick - this.startedAt > 30000) {
      this.Clear("Main keyboard check expired. Start it again.")
      return
    }
    if (event.flags & 1) {
      if (this.pressed != event.virtualKey)
        return
      this.pressed := 0
      this.position += 1
      if (this.position > this.expected.Length) {
        this.confirmedAt := event.tick
        this.status := "Main keyboard checked. A filter driver must also pass the recovery checks before blocking can start."
      }
    } else if (!this.pressed) {
      if (event.virtualKey = this.expected[this.position])
        this.pressed := event.virtualKey
      else {
        this.position := 1
        this.status := "Start again: press and release F6, F7, then F8 on the main keyboard."
      }
    }
  }

  Refresh(devices, remote, tick) {
    if (!this.startedAt)
      return
    for pathKey, instanceId in this.primaryPaths {
      if (remote || !devices.Has(pathKey) || !this._matchesIdentity(devices[pathKey], instanceId, this.primaryGroup, true)) {
        this.Clear("Main keyboard lost or changed. Input blocking must be released.")
        return
      }
    }
    for pathKey, instanceId in this.targetPaths {
      if (!devices.Has(pathKey) || !this._matchesIdentity(devices[pathKey], instanceId, this.targetGroup)) {
        this.Clear("Target input lost or changed. Check the main keyboard again.")
        return
      }
    }
    if (tick < (this.confirmedAt ? this.confirmedAt : this.startedAt) || tick - (this.confirmedAt ? this.confirmedAt : this.startedAt) > 30000)
      this.Clear("Main keyboard check expired. Check it again before starting a trial.")
  }

  Clear(reason := "Main keyboard is not checked.") {
    this.primaryPaths := Map()
    this.targetPaths := Map()
    this.primaryGroup := ""
    this.targetGroup := ""
    this.confirmedAt := 0
    this.startedAt := 0
    this.position := 1
    this.pressed := 0
    this.status := reason
  }

  _matchesIdentity(device, instanceId, group, keyboard := false) {
    identity := device.identity
    return (!keyboard || device.kind = "Keyboard") && identity["id"] = instanceId && identity["group"] = group && identity.Get("known", false) && identity.Get("physical", false)
  }
}
