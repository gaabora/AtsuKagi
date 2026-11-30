class WindowsK20ModeBackend {
  static FIRMWARE_INDEX := 201
  static RAW_MODE_INDEX := 200
  static FIRMWARE_PATTERN := "^HUION_T21h_[0-9]{6}$"

  __New(hidBackend, getUsbDeviceInstanceId, recoveryPath, onError) {
    this.hidBackend := hidBackend
    this.getUsbDeviceInstanceId := getUsbDeviceInstanceId
    this.recoveryPath := recoveryPath
    this.onError := onError
    this.targetPath := ""
    this.usbInstanceId := ""
    this.firmware := ""
    this.restoreRequired := false
    this.seenDisconnect := false
    this.targetConnected := false
    this.recordReadable := true
    this.status := "No raw-mode request pending. Current device mode is not detected."
    try {
      savedRequired := IniRead(this.recoveryPath, "K20", "RestoreRequired", "0")
      if (savedRequired != "0" && savedRequired != "1")
        throw Error("Invalid RestoreRequired value")
      this.restoreRequired := savedRequired = "1"
      if (this.restoreRequired) {
        this.targetPath := IniRead(this.recoveryPath, "K20", "InterfacePath")
        this.usbInstanceId := IniRead(this.recoveryPath, "K20", "UsbInstanceId")
        this.firmware := IniRead(this.recoveryPath, "K20", "Firmware")
        this.seenDisconnect := IniRead(this.recoveryPath, "K20", "SeenDisconnect", "0") = "1"
        if (this.targetPath = "" || !RegExMatch(this.usbInstanceId, "i)^USB\\VID_256C&PID_0069\\") || !RegExMatch(this.firmware, WindowsK20ModeBackend.FIRMWARE_PATTERN))
          throw Error("Incomplete K20 recovery target")
        this.status := "Recovery record found. Unplug K20 USB, power K20 off, then reconnect it. Check normal input before confirming."
      }
    } catch Error as err {
      this.recordReadable := false
      this.status := "Cannot read the recovery record. Raw-mode requests are disabled. " err.Message
      this.onError.Call(this.status)
    }
  }

  IsCandidate(device) {
    return device.hid && device.ids = "256C:0069" && device.usagePage = 0xFF00 && device.usage = 1 && device.hid.inputBytes = 12
  }

  EnableRaw(device) {
    if (!this.recordReadable || this.restoreRequired) {
      this.status := "Click Restore K20 keys before another raw-mode request."
      return false
    }
    this.firmware := ""
    opened := 0
    commandAttempted := false
    try {
      opened := this._openCheckedDevice(device)
      this.firmware := this._readFirmware(opened.handle)
      if (!this.hidBackend.StartReading(device.path))
        throw Error("Cannot open the selected K20 input reader. " device.hid.readState)
      this.targetPath := device.path
      this.usbInstanceId := opened.usbInstanceId
      this.seenDisconnect := false
      this.targetConnected := true
      this._saveRecovery()
      this.restoreRequired := true
      commandAttempted := true
      ; Index 200 changes device mode. Even a failed response can require USB recovery.
      responseBuffer := Buffer(252, 0)
      result := DllCall("hid\HidD_GetIndexedString", "Ptr", opened.handle, "UInt", WindowsK20ModeBackend.RAW_MODE_INDEX, "Ptr", responseBuffer, "UInt", responseBuffer.Size, "UChar")
      errorCode := A_LastError
      if (result) {
        this.status := "Raw-mode request returned success. Waiting for report 8; mode is not confirmed yet. Return requires USB unplug and K20 power off."
      } else {
        this.status := "Raw-mode request returned failure, Windows error " errorCode ". Device mode is unknown. Click Restore K20 keys even after this error."
        this.onError.Call(this.status " | " this.targetPath)
      }
      return result != 0
    } catch Error as err {
      if (!commandAttempted)
          this.hidBackend.StopReading("K20 start failed", device.path)
      this.status := "K20 raw-mode request failed: " err.Message (commandAttempted ? ". Device mode is unknown; click Restore K20 keys." : ". No raw-mode request was sent.")
      this.onError.Call(this.status)
      return false
    } finally {
      if (opened)
        DllCall("CloseHandle", "Ptr", opened.handle)
    }
  }

  BeginRecovery() {
    this.hidBackend.StopReading("K20 USB return", this.targetPath)
    this.status := "1. Unplug the K20 USB cable. 2. Turn K20 off. 3. Reconnect it to the same USB port and turn it on. 4. Check its normal keys, then click Keys work now."
  }

  ResumeReading(device) {
    opened := 0
    try {
      if (!this.recordReadable || !this.restoreRequired || this.seenDisconnect || StrUpper(device.path) != StrUpper(this.targetPath))
        throw Error("Click Restore K20 keys and finish the USB return steps first.")
      opened := this._openCheckedDevice(device, this.usbInstanceId)
      if (this._readFirmware(opened.handle) != this.firmware)
        throw Error("The K20 identity changed. Finish the USB return steps first.")
      if (!this.hidBackend.StartReading(device.path))
        throw Error("Cannot read K20. " device.hid.readState)
      this.status := "K20 reading resumed. No mode request was sent."
      return true
    } catch Error as err {
      this.hidBackend.StopReading("K20 resume failed", device.path)
      this.status := err.Message
      this.onError.Call(this.status)
      return false
    } finally {
      if (opened)
        DllCall("CloseHandle", "Ptr", opened.handle)
    }
  }

  ObserveDevices(devices) {
    if (!this.restoreRequired)
      return
    isConnected := devices.Has(StrUpper(this.targetPath))
    if (!isConnected && !this.seenDisconnect) {
      this.seenDisconnect := true
      this.status := "K20 disconnected. Turn it off, reconnect to the same USB port, then check normal input."
      try IniWrite("1", this.recoveryPath, "K20", "SeenDisconnect")
      catch Error as err
        this.onError.Call("Cannot save the K20 disconnect state. " err.Message)
    }
    if (isConnected && !this.targetConnected && this.seenDisconnect)
      this.status := "K20 reconnected. Check that its normal keys work. Then click Keys work now. Reconnect alone does not confirm the device mode."
    this.targetConnected := isConnected
  }

  ObserveInput(event) {
    if (!this.restoreRequired || event.kind != "Direct HID" || StrUpper(event.path) != StrUpper(this.targetPath))
      return
    if (event.reportId = 8 && event.reportLength = 12)
      this.status := "Raw report 8 received from K20. To return, click Restore K20 keys and follow the power-off steps."
  }

  ConfirmNormalInput(devices) {
    if (!this.restoreRequired || !this.seenDisconnect || !devices.Has(StrUpper(this.targetPath))) {
      this.status := "First unplug K20, power it off, and reconnect it to the same USB port. Then check its normal keys."
      return false
    }
    try {
      currentUsbId := this.getUsbDeviceInstanceId.Call(this.targetPath)
      if (currentUsbId != this.usbInstanceId)
        throw Error("The USB device identity differs from the saved target")
      IniWrite("0", this.recoveryPath, "K20", "RestoreRequired")
      this.restoreRequired := false
      this.status := "Normal input confirmed by the user. No raw-mode request is pending."
      return true
    } catch Error as err {
      this.status := "Cannot finish K20 recovery. " err.Message
      this.onError.Call(this.status)
      return false
    }
  }

  GetReport() {
    return "K20 MODE`r`n" this.status "`r`nFirmware=" this.firmware "; restore required=" this.restoreRequired "; disconnect seen=" this.seenDisconnect "`r`nTarget=" this.targetPath "`r`nUSB instance=" this.usbInstanceId "`r`nRecovery record=" this.recoveryPath "`r`n"
  }

  _saveRecovery() {
    IniWrite(this.targetPath, this.recoveryPath, "K20", "InterfacePath")
    IniWrite(this.usbInstanceId, this.recoveryPath, "K20", "UsbInstanceId")
    IniWrite(this.firmware, this.recoveryPath, "K20", "Firmware")
    IniWrite("0", this.recoveryPath, "K20", "SeenDisconnect")
    IniWrite("1", this.recoveryPath, "K20", "RestoreRequired")
    if (IniRead(this.recoveryPath, "K20", "RestoreRequired") != "1" || IniRead(this.recoveryPath, "K20", "InterfacePath") != this.targetPath)
      throw Error("The K20 recovery record was not saved")
  }

  _readFirmware(fileHandle) {
    firmwareBuffer := Buffer(252, 0)
    if (!DllCall("hid\HidD_GetIndexedString", "Ptr", fileHandle, "UInt", WindowsK20ModeBackend.FIRMWARE_INDEX, "Ptr", firmwareBuffer, "UInt", firmwareBuffer.Size, "UChar"))
      throw Error("Firmware string 201 failed. Windows error " A_LastError)
    firmware := Trim(StrGet(firmwareBuffer, "UTF-16"))
    if (!RegExMatch(firmware, WindowsK20ModeBackend.FIRMWARE_PATTERN))
      throw Error("Unsupported firmware: " firmware ". Expected HUION_T21h_ followed by a six-digit date")
    return firmware
  }

  _openCheckedDevice(device, expectedUsbInstanceId := "") {
    if (!this.IsCandidate(device))
      throw Error("Select the K20 vendor HID row: 256C:0069, usage FF00:0001, 12 input bytes")
    usbInstanceId := this.getUsbDeviceInstanceId.Call(device.path)
    if (!RegExMatch(usbInstanceId, "i)^USB\\VID_256C&PID_0069\\"))
      throw Error("The physical USB parent does not match K20 (256C:0069): " usbInstanceId)
    if (expectedUsbInstanceId != "" && usbInstanceId != expectedUsbInstanceId)
      throw Error("The physical USB device differs from the saved K20.")
    this.targetPath := device.path
    this.usbInstanceId := usbInstanceId
    fileHandle := DllCall("CreateFileW", "WStr", device.path, "UInt", 0, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
    if (fileHandle = -1)
      throw OSError(A_LastError, "CreateFileW(K20 mode)")
    try {
      attributes := Buffer(12, 0)
      NumPut("UInt", attributes.Size, attributes)
      if (!DllCall("hid\HidD_GetAttributes", "Ptr", fileHandle, "Ptr", attributes, "UChar"))
        throw OSError(A_LastError, "HidD_GetAttributes")
      if (NumGet(attributes, 4, "UShort") != 0x256C || NumGet(attributes, 6, "UShort") != 0x0069)
        throw Error("K20 device IDs changed")
      productBuffer := Buffer(252, 0)
      if (!DllCall("hid\HidD_GetProductString", "Ptr", fileHandle, "Ptr", productBuffer, "UInt", productBuffer.Size, "UChar"))
        throw OSError(A_LastError, "HidD_GetProductString")
      if (StrGet(productBuffer, "UTF-16") != "Huion Keydial_K20")
        throw Error("The device product string is not Huion Keydial_K20")
      preparsedData := 0
      if (!DllCall("hid\HidD_GetPreparsedData", "Ptr", fileHandle, "Ptr*", &preparsedData, "UChar"))
        throw OSError(A_LastError, "HidD_GetPreparsedData")
      try {
        capabilities := Buffer(64, 0)
        status := DllCall("hid\HidP_GetCaps", "Ptr", preparsedData, "Ptr", capabilities, "UInt")
        if (status != WindowsHidInputBackend.HIDP_STATUS_SUCCESS || NumGet(capabilities, 0, "UShort") != 1 || NumGet(capabilities, 2, "UShort") != 0xFF00 || NumGet(capabilities, 4, "UShort") != 12)
          throw Error("The opened interface is not the expected K20 vendor collection")
      } finally {
        DllCall("hid\HidD_FreePreparsedData", "Ptr", preparsedData, "UChar")
      }
      return {handle: fileHandle, usbInstanceId: usbInstanceId}
    } catch Error as err {
      DllCall("CloseHandle", "Ptr", fileHandle)
      throw err
    }
  }
}
