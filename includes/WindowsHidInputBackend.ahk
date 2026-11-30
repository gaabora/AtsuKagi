class WindowsHidInputBackend {
  static DIGCF_PRESENT_INTERFACES := 0x12
  static ERROR_NO_MORE_ITEMS := 259
  static ERROR_IO_PENDING := 997
  static ERROR_IO_INCOMPLETE := 996
  static ERROR_NOT_FOUND := 1168
  static FILE_FLAG_OVERLAPPED := 0x40000000
  static GENERIC_READ := 0x80000000
  static HIDP_STATUS_SUCCESS := 0x00110000

  __New(onInput, onError, getDeviceName) {
    this.onInput := onInput
    this.onError := onError
    this.getDeviceName := getDeviceName
    this.devices := Map()
    this.reader := 0
    this.readers := Map()
    this.pollCursor := 0
    this.retiredReaders := []
    this.hidGuid := Buffer(16, 0)
    DllCall("hid\HidD_GetHidGuid", "Ptr", this.hidGuid)
    this.pollCallback := this._poll.Bind(this)
  }

  Enumerate() {
    deviceSet := DllCall("setupapi\SetupDiGetClassDevsW", "Ptr", this.hidGuid, "Ptr", 0, "Ptr", 0, "UInt", WindowsHidInputBackend.DIGCF_PRESENT_INTERFACES, "Ptr")
    if (deviceSet = -1)
      throw OSError(A_LastError, "SetupDiGetClassDevsW")
    devices := Map()
    try {
      idx := 0
      loop {
        interfaceData := Buffer(24 + A_PtrSize, 0)
        NumPut("UInt", interfaceData.Size, interfaceData)
        if (!DllCall("setupapi\SetupDiEnumDeviceInterfaces", "Ptr", deviceSet, "Ptr", 0, "Ptr", this.hidGuid, "UInt", idx, "Ptr", interfaceData)) {
          if (A_LastError = WindowsHidInputBackend.ERROR_NO_MORE_ITEMS)
            break
          throw OSError(A_LastError, "SetupDiEnumDeviceInterfaces")
        }
        idx += 1
        try {
          requiredSize := 0
          DllCall("setupapi\SetupDiGetDeviceInterfaceDetailW", "Ptr", deviceSet, "Ptr", interfaceData, "Ptr", 0, "UInt", 0, "UInt*", &requiredSize, "Ptr", 0)
          if (!requiredSize)
            throw OSError(A_LastError, "SetupDiGetDeviceInterfaceDetailW")
          detailData := Buffer(requiredSize, 0)
          NumPut("UInt", A_PtrSize = 8 ? 8 : 6, detailData)
          if (!DllCall("setupapi\SetupDiGetDeviceInterfaceDetailW", "Ptr", deviceSet, "Ptr", interfaceData, "Ptr", detailData, "UInt", requiredSize, "Ptr", 0, "Ptr", 0))
            throw OSError(A_LastError, "SetupDiGetDeviceInterfaceDetailW")
          devicePath := StrGet(detailData.Ptr + 4, "UTF-16")
          pathKey := StrUpper(devicePath)
          devices[pathKey] := this.devices.Has(pathKey) ? this.devices[pathKey] : this._readDevice(devicePath)
        } catch Error as err {
          this.onError.Call("HID interface " idx ": " err.Message)
        }
      }
    } finally {
      DllCall("setupapi\SetupDiDestroyDeviceInfoList", "Ptr", deviceSet)
    }
    this.devices := devices
    for pathKey in this.readers.Clone() {
      if (!this.devices.Has(pathKey))
        this.StopReading("Disconnected", pathKey)
    }
    return this.devices
  }

  _readDevice(devicePath) {
    device := {handle: 0, kind: "HID", path: devicePath, ids: "unknown", usagePage: 0, usage: 0, inputBytes: 0, name: "HID device", metadataError: "", readState: "Not tried"}
    if (RegExMatch(devicePath, "i)VID_([0-9A-F]{4}).*PID_([0-9A-F]{4})", &deviceMatch))
      device.ids := StrUpper(deviceMatch[1] ":" deviceMatch[2])
    try device.name := this.getDeviceName.Call(devicePath, device.name)
    catch Error as err
      this.onError.Call("HID name " devicePath ": " err.Message)
    fileHandle := DllCall("CreateFileW", "WStr", devicePath, "UInt", 0, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
    if (fileHandle = -1) {
      device.metadataError := "Metadata open failed. Windows error " A_LastError
      this.onError.Call(device.metadataError " | " devicePath)
      return device
    }
    try {
      attributes := Buffer(12, 0)
      NumPut("UInt", attributes.Size, attributes)
      if (DllCall("hid\HidD_GetAttributes", "Ptr", fileHandle, "Ptr", attributes, "UChar"))
        device.ids := Format("{:04X}:{:04X}", NumGet(attributes, 4, "UShort"), NumGet(attributes, 6, "UShort"))
      productName := Buffer(512, 0)
      if (DllCall("hid\HidD_GetProductString", "Ptr", fileHandle, "Ptr", productName, "UInt", productName.Size, "UChar") && StrGet(productName, "UTF-16") != "")
        device.name := StrGet(productName, "UTF-16")
      this._readCaps(fileHandle, device)
    } catch Error as err {
      device.metadataError := err.Message
      this.onError.Call("HID metadata " devicePath ": " err.Message)
    } finally {
      DllCall("CloseHandle", "Ptr", fileHandle)
    }
    return device
  }

  _readCaps(fileHandle, device) {
    preparsedData := 0
    if (!DllCall("hid\HidD_GetPreparsedData", "Ptr", fileHandle, "Ptr*", &preparsedData, "UChar"))
      throw OSError(A_LastError, "HidD_GetPreparsedData")
    try {
      capabilities := Buffer(64, 0)
      status := DllCall("hid\HidP_GetCaps", "Ptr", preparsedData, "Ptr", capabilities, "UInt")
      if (status != WindowsHidInputBackend.HIDP_STATUS_SUCCESS)
        throw Error("HidP_GetCaps failed: " Format("0x{:08X}", status))
      device.usage := NumGet(capabilities, 0, "UShort")
      device.usagePage := NumGet(capabilities, 2, "UShort")
      device.inputBytes := NumGet(capabilities, 4, "UShort")
      device.kind := device.usagePage = 1 && device.usage = 6 ? "Keyboard" : device.usagePage = 1 && device.usage = 2 ? "Mouse" : "HID"
      device.metadataError := ""
    } finally {
      DllCall("hid\HidD_FreePreparsedData", "Ptr", preparsedData, "UChar")
    }
  }

  StartReading(devicePath) {
    pathKey := StrUpper(devicePath)
    if (this.readers.Has(pathKey)) {
      this.reader := this.readers[pathKey]
      return true
    }
    if (!this.devices.Has(pathKey))
      return false
    device := this.devices[pathKey]
    fileHandle := DllCall("CreateFileW", "WStr", device.path, "UInt", WindowsHidInputBackend.GENERIC_READ, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", WindowsHidInputBackend.FILE_FLAG_OVERLAPPED, "Ptr", 0, "Ptr")
    if (fileHandle = -1) {
      device.readState := "Read open failed. Windows error " A_LastError
      this.onError.Call(device.readState " | " device.path)
      return false
    }
    eventHandle := 0
    try {
      this._readCaps(fileHandle, device)
      if (!device.inputBytes)
        throw Error("This HID collection has no input reports")
      eventHandle := DllCall("CreateEventW", "Ptr", 0, "Int", 1, "Int", 0, "Ptr", 0, "Ptr")
      if (!eventHandle)
        throw OSError(A_LastError, "CreateEventW")
      this.reader := {device: device, file: fileHandle, event: eventHandle, buffer: Buffer(device.inputBytes, 0), overlapped: 0, pending: false, packets: 0, requests: 0, startedTick: A_TickCount}
      this.readers[pathKey] := this.reader
      device.readState := "Opened; read requests=0; packets=0"
      SetTimer(this.pollCallback, 25)
      return true
    } catch Error as err {
      device.readState := "Read start failed: " err.Message
      this.onError.Call(device.readState " | " device.path)
      if (eventHandle)
        DllCall("CloseHandle", "Ptr", eventHandle)
      DllCall("CloseHandle", "Ptr", fileHandle)
      return false
    }
  }

  HasReader(path) {
    return this.readers.Has(StrUpper(path))
  }

  StopReading(reason := "Stopped", path := "") {
    priorCritical := A_IsCritical
    Critical("On")
    try {
      for pathKey, reader in this.readers.Clone() {
        if (path != "" && pathKey != StrUpper(path))
          continue
        this.readers.Delete(pathKey)
        reader.device.readState := reason "; read requests=" reader.requests "; packets=" reader.packets "; elapsed ms=" (A_TickCount - reader.startedTick)
        if (reader.pending && !DllCall("CancelIoEx", "Ptr", reader.file, "Ptr", reader.overlapped) && A_LastError != WindowsHidInputBackend.ERROR_NOT_FOUND)
          this.onError.Call("HID read cancellation failed. Windows error " A_LastError " | " reader.device.path, reader.device.path)
        this.retiredReaders.Push(reader)
      }
      this.reader := 0
      for pathKey, reader in this.readers {
        this.reader := reader
        break
      }
      this._releaseRetired()
      if (!this.readers.Count && !this.retiredReaders.Length)
        SetTimer(this.pollCallback, 0)
    } finally {
      Critical(priorCritical)
    }
  }

  _releaseRetired() {
    idx := this.retiredReaders.Length
    while (idx > 0) {
      reader := this.retiredReaders[idx]
      bytesRead := 0
      if (reader.pending && !DllCall("GetOverlappedResult", "Ptr", reader.file, "Ptr", reader.overlapped, "UInt*", &bytesRead, "Int", 0) && A_LastError = WindowsHidInputBackend.ERROR_IO_INCOMPLETE) {
        idx -= 1
        continue
      }
      DllCall("CloseHandle", "Ptr", reader.file)
      DllCall("CloseHandle", "Ptr", reader.event)
      this.retiredReaders.RemoveAt(idx)
      idx -= 1
    }
  }

  _poll(*) {
    priorCritical := A_IsCritical
    Critical("On")
    try {
      this._releaseRetired()
      snapshot := []
      for pathKey, reader in this.readers
        snapshot.Push(reader)
      pollStartedAll := A_TickCount
      loop snapshot.Length {
        this.pollCursor := Mod(this.pollCursor, snapshot.Length) + 1
        reader := snapshot[this.pollCursor]
        pathKey := StrUpper(reader.device.path)
        if (!this.readers.Has(pathKey))
          continue
        try {
          pollStarted := A_TickCount
          loop 8 {
            if (!reader.pending) {
              reader.overlapped := Buffer(A_PtrSize * 3 + 8, 0)
              NumPut("Ptr", reader.event, reader.overlapped, A_PtrSize * 2 + 8)
              DllCall("ResetEvent", "Ptr", reader.event)
              reader.requests += 1
              reader.device.readState := "Waiting for input; read requests=" reader.requests "; packets=" reader.packets
              result := DllCall("ReadFile", "Ptr", reader.file, "Ptr", reader.buffer, "UInt", reader.buffer.Size, "Ptr", 0, "Ptr", reader.overlapped)
              if (!result && A_LastError != WindowsHidInputBackend.ERROR_IO_PENDING)
                throw OSError(A_LastError, "ReadFile")
              reader.pending := true
            }
            bytesRead := 0
            if (!DllCall("GetOverlappedResult", "Ptr", reader.file, "Ptr", reader.overlapped, "UInt*", &bytesRead, "Int", 0)) {
              if (A_LastError = WindowsHidInputBackend.ERROR_IO_INCOMPLETE)
                break
              throw OSError(A_LastError, "GetOverlappedResult")
            }
            reader.pending := false
            if (!bytesRead)
              throw Error("HID read returned no data")
            reader.packets += 1
            reader.device.readState := "Reading; read requests=" reader.requests "; packets=" reader.packets
            reportHex := ""
            loop Min(bytesRead, 256)
              reportHex .= Format("{:02X} ", NumGet(reader.buffer, A_Index - 1, "UChar"))
            details := "bytes=" bytesRead " " RTrim(reportHex) (bytesRead > 256 ? " [clipped]" : "")
            reportData := Buffer(Min(bytesRead, 256), 0)
            DllCall("RtlMoveMemory", "Ptr", reportData, "Ptr", reader.buffer, "UPtr", reportData.Size)
            this.onInput.Call({handle: 0, path: reader.device.path, kind: "Direct HID", details: details, reportData: reportData, reportId: NumGet(reader.buffer, 0, "UChar"), reportLength: bytesRead, movementOnly: false, canIdentify: true, tick: A_TickCount})
            if (!this.readers.Has(pathKey) || this.readers[pathKey] != reader)
              break
            if (A_TickCount - pollStarted >= 10)
              break
          }
        } catch Error as err {
          errorText := "Direct HID read failed: " err.Message
          this.StopReading(errorText, pathKey)
          this.onError.Call(errorText " | " reader.device.path, reader.device.path)
        }
        if (A_TickCount - pollStartedAll >= 8)
          break
      }
      if (!this.readers.Count && !this.retiredReaders.Length)
        SetTimer(this.pollCallback, 0)
    } catch Error as err {
      errorText := "Direct HID read failed: " err.Message
      this.StopReading(errorText)
      this.onError.Call(errorText)
    } finally {
      Critical(priorCritical)
    }
  }
}
