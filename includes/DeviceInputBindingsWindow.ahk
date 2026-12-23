#Include ../lib/helpers.ahk
#Include ActionFormat.ahk

class DeviceInputBindingsWindow {
  __New(owner) {
    this.owner := owner
    this.visible := false
    this.learning := false
    this.pendingKey := ""
    this.pendingPath := ""
    this.pendingValueHint := false
    this.selectedKey := ""
    this.selectedPath := ""
    this.definitions := []
    this.parameterInputs := []
    this.window := 0
  }

  Show(key := "") {
    this.owner.DisableActions("Editing an assignment. Actions are stopped.")
    this.visible := false
    this.learning := key = ""
    this.pendingKey := ""
    this.selectedKey := key
    this.selectedPath := this.owner.currentHomePath
    this.showOptions := false
    this.definitions := this.owner.app.GetAvailableActionDefinitions()
    action := this.owner.bindings.bindings.Get(key, "")
    selectedAction := 0
    for idx, definition in this.definitions {
      if (definition["action"] = DeviceInputBindings.ActionName(action))
        selectedAction := idx
    }
    values := action is Map ? action["params"] : []
    if (Type(action) = "String" && selectedAction)
      values := ActionFormat.Bind(ActionFormat.ParseCall(action).arguments, this.definitions[selectedAction]).values
    this._draw(selectedAction, values)
  }

  _draw(selectedAction, values := 0) {
    this.visible := false
    if (this.window)
      this.window.Destroy()
    this.window := Gui("+Owner" this.owner.home.Hwnd, "Device assignment")
    this.window.SetFont("s10", "Segoe UI")
    this.window.OnEvent("Close", this.Hide.Bind(this))
    this.window.OnEvent("Escape", this.Hide.Bind(this))
    this.inputLabel := this.window.Add("Text", "w480 r2", this.selectedKey = "" ? "1. Press a button on the selected device or turn its wheel." : "1. " this.owner.GetControlLabel(this.selectedKey))
    this.window.Add("Button", "xm w150", "Use another button").OnEvent("Click", this._learn.Bind(this))
    this.window.Add("Text", "xm y+18 w480", "2. Choose an action")
    labels := []
    for definition in this.definitions {
      label := definition.Get("label", "")
      if (definition["action"] = "RemapKeyTo")
        label := "Send a key"
      labels.Push(label != "" ? label : RegExReplace(definition["action"], "([a-z])([A-Z])", "$1 $2"))
    }
    this.actionChoice := this.window.Add("DropDownList", "xm w480 r14", labels)
    this.actionChoice.OnEvent("Change", this._changeAction.Bind(this))
    this.parameterInputs := []
    hasOptions := false
    if (selectedAction) {
      this.actionChoice.Choose(selectedAction)
      definition := this.definitions[selectedAction]
      sendsKey := definition["action"] = "RemapKeyTo"
      description := sendsKey ? "Send one key press to the active app. If the device sends its own keyboard input, Windows still receives it." : definition.Get("description", "")
      this.window.Add("Text", "xm w480 r3", description)
      for idx, parameter in ActionFormat.Fields(definition) {
        defaultValue := parameter.Get("default", "")
        optional := parameter.Has("default")
        value := values && idx <= values.Length && values.Has(idx) ? values[idx] : defaultValue
        choices := DeviceInputBindingsWindow.ChoicesOf(parameter, value)
        hasOptions := hasOptions || optional
        input := 0
        if (!optional || this.showOptions) {
          if (sendsKey && parameter["key"] = "Hotkey") {
            this.window.Add("Text", "xm w480", "Key to send")
            input := this.window.Add("DropDownList", "xm w480 r12", this._keyChoices(value))
            if (value != "")
              input.Text := String(value)
          } else {
            this.window.Add("Text", "xm w480", parameter["label"])
            input := choices.Length ? this._addChoices(choices, value) : this.window.Add("Edit", "xm w480", value)
          }
        }
        this.parameterInputs.Push({input: input, choices: input is Gui.DDL && !sendsKey ? choices : [], optional: optional, defaultValue: defaultValue, savedValue: value})
      }
    }
    if (hasOptions)
      this.window.Add("Button", "xm w140", this.showOptions ? "Fewer options" : "More options").OnEvent("Click", this._toggleOptions.Bind(this))
    this.saveButton := this.window.Add("Button", "xm y+18 w150", "Save and use")
    this.saveButton.OnEvent("Click", this._save.Bind(this))
    this.saveButton.Enabled := this.selectedKey != "" && selectedAction != 0
    this.window.Add("Button", "x+8 w100", "Cancel").OnEvent("Click", this.Hide.Bind(this))
    this.status := this.window.Add("Text", "xm w480 r2", "Actions are stopped while this window is open.")
    this.visible := true
    this.window.Show("AutoSize")
  }

