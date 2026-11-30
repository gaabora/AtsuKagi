; Keep device sets and device-node IDs valid between DllCall operations.
#DllLoad "%A_WinDir%\System32\setupapi.dll"
#DllLoad "%A_WinDir%\System32\cfgmgr32.dll"

class WindowsRawInputBackend {
  static WM_INPUT := 0x00FF
  static WM_INPUT_DEVICE_CHANGE := 0x00FE
  static RID_INPUT := 0x10000003
  static RIDI_DEVICENAME := 0x20000007
  static RIDI_DEVICEINFO := 0x2000000B
  static RIDEV_INPUTSINK := 0x00000100
  static RIDEV_DEVNOTIFY := 0x00002000
  static RIDEV_REMOVE := 0x00000001
  static MOUSE_BUTTON_DOWN_OR_WHEEL := 0x0D55
  static WTS_CLIENT_PROTOCOL_TYPE := 16

  __New(onInput, onDevicesChanged) {
    this.onInput := onInput
    this.onDevicesChanged := onDevicesChanged
    this.devices := Map()
    this.identityCache := Map()
    this.containerKey := this._PropertyKey("{8C7ED206-3F8A-4827-B3AB-AE9E1FAEFC6C}", 2)
    this.registrations := Map()
    this.errors := []
    this.errorTimes := Map()
    this.rawSkippedCount := 0
    this.rawSkippedSamples := []
    this.rawListedCount := 0
    this.friendlyNameKey := this._PropertyKey("{A45C254E-DF1C-4EFD-8020-67D146A850E0}", 14)
    this.descriptionKey := this._PropertyKey("{A45C254E-DF1C-4EFD-8020-67D146A850E0}", 2)
    this.busNameKey := this._PropertyKey("{540B947E-8B40-45BC-A8A2-6A0B894CBDA2}", 4)
    this.instanceIdKey := this._PropertyKey("{78C34FC8-104A-4ACA-9EA4-524D52996E57}", 256)
    this.hidBackend := WindowsHidInputBackend(onInput, this._ReportError.Bind(this), this._ReadDeviceName.Bind(this))
    this.sessionInfo := this._readSessionInfo()
    this.headerSize := 8 + A_PtrSize * 2
    this.window := Gui("+ToolWindow -Caption", "Haribol raw input receiver")
    this.inputCallback := this._OnInput.Bind(this)
    this.changeCallback := this._OnDeviceChange.Bind(this)
    this.refreshCallback := this.Refresh.Bind(this)
    OnMessage(WindowsRawInputBackend.WM_INPUT, this.inputCallback)
    OnMessage(WindowsRawInputBackend.WM_INPUT_DEVICE_CHANGE, this.changeCallback)
  }

  Refresh(*) {
    this.sessionInfo := this._readSessionInfo()
    try {
      this.devices := this._EnumerateDevices()
    } catch Error as err {
      this._ReportError("Raw Input list refresh failed; keeping the previous list. " err.Message)
    }
    try this.hidBackend.Enumerate()
    catch Error as err
      this._ReportError("HID list refresh failed; keeping the previous list. " err.Message)
    try {
      ; Register each top-level collection once. These flags do not block normal input.
      this._Register(1, 6)
      this._Register(1, 2)
      for deviceHandle, device in this.devices {
        if (device.usagePage && device.usage)
          this._Register(device.usagePage, device.usage)
      }
      this.onDevicesChanged.Call(this._buildInventory())
    } catch Error as err {
      this._ReportError(err.Message)
    }
  }

  Stop() {
    this.hidBackend.StopReading()
    SetTimer(this.refreshCallback, 0)
    OnMessage(WindowsRawInputBackend.WM_INPUT, this.inputCallback, 0)
    OnMessage(WindowsRawInputBackend.WM_INPUT_DEVICE_CHANGE, this.changeCallback, 0)
    for registrationKey, registration in this.registrations {
      entry := Buffer(8 + A_PtrSize, 0)
      NumPut("UShort", registration.page, "UShort", registration.usage, "UInt", WindowsRawInputBackend.RIDEV_REMOVE, entry)
      DllCall("RegisterRawInputDevices", "Ptr", entry, "UInt", 1, "UInt", entry.Size)
    }
    this.registrations.Clear()
    this.window.Destroy()
  }

