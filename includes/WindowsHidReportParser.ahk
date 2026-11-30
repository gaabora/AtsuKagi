#DllLoad "%A_WinDir%\System32\hid.dll"

class WindowsHidReportParser {
  static CAPS_BYTES := 72
  static SUCCESS := 0x00110000

  __New(path, allowUnsupported := false) {
    this.preparsed := 0
    this.buttonReports := Map()
    this.buttonFields := Map()
    this.valueFields := Map()
    this.signature := "hid-v1"
    this.description := "hid-fields-v1"
    this.bindable := false
    fileHandle := DllCall("CreateFileW", "WStr", path, "UInt", 0, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
    if (fileHandle = -1)
      throw OSError(A_LastError, "Open HID description")
    try {
      preparsed := 0
      if (!DllCall("hid\HidD_GetPreparsedData", "Ptr", fileHandle, "Ptr*", &preparsed, "UChar"))
        throw OSError(A_LastError, "HidD_GetPreparsedData")
      this.preparsed := preparsed
      caps := Buffer(64, 0)
      this._check(DllCall("hid\HidP_GetCaps", "Ptr", this.preparsed, "Ptr", caps, "UInt"), "HidP_GetCaps")
      this.reportBytes := NumGet(caps, 4, "UShort")
      this.pointer := NumGet(caps, 2, "UShort") = 1 && (NumGet(caps, 0, "UShort") = 1 || NumGet(caps, 0, "UShort") = 2)
      if (!this.reportBytes || this.reportBytes > 256)
        throw Error("This report size needs a device profile. Open Diagnostics to keep its report.")
      this.dataCapacity := DllCall("hid\HidP_MaxDataListLength", "Int", 0, "Ptr", this.preparsed, "UInt")
      if ((!this.dataCapacity && !allowUnsupported) || this.dataCapacity > 4096)
        throw Error("This HID data count needs a device profile.")
      this.signature .= ":" this.reportBytes
      this.description .= ":" this.reportBytes
      attributes := Buffer(12, 0)
      NumPut("UInt", attributes.Size, attributes)
      if (DllCall("hid\HidD_GetAttributes", "Ptr", fileHandle, "Ptr", attributes, "UChar"))
        this.description .= Format("|Device:{:04X}:{:04X}:{:04X}", NumGet(attributes, 4, "UShort"), NumGet(attributes, 6, "UShort"), NumGet(attributes, 8, "UShort"))
      this._readButtons(NumGet(caps, 46, "UShort"))
      this._readValues(NumGet(caps, 48, "UShort"))
      if (!this.bindable && !allowUnsupported)
        throw Error("No standard buttons or relative controls found. This input needs a device profile. Try another input of this device.")
    } catch Error as err {
      this.Close()
      throw err
    } finally {
      DllCall("CloseHandle", "Ptr", fileHandle)
    }
  }

  Close() {
    if (this.preparsed) {
      DllCall("hid\HidD_FreePreparsedData", "Ptr", this.preparsed, "UChar")
      this.preparsed := 0
    }
  }

  Decode(report, reportLength) {
    if (!this.preparsed || reportLength != this.reportBytes || report.Size != reportLength)
      throw Error("HID report size changed. Stop and select the device again.")
    reportId := NumGet(report, 0, "UChar")
    result := {groups: [], values: []}
    if (!this.buttonFields.Count && !this.valueFields.Count)
      return result
    dataLength := this.dataCapacity
    dataList := Buffer(dataLength * 8, 0)
    status := DllCall("hid\HidP_GetData", "Int", 0, "Ptr", dataList, "UInt*", &dataLength, "Ptr", this.preparsed, "Ptr", report, "UInt", reportLength, "UInt")
    this._check(status, "HidP_GetData")
    buttons := Map()
    loop dataLength {
      offset := (A_Index - 1) * 8
      dataKey := reportId ":" NumGet(dataList, offset, "UShort")
      if (this.buttonFields.Has(dataKey)) {
        if (NumGet(dataList, offset + 4, "UChar"))
          buttons[this.buttonFields[dataKey]] := true
        continue
      }
      if (!this.valueFields.Has(dataKey))
        continue
      field := this.valueFields[dataKey]
      rawValue := NumGet(dataList, offset + 4, "UInt")
      value := rawValue & ((1 << field.bits) - 1)
      if (field.minimum < 0 && (value & (1 << (field.bits - 1))))
        value -= 1 << field.bits
      if (value < field.minimum || value > field.maximum)
        continue
      result.values.Push({id: this._id(field.reportId, field.page, field.link, field.usage), value: value, absolute: field.absolute})
    }
    if (this.buttonReports.Has(reportId))
      result.groups.Push({key: reportId, buttons: buttons})
    return result
  }

  _readButtons(count) {
    if (!count)
      return
    caps := Buffer(count * WindowsHidReportParser.CAPS_BYTES, 0)
    this._check(DllCall("hid\HidP_GetButtonCaps", "Int", 0, "Ptr", caps, "UShort*", &count, "Ptr", this.preparsed, "UInt"), "HidP_GetButtonCaps")
    loop count {
      offset := (A_Index - 1) * WindowsHidReportParser.CAPS_BYTES
      this._describe(caps, offset, false)
      page := NumGet(caps, offset, "UShort")
      if (page >= 0xFF00 || NumGet(caps, offset + 3, "UChar"))
        continue
      reportId := NumGet(caps, offset + 2, "UChar")
      link := NumGet(caps, offset + 6, "UShort")
      minimum := NumGet(caps, offset + 56, "UShort")
      maximum := NumGet(caps, offset + 12, "UChar") ? NumGet(caps, offset + 58, "UShort") : minimum
      if (maximum < minimum || maximum - minimum > 4096)
        throw Error("Invalid HID button range")
      dataIndex := NumGet(caps, offset + 68, "UShort")
      this.buttonReports[reportId] := true
      loop maximum - minimum + 1 {
        usageOffset := A_Index - 1
        this.buttonFields[reportId ":" (dataIndex + usageOffset)] := this._id(reportId, page, link, minimum + usageOffset)
      }
      this.signature .= "|B:" reportId ":" page ":" link ":" minimum ":" maximum ":" dataIndex
      this.bindable := true
    }
  }

  _readValues(count) {
    if (!count)
      return
    caps := Buffer(count * WindowsHidReportParser.CAPS_BYTES, 0)
    this._check(DllCall("hid\HidP_GetValueCaps", "Int", 0, "Ptr", caps, "UShort*", &count, "Ptr", this.preparsed, "UInt"), "HidP_GetValueCaps")
    loop count {
      offset := (A_Index - 1) * WindowsHidReportParser.CAPS_BYTES
      this._describe(caps, offset, true)
      page := NumGet(caps, offset, "UShort")
      bits := NumGet(caps, offset + 18, "UShort")
      isRange := NumGet(caps, offset + 12, "UChar")
      if (page >= 0xFF00 || NumGet(caps, offset + 3, "UChar") || !bits || bits > 32 || (!isRange && NumGet(caps, offset + 20, "UShort") != 1))
        continue
      minimumUsage := NumGet(caps, offset + 56, "UShort")
      maximumUsage := isRange ? NumGet(caps, offset + 58, "UShort") : minimumUsage
      if (maximumUsage < minimumUsage || maximumUsage - minimumUsage > 1024)
        throw Error("This HID value range needs a device profile.")
      loop maximumUsage - minimumUsage + 1 {
        field := {reportId: NumGet(caps, offset + 2, "UChar"), page: page, link: NumGet(caps, offset + 6, "UShort"), usage: minimumUsage + A_Index - 1}
        if (this.pointer && page = 1 && (field.usage = 0x30 || field.usage = 0x31))
          continue
        field.bits := bits
        field.absolute := !!NumGet(caps, offset + 15, "UChar")
        field.minimum := NumGet(caps, offset + 40, "Int")
        field.maximum := NumGet(caps, offset + 44, "Int")
        if (field.minimum >= 0 && field.maximum < 0)
          field.maximum += 1 << 32
        dataIndex := NumGet(caps, offset + 68, "UShort") + A_Index - 1
        this.valueFields[field.reportId ":" dataIndex] := field
        this.signature .= "|V:" this._id(field.reportId, page, field.link, field.usage) ":" bits ":" field.absolute ":" field.minimum ":" field.maximum
        if (!field.absolute)
          this.bindable := true
      }
    }
  }

  _id(reportId, page, link, usage) {
    return Format("HID.R{:02X}.P{:04X}.L{:04X}.U{:04X}", reportId, page, link, usage)
  }

  _describe(caps, offset, value) {
    this.description .= value ? "|VC:" : "|BC:"
    for byteOffset in (value ? [0, 1, 2, 4, 5, 6, 7, 12, 15, 16, 18, 19, 20, 21, 40, 41, 42, 43, 44, 45, 46, 47, 56, 57, 58, 59, 68, 69, 70, 71] : [0, 1, 2, 4, 5, 6, 7, 12, 56, 57, 58, 59, 68, 69, 70, 71])
      this.description .= Format("{:02X}", NumGet(caps, offset + byteOffset, "UChar"))
  }

  _check(status, operation) {
    if (status != WindowsHidReportParser.SUCCESS)
      throw Error(operation " failed: " Format("0x{:08X}", status))
  }
}
