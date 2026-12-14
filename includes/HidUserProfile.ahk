class HidUserProfile {
  static Empty() {
    return Map("fields", [], "axes", [])
  }

  static FindButtonCandidates(samples) {
    if (samples.Length != 4 || !(samples[1] is Buffer) || samples[1].Size < 2 || samples[1].Size > 256)
      throw Error("Capture four complete HID reports")
    reportId := NumGet(samples[1], 0, "UChar")
    for sample in samples {
      if (!(sample is Buffer) || sample.Size != samples[1].Size || NumGet(sample, 0, "UChar") != reportId)
        throw Error("Samples use different report formats. Capture the same button again.")
    }
    candidates := []
    loop samples[1].Size - 1 {
      byteOffset := A_Index
      released := NumGet(samples[1], byteOffset, "UChar")
      pressed := NumGet(samples[2], byteOffset, "UChar")
      changed := (released ^ pressed) & ~(released ^ NumGet(samples[3], byteOffset, "UChar")) & ~(pressed ^ NumGet(samples[4], byteOffset, "UChar"))
      loop 8 {
        bit := A_Index - 1
        if (changed & (1 << bit))
          candidates.Push({reportId: reportId, offset: byteOffset * 8 + bit, pressed: (pressed >> bit) & 1})
      }
    }
    return candidates
  }

  static Validate(definition) {
    if (!(definition is Map) || !(definition.Get("fields", 0) is Array) || !(definition.Get("axes", 0) is Array))
      throw Error("Invalid HID profile")
    if (definition["fields"].Length > 128 || definition["axes"].Length > 64)
      throw Error("A profile supports at most 128 fields and 64 axis rules")
    ids := Map()
    fields := Map()
    for field in definition["fields"] {
      HidUserProfile._name(field, ids)
      fields[field["id"]] := field
      kind := field.Get("kind", "")
      if (kind != "button" && kind != "relative" && kind != "absolute")
        throw Error("Choose a field type")
      for name, bounds in Map("reportId", [0, 255], "offset", [8, 2047], "bits", [1, 32], "guardByte", [-1, 255], "guardValue", [0, 255])
        HidUserProfile._number(field, name, bounds[1], bounds[2])
      if (field["offset"] + field["bits"] > 2048)
        throw Error("The field goes past the report limit")
      for name in ["signed", "pressed"] {
        if (!IsInteger(field.Get(name, "")))
          throw Error("Invalid field value: " name)
      }
      if (field["signed"] != 0 && field["signed"] != 1)
        throw Error("Signed must be 0 or 1")
      minimum := field["signed"] ? -(1 << (field["bits"] - 1)) : 0
      maximum := field["signed"] ? (1 << (field["bits"] - 1)) - 1 : (1 << field["bits"]) - 1
      if (field["kind"] = "button" && (field["pressed"] < minimum || field["pressed"] > maximum))
        throw Error("Pressed value does not fit in the field")
      if (field.Get("positiveCode", "") != "" || field.Get("negativeCode", "") != "") {
        for name in ["positiveCode", "negativeCode"] {
          if (!IsInteger(field.Get(name, "")) || field[name] < minimum || field[name] > maximum)
            throw Error("Both direction codes must fit in the field")
        }
        if (field["positiveCode"] = field["negativeCode"])
          throw Error("Direction codes must be different")
      }
    }
    for rule in definition["axes"] {
      HidUserProfile._name(rule, ids)
      if (!RegExMatch(rule.Get("source", ""), "^(HID\.R[0-9A-F]{2}\.P[0-9A-F]{4}\.L[0-9A-F]{4}\.U[0-9A-F]{4}|Custom\.[A-Za-z][A-Za-z0-9_]*)$"))
        throw Error("Choose a named axis from live input")
      if (InStr(rule["source"], "Custom.") = 1 && (!fields.Has(SubStr(rule["source"], 8)) || fields[SubStr(rule["source"], 8)]["kind"] != "absolute"))
        throw Error("The axis source must be an existing absolute field")
      if (rule.Get("mode", "") != "steps" && rule["mode"] != "threshold")
        throw Error("Choose an axis rule")
      for name in ["step", "center", "deadZone", "hysteresis", "wrap"] {
        if (!IsNumber(rule.Get(name, "")) || Abs(rule[name]) > 1.0e12)
          throw Error("Invalid axis value: " name)
      }
      if (rule["step"] <= 0 || rule["deadZone"] < 0 || rule["hysteresis"] < 0 || rule["hysteresis"] > rule["deadZone"] || rule["wrap"] < 0)
        throw Error("Check axis step, dead zone, hysteresis, and wrap values")
    }
  }

  static _name(rule, ids) {
    if (!(rule is Map) || !RegExMatch(rule.Get("id", ""), "^[A-Za-z][A-Za-z0-9_]{0,47}$") || Trim(rule.Get("label", "")) = "")
      throw Error("Give the control a name")
    if (ids.Has(rule["id"]))
      throw Error("Duplicate control ID: " rule["id"])
    ids[rule["id"]] := true
  }

  static _number(rule, name, minimum, maximum) {
    value := rule.Get(name, "")
    if (!IsInteger(value) || value < minimum || value > maximum)
      throw Error(name " must be between " minimum " and " maximum)
  }

  __New(definition) {
    HidUserProfile.Validate(definition)
    this.definition := definition
    this.positions := Map()
    this.remainders := Map()
    this.held := Map()
  }

  Decode(report) {
    result := {groups: [], values: []}
    for field in this.definition["fields"] {
      if (report.Size < 1 || NumGet(report, 0, "UChar") != field["reportId"])
        continue
      if (field["offset"] + field["bits"] > report.Size * 8 || field["guardByte"] >= report.Size)
        throw Error("The saved field does not fit this report: " field["label"])
      if (field["guardByte"] >= 0 && NumGet(report, field["guardByte"], "UChar") != field["guardValue"])
        continue
      value := 0
      loop field["bits"] {
        bitOffset := field["offset"] + A_Index - 1
        value |= ((NumGet(report, bitOffset // 8, "UChar") >> Mod(bitOffset, 8)) & 1) << (A_Index - 1)
      }
      if (field["signed"] && (value & (1 << (field["bits"] - 1))))
        value -= 1 << field["bits"]
      controlId := "Custom." field["id"]
      if (field["kind"] = "button") {
        buttons := Map()
        if (value = field["pressed"])
          buttons[controlId] := true
        result.groups.Push({key: controlId, buttons: buttons})
      } else {
        if (field["kind"] = "relative" && field.Get("positiveCode", "") != "")
          value := value = field["positiveCode"] ? 1 : value = field["negativeCode"] ? -1 : 0
        result.values.Push({id: controlId, value: value, absolute: field["kind"] = "absolute"})
      }
    }
    return result
  }

  ApplyAxes(control) {
    output := [control]
    if (control.state != "value" || control.synthetic)
      return output
    for rule in this.definition["axes"] {
      if (rule["source"] != control.controlId)
        continue
      ruleId := rule["id"]
      if (rule["mode"] = "steps") {
        if (this.positions.Has(ruleId)) {
          delta := control.value - this.positions[ruleId]
          if (rule["wrap"] && Abs(delta) > rule["wrap"] / 2)
            delta += delta > 0 ? -rule["wrap"] : rule["wrap"]
          remainder := this.remainders.Get(ruleId, 0) + delta
          steps := (remainder < 0 ? -1 : 1) * Floor(Abs(remainder) / rule["step"])
          if (Abs(steps) > 64)
            throw Error("Axis burst is too large. Increase the step size: " rule["label"])
          loop Abs(steps)
            output.Push(this._event(control, "Axis." ruleId (steps > 0 ? ".Positive" : ".Negative"), "step", steps > 0 ? 1 : -1))
          this.remainders[ruleId] := remainder - steps * rule["step"]
        }
        this.positions[ruleId] := control.value
      } else {
        value := control.value - rule["center"]
        for direction, sign in Map("Positive", 1, "Negative", -1) {
          controlId := "Axis." ruleId "." direction
          wasPressed := this.held.Has(controlId)
          pressed := value * sign > rule["deadZone"] - (wasPressed ? rule["hysteresis"] : 0)
          if (pressed = wasPressed)
            continue
          if (pressed)
            this.held[controlId] := true
          else
            this.held.Delete(controlId)
          output.Push(this._event(control, controlId, pressed ? "press" : "release", pressed ? 1 : 0))
        }
      }
    }
    return output
  }

  Reset(path, tick, reason) {
    output := []
    for controlId in this.held
      output.Push({path: path, tick: tick, controlId: controlId, state: "release", value: 0, synthetic: true, reason: reason})
    this.held := Map()
    this.positions := Map()
    this.remainders := Map()
    return output
  }

  Label(key) {
    for section in ["fields", "axes"] {
      for rule in this.definition[section] {
        prefix := (section = "fields" ? "Custom." : "Axis.") rule["id"]
        if (key = prefix || InStr(key, prefix ".") = 1)
          return rule["label"] (InStr(key, ".Positive.") ? " +" : InStr(key, ".Negative.") ? " -" : "") (InStr(key, ".release") ? " released" : "")
      }
    }
    return ""
  }

  _event(source, id, state, value) {
    return {path: source.path, tick: source.tick, controlId: id, state: state, value: value, synthetic: false, reason: ""}
  }
}