  _EnumerateDevices() {
    this.rawSkippedCount := 0
    this.rawSkippedSamples := []
    this.rawListedCount := 0
    entrySize := A_PtrSize * 2
    ; The device list can grow between the count call and the read call.
    loop 3 {
      deviceCount := 0
      result := DllCall("GetRawInputDeviceList", "Ptr", 0, "UInt*", &deviceCount, "UInt", entrySize, "UInt")
      if (result = 0xFFFFFFFF)
        throw OSError(A_LastError, "GetRawInputDeviceList")
      if (!deviceCount)
        return Map()
      deviceList := Buffer(deviceCount * entrySize, 0)
      result := DllCall("GetRawInputDeviceList", "Ptr", deviceList, "UInt*", &deviceCount, "UInt", entrySize, "UInt")
      if (result != 0xFFFFFFFF)
        break
      if (A_LastError != 122 || A_Index = 3)
        throw OSError(A_LastError, "GetRawInputDeviceList")
    }
    this.rawListedCount := result
    devices := Map()
    loop result {
      entryOffset := (A_Index - 1) * entrySize
      deviceHandle := NumGet(deviceList, entryOffset, "Ptr")
      deviceType := NumGet(deviceList, entryOffset + A_PtrSize, "UInt")
      ; A device can leave while the list is being read.
      try devices[deviceHandle] := this._ReadDevice(deviceHandle, deviceType)
      catch Error as err {
        this.rawSkippedCount += 1
        if (this.rawSkippedSamples.Length < 5)
          this.rawSkippedSamples.Push("handle=" deviceHandle "; type=" deviceType "; " err.What ": " err.Message)
      }
    }
    return devices
  }

  _ReadDevice(deviceHandle, deviceType) {
    nameLength := 0
    result := DllCall("GetRawInputDeviceInfoW", "Ptr", deviceHandle, "UInt", WindowsRawInputBackend.RIDI_DEVICENAME, "Ptr", 0, "UInt*", &nameLength, "UInt")
    if (result = 0xFFFFFFFF)
      throw Error("GetRawInputDeviceInfoW(name length) returned UINT_MAX; Windows error code=" A_LastError)
    nameBuffer := Buffer((nameLength + 1) * 2, 0)
    result := DllCall("GetRawInputDeviceInfoW", "Ptr", deviceHandle, "UInt", WindowsRawInputBackend.RIDI_DEVICENAME, "Ptr", nameBuffer, "UInt*", &nameLength, "UInt")
    if (result = 0xFFFFFFFF)
      throw Error("GetRawInputDeviceInfoW(name) returned UINT_MAX; Windows error code=" A_LastError)
    devicePath := StrGet(nameBuffer, "UTF-16")
    if (this.devices.Has(deviceHandle) && this.devices[deviceHandle].path = devicePath)
      return this.devices[deviceHandle]
    infoSize := 32
    deviceInfo := Buffer(infoSize, 0)
    NumPut("UInt", infoSize, deviceInfo)
    result := DllCall("GetRawInputDeviceInfoW", "Ptr", deviceHandle, "UInt", WindowsRawInputBackend.RIDI_DEVICEINFO, "Ptr", deviceInfo, "UInt*", &infoSize, "UInt")
    if (result = 0xFFFFFFFF)
      throw Error("GetRawInputDeviceInfoW(info) returned UINT_MAX; Windows error code=" A_LastError)
    device := {handle: deviceHandle, kind: deviceType = 1 ? "Keyboard" : deviceType = 0 ? "Mouse" : "HID", path: devicePath, ids: "unknown", usagePage: 1, usage: deviceType = 1 ? 6 : 2}
    if (deviceType = 2) {
      device.ids := Format("{:04X}:{:04X}", NumGet(deviceInfo, 8, "UInt"), NumGet(deviceInfo, 12, "UInt"))
      device.usagePage := NumGet(deviceInfo, 20, "UShort")
      device.usage := NumGet(deviceInfo, 22, "UShort")
    } else if (RegExMatch(devicePath, "i)VID_([0-9A-F]{4}).*PID_([0-9A-F]{4})", &deviceMatch)) {
      device.ids := StrUpper(deviceMatch[1] ":" deviceMatch[2])
    }
    device.name := device.kind " device"
    try device.name := this._ReadDeviceName(devicePath, device.name)
    catch Error as err
      this._ReportError("Raw Input name " devicePath ": " err.Message)
    return device
  }

