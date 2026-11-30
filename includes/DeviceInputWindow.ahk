#Include WindowsHidInputBackend.ahk
#Include WindowsRawInputBackend.ahk
#Include WindowsK20ModeBackend.ahk
#Include K20InputProfile.ahk
#Include DeviceInputProfile.ahk
#Include WindowsHidReportParser.ahk
#Include WindowsDeviceInputBindingStore.ahk
#Include DeviceInputBindings.ahk
#Include DeviceInputBindingsWindow.ahk
#Include HidUserProfile.ahk
#Include DeviceInputSessions.ahk
#Include HidProfileWindow.ahk
#Include DeviceInputProtection.ahk
#Include DeviceInputProtectionWindow.ahk

class DeviceInputWindow {
  __New(app := 0) {
    this.app := app
    this.bindings := 0
    this.sessions := 0
    this.profileEditor := 0
    this.protection := DeviceInputProtection()
    this.protectionWindow := 0
    this.groups := Map()
    this.groupRows := Map()
    this.homeGroups := []
    this.currentGroupId := ""
    this.pendingSessionErrors := Map()
    this.assignmentPaths := []
    this.bindingEditor := 0
    this.devices := Map()
    this.entries := []
    this.entriesByPath := Map()
    this.entriesByHandle := Map()
    this.pendingEntryUpdates := Map()
    this.hasSnapshot := false
    this.captureActive := false
    this.captureRoute := "raw"
    this.findMode := ""
    this.findBaseline := Map()
    this.filterPath := ""
    this.pendingEvents := []
    this.k20Profile := 0
    this.source := Map()
    this.lastInputLabel := ""
    this.lastInputPath := ""
    this.k20RawReports := []
    this.droppedEvents := 0
    this.cleanedUp := false
    this.assignmentKeys := []
    this.homeDeviceSignature := ""
    this.updatingHome := false
    this.currentHomePath := ""
    this._createHome()
    this.window := Gui("+Owner" this.home.Hwnd " +Resize +MinSize760x620", "Device input diagnostics")
    this.window.MarginX := 12
    this.window.MarginY := 12
    this.window.SetFont("s9", "Segoe UI")
    this.window.OnEvent("Close", this._hideDiagnostics.Bind(this))
    this.instructions := this.window.Add("Text", "w860 r2", "Find by unplug: click the button, unplug your device, then reconnect it. Select a marked row and click Watch selected.")
    this.window.Add("Button", "xm w100", "Refresh devices").OnEvent("Click", this._Refresh.Bind(this))
    this.window.Add("Button", "x+8 w140", "Find by unplug").OnEvent("Click", this._FindByUnplug.Bind(this))
    this.window.Add("Button", "x+8 w140", "Find by button").OnEvent("Click", this._FindByButton.Bind(this))
    this.window.Add("Button", "x+8 w100", "Stop finding").OnEvent("Click", this._StopFinding.Bind(this))
    this.k20Button := this.window.Add("Button", "x+8 w120", "Restore K20 keys")
    this.k20Button.OnEvent("Click", this._ShowK20Mode.Bind(this))
    this.inventoryStatus := this.window.Add("Text", "xm w860", "Reading devices...")
    this.sessionStatus := this.window.Add("Text", "xm w860 r2", "Reading Windows session...")
    this.includeMouse := this.window.Add("Checkbox", "xm", "Include mouse input")
    this.includeMovement := this.window.Add("Checkbox", "x+20", "Include mouse movement")
    this.deviceList := this.window.Add("ListView", "xm w860 r8 -Multi NoSortHdr", ["#", "Device", "Input", "Connection", "Listed by", "Found by"])
    this.deviceList.OnEvent("ItemSelect", this._ShowDetails.Bind(this))
    this.window.Add("Button", "xm w115", "Watch selected").OnEvent("Click", this._WatchSelected.Bind(this))
    this.window.Add("Button", "x+8 w70", "Watch all").OnEvent("Click", this._WatchAll.Bind(this))
    this.window.Add("Button", "x+8 w95", "Read HID").OnEvent("Click", this._ReadHidSelected.Bind(this))
    this.captureButton := this.window.Add("Button", "x+8 w110", "Start recording")
    this.captureButton.OnEvent("Click", this._ToggleCapture.Bind(this))
    this.window.Add("Button", "x+8 w80", "Clear events").OnEvent("Click", this._Clear.Bind(this))
    this.window.Add("Button", "x+8 w80", "Copy report").OnEvent("Click", this._CopyReport.Bind(this))
    this.status := this.window.Add("Text", "xm w860 r2", "Choose Find by unplug or Find by button. Recording is paused. Normal input stays active.")
    this.bindingsStatus := this.window.Add("Text", "xm w860 r2", this.app ? "Actions are off." : "Action bindings are available from Haribol's tray menu > Device input.")
    this.details := this.window.Add("Edit", "xm w860 r3 ReadOnly -Wrap", "Select a row to see its device path and codes. One physical device can have several input rows.")
    this.eventList := this.window.Add("ListView", "xm w860 r10 NoSortHdr", ["Tick ms", "Device", "Kind", "Input"])
    for columnNumber, columnWidth in [40, 220, 110, 120, 120, 230]
      this.deviceList.ModifyCol(columnNumber, columnWidth)
    for columnNumber, columnWidth in [100, 250, 80, 500]
      this.eventList.ModifyCol(columnNumber, columnWidth)
    this.flushCallback := this._Flush.Bind(this)
    this.refreshCallback := this._Refresh.Bind(this)
    this.exitCallback := this._OnExit.Bind(this)
    this.backend := WindowsRawInputBackend(this._OnInput.Bind(this), this._OnDevicesChanged.Bind(this))
    this.k20Mode := WindowsK20ModeBackend(this.backend.hidBackend, this.backend.GetUsbDeviceInstanceId.Bind(this.backend), A_ScriptDir "\DeviceInputPrototype.k20-recovery.ini", this.backend.ReportError.Bind(this.backend))
    if (this.app) {
      SplitPath(this.app.GetConfigFilePath(), , &configDirectory)
      store := WindowsDeviceInputBindingStore((configDirectory = "" ? A_ScriptDir : configDirectory) "\device-input-bindings.json")
      this.bindings := DeviceInputBindings(store, this.app.IsActionAvailable.Bind(this.app))
      this.bindingEditor := DeviceInputBindingsWindow(this)
    }
    this.sessions := DeviceInputSessions(this.backend, this.k20Mode, this.bindings, this._queueControl.Bind(this), this._sessionError.Bind(this))
    if (this.app)
      this.profileEditor := HidProfileWindow(this)
    this.protectionWindow := DeviceInputProtectionWindow(this)
    this.dispatchCallback := this._dispatchBindings.Bind(this)
    this._CreateK20Window()
    OnExit(this.exitCallback)
    this.backend.Refresh()
    SetTimer(this.flushCallback, 200)
    SetTimer(this.refreshCallback, 1000)
    if (this.app)
      SetTimer(this.dispatchCallback, 25)
    this.window.OnEvent("Size", this._Resize.Bind(this))
    this.RefreshAssignments()
    this._updateHome()
    if (this.k20Mode.restoreRequired)
      this.homeStatus.Text := "K20 was used by Haribol. Select K20 buttons and click Start, or use Restore K20 keys."
    if (!this.k20Mode.recordReadable)
      this.homeStatus.Text := this.k20Mode.status
    this.home.Show()
    if (!this.app)
      this.status.Text := "Standalone observer. To assign actions, open Haribol's tray menu > Device input."
  }

