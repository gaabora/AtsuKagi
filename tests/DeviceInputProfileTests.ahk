#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\includes\DeviceInputProfile.ahk
#Include ..\includes\HidUserProfile.ahk
#Include ..\includes\DeviceInputProtection.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(DeviceInputProfileTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(DeviceInputProfileTests)

CreateDeviceProfileKeyEvent(flags := 0, tick := 100) {
  return {kind: "Keyboard", virtualKey: 0x41, scanCode: 0x1E, flags: flags, tick: tick}
}

CreateDeviceProfileAxisDefinition(mode := "steps", step := 10, wrap := 0) {
  rule := Map("id", "Dial", "label", "Dial", "source", "HID.R01.P0001.L0000.U0037", "mode", mode,
    "step", step, "center", 0, "deadZone", 100, "hysteresis", 20, "wrap", wrap)
  return Map("fields", [], "axes", [rule])
}

CreateDeviceProfileAxisEvent(value, tick := 100) {
  return {path: "input", tick: tick, controlId: "HID.R01.P0001.L0000.U0037", state: "value", value: value, synthetic: false, reason: ""}
}

CreateDeviceProfileField(overrides := 0) {
  field := Map("id", "Button", "label", "Button", "kind", "button", "reportId", 1, "offset", 8, "bits", 1,
    "signed", 0, "pressed", 1, "guardByte", -1, "guardValue", 0, "positiveCode", "", "negativeCode", "")
  if (overrides is Map) {
    for key, value in overrides
      field[key] := value
  }
  return field
}

CreateDeviceProtectionDevices() {
  primary := {path: "primary", kind: "Keyboard", identity: Map("id", "primary-instance", "group", "primary-group", "known", true, "physical", true)}
  target := {path: "target", kind: "HID", identity: Map("id", "target-instance", "group", "target-group", "known", true, "physical", true)}
  return Map("PRIMARY", primary, "TARGET", target)
}

CompleteDeviceProtectionProof(protection, device, tick := 110) {
  for virtualKey in [0x75, 0x76, 0x77] {
    protection.Observe(device, {kind: "Keyboard", virtualKey: virtualKey, flags: 0, tick: tick})
    protection.Observe(device, {kind: "Keyboard", virtualKey: virtualKey, flags: 1, tick: tick + 1})
    tick += 10
  }
}

class DeviceInputProfileTests {
  T01_KeyboardRepeatAndReleaseArePerSource() {
    profile := DeviceInputProfile("first")
    other := DeviceInputProfile("second")
    pressed := profile.Decode(CreateDeviceProfileKeyEvent())
    Yunit.Assert(pressed.Length = 1 && pressed[1].state = "press" && pressed[1].path = "first", "a source must emit one named press")
    Yunit.Assert(!profile.Decode(CreateDeviceProfileKeyEvent()).Length, "keyboard auto-repeat must not add another press")
    Yunit.Assert(other.Decode(CreateDeviceProfileKeyEvent()).Length = 1, "a different source must keep independent held state")
    released := profile.Decode(CreateDeviceProfileKeyEvent(1))
    Yunit.Assert(released.Length = 1 && released[1].state = "release" && !profile.held.Count && other.held.Count = 1, "release must affect only the matching source")
    Yunit.Assert(!profile.Decode(CreateDeviceProfileKeyEvent(1)).Length, "an unmatched key-up must not invent a release")
  }

  T02_KeyboardExtendedFlagsAndInvalidPackets() {
    profile := DeviceInputProfile("keyboard")
    plain := profile.Decode(CreateDeviceProfileKeyEvent())
    extended := profile.Decode(CreateDeviceProfileKeyEvent(2))
    Yunit.Assert(plain[1].controlId != extended[1].controlId, "extended scan-code variants must have separate IDs")
    event := CreateDeviceProfileKeyEvent()
    event.virtualKey := 255
    Yunit.Assert(!profile.Decode(event).Length, "a fake keyboard overrun code must not become a control")
  }

  T03_MouseButtonsWheelsAndMovementStaySeparate() {
    profile := DeviceInputProfile("mouse")
    pressed := profile.Decode({kind: "Mouse", buttonFlags: 1, buttonData: 0, tick: 100})
    Yunit.Assert(pressed.Length = 1 && pressed[1].controlId = "Mouse.Button1", "mouse buttons must produce named controls")
    Yunit.Assert(!profile.Decode({kind: "Mouse", buttonFlags: 0, buttonData: 0, tick: 101}).Length, "pointer movement alone must not become a binding")
    wheel := profile.Decode({kind: "Mouse", buttonFlags: 0x400, buttonData: -120, tick: 102})
    Yunit.Assert(wheel.Length = 1 && wheel[1].state = "step" && wheel[1].controlId = "Mouse.WheelNegative" && profile.held.Count = 1, "wheel packets must not release held mouse buttons")
  }