  _buildInventory() {
    inventory := Map()
    for deviceHandle, device in this.devices {
      inventory[StrUpper(device.path)] := {handle: deviceHandle, kind: device.kind, path: device.path, ids: device.ids, usagePage: device.usagePage, usage: device.usage, name: device.name, rawAvailable: true, hid: 0}
    }
    for pathKey, device in this.hidBackend.devices {
      if (inventory.Has(pathKey)) {
        record := inventory[pathKey]
        record.hid := device
        record.name := device.name
      } else {
        inventory[pathKey] := {handle: 0, kind: device.kind, path: device.path, ids: device.ids, usagePage: device.usagePage, usage: device.usage, name: device.name, rawAvailable: false, hid: device}
      }
    }
    for pathKey, record in inventory {
      if (!this.identityCache.Has(pathKey) || A_TickCount - this.identityCache[pathKey].Get("checkedAt", 0) > 5000) {
        try this.identityCache[pathKey] := this.ReadIdentity(record.path)
        catch Error as err
          this.identityCache[pathKey] := Map("id", "", "group", "path:" pathKey, "known", false, "error", err.Message)
        this.identityCache[pathKey]["checkedAt"] := A_TickCount
      }
      record.identity := this.identityCache[pathKey]
    }
    for pathKey in this.identityCache.Clone() {
      if (!inventory.Has(pathKey))
        this.identityCache.Delete(pathKey)
    }
    return inventory
  }

  _readSessionInfo() {
    sessionId := 0
    if (!DllCall("ProcessIdToSessionId", "UInt", DllCall("GetCurrentProcessId", "UInt"), "UInt*", &sessionId))
      this._ReportError("Cannot read process session. Windows error " A_LastError)
    consoleId := DllCall("WTSGetActiveConsoleSessionId", "UInt")
    isRemote := DllCall("GetSystemMetrics", "Int", 0x1000) != 0
    protocolBuffer := 0
    protocolBytes := 0
    if (DllCall("wtsapi32\WTSQuerySessionInformationW", "Ptr", 0, "UInt", sessionId, "Int", WindowsRawInputBackend.WTS_CLIENT_PROTOCOL_TYPE, "Ptr*", &protocolBuffer, "UInt*", &protocolBytes)) {
      try {
        if (protocolBytes >= 2)
          isRemote := NumGet(protocolBuffer, 0, "UShort") != 0
      } finally {
        DllCall("wtsapi32\WTSFreeMemory", "Ptr", protocolBuffer)
      }
    }
    return {sessionId: sessionId, consoleId: consoleId = 0xFFFFFFFF ? "none" : consoleId, remote: isRemote}
  }

  _PropertyKey(propertyGuid, propertyId) {
    propertyKey := Buffer(20, 0)
    DllCall("ole32\CLSIDFromString", "WStr", propertyGuid, "Ptr", propertyKey)
    NumPut("UInt", propertyId, propertyKey, 16)
    return propertyKey
  }

  ReportError(message) {
    this._ReportError(message)
  }

  GetUsbDeviceInstanceId(devicePath) {
    return this._findDeviceInstanceId(devicePath, true)
  }

  GetDeviceInstanceId(devicePath) {
    return this._findDeviceInstanceId(devicePath, false)
  }

