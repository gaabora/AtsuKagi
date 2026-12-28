; Hotkey modes (leader key menus): the section [HOTKEY_MODES] of the config file and the run of one mode, without OS calls.
; The rules are the same as in native/core/src/hotkey_modes.rs. The plan is HOTKEY_MODES_PLAN.md at the root.
;
;   [HOTKEY_MODES]
;   Windows.E=ToggleWindowMaximized
;   Windows.+M=MinimizeWindow
;   Windows.W=EnterHotkeyMode(Windows.SendTo)
;   Windows.SendTo.1=MoveWindowToWorkspace(1)
;   Windows.@title=Windows
;
; - The text before the last dot is the mode, the text after it is the key, with ^ ! + # if wanted (+M is Shift+M). A dot, =, ; and [ are written vkBE, vkBB, vkBA and vkDB.
; - EnterHotkeyMode(name) inside a mode opens the next level. Backspace goes one level up. Escape and any other key end the mode.
; - Options start with @: @title, @view (keyboard or list), @timeout (ms, 0 = none), @other (leave or pass), @show (always, never or a delay in ms).
;   A next level takes the options of its top mode when it has none of its own; the title is its own.
class HotkeyModeTable {
  static SECTION := "HOTKEY_MODES"
  static ENTER_ACTION := "EnterHotkeyMode"
  static LONGEST_TIMEOUT := 600000
  static LONGEST_SHOW_DELAY := 5000
  ; A mode that gets no key for this long ends, also with @timeout=0.
  static WATCHDOG_MS := 60000
  static MOD_BITS := Map("^", 1, "!", 2, "+", 4, "#", 8)
  static MOD_ORDER := ["^", "!", "+", "#"]
  ; Keys with a fixed code on every layout. The keys of a mode are keys, not letters.
  static SIGN_CODES := Map(";", 0xBA, "=", 0xBB, ",", 0xBC, "-", 0xBD, ".", 0xBE, "/", 0xBF, "``", 0xC0, "[", 0xDB, "\", 0xDC, "]", 0xDD, "'", 0xDE)
  ; These keys have another meaning in the config file, so the file has their code.
  static CODE_NAMES := Map(0xBE, "vkBE", 0xBB, "vkBB", 0xBA, "vkBA", 0xDB, "vkDB")

  ; entries: an Array of [name, value] in file order. problemsOf(actionText) gives an Array of sentences for an action that is not EnterHotkeyMode.
  __New(entries, problemsOf) {
    this.Levels := []
    this._byName := Map()
    this.Problems := []
    for entry in entries
      this._addLine(Trim(entry[1]), Trim(entry[2]), problemsOf)
    this._checkNext()
    this._inherit()
  }

  ; The lines of a section Map (or any object with key and value pairs) in the order of the Map.
  static EntriesOf(section) {
    entries := []
    if IsObject(section)
      for name, value in section
        entries.Push([name, value])
    return entries
  }

  Level(name) => this._byName.Get(StrLower(name), 0)

  _level(name) {
    lower := StrLower(name)
    if this._byName.Has(lower)
      return this._byName[lower]
    parts := StrSplit(name, ".")
    level := Map("name", name, "title", parts[parts.Length], "hasTitle", false, "set", Map(), "keys", [])
    this.Levels.Push(level)
    this._byName[lower] := level
    return level
  }

  ; Letters, digits, _, - and spaces, with a dot between levels. No part is empty.
  static IsLevelName(name) {
    if (name = "")
      return false
    for part in StrSplit(name, ".")
      if (Trim(part) = "" || !RegExMatch(part, "(*UCP)^[\w\- ]+$"))
        return false
    return true
  }

