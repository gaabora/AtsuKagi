; The text of an action, as hotkeys, tray clicks, automations and other actions store it: Name(value, name=value, "a, quoted value", Other(1)).
; This is the one parser, writer and value check of the app. It knows no plugin and makes no OS calls: the caller gives the action description.
;
; - A value has a place or a name. "name=value" counts as a name only when the action has a parameter with this name.
; - No value or an empty value means the default. A quoted empty value ("") is an empty text.
; - Quote a text with a comma, parenthesis, quote, equals sign, or outer spaces. Two quotes ("") inside it are one quote.
; - Quotes count only around a whole value, so C:\"my dir"\app.exe and one single quote stay as they are.
;
; Values are an Array in the order of the parameters. A skipped value is an unset item, so the action method uses its own default.
class ActionFormat {
  static QUOTED := '"(?:[^"]|"")*+"'
  static WINDOW_OPTIONS := [Map("value", "active", "label", "Active"), Map("value", "cursor", "label", "Under the cursor")]

  ; The parameter of actions that change one window. The action method gets a window handle, or no value for the active window.
  static WindowParam() => Map("name", "window", "label", "Window", "description", "The active window, or the window under the cursor", "type", "window", "default", "active")

  ; Splits a text into the action name and its raw values. A text without parentheses is only a name.
  static ParseCall(text) {
    if (RegExMatch(text, "s)(\w+)\((.*)\)", &match))
      return {name: match[1], arguments: this.Split(match[2])}
    return {name: Trim(text), arguments: []}
  }

  ; Splits values by commas outside parentheses and quoted values. An empty last value is dropped.
  static Split(text) {
    parts := []
    depth := 0
    start := 1
    position := 1
    atValueStart := true
    while (position <= StrLen(text)) {
      if (atValueStart && RegExMatch(text, "sA)\s*(?:\w+\s*=\s*)?" this.QUOTED "(?=\s*(?:[,)]|\z))", &quoted, position)) {
        position += quoted.Len
        atValueStart := false
        continue
      }
      character := SubStr(text, position, 1)
      if (character = "(")
        depth += 1
      else if (character = ")")
        depth -= 1
      else if (character = "," && depth = 0) {
        parts.Push(Trim(SubStr(text, start, position - start)))
        start := position + 1
      }
      atValueStart := character = "(" || character = ","
      position += 1
    }
    if (Trim(SubStr(text, start)) != "")
      parts.Push(Trim(SubStr(text, start)))
    return parts
  }

  ; Parameter descriptions as Maps, or 0 when the action has none. A plain string is an old description with only a name.
  static Params(definition) {
    if (!(definition is Map) || !definition.Has("params"))
      return 0
    params := []
    for param in definition["params"]
      params.Push(param is Map ? param : Map("name", param, "nameOnly", true))
    return params
  }

  ; Puts raw values into their places. Returns {values, problems}.
  static Bind(arguments, definition) {
    values := []
    problems := []
    params := this.Params(definition)
    if (!IsObject(params)) {
      for argument in arguments
        values.Push(this._unquote(argument).text)
      return {values: values, problems: problems}
    }
    hasNames := false
    for idx, argument in arguments {
      place := 0
      valueText := argument
      if (RegExMatch(argument, "s)^(\w+)\s*=\s*(.*)$", &named) && place := this._placeOf(params, named[1])) {
        valueText := named[2]
        hasNames := true
      }
      value := this._unquote(valueText)
      if (value.text = "" && !value.quoted)
        continue
      if (!place) {
        if (hasNames) {
          problems.Push(this._problem(definition, "", IsObject(named) ? 'unknown parameter "' named[1] '"' : 'write the name of the value "' valueText '", because a value before it has a name'))
          continue
        }
        if (idx > params.Length) {
          problems.Push(this._problem(definition, "", "takes at most " params.Length " value(s), but there are " arguments.Length))
          break
        }
        place := idx
        type := params[place].Get("type", "string")
        if (IsObject(named) && !this._isFreeText(params[place])) {
          problems.Push(this._problem(definition, "", 'unknown parameter "' named[1] '"'))
          continue
        }
      }
      if (values.Length >= place && values.Has(place)) {
        problems.Push(this._problem(definition, params[place]["name"], params[place]["name"] " has two values"))
        continue
      }
      values.Length := Max(values.Length, place)
      values[place] := value.text
    }
    return {values: values, problems: problems}
  }