  ReadIdentity(devicePath) {
    deviceSet := DllCall("setupapi\SetupDiCreateDeviceInfoList", "Ptr", 0, "Ptr", 0, "Ptr")
    if (deviceSet = -1)
      throw OSError(A_LastError, "SetupDiCreateDeviceInfoList")
    try {
      interfaceData := Buffer(24 + A_PtrSize, 0)
      NumPut("UInt", interfaceData.Size, interfaceData)
      if (!DllCall("setupapi\SetupDiOpenDeviceInterfaceW", "Ptr", deviceSet, "WStr", devicePath, "UInt", 0, "Ptr", interfaceData))
        throw OSError(A_LastError, "SetupDiOpenDeviceInterfaceW")
      deviceInfo := Buffer(24 + A_PtrSize, 0)
      NumPut("UInt", deviceInfo.Size, deviceInfo)
      DllCall("setupapi\SetupDiGetDeviceInterfaceDetailW", "Ptr", deviceSet, "Ptr", interfaceData, "Ptr", 0, "UInt", 0, "Ptr", 0, "Ptr", deviceInfo)
      if (A_LastError != 122)
        throw OSError(A_LastError, "SetupDiGetDeviceInterfaceDetailW")
      deviceNode := NumGet(deviceInfo, 20, "UInt")
      instanceId := this._readDeviceInstanceId(deviceNode)
      propertyType := 0
      propertySize := 16
      container := Buffer(16, 0)
      result := DllCall("cfgmgr32\CM_Get_DevNode_PropertyW", "UInt", deviceNode, "Ptr", this.containerKey, "UInt*", &propertyType, "Ptr", container, "UInt*", &propertySize, "UInt", 0, "UInt")
      known := result = 0 && propertyType = 13 && propertySize = 16 && (NumGet(container, 0, "UInt64") || NumGet(container, 8, "UInt64"))
      if (known) {
        text := Buffer(80, 0)
        DllCall("ole32\StringFromGUID2", "Ptr", container, "Ptr", text, "Int", 40)
        group := "container:" StrUpper(StrGet(text, "UTF-16"))
      } else {
        group := "path:" StrUpper(devicePath)
      }
      return Map("id", instanceId, "group", group, "known", known, "physical", this._isPhysicalNode(deviceNode), "error", "")
    } finally {
      DllCall("setupapi\SetupDiDestroyDeviceInfoList", "Ptr", deviceSet)
    }
  }

  GetControlLabel(key) {
    if (RegExMatch(key, "^Key\.SC([0-9A-F]+)\.VK([0-9A-F]+)\.E([0-3])\.", &keyMatch)) {
      scanCode := Integer("0x" keyMatch[1]) | ((Integer(keyMatch[3]) & 1) ? 0x100 : 0)
      name := GetKeyName(Format("vk{}sc{:03X}", keyMatch[2], scanCode))
      return (name = "" ? "Key " keyMatch[2] : name) (InStr(key, ".release") ? " released" : "")
    }
    return ""
  }

  _isPhysicalNode(deviceNode) {
    loop 8 {
      try instanceId := this._readDeviceInstanceId(deviceNode)
      catch
        return false
      if (RegExMatch(instanceId, "i)^(ACPI\\|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}\\)"))
        return true
      if (!RegExMatch(instanceId, "i)^(HID\\|USB\\VID_)"))
        return false
      parentNode := 0
      if (DllCall("cfgmgr32\CM_Get_Parent", "UInt*", &parentNode, "UInt", deviceNode, "UInt", 0, "UInt") != 0)
        return false
      deviceNode := parentNode
    }
    return false
  }