  Show() {
    this.home.Show()
  }

  Pause() {
    this._PauseCapture("Device input paused")
    this.protection.Clear("Input stopped. Check the main keyboard again before blocking.")
    this.protectionWindow.Hide()
    if (this.bindingEditor)
      this.bindingEditor.Hide()
    if (this.profileEditor)
      this.profileEditor.Hide()
    this.status.Text := "Stopped. Click Start to use the selected device again."
    this.homeStatus.Text := this.status.Text
  }

  DisableActions(reason) {
    if (this.sessions)
      this.sessions.Disarm()
    if (this.bindings)
      this.bindings.Disable(reason)
  }

  HasInputSource() {
    return this.sessions && this.sessions.active.Has(this.currentHomePath) && !this.sessions.active[this.currentHomePath].invalidProfile && !this.sessions.active[this.currentHomePath].requiresProfile
  }

  SelectInputPath(path) {
    this.currentHomePath := StrUpper(path)
    this.source := this.sessions.active.Has(this.currentHomePath) ? this.sessions.active[this.currentHomePath].source : Map()
    if (this.bindings)
      this.bindings.SelectPath(path)
  }

  _sessionError(path, message) {
    this.pendingSessionErrors[path] := message
  }

  GetControlLabel(key, path := "") {
    pathKey := path = "" ? this.currentHomePath : StrUpper(path)
    if (this.bindings) {
      label := HidUserProfile(this.bindings.GetProfile(pathKey)).Label(key)
      if (label != "")
        return label
    }
    label := this.backend.GetControlLabel(key)
    return label != "" ? label : DeviceInputBindings.ControlLabel(key)
  }

  _showBindings(*) {
    if (this.bindingEditor && this.HasInputSource())
      this.bindingEditor.Show()
  }

  UseAssignments() {
    for pathKey, session in this.sessions.active
      session.armPending := true
    this._armAssignments()
  }

  _armAssignments() {
    if ((!this.bindingEditor || !this.bindingEditor.visible) && (!this.profileEditor || !this.profileEditor.visible) && (!this.protectionWindow || !this.protectionWindow.visible))
      this.sessions.Arm()
  }

  _dispatchBindings(*) {
    if (!this.bindings || !this.bindings.enabled)
      return
    startedTick := A_TickCount
    loop 8 {
      if (A_IsSuspended || !this.sessions.active.Count) {
        this.DisableActions("Input is not ready. Actions stopped.")
        return
      }
      request := this.bindings.TakeNext(this.sessions.Sources(), A_TickCount)
      if (!request)
        return
      result := request.action is Map ? this.app.RunActionWithResult(request.action["name"], true, request.action["params"]) : this.app.RunActionWithResult(request.action)
      this._QueueEvent({tick: A_TickCount, deviceName: "Haribol", kind: "Device action", details: request.key " -> " DeviceInputBindings.ActionText(request.action) " | " (result["ok"] ? "OK" : result.Get("error", "Failed"))})
      if (!result["ok"]) {
        this.DisableActions("A device action failed. Check the event list and Haribol Logs before enabling actions again.")
        return
      }
      if (A_TickCount - startedTick >= 8)
        return
    }
  }