  _addLine(name, value, problemsOf) {
    if (dotAt := InStr(name, ".@")) {
      levelName := SubStr(name, 1, dotAt - 1)
      if !HotkeyModeTable.IsLevelName(levelName)
        return this.Problems.Push(name ': "' levelName '" is not a mode name. Use letters, digits, _ and - with a dot between levels')
      problem := HotkeyModeTable._setOption(this._level(levelName), StrLower(SubStr(name, dotAt + 2)), value)
      if (problem != "")
        this.Problems.Push(name ": " problem)
      return
    }
    lastDot := InStr(name, ".", , -1)
    if !lastDot
      return this.Problems.Push(name ": write the mode, a dot and the key, for example Windows.E")
    levelName := SubStr(name, 1, lastDot - 1)
    if !HotkeyModeTable.IsLevelName(levelName)
      return this.Problems.Push(name ': "' levelName '" is not a mode name. Use letters, digits, _ and - with a dot between levels')
    parsed := HotkeyModeTable.ParseKey(SubStr(name, lastDot + 1))
    if parsed.Has("problem")
      return this.Problems.Push(name ": " parsed["problem"])
    next := HotkeyModeTable.TargetOf(value)
    if (next == "")
      return this.Problems.Push(name ": " HotkeyModeTable.ENTER_ACTION " needs the name of a mode")
    if (next = 0) {
      found := problemsOf.Call(value)
      if found.Length
        return this.Problems.Push(name " = " value ": " found[1])
    }
    level := this._level(levelName)
    if HotkeyModeTable.FindKey(level, parsed["code"], parsed["mods"])
      return this.Problems.Push(name ": the mode " levelName " has this key already")
    level["keys"].Push(Map("code", parsed["code"], "mods", parsed["mods"], "text", parsed["text"], "action", value, "next", next))
  }

  ; One key of a mode as Map("code", vk, "mods", bits, "text", canonical text), or Map("problem", sentence).
  static ParseKey(text) {
    text := Trim(text)
    if ((StrLen(text) > 1 && RegExMatch(text, "[<>*~$]")) || InStr(text, " & ") || RegExMatch(text, "i) up$"))
      return Map("problem", 'the key "' text '" of a mode can have ^, !, + and # only')
    mods := 0, rest := text
    while (StrLen(rest) > 1 && HotkeyModeTable.MOD_BITS.Has(SubStr(rest, 1, 1))) {
      mods |= HotkeyModeTable.MOD_BITS[SubStr(rest, 1, 1)]
      rest := SubStr(rest, 2)
    }
    code := HotkeyModeTable.CodeOf(rest)
    if !code
      return Map("problem", 'unknown key "' rest '" in the hotkey "' text '"')
    if (code <= 6 && code != 3) || RegExMatch(rest, "i)^Wheel")
      return Map("problem", '"' text '": a mode key is a keyboard key. A click leaves the mode')
    if HotkeyModeTable.IsModifierCode(code)
      return Map("problem", '"' text '": a modifier key alone is not a mode key')
    if (code = 0x1B || code = 0x08)
      return Map("problem", '"' text '": Escape leaves the mode and Backspace goes one level up, so they cannot have an action')
    return Map("code", code, "mods", mods, "text", HotkeyModeTable.ModsText(mods) HotkeyModeTable.KeyName(code, rest))
  }

  ; The virtual key code of a key name. Letters, digits and signs have the code of the US keyboard on every layout.
  static CodeOf(name) {
    if (StrLen(name) = 1) {
      if RegExMatch(name, "^[a-zA-Z0-9]$")
        return Ord(StrUpper(name))
      if HotkeyModeTable.SIGN_CODES.Has(name)
        return HotkeyModeTable.SIGN_CODES[name]
    }
    if RegExMatch(name, "i)^vk([0-9a-f]{1,2})$", &match)
      return Integer("0x" match[1])
    try return GetKeyVK(name)
    return 0
  }

  static IsModifierCode(code) => (code >= 0x10 && code <= 0x12) || (code >= 0xA0 && code <= 0xA5) || code = 0x5B || code = 0x5C