  _findDeviceInstanceId(devicePath, usbParent) {
    deviceSet := DllCall("setupapi\SetupDiCreateDeviceInfoList", "Ptr", 0, "Ptr", 0, "Ptr")
    if (deviceSet = -1)
      throw OSError(A_LastError, "SetupDiCreateDeviceInfoList")
    try {
      interfaceData := Buffer(24 + A_PtrSize, 0)
      NumPut("UInt", interfaceData.Size, interfaceData)
      if (!DllCall("setupapi\SetupDiOpenDeviceInterfaceW", "Ptr", deviceSet, "WStr", devicePath, "UInt", 0, "Ptr", interfaceData))
        throw OSError(A_LastError, "SetupDiOpenDeviceInterfaceW")
      deviceInfo := Buffer(24 + A_PtrSize, 0)
      NumPut("UInt", deviceInfo.Size, deviceInfo)
      DllCall("setupapi\SetupDiGetDeviceInterfaceDetailW", "Ptr", deviceSet, "Ptr", interfaceData, "Ptr", 0, "UInt", 0, "Ptr", 0, "Ptr", deviceInfo)
      if (A_LastError != 122)
        throw Error("Cannot locate the selected device node. Windows error " A_LastError)
      deviceNode := NumGet(deviceInfo, 20, "UInt")
      parentChain := ""
      loop 8 {
        try instanceId := this._readDeviceInstanceId(deviceNode)
        catch Error as err
          throw Error(err.Message "; parent chain=" parentChain)
        if (!usbParent)
          return instanceId
        parentChain .= (parentChain = "" ? "" : " -> ") instanceId
        if (RegExMatch(instanceId, "i)^USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}\\"))
          return instanceId
        if (!RegExMatch(instanceId, "i)^(HID\\|USB\\VID_)"))
          throw Error("No physical USB device in the selected parent chain: " parentChain)
        parentNode := 0
        result := DllCall("cfgmgr32\CM_Get_Parent", "UInt*", &parentNode, "UInt", deviceNode, "UInt", 0, "UInt")
        if (result != 0)
          throw Error("CM_Get_Parent failed. CONFIGRET=" Format("0x{:08X}", result) "; parent chain=" parentChain)
        deviceNode := parentNode
      }
      throw Error("Physical USB device not found within eight parents: " parentChain)
    } finally {
      DllCall("setupapi\SetupDiDestroyDeviceInfoList", "Ptr", deviceSet)
    }
  }

  _readDeviceInstanceId(deviceNode) {
    characterCount := 0
    result := DllCall("cfgmgr32\CM_Get_Device_ID_Size", "UInt*", &characterCount, "UInt", deviceNode, "UInt", 0, "UInt")
    if (result != 0)
      throw Error("CM_Get_Device_ID_Size failed for node " deviceNode ". CONFIGRET=" Format("0x{:08X}", result))
    instanceBuffer := Buffer((characterCount + 1) * 2, 0)
    result := DllCall("cfgmgr32\CM_Get_Device_IDW", "UInt", deviceNode, "Ptr", instanceBuffer, "UInt", characterCount + 1, "UInt", 0, "UInt")
    if (result != 0)
      throw Error("CM_Get_Device_IDW failed for node " deviceNode ". CONFIGRET=" Format("0x{:08X}", result))
    return StrGet(instanceBuffer, "UTF-16")
  }

  _ReadNodeText(deviceNode, propertyKey) {
    propertyType := 0
    propertySize := 0
    DllCall("cfgmgr32\CM_Get_DevNode_PropertyW", "UInt", deviceNode, "Ptr", propertyKey, "UInt*", &propertyType, "Ptr", 0, "UInt*", &propertySize, "UInt", 0)
    if (propertySize < 2)
      return ""
    propertyBuffer := Buffer(propertySize, 0)
    result := DllCall("cfgmgr32\CM_Get_DevNode_PropertyW", "UInt", deviceNode, "Ptr", propertyKey, "UInt*", &propertyType, "Ptr", propertyBuffer, "UInt*", &propertySize, "UInt", 0)
    return result = 0 && propertyType = 18 ? StrGet(propertyBuffer, "UTF-16") : ""
  }