  T04_ReportGroupsDoNotReleaseOtherReportButtons() {
    profile := DeviceInputProfile("hid")
    event := {kind: "HID", tick: 100}
    profile.Decode(event, {groups: [{key: "report-one", buttons: Map("first-button", true)}], values: []})
    profile.Decode(event, {groups: [{key: "report-two", buttons: Map("second-button", true)}], values: []})
    released := profile.Decode(event, {groups: [{key: "report-one", buttons: Map()}], values: []})
    Yunit.Assert(released.Length = 1 && released[1].controlId = "first-button" && profile.held.Has("second-button"), "a report must release only its own previous button state")
  }

  T05_ResetMarksReleasesAndClearsValueState() {
    profile := DeviceInputProfile("input")
    profile.Decode(CreateDeviceProfileKeyEvent())
    profile.Decode({kind: "HID", tick: 101}, {groups: [], values: [{id: "axis", absolute: true, value: 7}]})
    reset := profile.Reset(102, "Source stopped")
    Yunit.Assert(reset.Length = 1 && reset[1].synthetic && reset[1].reason = "Source stopped" && !profile.held.Count, "reset must emit marked releases, not ordinary input")
    Yunit.Assert(!profile.values.Count && !profile.groups.Count && !profile.Reset(103, "Again").Length, "reset must clear value and report history once")
  }

  T06_AxisFirstValueOnlySetsBaseline() {
    profile := HidUserProfile(CreateDeviceProfileAxisDefinition())
    output := profile.ApplyAxes(CreateDeviceProfileAxisEvent(45))
    Yunit.Assert(output.Length = 1 && profile.positions["Dial"] = 45, "the first absolute value must not emit a step")
  }

  T07_PositiveAndNegativeAxisStepsTruncateTowardZero() {
    positive := HidUserProfile(CreateDeviceProfileAxisDefinition())
    positive.ApplyAxes(CreateDeviceProfileAxisEvent(0))
    output := positive.ApplyAxes(CreateDeviceProfileAxisEvent(25))
    Yunit.Assert(output.Length = 3 && output[2].controlId = "Axis.Dial.Positive" && positive.remainders["Dial"] = 5, "positive partial units must remain after complete steps")
    negative := HidUserProfile(CreateDeviceProfileAxisDefinition())
    negative.ApplyAxes(CreateDeviceProfileAxisEvent(0))
    output := negative.ApplyAxes(CreateDeviceProfileAxisEvent(-25))
    Yunit.Assert(output.Length = 3 && output[2].controlId = "Axis.Dial.Negative" && negative.remainders["Dial"] = -5, "negative partial units must not round into an extra negative step")
  }

  T08_AxisRemainderAccumulatesAndCancelsAcrossDirection() {
    profile := HidUserProfile(CreateDeviceProfileAxisDefinition())
    profile.ApplyAxes(CreateDeviceProfileAxisEvent(0))
    Yunit.Assert(profile.ApplyAxes(CreateDeviceProfileAxisEvent(6)).Length = 1, "sub-unit motion must not invent a step")
    Yunit.Assert(profile.ApplyAxes(CreateDeviceProfileAxisEvent(11)).Length = 2 && profile.remainders["Dial"] = 1, "later motion must complete the saved partial step")
    Yunit.Assert(profile.ApplyAxes(CreateDeviceProfileAxisEvent(5)).Length = 1 && profile.remainders["Dial"] = -5, "opposite motion must cancel and then retain the negative remainder")
  }

  T09_AxisWrapUsesTheShortBoundaryDelta() {
    profile := HidUserProfile(CreateDeviceProfileAxisDefinition("steps", 10, 360))
    profile.ApplyAxes(CreateDeviceProfileAxisEvent(350))
    output := profile.ApplyAxes(CreateDeviceProfileAxisEvent(10))
    Yunit.Assert(output.Length = 3 && output[2].value = 1, "forward wrap must be a short positive motion")
    output := profile.ApplyAxes(CreateDeviceProfileAxisEvent(350))
    Yunit.Assert(output.Length = 3 && output[2].value = -1, "reverse wrap must be a short negative motion")
  }

  T10_AxisBurstOver64StepsFailsBeforeEmission() {
    profile := HidUserProfile(CreateDeviceProfileAxisDefinition("steps", 1))
    profile.ApplyAxes(CreateDeviceProfileAxisEvent(0))
    rejected := false
    try profile.ApplyAxes(CreateDeviceProfileAxisEvent(65))
    catch Error as burstError
      rejected := InStr(burstError.Message, "Axis burst") != 0
    Yunit.Assert(rejected && profile.positions["Dial"] = 0, "an oversized burst must fail without committing its new axis position")
  }