  ; Checks values against the descriptions. nestedProblems(actionText) checks the value of an "action" parameter and returns problems of the same shape.
  ; A problem is Map("parameter", name or "", "path", "outer.inner", "message", full sentence with the action name).
  static Problems(definition, values, nestedProblems) {
    problems := []
    params := this.Params(definition)
    if (!IsObject(params))
      return problems
    if (values.Length > params.Length)
      problems.Push(this._problem(definition, "", "takes at most " params.Length " value(s), but there are " values.Length))
    for idx, param in params {
      name := param["name"]
      if (this._isMissing(param, values, idx)) {
        if (!param.Has("default") && !param.Has("nameOnly"))
          problems.Push(this._problem(definition, name, name " needs a value"))
        continue
      }
      value := values[idx]
      if (param.Has("default") && "" value == "" param["default"])
        continue
      if (param.Get("type", "string") = "action") {
        for nested in nestedProblems(value)
          problems.Push(Map("parameter", name, "path", nested["path"] = "" ? name : name "." nested["path"], "message", definition["action"] ": " name ": " nested["message"]))
        continue
      }
      if ((text := this._valueProblem(param, value)) != "")
        problems.Push(this._problem(definition, name, name " " text))
    }
    return problems
  }

  ; The values for the action method. findWindow("cursor") returns a window handle or 0. Returns {values, noWindow}.
  static Resolve(definition, values, findWindow) {
    params := this.Params(definition)
    if (!IsObject(params))
      return {values: values, noWindow: false}
    resolved := values.Clone()
    noWindow := false
    for idx, param in params {
      if (idx > resolved.Length)
        break
      if (!resolved.Has(idx))
        continue
      type := param.Get("type", "string")
      value := resolved[idx]
      if (this._isMissing(param, resolved, idx) && param.Has("default"))
        resolved.Delete(idx)
      else if (type = "boolean")
        resolved[idx] := value = "true" || value = "1"
      else if (type = "window") {
        if (value = "active" || value = 0)
          resolved.Delete(idx)
        else if (value = "cursor") {
          resolved[idx] := findWindow("cursor")
          noWindow := noWindow || !resolved[idx]
        } else resolved[idx] := Integer(value)
      }
    }
    while (resolved.Length && !resolved.Has(resolved.Length))
      resolved.Length -= 1
    return {values: resolved, noWindow: noWindow}
  }

  ; Writes an action with the names of its values. values is a Map of names or an Array in order. Default values are left out.
  static Write(definition, values) {
    parts := ""
    for idx, param in this.Params(definition) || [] {
      key := values is Map ? param["name"] : idx
      if (!values.Has(key))
        continue
      value := values[key]
      if (param.Has("default") && "" value == "" param["default"])
        continue
      parts .= (parts = "" ? "" : ", ") param["name"] "=" this.Quote(value, param.Get("type", "string"))
    }
    return definition["action"] "(" parts ")"
  }

  ; A nested action stays readable without quotes when its parentheses close correctly.
  static Quote(value, type := "string") {
    text := "" value
    if (type = "action" && RegExMatch(text, "s)^\w+(?:\(.*\))?$") && this.Split(text ",x").Length = 2)
      return text
    return text = "" || RegExMatch(text, '[,()"=]|^\s|\s$') ? '"' StrReplace(text, '"', '""') '"' : text
  }