  _ReadDeviceName(devicePath, fallbackName) {
    deviceSet := DllCall("setupapi\SetupDiCreateDeviceInfoList", "Ptr", 0, "Ptr", 0, "Ptr")
    if (deviceSet = -1)
      return fallbackName
    try {
      interfaceData := Buffer(24 + A_PtrSize, 0)
      NumPut("UInt", interfaceData.Size, interfaceData)
      if (!DllCall("setupapi\SetupDiOpenDeviceInterfaceW", "Ptr", deviceSet, "WStr", devicePath, "UInt", 0, "Ptr", interfaceData))
        return fallbackName
      deviceInfo := Buffer(24 + A_PtrSize, 0)
      NumPut("UInt", deviceInfo.Size, deviceInfo)
      ; This call returns ERROR_INSUFFICIENT_BUFFER but still fills DeviceInfoData.
      DllCall("setupapi\SetupDiGetDeviceInterfaceDetailW", "Ptr", deviceSet, "Ptr", interfaceData, "Ptr", 0, "UInt", 0, "Ptr", 0, "Ptr", deviceInfo)
      if (A_LastError != 122)
        return fallbackName
      deviceNode := NumGet(deviceInfo, 20, "UInt")
      nodeName := this._ReadNodeText(deviceNode, this.friendlyNameKey)
      if (!nodeName)
        nodeName := this._ReadNodeText(deviceNode, this.descriptionKey)
      ; Search only to the device bus. Do not use a USB hub or Bluetooth radio as its name.
      loop 5 {
        instanceId := this._ReadNodeText(deviceNode, this.instanceIdKey)
        if (A_Index > 1 && !RegExMatch(instanceId, "i)^(HID\\|USB\\VID_|BTHENUM\\|BTHLEDEVICE\\|BTHLE\\)"))
          break
        busName := this._ReadNodeText(deviceNode, this.busNameKey)
        if (busName)
          return busName
        friendlyName := this._ReadNodeText(deviceNode, this.friendlyNameKey)
        if (friendlyName)
          nodeName := friendlyName
        if (!RegExMatch(instanceId, "i)^HID\\"))
          break
        parentNode := 0
        if (DllCall("cfgmgr32\CM_Get_Parent", "UInt*", &parentNode, "UInt", deviceNode, "UInt", 0) != 0)
          break
        deviceNode := parentNode
      }
      return nodeName != "" ? nodeName : fallbackName
    } finally {
      DllCall("setupapi\SetupDiDestroyDeviceInfoList", "Ptr", deviceSet)
    }
  }

  _Register(usagePage, usage) {
    registrationKey := usagePage ":" usage
    if (this.registrations.Has(registrationKey))
      return
    entry := Buffer(8 + A_PtrSize, 0)
    flags := WindowsRawInputBackend.RIDEV_INPUTSINK | WindowsRawInputBackend.RIDEV_DEVNOTIFY
    NumPut("UShort", usagePage, "UShort", usage, "UInt", flags, "Ptr", this.window.Hwnd, entry)
    if (!DllCall("RegisterRawInputDevices", "Ptr", entry, "UInt", 1, "UInt", entry.Size)) {
      this._ReportError("Cannot watch usage " Format("{:04X}:{:04X}", usagePage, usage) ". Windows error " A_LastError)
      return
    }
    this.registrations[registrationKey] := {page: usagePage, usage: usage}
  }

  _OnDeviceChange(wParam, lParam, message, windowHandle) {
    if (windowHandle = this.window.Hwnd) {
      if (wParam = 2 && this.devices.Has(lParam))
        this.onInput.Call({handle: lParam, path: this.devices[lParam].path, kind: "Status", details: "Input disconnected", movementOnly: false, tick: A_TickCount})
      SetTimer(this.refreshCallback, -100)
    }
  }

  _OnInput(wParam, lParam, message, windowHandle) {
    if (windowHandle != this.window.Hwnd)
      return
    priorCritical := A_IsCritical
    Critical("On")
    try {
      packetSize := 0
      result := DllCall("GetRawInputData", "Ptr", lParam, "UInt", WindowsRawInputBackend.RID_INPUT, "Ptr", 0, "UInt*", &packetSize, "UInt", this.headerSize, "UInt")
      if (result = 0xFFFFFFFF)
        throw OSError(A_LastError, "GetRawInputData")
      packet := Buffer(packetSize, 0)
      result := DllCall("GetRawInputData", "Ptr", lParam, "UInt", WindowsRawInputBackend.RID_INPUT, "Ptr", packet, "UInt*", &packetSize, "UInt", this.headerSize, "UInt")
      if (result = 0xFFFFFFFF)
        throw OSError(A_LastError, "GetRawInputData")
      if (result < this.headerSize)
        return
      deviceType := NumGet(packet, 0, "UInt")
      deviceHandle := NumGet(packet, 8, "Ptr")
      if (deviceType = 1 && result >= this.headerSize + 16)
        this._ReadKeyboard(packet, deviceHandle)
      else if (deviceType = 0 && result >= this.headerSize + 24)
        this._ReadMouse(packet, deviceHandle)
      else if (deviceType = 2 && result >= this.headerSize + 8)
        this._ReadHid(packet, result, deviceHandle)
    } catch Error as err {
      this._ReportError(err.Message)
    } finally {
      Critical(priorCritical)
    }
    ; No return value: let AutoHotkey call DefWindowProc for WM_INPUT cleanup.
  }