  ; The name of a key as both versions write it: E, F5, Space, vkBE.
  static KeyName(code, typed := "") {
    if HotkeyModeTable.CODE_NAMES.Has(code)
      return HotkeyModeTable.CODE_NAMES[code]
    if ((code >= 0x30 && code <= 0x39) || (code >= 0x41 && code <= 0x5A))
      return Chr(code)
    for sign, signCode in HotkeyModeTable.SIGN_CODES
      if (signCode = code)
        return sign
    name := ""
    try name := GetKeyName(Format("vk{:02X}", code))
    return name != "" ? name : typed
  }

  static ModsText(mods) {
    text := ""
    for sign in HotkeyModeTable.MOD_ORDER
      if (mods & HotkeyModeTable.MOD_BITS[sign])
        text .= sign
    return text
  }

  ; The bits of the modifier keys in a list of names such as LAlt and RShift.
  static ModsOf(names) {
    mods := 0
    for name in names {
      if RegExMatch(name, "i)ctrl")
        mods |= 1
      else if RegExMatch(name, "i)alt")
        mods |= 2
      else if RegExMatch(name, "i)shift")
        mods |= 4
      else if RegExMatch(name, "i)win")
        mods |= 8
    }
    return mods
  }

  static FindKey(level, code, mods) {
    for key in level["keys"]
      if (key["code"] = code && key["mods"] = mods)
        return key
    return 0
  }

  ; The level that an action text opens: "Windows.SendTo" for EnterHotkeyMode(Windows.SendTo), "" for EnterHotkeyMode() and 0 for another action.
  static TargetOf(actionText) {
    if !RegExMatch(Trim(actionText), "i)^" HotkeyModeTable.ENTER_ACTION "\s*(?:\((.*)\))?$", &match)
      return 0
    inner := Trim(match[1])
    if RegExMatch(inner, "i)^mode\s*=\s*(.*)$", &named)
      inner := Trim(named[1])
    if (StrLen(inner) >= 2 && SubStr(inner, 1, 1) = '"' && SubStr(inner, -1) = '"')
      inner := StrReplace(SubStr(inner, 2, -1), '""', '"')
    return inner
  }

  ; A next level must exist, and no mode may open itself again: such a key is not used.
  _checkNext() {
    for level in this.Levels {
      kept := []
      for key in level["keys"] {
        if (key["next"] = 0) {
          kept.Push(key)
          continue
        }
        target := this.Level(key["next"])
        if !target {
          this.Problems.Push(level["name"] "." key["text"] ': there is no mode "' key["next"] '"')
          continue
        }
        if this._reaches(target["name"], level["name"], level, kept) {
          this.Problems.Push(level["name"] "." key["text"] ": the mode " target["name"] " leads back to " level["name"] ", so the key would open the same modes again and again")
          continue
        }
        key["next"] := target["name"]
        kept.Push(key)
      }
      level["keys"] := kept
    }
  }

  ; True when the level from can open goal through next levels. pending are the keys of checked that are not back in the level yet.
  _reaches(from, goal, checked, pending) {
    seen := Map()
    todo := [from]
    while todo.Length {
      name := todo.Pop()
      if (name = goal)
        return true
      if seen.Has(StrLower(name))
        continue
      seen[StrLower(name)] := true
      level := this.Level(name)
      if !level
        continue
      for key in (level = checked ? pending : level["keys"])
        if (key["next"] != 0)
          todo.Push(key["next"])
    }
    return false
  }

  _inherit() {
    for level in this.Levels {
      top := this.Level(StrSplit(level["name"], ".")[1])
      topSet := top ? top["set"] : Map()
      for option, fallback in Map("view", "keyboard", "timeout", 0, "other", "leave", "show", "always")
        level[option] := level["set"].Has(option) ? level["set"][option] : topSet.Get(option, fallback)
    }
  }

