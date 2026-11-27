class K20InputProfile {
  static BUTTON_COUNT := 19
  static BUTTON_MASK := 0x7FFFF

  __New(devicePath) {
    this.devicePath := devicePath
    this.buttons := 0
  }

  Decode(report, tick) {
    if (report.Size != 12 || NumGet(report, 0, "UChar") != 8 || NumGet(report, 2, "UChar") != 1 || NumGet(report, 3, "UChar") != 1)
      return 0
    reportType := NumGet(report, 1, "UChar")
    if (reportType = 0xE0) {
      buttons := NumGet(report, 4, "UChar") | (NumGet(report, 5, "UChar") << 8) | (NumGet(report, 6, "UChar") << 16)
      if (buttons & ~K20InputProfile.BUTTON_MASK)
        return 0
      return this._updateButtons(buttons, tick)
    }
    if (reportType = 0xF1) {
      wheelCode := NumGet(report, 5, "UChar")
      if (wheelCode = 0)
        return []
      if (wheelCode != 1 && wheelCode != 2)
        return 0
      value := wheelCode = 1 ? 1 : -1
      controlId := value = 1 ? "K20.WheelPositive" : "K20.WheelNegative"
      return [this._controlEvent(controlId, "step", value, tick)]
    }
    return 0
  }

  Reset(tick, reason) {
    events := this._updateButtons(0, tick)
    for event in events {
      event.synthetic := true
      event.reason := reason
    }
    return events
  }

  _updateButtons(buttons, tick) {
    events := []
    changedButtons := this.buttons ^ buttons
    ; Release old buttons before pressing new ones in the same report.
    for state in ["release", "press"] {
      loop K20InputProfile.BUTTON_COUNT {
        buttonNumber := A_Index
        buttonBit := 1 << (buttonNumber - 1)
        if (!(changedButtons & buttonBit))
          continue
        isPressed := (buttons & buttonBit) != 0
        if (isPressed != (state = "press"))
          continue
        events.Push(this._controlEvent(Format("K20.Button{:02d}", buttonNumber), state, isPressed ? 1 : 0, tick))
      }
    }
    this.buttons := buttons
    return events
  }

  _controlEvent(controlId, state, value, tick) {
    return {path: this.devicePath, controlId: controlId, state: state, value: value, tick: tick, synthetic: false, reason: ""}
  }
}