  T11_ThresholdHysteresisAndResetRelease() {
    profile := HidUserProfile(CreateDeviceProfileAxisDefinition("threshold"))
    Yunit.Assert(profile.ApplyAxes(CreateDeviceProfileAxisEvent(100)).Length = 1, "the dead-zone boundary must not press")
    pressed := profile.ApplyAxes(CreateDeviceProfileAxisEvent(101))
    Yunit.Assert(pressed.Length = 2 && pressed[2].state = "press", "a value past the dead zone must press")
    Yunit.Assert(profile.ApplyAxes(CreateDeviceProfileAxisEvent(90)).Length = 1, "release margin must keep the held threshold inside its hysteresis band")
    released := profile.ApplyAxes(CreateDeviceProfileAxisEvent(80))
    Yunit.Assert(released.Length = 2 && released[2].state = "release", "the release boundary must release")
    profile.ApplyAxes(CreateDeviceProfileAxisEvent(-101))
    reset := profile.Reset("input", 200, "Pause")
    Yunit.Assert(reset.Length = 1 && reset[1].controlId = "Axis.Dial.Negative" && reset[1].synthetic && !profile.positions.Count, "pause must release held thresholds and clear gesture state")
  }

  T12_CustomPacketSelectorAndSignedField() {
    field := CreateDeviceProfileField(Map("kind", "relative", "offset", 16, "bits", 8, "signed", 1, "guardByte", 1, "guardValue", 224))
    profile := HidUserProfile(Map("fields", [field], "axes", []))
    report := Buffer(3, 0)
    NumPut("UChar", 1, "UChar", 224, "UChar", 254, report)
    decoded := profile.Decode(report)
    Yunit.Assert(decoded.values.Length = 1 && decoded.values[1].value = -2 && !decoded.values[1].absolute, "signed vendor bits must decode from copied bytes")
    NumPut("UChar", 223, report, 1)
    Yunit.Assert(!profile.Decode(report).values.Length, "a different multiplexed packet must not update this field")
    NumPut("UChar", 224, report, 1)
    NumPut("UChar", 2, report, 0)
    Yunit.Assert(!profile.Decode(report).values.Length, "a different report ID must remain outside this field")
  }

  T13_ProfileLabelsKeepBothDirectionNames() {
    profile := HidUserProfile(CreateDeviceProfileAxisDefinition())
    Yunit.Assert(profile.Label("Axis.Dial.Positive.step") = "Dial +" && profile.Label("Axis.Dial.Negative.release") = "Dial - released", "current assignment keys must retain their direction and release labels")
  }

  T14_MainKeyboardProofRequiresTheWholePressReleaseSequence() {
    devices := CreateDeviceProtectionDevices()
    protection := DeviceInputProtection()
    protection.Begin("primary-group", "target-group", devices, false, 100)
    protection.Observe(devices["PRIMARY"], {kind: "Keyboard", virtualKey: 0x75, flags: 0, tick: 110})
    protection.Observe(devices["PRIMARY"], {kind: "Keyboard", virtualKey: 0x75, flags: 0, tick: 111})
    Yunit.Assert(!protection.confirmedAt && protection.position = 1, "repeat and a held first key must not count as a completed proof")
    protection.Observe(devices["PRIMARY"], {kind: "Keyboard", virtualKey: 0x75, flags: 1, tick: 112})
    for virtualKey in [0x76, 0x77] {
      protection.Observe(devices["PRIMARY"], {kind: "Keyboard", virtualKey: virtualKey, flags: 0, tick: 120 + virtualKey})
      protection.Observe(devices["PRIMARY"], {kind: "Keyboard", virtualKey: virtualKey, flags: 1, tick: 121 + virtualKey})
    }
    Yunit.Assert(protection.confirmedAt > 0 && protection.position = 4, "all three observed press/release pairs must confirm the proof")
  }

  T15_ChangedPrimaryIdentityCannotCompleteOrKeepTheProof() {
    for confirmed in [false, true] {
      devices := CreateDeviceProtectionDevices()
      protection := DeviceInputProtection()
      protection.Begin("primary-group", "target-group", devices, false, 100)
      if (confirmed)
        CompleteDeviceProtectionProof(protection, devices["PRIMARY"])
      devices["PRIMARY"].identity["id"] := "replacement-instance"
      protection.Observe(devices["PRIMARY"], {kind: "Keyboard", virtualKey: 0x75, flags: 0, tick: 200})
      Yunit.Assert(!protection.startedAt && !protection.confirmedAt, "a same-path replacement keyboard must invalidate pending and confirmed proof")
    }
  }