  ; One option other than the title, into the Map set. The words are the values of the settings page too. Returns a problem or "".
  static SetOption(set, option, value) {
    lower := StrLower(Trim(value))
    switch option {
      case "view":
        if (lower != "keyboard" && lower != "list")
          return '@view is keyboard or list, not "' value '"'
        set["view"] := lower
      case "timeout":
        if !RegExMatch(lower, "^\d+$")
          return '@timeout is a whole number of milliseconds, not "' value '"'
        if (Integer(lower) > HotkeyModeTable.LONGEST_TIMEOUT)
          return "@timeout is at most " HotkeyModeTable.LONGEST_TIMEOUT " ms (10 minutes), not " Integer(lower)
        set["timeout"] := Integer(lower)
      case "other":
        if (lower != "leave" && lower != "pass")
          return '@other is leave or pass, not "' value '"'
        set["other"] := lower
      case "show":
        if (lower = "always" || lower = "never")
          set["show"] := lower
        else if (RegExMatch(lower, "^\d+$") && Integer(lower) <= HotkeyModeTable.LONGEST_SHOW_DELAY)
          set["show"] := Integer(lower)
        else
          return '@show is always, never or a delay of 0 to 5000 ms, not "' value '"'
      default:
        return "unknown option @" option ". Use @title, @view, @timeout, @other or @show"
    }
    return ""
  }

  static _setOption(level, option, value) {
    if (option = "title") {
      level["hasTitle"] := (value != "")
      parts := StrSplit(level["name"], ".")
      level["title"] := value != "" ? value : parts[parts.Length]
      return ""
    }
    return HotkeyModeTable.SetOption(level["set"], option, value)
  }

  static OptionLines(name, set) {
    lines := []
    for option in ["view", "timeout", "other", "show"]
      if set.Has(option)
        lines.Push([name ".@" option, "" set[option]])
    return lines
  }

  ; The lines of the section in the order of the levels, for a save.
  Lines() {
    lines := []
    for level in this.Levels {
      if level["hasTitle"]
        lines.Push([level["name"] ".@title", level["title"]])
      for line in HotkeyModeTable.OptionLines(level["name"], level["set"])
        lines.Push(line)
      for key in level["keys"]
        lines.Push([level["name"] "." key["text"], key["action"]])
    }
    return lines
  }

  ; The modes for the settings page: each level with the title and the options as the file has them, and its keys.
  PageList() {
    list := []
    for level in this.Levels {
      keys := []
      for key in level["keys"]
        keys.Push(Map("key", key["text"], "action", key["action"]))
      set := level["set"]
      list.Push(Map("name", level["name"], "title", level["hasTitle"] ? level["title"] : "", "view", set.Get("view", ""), "timeout", set.Has("timeout") ? set["timeout"] : "", "other", set.Get("other", ""), "show", set.Has("show") ? "" set["show"] : "", "keys", keys))
    }
    return list
  }

  ; The settings page sends the modes as JSON text {modes: [...]}. Returns Map("lines", [...], "problems", [...]) or Map("error", sentence).
  static LinesOfPage(payload, problemsOf) {
    try parsed := jsongo.Parse(payload)
    catch
      return Map("error", "The modes are not valid JSON.")
    ; jsongo gives a text or nothing for some broken JSON instead of an error.
    if !IsObject(parsed)
      return Map("error", "The modes are not valid JSON.")
    modes := (parsed is Map && parsed.Has("modes") && parsed["modes"] is Array) ? parsed["modes"] : 0
    if !IsObject(modes)
      return Map("error", "The modes are missing.")
    lines := []
    for mode in modes {
      name := Trim("" mode.Get("name", ""))
      if !HotkeyModeTable.IsLevelName(name)
        return Map("error", '"' name '" is not a mode name. Use letters, digits, _ and - with a dot between levels, for example Windows or Windows.SendTo.')
      title := Trim("" mode.Get("title", ""))
      if RegExMatch(title, "[\r\n]")
        return Map("error", "The title of " name " must be one line.")
      if (title != "")
        lines.Push([name ".@title", title])
      set := Map()
      for option in ["view", "timeout", "other", "show"] {
        value := mode.Get(option, "")
        if (!IsObject(value) && Trim("" value) != "") {
          problem := HotkeyModeTable.SetOption(set, option, "" value)
          if (problem != "")
            return Map("error", name ": " problem ".")
        }
      }
      for line in HotkeyModeTable.OptionLines(name, set)
        lines.Push(line)
      for key in mode.Get("keys", []) {
        keyName := Trim("" key.Get("key", "")), action := Trim("" key.Get("action", ""))
        if RegExMatch(action, "[\r\n]")
          return Map("error", "The action of " name "." keyName " must be one line.")
        parsed := HotkeyModeTable.ParseKey(keyName)
        if parsed.Has("problem")
          return Map("error", name ": " parsed["problem"] ".")
        lines.Push([name "." parsed["text"], action])
      }
    }
    return Map("lines", lines, "problems", HotkeyModeTable(lines, problemsOf).Problems)
  }
}