  _createHome() {
    this.home := Gui(, this.app ? "Haribol - Device input" : "Device input viewer")
    this.home.SetFont("s10", "Segoe UI")
    this.home.OnEvent("Close", this._Close.Bind(this))
    this.home.OnEvent("Escape", this._Close.Bind(this))
    this.home.Add("Text", "w560", "Device")
    this.homeDevice := this.home.Add("DropDownList", "xm w560 r6")
    this.homeDevice.OnEvent("Change", this._changeHomeDevice.Bind(this))
    this.home.Add("Button", "xm w110", "Refresh").OnEvent("Click", this._Refresh.Bind(this))
    this.homeStart := this.home.Add("Button", "xm y+12 w110 Default", "Start")
    this.homeStart.OnEvent("Click", this._startHome.Bind(this))
    this.homeStop := this.home.Add("Button", "x+8 w110", "Stop all")
    this.homeStop.OnEvent("Click", (*) => this.Pause())
    this.home.Add("Button", "x+8 w110", "Stop device").OnEvent("Click", this._stopGroup.Bind(this))
    this.homeStatus := this.home.Add("Text", "xm w560 r3", "Choose a device, then click Start.")
    this.homeHint := this.home.Add("Text", "xm w560 r2", "Normal keyboard and mouse input stays active. Choose only the device you want to assign.")
    this.homeInput := this.home.Add("Text", "xm w560", "Last input: none")
    this.home.Add("Text", "xm y+12 w560", this.app ? "Your assignments" : "Standalone viewer. Open Device input in Haribol to assign actions.")
    this.homeRows := this.home.Add("ListView", "xm w560 r7 -Multi NoSortHdr", ["Device input", "Action"])
    this.homeRows.ModifyCol(1, 155)
    this.homeRows.ModifyCol(2, 380)
    this.homeRows.OnEvent("DoubleClick", this._editAssignment.Bind(this))
    this.homeRows.OnEvent("ItemSelect", this._updateHome.Bind(this))
    this.homeAdd := this.home.Add("Button", "xm w145", "Add assignment")
    this.homeAdd.OnEvent("Click", this._showBindings.Bind(this))
    this.homeEdit := this.home.Add("Button", "x+8 w100", "Change")
    this.homeEdit.OnEvent("Click", this._editAssignment.Bind(this))
    this.homeRemove := this.home.Add("Button", "x+8 w100", "Remove")
    this.homeRemove.OnEvent("Click", this._removeAssignment.Bind(this))
    this.homeProfiles := this.home.Add("Button", "x+8 w100", "Profiles...")
    this.homeProfiles.OnEvent("Click", this._showProfiles.Bind(this))
    this.homeRestore := this.home.Add("Button", "xm y+18 w175", "Restore K20 keys")
    this.homeRestore.OnEvent("Click", this._ShowK20Mode.Bind(this))
    this.home.Add("Button", "x+8 w120", "Diagnostics...").OnEvent("Click", this._showDiagnostics.Bind(this))
    this.home.Add("Button", "x+8 w160", "Key protection...").OnEvent("Click", (*) => this.protectionWindow.Show())
  }

  _updateHome(*) {
    if (this.updatingHome)
      return
    priorCritical := A_IsCritical
    Critical("On")
    this.updatingHome := true
    try this._renderHome(this.devices)
    finally {
      this.updatingHome := false
      Critical(priorCritical)
    }
  }

  _renderHome(devices) {
    groups := Map()
    for pathKey, device in devices {
      if (!device.rawAvailable && (!device.hid || !device.hid.inputBytes))
        continue
      groupId := device.identity["group"]
      if (!groups.Has(groupId)) {
        if (!this.groupRows.Has(groupId))
          this.groupRows[groupId] := this.groupRows.Count + 1
        groups[groupId] := {id: groupId, name: device.name, members: [], known: device.identity["known"]}
      }
      groups[groupId].members.Push(pathKey)
      if (this.k20Mode.IsCandidate(device))
        groups[groupId].name := device.name
    }
    this.groups := groups
    signature := ""
    for groupId, group in groups {
      signature .= groupId ":" group.name ":"
      for pathKey in group.members
        signature .= pathKey ";"
    }
    if (signature != this.homeDeviceSignature) {
      this.homeDeviceSignature := signature
      this.homeGroups := []
      labels := [groups.Count ? "Choose a device" : "No devices found. Connect a device and click Refresh."]
      selectedRow := 1
      k20Groups := []
      for groupId, group in groups {
        this.homeGroups.Push(groupId)
        labels.Push(group.name " (#" this.groupRows[groupId] ", " group.members.Length " inputs)")
        if (groupId = this.currentGroupId)
          selectedRow := this.homeGroups.Length + 1
        for pathKey in group.members {
          if (this.k20Mode.IsCandidate(devices[pathKey])) {
            k20Groups.Push(this.homeGroups.Length + 1)
            break
          }
        }
      }
      if (this.currentGroupId = "" && k20Groups.Length = 1)
        selectedRow := k20Groups[1]
      this.homeDevice.Delete()
      this.homeDevice.Add(labels)
      this.homeDevice.Choose(selectedRow)
    } else if (!this.homeDevice.Value) {
      this.homeDevice.Add(["No devices found. Connect a device and click Refresh."])
      this.homeDevice.Choose(1)
    }
    groupId := this.homeDevice.Value > 1 ? this.homeGroups[this.homeDevice.Value - 1] : ""
    if (groupId != this.currentGroupId)
      this._changeHomeDevice()
    this.homeStart.Enabled := groupId != "" && !A_IsSuspended
    this.homeStop.Enabled := this.sessions.active.Count > 0 || this.captureActive
    this.homeAdd.Enabled := !!this.app && this.HasInputSource()
    this.homeEdit.Enabled := this.homeAdd.Enabled && this.homeRows.GetNext() > 0
    this.homeRemove.Enabled := this.homeEdit.Enabled
    this.homeProfiles.Enabled := !!this.app && groupId != ""
    this.homeRestore.Enabled := this.k20Mode.restoreRequired
    if (this.lastInputLabel != "")
      this.homeInput.Text := "Last input: " this.GetControlLabel(this.lastInputLabel, this.lastInputPath)
  }

  _changeHomeDevice(*) {
    if (this.bindingEditor)
      this.bindingEditor.Hide()
    this.currentGroupId := this.homeDevice.Value > 1 ? this.homeGroups[this.homeDevice.Value - 1] : ""
    devices := this.devices
    group := this.groups.Get(this.currentGroupId, 0)
    path := ""
    if (group) {
      for pathKey in group.members {
        if (!devices.Has(pathKey))
          continue
        if (path = "" || this.sessions.active.Has(pathKey))
          path := pathKey
        if (this.k20Mode.IsCandidate(devices[pathKey])) {
          path := pathKey
          break
        }
      }
      for pathKey in group.members {
        session := this.sessions.active.Get(pathKey, 0)
        if (session && !session.requiresProfile && !session.invalidProfile) {
          path := pathKey
          break
        }
      }
    }
    this.SelectInputPath(path)
    this.RefreshAssignments()
    this.lastInputLabel := ""
    this.homeInput.Text := "Last input: none"
    this.homeHint.Text := "Start adds this device. Other running devices stay active. Stop all stops every input."
  }

