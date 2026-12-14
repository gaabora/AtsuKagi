class HidProfileWindow {
  __New(owner) {
    this.owner := owner
    this.visible := false
    this.window := 0
    this.editor := 0
    this.paths := []
    this.definition := HidUserProfile.Empty()
    this.samples := []
    this.sampleSession := 0
    this.buttonCandidate := 0
  }

  Show(group) {
    devices := this.owner.devices
    paths := []
    for pathKey in group.members {
      if (devices.Has(pathKey))
        paths.Push(pathKey)
    }
    if (!paths.Length) {
      this.owner.homeStatus.Text := "Device disconnected. Refresh the device list."
      return
    }
    this.visible := false
    this.paths := paths
    this.owner.DisableActions("Editing HID profiles. Actions are stopped.")
    labels := []
    for pathKey in this.paths
      labels.Push(this.owner._deviceRole(devices[pathKey]) " (#" this.owner.entriesByPath[pathKey].row ")")
    if (this.window)
      this.window.Destroy()
    this.window := Gui("+Owner" this.owner.home.Hwnd, "HID profiles and axes")
    this.window.SetFont("s10", "Segoe UI")
    this.window.OnEvent("Close", this.Hide.Bind(this))
    this.window.OnEvent("Escape", this.Hide.Bind(this))
    this.window.Add("Text", "w680", "Input of " group.name)
    this.inputChoice := this.window.Add("DropDownList", "xm w680", labels)
    this.inputChoice.OnEvent("Change", this._selectInput.Bind(this))
    this.window.Add("Button", "xm w150", "Read for preview").OnEvent("Click", this._read.Bind(this))
    this.preview := this.window.Add("Edit", "xm w680 r3 ReadOnly", "No reports yet.")
    this.window.Add("Text", "xm w680 r2", "Optional bit learning: capture a released button, hold it and capture, then repeat. Review the suggested bit before adding a field.")
    for idx, label in ["Released", "Pressed", "Released again", "Pressed again"]
      this.window.Add("Button", (idx = 1 ? "xm" : "x+6") " w160", label).OnEvent("Click", this._sample.Bind(this, idx))
    this.rows := this.window.Add("ListView", "xm w680 r7 -Multi NoSortHdr", ["Control", "Type"])
    this.rows.ModifyCol(1, 370)
    this.rows.ModifyCol(2, 280)
    this.window.Add("Button", "xm w130", "Add HID field").OnEvent("Click", (*) => this._edit("fields"))
    this.window.Add("Button", "x+6 w130", "Add axis rule").OnEvent("Click", (*) => this._edit("axes"))
    this.window.Add("Button", "x+6 w100", "Change").OnEvent("Click", this._change.Bind(this))
    this.window.Add("Button", "x+6 w100", "Remove").OnEvent("Click", this._remove.Bind(this))
    this.learnedButton := this.window.Add("Button", "x+6 w160", "Add learned button")
    this.learnedButton.OnEvent("Click", this._addLearnedButton.Bind(this))
    this.window.Add("Button", "xm y+14 w140", "Save profile").OnEvent("Click", this._save.Bind(this))
    this.window.Add("Button", "x+6 w100", "Cancel").OnEvent("Click", this.Hide.Bind(this))
    this.status := this.window.Add("Text", "xm w680 r3", "No report is written to the device. Actions stay stopped while you edit.")
    this.visible := true
    this.inputChoice.Choose(1)
    this._selectInput()
    this.window.Show()
  }

  Hide(*) {
    if (this.visible)
      this.owner.DisableActions("Profile editor closed. Click Start when ready.")
    this.visible := false
    if (this.editor)
      this.editor.Hide()
    if (this.window)
      this.window.Hide()
  }

  _path() {
    return this.paths[this.inputChoice.Value]
  }

  _selectInput(*) {
    this.owner.SelectInputPath(this._path())
    this.definition := jsongo.Parse(jsongo.Stringify(this.owner.bindings.GetProfile(this._path())))
    this.samples := [0, 0, 0, 0]
    this.sampleSession := 0
    this.buttonCandidate := 0
    this.learnedButton.Enabled := false
    this._render()
  }

  _read(*) {
    try {
      device := this.owner.devices[this._path()]
      if (this.owner.k20Mode.IsCandidate(device) && !this.owner.sessions.active.Has(this._path()))
        throw Error("Start K20 from the home screen first. Its built-in button fields cannot be replaced here.")
      session := this.owner.sessions.Start(device)
      this.owner.SelectInputPath(this._path())
      session.armPending := false
      this.status.Text := session.parser ? "Reading reports. Move one control at a time." : "This input uses standard key events. Choose a HID input to edit report fields."
    } catch Error as err {
      this.status.Text := err.Message
    }
  }

  Flush() {
    if (!this.visible || !this.owner.sessions.active.Has(this._path()))
      return
    session := this.owner.sessions.active[this._path()]
    if (session.lastReport) {
      preview := ""
      loop Min(session.lastReport.Size, 128)
        preview .= Format("{:02X} ", NumGet(session.lastReport, A_Index - 1, "UChar"))
      this.preview.Value := RTrim(preview)
    }
  }

  _sample(idx, *) {
    this.buttonCandidate := 0
    this.learnedButton.Enabled := false
    session := this.owner.sessions.active.Get(this._path(), 0)
    if (!session || !session.lastReport) {
      this.status.Text := "Click Read for preview, then press and release the device button once."
      return
    }
    if (session != this.sampleSession) {
      this.sampleSession := session
      this.samples := [0, 0, 0, 0]
    }
    this.samples[idx] := session.lastReport
    for sample in this.samples {
      if (!sample) {
        this.status.Text := "Captured sample " idx ". Complete all four samples."
        return
      }
    }
    try candidates := HidUserProfile.FindButtonCandidates(this.samples)
    catch Error as err {
      this.status.Text := err.Message
      return
    }
    this.buttonCandidate := candidates.Length = 1 ? candidates[1] : 0
    this.learnedButton.Enabled := this.buttonCandidate && session.parser && !session.parser.buttonFields.Count && !session.parser.valueFields.Count
    text := ""
    for candidateIndex, candidate in candidates {
      if (candidateIndex > 16)
        break
      text .= (text = "" ? "" : ", ") candidate.offset
    }
    if (this.learnedButton.Enabled)
      this.status.Text := "One bit matched. Click Add learned button to create a draft field."
    else
      this.status.Text := candidates.Length ? "Candidate bits: " text ". Review them in Add HID field." : "No stable button bit found. Set a field by hand or capture again."
  }

  _addLearnedButton(*) {
    session := this.owner.sessions.active.Get(this._path(), 0)
    if (!session || session != this.sampleSession || !this.buttonCandidate) {
      this.status.Text := "Capture fresh samples from the connected input."
      return
    }
    candidate := this.buttonCandidate
    for field in this.definition["fields"] {
      if (field["reportId"] = candidate.reportId && candidate.offset >= field["offset"] && candidate.offset < field["offset"] + field["bits"]) {
        this.status.Text := "A field already uses this bit. Select it to make changes."
        return
      }
    }
    field := Map("id", "LearnedR" candidate.reportId "B" candidate.offset, "label", "Button " (this.definition["fields"].Length + 1), "kind", "button", "reportId", candidate.reportId, "offset", candidate.offset, "bits", 1, "signed", 0, "pressed", candidate.pressed, "guardByte", -1, "guardValue", 0)
    fields := this.definition["fields"].Clone()
    fields.Push(field)
    draft := this.definition.Clone()
    draft["fields"] := fields
    try HidUserProfile.Validate(draft)
    catch Error as err {
      this.status.Text := err.Message
      return
    }
    this.definition := draft
    this._render()
    this.rows.Modify(fields.Length, "Select Focus Vis")
    this.learnedButton.Enabled := false
    this.status.Text := "Draft button added. Review it or click Save profile."
  }

  _render() {
    this.rows.Delete()
    this.rowRules := []
    for section in ["fields", "axes"] {
      for idx, rule in this.definition[section] {
        this.rowRules.Push({section: section, idx: idx})
        this.rows.Add("", rule["label"], section = "fields" ? rule["kind"] : "Axis " rule["mode"])
      }
    }
  }

  _change(*) {
    row := this.rows.GetNext()
    if (row)
      this._edit(this.rowRules[row].section, this.rowRules[row].idx)
  }

  _remove(*) {
    row := this.rows.GetNext()
    if (row) {
      rule := this.rowRules[row]
      this.definition[rule.section].RemoveAt(rule.idx)
      this._render()
    }
  }

  _edit(section, idx := 0) {
    session := this.owner.sessions.active.Get(this._path(), 0)
    if (section = "fields" && (!session || !session.parser || session.k20)) {
      this.status.Text := "Read a HID input first. K20 and standard keyboard fields use their built-in profiles."
      return
    }
    rule := idx ? this.definition[section][idx] : Map()
    if (this.editor)
      this.editor.Destroy()
    this.editor := Gui("+Owner" this.window.Hwnd, section = "fields" ? "HID field" : "Axis rule")
    this.editor.SetFont("s10", "Segoe UI")
    this.editor.OnEvent("Close", (*) => this.editor.Hide())
    this.editorInputs := Map()
    this.compact := false
    this._input("label", "Control name", rule.Get("label", ""))
    if (section = "fields") {
      this.editor.Add("Text", "xm w430", "Type")
      this.kindChoice := this.editor.Add("DropDownList", "xm w430", ["button", "relative", "absolute"])
      this.kindChoice.Choose(rule.Get("kind", "button"))
      this.kindChoice.GetPos(, &controlTop, , &controlHeight)
      this.formTop := controlTop + controlHeight + 10
      this.formIndex := 0
      this.compact := true
      candidate := session = this.sampleSession ? this.buttonCandidate : 0
      reportId := candidate ? candidate.reportId : session.lastReport ? NumGet(session.lastReport, 0, "UChar") : 0
      this._input("reportId", "Report ID (decimal)", rule.Get("reportId", reportId))
      this._input("offset", "Bit offset (includes ID byte)", rule.Get("offset", candidate ? candidate.offset : 8))
      this._input("bits", "Field size in bits (1 to 32)", rule.Get("bits", 1))
      this._input("signed", "Signed value (0 or 1)", rule.Get("signed", 0))
      this._input("pressed", "Pressed value for a button", rule.Get("pressed", candidate ? candidate.pressed : 1))
      this._input("guardByte", "Selector byte (-1 = none)", rule.Get("guardByte", -1))
      this._input("guardValue", "Packet selector value (decimal)", rule.Get("guardValue", 0))
      this._input("positiveCode", "Positive direction code (optional)", rule.Get("positiveCode", ""))
      this._input("negativeCode", "Optional negative direction code", rule.Get("negativeCode", ""))
    } else {
      this.axisIds := []
      labels := []
      if (session && session.lastValue != "") {
        this.axisIds.Push(session.lastValue)
        labels.Push(this.owner.GetControlLabel(session.lastValue))
      }
      for field in this.definition["fields"] {
        if (field["kind"] = "absolute") {
          this.axisIds.Push("Custom." field["id"])
          labels.Push(field["label"])
        }
      }
      source := rule.Get("source", "")
      if (source != "") {
        this.axisIds.Push(source)
        labels.Push(this.owner.GetControlLabel(source))
      }
      this.editor.Add("Text", "xm w430", "Axis (move it before opening this window)")
      this.axisChoice := this.editor.Add("DropDownList", "xm w430", labels)
      if (this.axisIds.Length)
        this.axisChoice.Choose(source != "" ? this.axisIds.Length : 1)
      this.editor.Add("Text", "xm w430", "Rule")
      this.kindChoice := this.editor.Add("DropDownList", "xm w430", ["steps", "threshold"])
      this.kindChoice.Choose(rule.Get("mode", "steps"))
      for name, label in Map("step", "Units per step", "center", "Center value", "deadZone", "Dead zone around center", "hysteresis", "Release margin (hysteresis)", "wrap", "Wrap range (0 means no wrap)")
        this._input(name, label, rule.Get(name, name = "step" ? 1 : 0))
    }
    this.editor.Add("Button", "xm w140", "Apply to draft").OnEvent("Click", this._applyRule.Bind(this, section, idx))
    this.editorStatus := this.editor.Add("Text", "xm w430 r2")
    this.editor.Show()
  }

  _input(name, label, value) {
    if (this.compact) {
      left := 12 + Mod(this.formIndex, 2) * 224
      top := this.formTop + (this.formIndex // 2) * 66
      this.editor.Add("Text", "x" left " y" top " w210 h34", label)
      this.editorInputs[name] := this.editor.Add("Edit", "x" left " y" (top + 35) " w210 h24", value)
      this.formIndex += 1
      return
    }
    this.editor.Add("Text", "xm w430", label)
    this.editorInputs[name] := this.editor.Add("Edit", "xm w430", value)
  }

  _applyRule(section, idx, *) {
    try {
      rule := Map()
      for name, input in this.editorInputs
        rule[name] := name = "label" || ((name = "positiveCode" || name = "negativeCode") && input.Value = "") ? input.Value : Number(input.Value)
      rule["id"] := idx ? this.definition[section][idx]["id"] : "Control" A_TickCount
      if (section = "fields")
        rule["kind"] := this.kindChoice.Text
      else {
        if (!this.axisChoice.Value)
          throw Error("Move an absolute axis, or add an absolute field first")
        rule["source"] := this.axisIds[this.axisChoice.Value]
        rule["mode"] := this.kindChoice.Text
      }
      draft := jsongo.Parse(jsongo.Stringify(this.definition))
      if (idx)
        draft[section][idx] := rule
      else
        draft[section].Push(rule)
      HidUserProfile.Validate(draft)
      this.definition := draft
      this.editor.Hide()
      this._render()
    } catch Error as err {
      this.editorStatus.Text := err.Message
    }
  }

  _save(*) {
    try {
      path := this._path()
      if (!this.owner.sessions.active.Has(path))
        throw Error("Click Read for preview before saving")
      session := this.owner.sessions.active[path]
      if (session.parser) {
        for field in this.definition["fields"] {
          if (field["offset"] + field["bits"] > session.parser.reportBytes * 8 || field["guardByte"] >= session.parser.reportBytes)
            throw Error("A field goes past the report size")
        }
      }
      this.definition["match"] := session.description
      this.owner.bindings.SaveProfile(session.source, this.definition)
      this.owner.sessions.Stop(path, "HID profile changed")
      this.Hide()
      this.owner.homeStatus.Text := "Profile saved. Click Start to use it, then add assignments."
    } catch Error as err {
      this.status.Text := err.Message
    }
  }
}
