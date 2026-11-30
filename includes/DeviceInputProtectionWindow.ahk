class DeviceInputProtectionWindow {
  __New(owner) {
    this.owner := owner
    this.window := 0
    this.visible := false
  }

  Show(*) {
    this.visible := false
    groups := this.owner.groups
    devices := this.owner.devices
    groupRows := this.owner.groupRows
    targetGroup := this.owner.currentGroupId
    if (!groups.Has(targetGroup))
      return
    this.owner.DisableActions("Checking key protection. Actions are stopped.")
    this.owner.protection.Clear()
    if (this.window)
      this.window.Destroy()
    this.targetGroup := targetGroup
    this.primaryGroups := []
    labels := []
    for groupId, group in groups {
      if (groupId = this.targetGroup || !group.known)
        continue
      for pathKey in group.members {
        if (!devices.Has(pathKey))
          continue
        device := devices[pathKey]
        if (device.kind = "Keyboard" && device.identity.Get("physical", false)) {
          this.primaryGroups.Push(groupId)
          labels.Push(group.name " (#" groupRows.Get(groupId, 0) ")")
          break
        }
      }
    }
    this.window := Gui("+Owner" this.owner.home.Hwnd, "Main keyboard protection")
    this.window.SetFont("s10", "Segoe UI")
    this.window.OnEvent("Close", this.Hide.Bind(this))
    this.window.Add("Text", "w600 r2", "Target: " groups[this.targetGroup].name "`nChoose a separate main keyboard. It will remain outside device capture.")
    this.choice := this.window.Add("DropDownList", "xm w600", labels)
    if (labels.Length)
      this.choice.Choose(1)
    this.window.Add("Button", "xm w180", "Check main keyboard").OnEvent("Click", this._begin.Bind(this))
    this.status := this.window.Add("Text", "xm w600 r3", "No driver or device state has changed.")
    this.window.Add("Text", "xm w600 r4", "Ordinary-key filtering is not available in this version. K20 keeps its existing USB mode. This check only prepares main-keyboard protection. A supported filter driver with automatic recovery is required.")
    this.window.Add("Button", "xm w120", "Stop all input").OnEvent("Click", (*) => this.owner.Pause())
    this.visible := true
    this.window.Show()
  }

  Hide(*) {
    if (this.visible) {
      this.owner.DisableActions("Key protection closed. Click Start when ready.")
      this.owner.protection.Clear()
    }
    this.visible := false
    if (this.window)
      this.window.Hide()
  }

  _begin(*) {
    try {
      if (!this.choice.Value)
        throw Error("Connect a separate local keyboard first.")
      this.owner.protection.Begin(this.primaryGroups[this.choice.Value], this.targetGroup, this.owner.devices, this.owner.backend.sessionInfo.remote, A_TickCount)
    } catch Error as err {
      this.owner.protection.Clear(err.Message)
    }
    this.Flush()
  }

  Flush() {
    if (this.visible)
      this.status.Text := this.owner.protection.status
  }
}