  _stopGroup(*) {
    group := this.groups.Get(this.currentGroupId, 0)
    if (!group)
      return
    for pathKey in group.members
      this.sessions.Stop(pathKey)
    this.source := Map()
    this.homeStatus.Text := "Selected device stopped. Other devices stay active."
  }

  _showProfiles(*) {
    group := this.groups.Get(this.currentGroupId, 0)
    if (this.profileEditor && group)
      this.profileEditor.Show(group)
  }

  _deviceRole(device) {
    if (this.k20Mode.IsCandidate(device))
      return "K20 buttons"
    if (this._IsMouse(device))
      return "Mouse"
    if (device.kind = "Keyboard")
      return device.kind
    return device.usagePage = 12 ? "Media buttons" : device.usagePage >= 0xFF00 ? "Custom HID" : "HID buttons / controls"
  }

  _startHome(*) {
    group := this.groups.Get(this.currentGroupId, 0)
    devices := this.devices
    if (!group || A_IsSuspended)
      return
    if (this.captureActive)
      this._PauseCapture("Leaving diagnostics capture")
    k20Path := ""
    for pathKey in group.members {
      if (devices.Has(pathKey) && this.k20Mode.IsCandidate(devices[pathKey])) {
        k20Path := pathKey
        break
      }
    }
    failures := []
    started := 0
    for pathKey in group.members {
      if (k20Path != "" && pathKey != k20Path)
        continue
      device := devices.Get(pathKey, 0)
      if (!device)
        continue
      try {
        this.sessions.Start(device)
        started += 1
      } catch Error as err {
        failures.Push(this._deviceRole(device) ": " err.Message)
      }
    }
    if (k20Path != "")
      this.SelectInputPath(k20Path)
    else if (!this.sessions.active.Has(this.currentHomePath) || this.sessions.active[this.currentHomePath].requiresProfile || this.sessions.active[this.currentHomePath].invalidProfile) {
      for pathKey in group.members {
        if (this.sessions.active.Has(pathKey) && !this.sessions.active[pathKey].requiresProfile && !this.sessions.active[pathKey].invalidProfile) {
          this.SelectInputPath(pathKey)
          break
        }
      }
    }
    this.UseAssignments()
    this.RefreshAssignments()
    this.homeStatus.Text := started ? "Running: " this.sessions.active.Count " inputs. Click Add assignment to learn a button." : "No input started. Open Profiles or Diagnostics."
    if (failures.Length)
      this.homeStatus.Text .= "`n" failures[1]
    if (this.sessions.active.Has(this.currentHomePath) && this.sessions.active[this.currentHomePath].requiresProfile)
      this.homeStatus.Text .= "`nThis input needs a field or axis rule. Open Profiles."
    this._updateHome()
  }

  RefreshAssignments() {
    this.homeRows.Delete()
    this.assignmentKeys := []
    this.assignmentPaths := []
    if (!this.bindings)
      return
    labels := Map()
    for definition in this.app.GetAvailableActionDefinitions()
      labels[definition["action"]] := definition.Get("label", definition["action"])
    group := this.groups.Get(this.currentGroupId, 0)
    if (!group)
      return
    selectedPath := this.currentHomePath
    for pathKey in group.members {
      record := this.bindings.devices.Get(pathKey, Map("bindings", Map()))
      this.SelectInputPath(pathKey)
      for key, action in record["bindings"] {
        name := DeviceInputBindings.ActionName(action)
        this.assignmentKeys.Push(key)
        this.assignmentPaths.Push(pathKey)
        this.homeRows.Add("", this.GetControlLabel(key), labels.Get(name, name))
      }
    }
    this.SelectInputPath(selectedPath)
  }

  _editAssignment(*) {
    row := this.homeRows.GetNext()
    if (row && this.homeEdit.Enabled) {
      this.SelectInputPath(this.assignmentPaths[row])
      this.bindingEditor.Show(this.assignmentKeys[row])
    }
  }

  _removeAssignment(*) {
    row := this.homeRows.GetNext()
    if (!row || !this.homeRemove.Enabled)
      return
    try {
      this.DisableActions("Changing assignments")
      this.SelectInputPath(this.assignmentPaths[row])
      if (!this.HasInputSource())
        throw Error("Start this input before changing its assignment")
      this.bindings.SaveBinding(this.source, this.assignmentKeys[row], "")
      this.RefreshAssignments()
      this.UseAssignments()
    } catch Error as err {
      this.homeStatus.Text := err.Message
    }
  }

  _showDiagnostics(*) {
    this.window.Show("w900 h650")
  }

  _hideDiagnostics(*) {
    this.window.Hide()
  }

  _CreateK20Window() {
    this.k20Window := Gui("+Owner" this.home.Hwnd, "Restore K20 normal keys")
    this.k20Window.SetFont("s10", "Segoe UI")
    this.k20Window.OnEvent("Close", this._HideK20Mode.Bind(this))
    this.k20Window.OnEvent("Escape", this._HideK20Mode.Bind(this))
    this.k20Window.Add("Text", "w480 r6", "1. Unplug the K20 USB cable.`n2. Turn K20 off.`n3. Reconnect it to the same USB port and turn it on.`n4. Check that its normal keys work.`n5. Click Keys work now.")
    this.k20State := this.k20Window.Add("Text", "xm w480 r3")
    this.k20ConfirmButton := this.k20Window.Add("Button", "xm w150", "Keys work now")
    this.k20ConfirmButton.OnEvent("Click", this._ConfirmK20Normal.Bind(this))
    this.k20Window.Add("Button", "x+8 w100", "Close").OnEvent("Click", this._HideK20Mode.Bind(this))
  }