  ; The list of a value: the default comes first when it is not one of the options, and a saved value that is not in the list stays in it.
  ; A window that is not in the list, such as 0 for the active window in old assignments, shows the first choice.
  static ChoicesOf(parameter, value) {
    choices := parameter["options"].Clone()
    if (!choices.Length)
      return choices
    defaultValue := parameter.Get("default", "")
    if (parameter.Has("default") && !this._choicePlace(choices, defaultValue))
      choices.InsertAt(1, Map("value", defaultValue, "label", parameter.Get("defaultLabel", defaultValue = "" ? "Default" : "" defaultValue)))
    if ("" value != "" && parameter["type"] != "window" && !this._choicePlace(choices, value))
      choices.Push(Map("value", value, "label", "" value))
    return choices
  }

  static _choicePlace(choices, value) {
    for idx, choice in choices {
      if ("" choice["value"] = "" value)
        return idx
    }
    return 0
  }

  _addChoices(choices, value) {
    labels := []
    for choice in choices
      labels.Push(choice["label"])
    input := this.window.Add("DropDownList", "xm w480", labels)
    input.Choose(DeviceInputBindingsWindow._choicePlace(choices, value) || 1)
    return input
  }

  _inputValue(parameter) {
    if (!parameter.input)
      return parameter.savedValue
    return parameter.choices.Length ? parameter.choices[parameter.input.Value]["value"] : parameter.input.Text
  }

  _keyChoices(savedValue) {
    keys := ["Enter", "Space", "Tab", "Escape", "Backspace", "Delete", "Insert", "Home", "End", "PgUp", "PgDn", "Up", "Down", "Left", "Right"]
    loop 24
      keys.Push("F" A_Index)
    loop 26
      keys.Push(Chr(64 + A_Index))
    loop 10
      keys.Push(String(A_Index - 1))
    keys.Push("Media_Play_Pause", "Media_Next", "Media_Prev", "Media_Stop", "Volume_Mute", "Volume_Down", "Volume_Up")
    if (savedValue != "") {
      for key in keys {
        if (key = savedValue)
          return keys
      }
      keys.Push(String(savedValue))
    }
    return keys
  }

  _changeAction(*) {
    this.showOptions := false
    this._draw(this.actionChoice.Value)
  }

  _toggleOptions(*) {
    values := []
    for parameter in this.parameterInputs
      values.Push(this._inputValue(parameter))
    this.showOptions := !this.showOptions
    this._draw(this.actionChoice.Value, values)
  }

  Hide(*) {
    this.visible := false
    this.learning := false
    this.pendingKey := ""
    this.pendingValueHint := false
    if (this.window)
      this.window.Hide()
  }

  Observe(control) {
    if (this.visible && this.learning && !control.synthetic && control.state = "value")
      this.pendingValueHint := true
    if (!this.visible || !this.learning || control.synthetic || (control.state != "press" && control.state != "step"))
      return
    this.pendingKey := control.controlId "." control.state
    this.pendingPath := control.path
    this.learning := false
  }

  Flush() {
    if (this.pendingValueHint) {
      this.pendingValueHint := false
      this.status.Text := "This control reports a position. It needs an axis rule. Press a button or turn a relative wheel."
    }
    if (this.pendingKey = "")
      return
    this.owner.SelectInputPath(this.pendingPath)
    this.selectedKey := this.pendingKey
    this.selectedPath := this.pendingPath
    this.pendingKey := ""
    this.inputLabel.Text := "1. " this.owner.GetControlLabel(this.selectedKey)
    this.saveButton.Enabled := this.actionChoice.Value != 0
    this.status.Text := "Choose an action, then click Save and use."
  }

  _learn(*) {
    if (!this.owner.HasInputSource()) {
      this.status.Text := "Close this window and click Start first."
      return
    }
    this.pendingKey := ""
    this.learning := true
    this.status.Text := "Press a button on the selected device or turn its wheel."
  }

  _save(*) {
    if (this.selectedKey = "" || !this.actionChoice.Value)
      return
    try {
      this.owner.SelectInputPath(this.selectedPath)
      if (!this.owner.HasInputSource())
        throw Error("Device input stopped. Close this window and click Start again.")
      values := []
      for parameter in this.parameterInputs {
        value := this._inputValue(parameter)
        if (value = "" && !parameter.optional)
          throw Error("Fill in all action values.")
        values.Push(value = "" && parameter.optional ? parameter.defaultValue : value)
      }
      action := Map("name", this.definitions[this.actionChoice.Value]["action"], "params", values)
      if ((problems := this.owner.app.GetActionProblems(action["name"], values)).Length)
        throw Error(problems[1]["message"])
      this.owner.bindings.SaveBinding(this.owner.source, this.selectedKey, action)
      this.Hide()
      this.owner.RefreshAssignments()
      this.owner.UseAssignments()
    } catch Error as err {
      this.status.Text := err.Message
    }
  }
}
