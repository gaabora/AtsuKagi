class DeviceInputProfile {
  __New(path) {
    this.path := path
    this.held := Map()
    this.values := Map()
    this.groups := Map()
  }

  Decode(event, parsed := 0) {
    controls := []
    if (event.kind = "Keyboard") {
      if (event.virtualKey = 255 || event.scanCode = 255)
        return controls
      key := Format("Key.SC{:04X}.VK{:02X}.E{}", event.scanCode, event.virtualKey, (event.flags >> 1) & 3)
      this._button(controls, key, !(event.flags & 1), event.tick)
    } else if (event.kind = "Mouse") {
      loop 5 {
        buttonNumber := A_Index
        if (event.buttonFlags & (1 << ((buttonNumber - 1) * 2)))
          this._button(controls, "Mouse.Button" buttonNumber, true, event.tick)
        if (event.buttonFlags & (2 << ((buttonNumber - 1) * 2)))
          this._button(controls, "Mouse.Button" buttonNumber, false, event.tick)
      }
      for axis, flag in Map("Wheel", 0x400, "HorizontalWheel", 0x800) {
        if (event.buttonData && (event.buttonFlags & flag))
          controls.Push(this._control("Mouse." axis (event.buttonData > 0 ? "Positive" : "Negative"), "step", event.buttonData, event.tick))
      }
    } else if (parsed) {
      for group in parsed.groups {
        previous := this.groups.Get(group.key, Map())
        for controlId in previous {
          if (!group.buttons.Has(controlId))
            this._button(controls, controlId, false, event.tick)
        }
        for controlId in group.buttons
          this._button(controls, controlId, true, event.tick)
        this.groups[group.key] := group.buttons
      }
      for field in parsed.values {
        if (field.absolute) {
          if (!this.values.Has(field.id) || this.values[field.id] != field.value)
            controls.Push(this._control(field.id, "value", field.value, event.tick))
          this.values[field.id] := field.value
        } else if (field.value) {
          controls.Push(this._control(field.id (field.value > 0 ? ".Positive" : ".Negative"), "step", field.value, event.tick))
        }
      }
    }
    return controls
  }

  Reset(tick, reason) {
    controls := []
    for controlId in this.held {
      control := this._control(controlId, "release", 0, tick)
      control.synthetic := true
      control.reason := reason
      controls.Push(control)
    }
    this.held := Map()
    this.groups := Map()
    this.values := Map()
    return controls
  }

  _button(controls, controlId, pressed, tick) {
    if (this.held.Has(controlId) = pressed)
      return
    if (pressed)
      this.held[controlId] := true
    else
      this.held.Delete(controlId)
    controls.Push(this._control(controlId, pressed ? "press" : "release", pressed ? 1 : 0, tick))
  }

  _control(controlId, state, value, tick) {
    return {path: this.path, tick: tick, controlId: controlId, state: state, value: value, synthetic: false, reason: ""}
  }
}