  _ReadKeyboard(packet, deviceHandle) {
    offset := this.headerSize
    scanCode := NumGet(packet, offset, "UShort")
    flags := NumGet(packet, offset + 2, "UShort")
    virtualKey := NumGet(packet, offset + 6, "UShort")
    state := flags & 1 ? "up" : "down"
    details := Format("{} scan={:04X} vk={:02X} flags={:04X}", state, scanCode, virtualKey, flags)
    this.onInput.Call({handle: deviceHandle, kind: "Keyboard", scanCode: scanCode, virtualKey: virtualKey, flags: flags, details: details, movementOnly: false, canIdentify: !(flags & 1), tick: A_TickCount})
  }

  _ReadMouse(packet, deviceHandle) {
    offset := this.headerSize
    flags := NumGet(packet, offset, "UShort")
    buttonFlags := NumGet(packet, offset + 4, "UShort")
    buttonData := NumGet(packet, offset + 6, "Short")
    deltaX := NumGet(packet, offset + 12, "Int")
    deltaY := NumGet(packet, offset + 16, "Int")
    details := Format("buttons={:04X} data={} x={} y={} flags={:04X}", buttonFlags, buttonData, deltaX, deltaY, flags)
    canIdentify := (buttonFlags & WindowsRawInputBackend.MOUSE_BUTTON_DOWN_OR_WHEEL) != 0
    this.onInput.Call({handle: deviceHandle, kind: "Mouse", buttonFlags: buttonFlags, buttonData: buttonData, details: details, movementOnly: buttonFlags = 0, canIdentify: canIdentify, tick: A_TickCount})
  }

  _ReadHid(packet, packetSize, deviceHandle) {
    reportSize := NumGet(packet, this.headerSize, "UInt")
    reportCount := NumGet(packet, this.headerSize + 4, "UInt")
    dataOffset := this.headerSize + 8
    if (!reportSize || reportCount * reportSize > packetSize - dataOffset)
      return
    loop Min(reportCount, 32) {
      reportOffset := dataOffset + (A_Index - 1) * reportSize
      reportHex := ""
      loop Min(reportSize, 256)
        reportHex .= Format("{:02X} ", NumGet(packet, reportOffset + A_Index - 1, "UChar"))
      details := "bytes=" reportSize " " RTrim(reportHex) (reportSize > 256 ? " [clipped]" : "")
      reportData := Buffer(Min(reportSize, 256), 0)
      DllCall("RtlMoveMemory", "Ptr", reportData, "Ptr", packet.Ptr + reportOffset, "UPtr", reportData.Size)
      this.onInput.Call({handle: deviceHandle, kind: "HID", details: details, reportData: reportData, reportId: NumGet(packet, reportOffset, "UChar"), reportLength: reportSize, movementOnly: false, canIdentify: true, tick: A_TickCount})
    }
    if (reportCount > 32)
      this._ReportError("HID packet preview clipped: " reportCount " reports, first 32 shown")
  }

  _ReportError(message, path := "") {
    if (this.errorTimes.Has(message) && A_TickCount - this.errorTimes[message] < 5000)
      return
    this.errorTimes[message] := A_TickCount
    this.errors.Push(A_TickCount " | " message)
    if (this.errors.Length > 100)
      this.errors.RemoveAt(1)
    this.onInput.Call({handle: 0, path: path, kind: "Status", details: message, movementOnly: false, tick: A_TickCount})
  }
}