  _ShowK20Mode(*) {
    this._ReturnK20ViaUsb()
    this._UpdateK20Window()
    this.k20Window.Show()
  }

  _HideK20Mode(*) {
    this.k20Window.Hide()
  }

  _UpdateK20Window(*) {
    stateText := !this.k20Mode.restoreRequired ? "No return is pending." : !this.k20Mode.seenDisconnect ? "Unplug K20 and turn it off." : !this.k20Mode.targetConnected ? "Reconnect K20 to the same USB port." : "Check its normal keys, then click Keys work now."
    if (!this.k20Mode.recordReadable)
      stateText := this.k20Mode.status
    if (this.k20State.Text != stateText)
      this.k20State.Text := stateText
    this.k20ConfirmButton.Enabled := this.k20Mode.restoreRequired && this.k20Mode.seenDisconnect && this.k20Mode.targetConnected
  }

  _ReturnK20ViaUsb(*) {
    if (this.k20Mode.targetPath != "")
      this.sessions.Stop(this.k20Mode.targetPath, "K20 USB return")
    if (this.k20Mode.restoreRequired)
      this.k20Mode.BeginRecovery()
    this.status.Text := this.k20Mode.status
    this._UpdateK20Window()
  }

  _ConfirmK20Normal(*) {
    if (this.k20Mode.targetPath != "")
      this.sessions.Stop(this.k20Mode.targetPath, "K20 USB return")
    restored := this.k20Mode.ConfirmNormalInput(this.devices)
    this.status.Text := this.k20Mode.status
    if (this.bindings)
      this.bindings.Disable(this.k20Mode.status, this.k20Mode.targetPath)
    this.homeStatus.Text := this.k20Mode.status
    if (restored)
      this.k20Window.Hide()
    this._UpdateK20Window()
  }

  _Refresh(*) {
    this.backend.Refresh()
  }

  _OnDevicesChanged(devices) {
    this.sessions.Refresh(devices)
    this.protection.Refresh(devices, this.backend.sessionInfo.remote, A_TickCount)
    this.k20Mode.ObserveDevices(devices)
    if (this.k20Profile) {
      profilePath := StrUpper(this.k20Profile.devicePath)
      if (!devices.Has(profilePath) || !this._CanDecodeK20(devices[profilePath]))
        this._resetProfiles("Device left or profile no longer matches")
    }
    currentEntriesByHandle := Map()
    currentPaths := Map()
    firstUnpluggedRow := 0
    for pathKey, device in devices {
      devicePath := StrUpper(device.path)
      currentPaths[devicePath] := true
      if (!this.entriesByPath.Has(devicePath)) {
        entry := {device: device, row: this.entries.Length + 1, connected: true, state: this.hasSnapshot ? "+ New" : "Connected", match: "", hits: 0}
        this.entries.Push(entry)
        this.entriesByPath[devicePath] := entry
        this.deviceList.Add()
      } else {
        entry := this.entriesByPath[devicePath]
        if (!entry.connected) {
          entry.state := "Reconnected"
          if (entry.match = "Unplugged")
            entry.match := "Unplug + return"
        }
        entry.device := device
        entry.connected := true
      }
      if (device.rawAvailable)
        currentEntriesByHandle[device.handle] := entry
      this._RenderEntry(entry)
    }
    for devicePath, entry in this.entriesByPath {
      if (currentPaths.Has(devicePath) || !entry.connected)
        continue
      entry.connected := false
      entry.state := "- Disconnected"
      if (this.findMode = "unplug" && this.findBaseline.Has(devicePath)) {
        entry.match := "Unplugged"
        if (!firstUnpluggedRow)
          firstUnpluggedRow := entry.row
        this.status.Text := "Found unplugged rows. Reconnect the device, select a marked row, then click Watch selected."
      }
      if (this.captureActive && devicePath = this.filterPath) {
        this._PauseCapture("Device disconnected")
        this.status.Text := "Watched device disconnected. Reconnect it and click Watch selected to record again."
      }
      this._RenderEntry(entry)
    }
    this.entriesByHandle := currentEntriesByHandle
    this.devices := devices
    if (firstUnpluggedRow)
      this.deviceList.Modify(firstUnpluggedRow, "Select Focus Vis")
    this.hasSnapshot := true
    this.inventoryStatus.Text := "Rows: " devices.Count " connected / " (this.entries.Length - devices.Count) " disconnected | Raw Input: " this.backend.devices.Count " | HID: " this.backend.hidBackend.devices.Count " | Updated: " FormatTime(, "HH:mm:ss")
    session := this.backend.sessionInfo
    this.sessionStatus.Text := "Session " session.sessionId (session.remote ? " (RDP)" : " (local)") "; console session " session.consoleId ". " (session.remote ? "Raw Input is limited in RDP. Select a HID list row and try Read HID. Listing alone does not prove read access." : "HID list shows Windows interfaces. Read HID checks direct read access for the selected row.")
    if (this.captureActive && this.captureRoute = "direct" && !this.backend.hidBackend.reader) {
      this._PauseCapture("Direct HID reading stopped")
      this.status.Text := "Direct HID reading stopped. Select its row to see the read status, then copy the report."
    }
    if (this.captureActive && this.captureRoute = "raw" && this.filterPath != "" && !this.entriesByPath[this.filterPath].device.rawAvailable) {
      this._PauseCapture()
      this.status.Text := "The Raw Input source is no longer listed. Select its HID row and try Read HID."
    }
    this._ShowDetails()
    this._updateHome()
  }

