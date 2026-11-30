#Requires AutoHotkey v2.0
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\includes\WindowsHidInputBackend.ahk
#Include ..\includes\WindowsRawInputBackend.ahk
#Include ..\includes\WindowsK20ModeBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(DeviceInputBackendTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(DeviceInputBackendTests)

class DeviceInputBufferTestBackend extends WindowsRawInputBackend {
  __New() {
    this.headerSize := 8 + A_PtrSize * 2
    this.events := []
    this.errors := []
    this.onInput := (event) => this.events.Push(event)
  }

  _ReportError(message, path := "") {
    this.errors.Push(message)
  }

  CreateHidPacket(reportSize, reportCount) {
    packet := Buffer(this.headerSize + 8 + reportSize * reportCount, 0)
    NumPut("UInt", reportSize, "UInt", reportCount, packet, this.headerSize)
    return packet
  }
}

class DeviceInputPendingK20TestBackend extends WindowsK20ModeBackend {
  __New() {
    this.recordReadable := true
    this.restoreRequired := true
    this.status := ""
  }
}

class DeviceInputBackendTests {
  T01_KeyboardPacketsKeepScanCodeAndReleaseFlags() {
    backend := DeviceInputBufferTestBackend()
    packet := Buffer(backend.headerSize + 16, 0)
    NumPut("UShort", 0x1E, "UShort", 2, packet, backend.headerSize)
    NumPut("UShort", 0x41, packet, backend.headerSize + 6)
    backend._ReadKeyboard(packet, 101)
    NumPut("UShort", 3, packet, backend.headerSize + 2)
    backend._ReadKeyboard(packet, 101)
    pressed := backend.events[1]
    released := backend.events[2]
    Yunit.Assert(pressed.kind = "Keyboard" && pressed.handle = 101 && pressed.scanCode = 0x1E && pressed.virtualKey = 0x41, "keyboard input must keep source and physical key fields")
    Yunit.Assert(pressed.flags = 2 && pressed.canIdentify && released.flags = 3 && !released.canIdentify, "only a key press may identify a source")
  }

  T02_MouseWheelDataStaysSigned() {
    backend := DeviceInputBufferTestBackend()
    packet := Buffer(backend.headerSize + 24, 0)
    NumPut("UShort", 0x400, "Short", -120, packet, backend.headerSize + 4)
    backend._ReadMouse(packet, 102)
    vertical := backend.events[1]
    NumPut("UShort", 0x800, "Short", 120, packet, backend.headerSize + 4)
    backend._ReadMouse(packet, 102)
    horizontal := backend.events[2]
    Yunit.Assert(vertical.buttonFlags = 0x400 && vertical.buttonData = -120 && vertical.canIdentify && !vertical.movementOnly, "negative wheel data must not become an unsigned value")
    Yunit.Assert(horizontal.buttonFlags = 0x800 && horizontal.buttonData = 120 && horizontal.canIdentify, "horizontal wheel data must keep its own flag and signed value")
  }

  T03_MouseMovementCannotIdentifyAButtonSource() {
    backend := DeviceInputBufferTestBackend()
    packet := Buffer(backend.headerSize + 24, 0)
    NumPut("Int", -20, "Int", 35, packet, backend.headerSize + 12)
    backend._ReadMouse(packet, 103)
    event := backend.events[1]
    Yunit.Assert(event.kind = "Mouse" && event.handle = 103 && event.movementOnly && !event.canIdentify, "pointer movement must stay separate from source selection by a button")
    Yunit.Assert(InStr(event.details, "x=-20 y=35"), "diagnostics must keep the signed movement values")
  }

  T04_HidReportsOwnSeparateCopiesOfTheirBytes() {
    backend := DeviceInputBufferTestBackend()
    packet := backend.CreateHidPacket(3, 2)
    dataOffset := backend.headerSize + 8
    NumPut("UChar", 8, "UChar", 17, "UChar", 18, "UChar", 9, "UChar", 33, "UChar", 34, packet, dataOffset)
    backend._ReadHid(packet, packet.Size, 104)
    first := backend.events[1]
    second := backend.events[2]
    NumPut("UChar", 255, packet, dataOffset + 1)
    NumPut("UChar", 254, first.reportData, 2)
    Yunit.Assert(backend.events.Length = 2 && first.reportId = 8 && second.reportId = 9 && first.reportLength = 3, "each report must produce one event with its own ID")
    Yunit.Assert(NumGet(first.reportData, 1, "UChar") = 17 && NumGet(second.reportData, 1, "UChar") = 33 && NumGet(second.reportData, 2, "UChar") = 34, "saved reports must not share the packet buffer or each other's buffer")
  }

  T05_LargeHidReportKeepsFullLengthAndClipsCopiedBytes() {
    backend := DeviceInputBufferTestBackend()
    packet := backend.CreateHidPacket(300, 1)
    dataOffset := backend.headerSize + 8
    NumPut("UChar", 7, packet, dataOffset)
    NumPut("UChar", 85, packet, dataOffset + 255)
    backend._ReadHid(packet, packet.Size, 105)
    event := backend.events[1]
    Yunit.Assert(event.reportLength = 300 && event.reportData.Size = 256 && event.reportId = 7, "copy limits must not change the full report length")
    Yunit.Assert(NumGet(event.reportData, 255, "UChar") = 85 && InStr(event.details, "[clipped]"), "clipped report data must include its last allowed byte and an explicit mark")
  }

  T06_InvalidHidPacketDoesNotReadPastItsData() {
    backend := DeviceInputBufferTestBackend()
    packet := backend.CreateHidPacket(4, 1)
    NumPut("UInt", 2, packet, backend.headerSize + 4)
    backend._ReadHid(packet, packet.Size, 106)
    NumPut("UInt", 0, packet, backend.headerSize)
    backend._ReadHid(packet, packet.Size, 106)
    Yunit.Assert(!backend.events.Length && !backend.errors.Length, "truncated and zero-size reports must not emit input or read beyond the packet")
  }

  T07_HidPacketCountLimitReportsClipping() {
    backend := DeviceInputBufferTestBackend()
    packet := backend.CreateHidPacket(1, 33)
    backend._ReadHid(packet, packet.Size, 107)
    Yunit.Assert(backend.events.Length = 32 && backend.errors.Length = 1, "one packet must publish at most 32 report events and one clipping message")
    Yunit.Assert(InStr(backend.errors[1], "33 reports, first 32 shown"), "the message must keep the original report count")
  }

  T08_K20CandidateRequiresTheExactCollectionMetadata() {
    backend := DeviceInputPendingK20TestBackend()
    device := {hid: {inputBytes: 12}, ids: "256C:0069", usagePage: 0xFF00, usage: 1}
    Yunit.Assert(backend.IsCandidate(device), "the expected vendor collection may proceed to separate physical and firmware checks")
    device.hid.inputBytes := 11
    Yunit.Assert(!backend.IsCandidate(device), "a different report length must not be a K20 candidate")
    device.hid.inputBytes := 12
    device.usagePage := 1
    Yunit.Assert(!backend.IsCandidate(device), "an ordinary keyboard collection must not be a K20 raw-mode candidate")
  }

  T09_PendingK20RecoveryRejectsModeChangeBeforeNativeAccess() {
    backend := DeviceInputPendingK20TestBackend()
    Yunit.Assert(!backend.EnableRaw({}), "pending recovery must reject a new mode request before reading any device fields")
    Yunit.Assert(InStr(backend.status, "Restore K20 keys"), "the rejected request must explain the required recovery action")
  }
}