; One mode while it is on. The plugin gives it each press; it says what to do.
class HotkeyModeRun {
  ; held: the names of the modifier keys that are down at the start (LAlt, RShift ...). They do not count until they go up once.
  __New(table, name, held) {
    level := table.Level(name)
    if !level
      throw ValueError('there is no hotkey mode "' name '"')
    if !level["keys"].Length
      throw ValueError('the hotkey mode "' level["name"] '" has no keys')
    this.Table := table
    this.Path := [level["name"]]
    this.Entry := Map()
    for key in held
      this.Entry[key] := true
  }

  Level => this.Table.Level(this.Path[this.Path.Length])

  ; The modifier bits that count now: the held modifier keys without those of the entry.
  Counted(held) {
    names := []
    for key in held
      if !this.Entry.Has(key)
        names.Push(key)
    return HotkeyModeTable.ModsOf(names)
  }

  ; A modifier key went up. True when it was a modifier of the entry: it counts from now on.
  Released(name) {
    if !this.Entry.Has(name)
      return false
    this.Entry.Delete(name)
    return true
  }

  ; A press of a key that is not a modifier. Map("kind", "run" | "level" | "escape" | "other" | "passed", "action", text). After run, escape, other and passed the mode is over.
  Press(code, counted) {
    if (code = 0x1B)
      return Map("kind", "escape")
    if (code = 0x08 && this.Path.Length > 1) {
      this.Path.Pop()
      return Map("kind", "level")
    }
    found := HotkeyModeTable.FindKey(this.Level, code, counted)
    if !found
      return Map("kind", this.Level["other"] = "pass" ? "passed" : "other")
    if (found["next"] != 0) {
      this.Path.Push(found["next"])
      return Map("kind", "level")
    }
    return Map("kind", "run", "action", found["action"])
  }

  ; The state of the menu, the same as menu_json of the Rust version. labelOf(actionName) gives Map("label", text, "group", plugin id).
  MenuState(layer, held, labelOf) {
    level := this.Level
    trail := []
    for name in this.Path
      trail.Push(this.Table.Level(name)["title"])
    keys := [], actions := Map()
    for key in level["keys"] {
      RegExMatch(key["action"], "^\s*(\w+)", &match)
      actionName := match ? match[1] : key["action"]
      if (key["next"] = 0 && !actions.Has(actionName))
        actions[actionName] := labelOf.Call(actionName)
      nextTitle := key["next"] != 0 ? this.Table.Level(key["next"])["title"] : ""
      keys.Push(Map("key", HotkeyModeTable.KeyName(key["code"]), "mods", HotkeyModeTable.ModsText(key["mods"]), "action", key["action"], "next", nextTitle))
    }
    return Map("type", "mode", "trail", trail, "view", level["view"], "layer", HotkeyModeTable.ModsText(layer), "held", held, "keys", keys, "actions", actions)
  }
}