  _RenderEntry(entry) {
    inputName := entry.device.kind
    if (entry.device.kind = "HID") {
      inputName := entry.device.usagePage = 0x0C ? "Media buttons" : "HID input"
      if (this._IsMouse(entry.device))
        inputName := "Mouse input"
    }
    matchText := entry.match = "Button input" ? "Button input (" entry.hits ")" : entry.match
    this.deviceList.Modify(entry.row, "", entry.row, entry.device.name, inputName, entry.state, this._SourceLabel(entry.device), matchText)
  }

  _SourceLabel(device) {
    return device.rawAvailable ? (device.hid ? "Raw + HID" : "Raw Input") : "HID list"
  }

  _ShowDetails(*) {
    this._UpdateK20Window()
    rowNumber := this.deviceList.GetNext()
    if (!rowNumber)
      return
    entry := this.entries[rowNumber]
    device := entry.device
    this.details.Value := "#" rowNumber " " device.name " | " device.ids " | Usage " Format("{:04X}:{:04X}", device.usagePage, device.usage) " | Handle " device.handle "`r`n" device.path
    if (device.hid)
      this.details.Value .= "`r`nInput report bytes: " device.hid.inputBytes " | Direct read: " device.hid.readState " | Metadata: " (device.hid.metadataError = "" ? "OK" : device.hid.metadataError)
  }

  _ClearMatches() {
    for entry in this.entries {
      entry.match := ""
      entry.hits := 0
      this._RenderEntry(entry)
    }
  }

  _FindByUnplug(*) {
    this.findMode := ""
    this._PauseCapture()
    this.backend.Refresh()
    this._ClearMatches()
    this.findBaseline := Map()
    for pathKey, device in this.devices
      this.findBaseline[StrUpper(device.path)] := true
    this.findMode := "unplug"
    this.status.Text := "Now unplug your device. Its rows will stay in the list with Unplugged in the Found by column."
  }

  _FindByButton(*) {
    this._PauseCapture()
    this._ClearMatches()
    this.findMode := "button"
    this.status.Text := "Press device buttons to mark Raw Input sources. For HID-only rows, use Find by unplug, select a row, then Read HID."
  }

  _StopFinding(*) {
    this.findMode := ""
    this.status.Text := this.captureActive ? "Recording is active. Click Pause recording to stop it." : "Finding stopped. Marks stay visible. Select a connected row and click Watch selected."
  }

  _PauseCapture(reason := "Recording paused") {
    this.DisableActions(reason ". Actions are off.")
    this.captureActive := false
    this.captureButton.Text := "Start recording"
    this.backend.hidBackend.StopReading()
    if (this.sessions)
      this.sessions.Stop("", reason)
    this._resetProfiles(reason)
  }

  _ToggleCapture(*) {
    if (this.captureActive) {
      this._PauseCapture()
      this.status.Text := "Recording paused. You can copy the report."
      return
    }
    if (this.filterPath != "" && !this.entriesByPath[this.filterPath].connected) {
      this.status.Text := "Reconnect the selected device first, or choose another row."
      return
    }
    this.findMode := ""
    if (this.captureRoute = "direct") {
      entry := this.entriesByPath[this.filterPath]
      if (!entry.device.hid) {
        this.status.Text := "This HID interface is no longer listed. Refresh devices and choose a connected HID row."
        return
      }
      this.captureActive := this.backend.hidBackend.StartReading(entry.device.path)
      this.captureButton.Text := this.captureActive ? "Pause recording" : "Start recording"
      this.status.Text := this.captureActive ? "Reading HID #" entry.row ". Press its buttons or turn its dial. Use Pause recording to stop." : entry.device.hid.readState ". Try another HID input row or copy the report."
      this._ShowDetails()
      return
    }
    this.captureActive := true
    this.captureButton.Text := "Pause recording"
    this.status.Text := this.filterPath = "" ? "Recording all allowed sources. Mouse input is off unless Include mouse input is checked." : "Recording #" this.entriesByPath[this.filterPath].row ". Press its buttons or turn its dial."
  }

  _WatchSelected(*) {
    entry := this._SelectedEntry()
    if (entry)
      this._RecordEntry(entry, entry.device.rawAvailable ? "raw" : "direct")
  }

  _ReadHidSelected(*) {
    entry := this._SelectedEntry()
    if (entry)
      this._RecordEntry(entry, "direct")
  }

  _SelectedEntry() {
    rowNumber := this.deviceList.GetNext()
    if (!rowNumber) {
      this.status.Text := "Select a device row first."
      return 0
    }
    return this.entries[rowNumber]
  }

  _RecordEntry(entry, route) {
    if (!entry.connected) {
      this.status.Text := "This row is disconnected. Reconnect the device, then select the connected row."
      return
    }
    if (route = "direct" && !entry.device.hid) {
      this.status.Text := "This row has no matching HID interface. Choose a row marked HID list or Raw + HID."
      return
    }
    this._PauseCapture()
    this.filterPath := StrUpper(entry.device.path)
    this.captureRoute := route
    if (this._IsMouse(entry.device))
      this.includeMouse.Value := 1
    this._Clear()
    this._ToggleCapture()
  }

  _WatchAll(*) {
    this._PauseCapture()
    this.filterPath := ""
    this.captureRoute := "raw"
    this._Clear()
    this._ToggleCapture()
  }

  _IsMouse(device) {
    return device.kind = "Mouse" || (device.kind = "HID" && device.usagePage = 1 && (device.usage = 1 || device.usage = 2))
  }