  ; The commands of an action that needs one as its first value and nothing more. The settings pages show them as a list.
  static FirstArgChoices(definition) {
    params := this.Params(definition)
    if (!IsObject(params) || !params.Length || params[1].Has("default") || !params[1].Has("options"))
      return []
    for idx, param in params {
      if (idx > 1 && !param.Has("default"))
        return []
    }
    choices := []
    for option in params[1]["options"]
      choices.Push("" option["value"])
    return choices
  }

  ; Parameters for the settings pages, with the same keys as config fields.
  static Fields(definition) {
    fields := []
    for param in this.Params(definition) || [] {
      type := param.Get("type", "string")
      ; "choices" are only suggestions: the check accepts other values too.
      options := type = "window" ? this.WINDOW_OPTIONS : param.Get("options", param.Get("choices", []))
      validation := param.Get("validation", Map()).Clone()
      validation["required"] := !param.Has("default")
      control := type = "boolean" ? "switch" : options.Length ? "select" : type = "integer" || type = "number" ? "number" : type = "color" || type = "action" ? type : "text"
      field := Map("key", param["name"], "label", param.Get("label", param["name"]), "description", param.Get("description", ""), "type", type, "control", param.Get("control", control), "options", options, "validation", validation)
      if (param.Has("default"))
        field["default"] := param["default"]
      for extraKey in ["defaultLabel", "rowText", "condition"] {
        if (param.Has(extraKey))
          field[extraKey] := param[extraKey]
      }
      fields.Push(field)
    }
    return fields
  }

  static _problem(definition, parameter, text) => Map("parameter", parameter, "path", parameter, "message", definition["action"] ": " text ".")

  static _placeOf(params, name) {
    for idx, param in params {
      if (param["name"] = name)
        return idx
    }
    return 0
  }

  static _unquote(text) {
    if (RegExMatch(text, "s)^" this.QUOTED "\z"))
      return {text: StrReplace(SubStr(text, 2, -1), '""', '"'), quoted: true}
    return {text: text, quoted: false}
  }

  ; An empty value of a number, a window and so on is no value. An empty text is one, except where the action cannot work without it.
  static _isMissing(param, values, idx) {
    if (idx > values.Length || !values.Has(idx))
      return true
    return !IsObject(values[idx]) && "" values[idx] = "" && !param.Has("nameOnly") && (!param.Has("default") || !this._isFreeText(param))
  }

  static _isFreeText(param) {
    type := param.Get("type", "string")
    return type = "string" || type = "key" || type = "layout" || type = "action"
  }

  static _valueProblem(param, value) {
    if (IsObject(value))
      return "must be a text or a number"
    text := "" value
    shown := ', not "' text '"'
    if (RegExMatch(text, "[\r\n]"))
      return "cannot have a line break"
    switch param.Get("type", "string") {
      case "integer":
        if (!IsInteger(value))
          return "must be a whole number" shown
      case "number":
        if (!IsNumber(value))
          return "must be a number" shown
      case "boolean":
        if (!RegExMatch(text, "i)^(?:true|false|0|1)$"))
          return "must be true or false" shown
      case "color":
        if (!RegExMatch(text, "i)^(?:0x|#)?[0-9a-f]{6}$") && !IsInteger(value))
          return "must be a color such as 0xAACCFF" shown
      case "window":
        if (text != "active" && text != "cursor" && !IsInteger(value))
          return "must be active or cursor" shown
        return ""
    }
    if (param.Get("options", []).Length) {
      allowed := ""
      for option in param["options"] {
        if ("" option["value"] = text)
          return ""
        allowed .= (allowed = "" ? "" : ", ") option["value"]
      }
      return "must be one of: " allowed shown
    }
    validation := param.Get("validation", Map())
    if (validation.Has("min") && Number(value) < validation["min"])
      return "must be at least " validation["min"] shown
    if (validation.Has("max") && Number(value) > validation["max"])
      return "must be at most " validation["max"] shown
    return ""
  }
}