  T16_TargetLossOrIdentityChangeInvalidatesTheProof() {
    for change in ["missing", "id", "group", "known", "physical"] {
      devices := CreateDeviceProtectionDevices()
      protection := DeviceInputProtection()
      protection.Begin("primary-group", "target-group", devices, false, 100)
      CompleteDeviceProtectionProof(protection, devices["PRIMARY"])
      if (change = "missing")
        devices.Delete("TARGET")
      else
        devices["TARGET"].identity[change] := change = "id" || change = "group" ? "changed" : false
      protection.Refresh(devices, false, 200)
      Yunit.Assert(!protection.startedAt && !protection.confirmedAt && !protection.targetPaths.Count, "a lost or changed target must invalidate and clear proof scope")
    }
  }

  T17_ProofExpiresAndRemoteInputCannotQualify() {
    devices := CreateDeviceProtectionDevices()
    protection := DeviceInputProtection()
    rejected := false
    try protection.Begin("primary-group", "target-group", devices, true, 100)
    catch Error
      rejected := true
    Yunit.Assert(rejected && !protection.startedAt, "an RDP session must not start local keyboard proof")
    protection.Begin("primary-group", "target-group", devices, false, 100)
    protection.Observe(devices["PRIMARY"], {kind: "Keyboard", virtualKey: 0x75, flags: 0, tick: 30101})
    Yunit.Assert(!protection.startedAt, "an incomplete proof must expire after 30 seconds")
    protection.Begin("primary-group", "target-group", devices, false, 100)
    CompleteDeviceProtectionProof(protection, devices["PRIMARY"])
    protection.Refresh(devices, false, protection.confirmedAt + 30001)
    Yunit.Assert(!protection.confirmedAt, "a completed proof must expire after 30 seconds")
    protection.Begin("primary-group", "target-group", devices, false, 100)
    CompleteDeviceProtectionProof(protection, devices["PRIMARY"])
    protection.Refresh(devices, true, 200)
    Yunit.Assert(!protection.startedAt && !protection.confirmedAt, "entering an RDP session must clear an existing local proof")
  }

  T18_SeparateKnownPhysicalGroupsAreRequired() {
    devices := CreateDeviceProtectionDevices()
    protection := DeviceInputProtection()
    for primaryGroup in ["target-group", "unknown-group"] {
      rejected := false
      try protection.Begin(primaryGroup, "target-group", devices, false, 100)
      catch Error
        rejected := true
      Yunit.Assert(rejected && !protection.startedAt, "the same or an unknown physical group must not qualify as the main keyboard")
    }
    devices["PRIMARY"].identity["physical"] := false
    rejected := false
    try protection.Begin("primary-group", "target-group", devices, false, 100)
    catch Error
      rejected := true
    Yunit.Assert(rejected && !protection.confirmedAt, "a virtual keyboard must not qualify")
  }

  T19_ButtonSamplesKeepTheReportIdAndPressedValue() {
    samples := []
    for payload in [0x04, 0, 0x44, 0x80] {
      report := Buffer(2)
      NumPut("UChar", 7, "UChar", payload, report)
      samples.Push(report)
    }
    candidates := HidUserProfile.FindButtonCandidates(samples)
    Yunit.Assert(candidates.Length = 1, "changing packet counters must not match the repeated button pattern")
    candidate := candidates[1]
    Yunit.Assert(candidate.reportId = 7 && candidate.offset = 10 && candidate.pressed = 0, "an active-low button must keep its actual pressed value and captured report ID")
    field := CreateDeviceProfileField(Map("reportId", candidate.reportId, "offset", candidate.offset, "pressed", candidate.pressed))
    profile := HidUserProfile(Map("fields", [field], "axes", []))
    Yunit.Assert(profile.Decode(samples[2]).groups[1].buttons.Has("Custom.Button") && !profile.Decode(samples[1]).groups[1].buttons.Count, "the learned field must decode both press and release")
  }

  T20_ButtonSamplesDistinguishAmbiguousAndMixedReports() {
    samples := []
    for payload in [0, 0x03, 0, 0x03] {
      report := Buffer(2)
      NumPut("UChar", 1, "UChar", payload, report)
      samples.Push(report)
    }
    Yunit.Assert(HidUserProfile.FindButtonCandidates(samples).Length = 2, "two matching bits must stay ambiguous")
    NumPut("UChar", 2, samples[4])
    rejected := false
    try HidUserProfile.FindButtonCandidates(samples)
    catch Error
      rejected := true
    Yunit.Assert(rejected, "samples with mixed report IDs cannot suggest a button")
  }
}