  _OnInput(event) {
    if (event.kind != "Status") {
      this.k20Mode.ObserveInput(event)
      isDirect := event.kind = "Direct HID"
      activeEntry := isDirect ? this.entriesByPath.Get(StrUpper(event.path), 0) : this.entriesByHandle.Get(event.handle, 0)
      if (activeEntry)
        this.protection.Observe(activeEntry.device, event)
      if (this.sessions && this.sessions.Observe(event, activeEntry))
        return
      if (!this.captureActive && this.findMode != "button")
        return
      if (this.captureActive && ((this.captureRoute = "direct") != isDirect))
        return
      entry := activeEntry
      if (!this.includeMouse.Value && (event.kind = "Mouse" || (entry && this._IsMouse(entry.device))))
        return
      if (event.movementOnly && !this.includeMovement.Value)
        return
      if (this.findMode = "button" && entry && event.canIdentify && !event.movementOnly) {
        entry.match := "Button input"
        entry.hits += 1
        this.pendingEntryUpdates[entry.row] := entry
      }
      if (!this.captureActive || (this.filterPath != "" && (!entry || StrUpper(entry.device.path) != this.filterPath)))
        return
      if (entry)
        event.path := entry.device.path
      event.deviceName := entry ? "#" entry.row " " entry.device.name : "Unknown source (" event.handle ")"
      if (entry && (isDirect || event.kind = "HID") && this._CanDecodeK20(entry.device)) {
        if (this.k20Profile && StrUpper(this.k20Profile.devicePath) != StrUpper(event.path))
          this._resetProfiles("Input source changed")
        if (!this.k20Profile)
          this.k20Profile := K20InputProfile(event.path)
        controls := this.k20Profile.Decode(event.reportData, event.tick)
        this.k20RawReports.Push(event.tick " | " event.deviceName " | " (controls ? "Decoded" : "Unknown") " | " event.details)
        if (this.k20RawReports.Length > 400)
          this.k20RawReports.RemoveAt(1)
        if (controls) {
          for control in controls
            this._queueControl(control)
          return
        }
        event.details := "Unknown K20 report | " event.details
      }
    } else {
      event.deviceName := "Backend"
      if (event.HasOwnProp("path") && event.path != "") {
        this.sessions.Stop(event.path, event.details)
        if (this.protection.primaryPaths.Has(StrUpper(event.path)))
          this.protection.Clear("Main keyboard disconnected. Check it again before blocking.")
      }
      if (this.k20Profile && (this.captureRoute = "raw" || !this.backend.hidBackend.reader))
        this._resetProfiles("Input backend error")
    }
    this._QueueEvent(event)
  }

  _CanDecodeK20(device) {
    return this.k20Mode.IsCandidate(device) && device.name = "Huion Keydial_K20" && StrUpper(device.path) = StrUpper(this.k20Mode.targetPath) && RegExMatch(this.k20Mode.firmware, WindowsK20ModeBackend.FIRMWARE_PATTERN)
  }

  _queueControl(control, source := 0) {
    entry := this.entriesByPath.Get(StrUpper(control.path), 0)
    control.deviceName := entry ? "#" entry.row " " entry.device.name : "Device"
    control.kind := "Device control"
    control.details := control.controlId " " control.state " value=" control.value
    if (control.synthetic)
      control.details .= " (reset: " control.reason ")"
    else if ((control.state = "press" || control.state = "step") && entry && entry.device.identity["group"] = this.currentGroupId) {
      this.lastInputLabel := control.controlId "." control.state
      this.lastInputPath := control.path
    }
    if (this.bindingEditor && entry && entry.device.identity["group"] = this.currentGroupId)
      this.bindingEditor.Observe(control)
    if (this.bindings)
      this.bindings.Queue(control, source ? source : Map())
    this._QueueEvent(control)
  }

  _resetProfiles(reason) {
    this.DisableActions(reason ". Actions are off.")
    if (this.k20Profile) {
      for control in this.k20Profile.Reset(A_TickCount, reason)
        this._queueControl(control)
    }
    this.k20Profile := 0
  }

  _QueueEvent(event) {
    if (this.pendingEvents.Length < 400)
      this.pendingEvents.Push(event)
    else
      this.droppedEvents += 1
  }

  _Flush(*) {
    errors := this.pendingSessionErrors
    this.pendingSessionErrors := Map()
    for pathKey, message in errors {
      this.homeStatus.Text := message
      this._QueueEvent({tick: A_TickCount, deviceName: "Device input", kind: "Error", details: pathKey " | " message})
    }
    if (this.profileEditor)
      this.profileEditor.Flush()
    this.protectionWindow.Flush()
    this._UpdateK20Window()
    if (this.bindings) {
      this.bindingEditor.Flush()
      this._armAssignments()
      if (this.bindingsStatus.Text != this.bindings.lastStatus)
        this.bindingsStatus.Text := this.bindings.lastStatus
    }
    this._updateHome()
    pendingEntries := this.pendingEntryUpdates
    this.pendingEntryUpdates := Map()
    for rowNumber, entry in pendingEntries
      this._RenderEntry(entry)
    pendingEvents := this.pendingEvents
    this.pendingEvents := []
    for event in pendingEvents
      this.eventList.Add("", event.tick, event.deviceName, event.kind, event.details)
    while (this.eventList.GetCount() > 400)
      this.eventList.Delete(1)
    if (pendingEvents.Length)
      this.eventList.Modify(this.eventList.GetCount(), "Vis")
  }

  _Clear(*) {
    this.pendingEvents := []
    this.k20RawReports := []
    this.droppedEvents := 0
    this.eventList.Delete()
  }

  _CopyReport(*) {
    this._Flush()
    this.SelectInputPath(this.currentHomePath)
    report := "Haribol device input (HID + Raw Input; report 7)`r`nAHK " A_AhkVersion "; pointer bytes=" A_PtrSize "; admin=" A_IsAdmin "; Windows=" A_OSVersion "`r`n"
    session := this.backend.sessionInfo
    report .= "Session=" session.sessionId "; remote=" session.remote "; console session=" session.consoleId "`r`n"
    report .= "Raw Input listed=" this.backend.rawListedCount "; usable rows=" this.backend.devices.Count "; skipped=" this.backend.rawSkippedCount "; HID interfaces=" this.backend.hidBackend.devices.Count "`r`n"
    report .= "Filter path=" this.filterPath "; route=" this.captureRoute "; capture=" this.captureActive "; finding=" this.findMode "; mouse=" this.includeMouse.Value "; queue drops=" this.droppedEvents "`r`n"
    report .= "`r`nSELECTED INPUT`r`n"
    if (this.filterPath != "" && this.entriesByPath.Has(this.filterPath)) {
      selectedEntry := this.entriesByPath[this.filterPath]
      report .= "#" selectedEntry.row " | " selectedEntry.device.name " | " selectedEntry.state " | route=" this.captureRoute "`r`n"
      if (selectedEntry.device.hid)
        report .= "Direct read: " selectedEntry.device.hid.readState "`r`n"
    } else {
      report .= "No source selected.`r`n"
    }
    report .= "`r`n" this.k20Mode.GetReport()
    report .= "`r`nINPUT PROFILE`r`n"
    for field, value in this.source
      report .= field "=" value "`r`n"
    report .= "`r`nACTIVE INPUTS`r`nCount=" this.sessions.active.Count "`r`n"
    for pathKey, session in this.sessions.active {
      report .= session.device.name " | " session.route " | " session.groupId " | " pathKey "`r`n"
      report .= "Profile needed=" session.requiresProfile "; profile mismatch=" session.invalidProfile "; fields=" session.user.definition["fields"].Length "; axes=" session.user.definition["axes"].Length "`r`n"
      report .= "Held controls=" (session.k20 ? session.profile.buttons : session.profile.held.Count) "; held axis buttons=" session.user.held.Count "`r`n"
      for rawReport in session.rawReports
        report .= rawReport "`r`n"
    }
    report .= "`r`nACTION BINDINGS`r`nHost=" (this.app ? "Haribol" : "standalone observer") "`r`n"
    if (this.bindings) {
      report .= "Enabled=" this.bindings.enabled "; saved devices=" this.bindings.devices.Count "; pending actions=" this.bindings.pendingActions.Length "; status=" this.bindings.lastStatus "`r`nFile=" this.bindings.store.path "`r`n"
      for key, action in this.bindings.bindings
        report .= key " -> " DeviceInputBindings.ActionText(action) "`r`n"
    }
    report .= "`r`nK20 CONTROLS`r`nDirect HID or Raw Input vendor reports. Check firmware for the selected K20 before decoding.`r`n"
    report .= "Buttons: K20.Button01 through K20.Button19; press=1, release=0.`r`nWheel: K20.WheelPositive step=+1; K20.WheelNegative step=-1. Physical rotation direction is not confirmed.`r`n"
    report .= "Diagnostic observer profile=" (this.k20Profile ? this.k20Profile.devicePath : "none") "; held mask=" (this.k20Profile ? Format("0x{:05X}", this.k20Profile.buttons) : "0") "`r`n"
    report .= "`r`nRAW INPUT SKIPS (latest scan; at most 5 examples)`r`n"
    report .= "Skipped=" this.backend.rawSkippedCount ". These entries are separate from HID read results.`r`n"
    for skippedText in this.backend.rawSkippedSamples
      report .= skippedText "`r`n"
    report .= "`r`nHandles are valid for this session only. Last 400 events. HID preview: 256 bytes per report, 32 reports per packet.`r`n`r`nDEVICES`r`n"
    for entry in this.entries {
      device := entry.device
      report .= "#" entry.row " | " device.name " | " entry.state " | " entry.match " | handle=" device.handle " | " device.kind " | " device.ids " | " Format("{:04X}:{:04X}", device.usagePage, device.usage) " | " device.path "`r`n"
      report .= "Listed by: " this._SourceLabel(device)
      if (device.hid)
        report .= " | input bytes=" device.hid.inputBytes " | direct read=" device.hid.readState " | metadata error=" device.hid.metadataError
      report .= "`r`n"
    }
    report .= "`r`nBACKEND ERRORS (last 100; kept when events are cleared)`r`n"
    for errorText in this.backend.errors
      report .= errorText "`r`n"
    report .= "`r`nK20 RAW REPORTS (last 400; kept apart from named events)`r`n"
    for rawReport in this.k20RawReports
      report .= rawReport "`r`n"
    report .= "`r`nEVENTS`r`n"
    loop this.eventList.GetCount() {
      rowNumber := A_Index
      report .= this.eventList.GetText(rowNumber, 1) " | " this.eventList.GetText(rowNumber, 2) " | " this.eventList.GetText(rowNumber, 3) " | " this.eventList.GetText(rowNumber, 4) "`r`n"
    }
    A_Clipboard := report
    this.status.Text := "Report copied. Recording " (this.captureActive ? "active" : "paused")
  }

  _Resize(window, minMax, width, height) {
    if (minMax = -1)
      return
    contentWidth := width - this.window.MarginX * 2
    for control in [this.instructions, this.inventoryStatus, this.sessionStatus, this.deviceList, this.status, this.bindingsStatus, this.details]
      control.Move(,, contentWidth)
    this.eventList.GetPos(, &eventTop)
    this.eventList.Move(,, contentWidth, Max(60, height - eventTop - this.window.MarginY))
  }

  _Close(*) {
    if (this.app) {
      this.bindingEditor.Hide()
      this.profileEditor.Hide()
      this.protectionWindow.Hide()
      this.k20Window.Hide()
      this.window.Hide()
      this.home.Hide()
      return
    }
    if (this.k20Mode.restoreRequired)
      MsgBox("K20 can stay in raw mode after exit. To restore normal input, unplug its USB cable, turn K20 off, reconnect it, and check its normal keys. The recovery record stays saved.", "K20 USB recovery", "Icon!")
    ExitApp()
  }

  _OnExit(*) {
    if (this.cleanedUp)
      return
    this.cleanedUp := true
    this.sessions.Stop("", "App exit")
    SetTimer(this.flushCallback, 0)
    SetTimer(this.refreshCallback, 0)
    SetTimer(this.dispatchCallback, 0)
    this._resetProfiles("App exit")
    this.backend.Stop()
  }
}
