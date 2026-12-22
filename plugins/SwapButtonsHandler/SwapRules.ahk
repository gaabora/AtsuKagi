; Rules of the Swap Buttons Handler without OS input: parsing, checks, and the names that hotkeys get when buttons are changed.
; A rule is Map(from, to, mode, apps, enabled). mode "swap" changes both keys, "remap" changes only from.
; apps is an Array of program file names in lower case ("chrome.exe"); an empty Array means every program.
; Keep the checks and their texts equal to ui/src/swap/rules.ts.
class SwapRules {
  static MAX_RULES := 32
  static MOUSE_KEYS := Map("lbutton", "LButton", "rbutton", "RButton", "mbutton", "MButton", "xbutton1", "XButton1", "xbutton2", "XButton2", "wheelup", "WheelUp", "wheeldown", "WheelDown", "wheelleft", "WheelLeft", "wheelright", "WheelRight")
  ; Ctrl, Shift, Alt and Win by virtual key code: every shortcut uses them.
  static MODIFIER_VKS := Map(0x10, 1, 0x11, 1, 0x12, 1, 0x5B, 1, 0x5C, 1, 0xA0, 1, 0xA1, 1, 0xA2, 1, 0xA3, 1, 0xA4, 1, 0xA5, 1)

  ; rules: Array of Map. protectedKeys: Map of key id -> reason text, for keys that must stay unchanged (the Suspend App hotkey).
  ; hasSuspendHotkey: false when no Suspend App hotkey is set. Returns this object with checked rules.
  __New(rules, protectedKeys := 0, hasSuspendHotkey := true) {
    this.Rules := []
    this.Problems := []
    this._protected := IsObject(protectedKeys) ? protectedKeys : Map()
    this._hasSuspendHotkey := hasSuspendHotkey
    for rule in (rules is Array ? rules : [])
      this.Rules.Push(SwapRules.NormalizeRule(rule))
    for rule in this.Rules
      this.Problems.Push(Map("errors", [], "warnings", []))
    this._check()
    this._buildMappings()
  }

  ; True when no rule has an error.
  IsValid {
    get {
      for problem in this.Problems
        if problem["errors"].Length
          return false
      return true
    }
  }

  ; Enabled rules without errors, as directed changes: Array of Map(rule, physical, logical, physicalName, logicalName, apps).
  Mappings => this._mappings

  static NormalizeRule(rule) {
    get(key, default := "") => (rule is Map) ? rule.Get(key, default) : (IsObject(rule) && HasProp(rule, key) ? rule.%key% : default)
    apps := []
    appsValue := get("apps", [])
    if (appsValue is Array) {
      for app in appsValue {
        name := StrLower(Trim("" app))
        if (name != "")
          apps.Push(name)
      }
    }
    mode := StrLower(Trim("" get("mode", "swap")))
    enabled := get("enabled", true)
    return Map("from", Trim("" get("from")), "to", Trim("" get("to")), "mode", mode = "remap" ? "remap" : "swap", "apps", apps, "enabled", !!enabled && enabled != "false")
  }

  ; A stable id for a key name: mouse names in their usual case, keyboard keys as vkNNscNNN, so "a", "A", "vk41" match.
  ; Returns "" for a name that is not a key.
  static KeyId(name) {
    text := Trim("" name)
    if (text = "")
      return ""
    if SwapRules.MOUSE_KEYS.Has(StrLower(text))
      return SwapRules.MOUSE_KEYS[StrLower(text)]
    try {
      vk := GetKeyVK(text), sc := GetKeySC(text)
    } catch
      return ""
    if (!vk && !sc)
      return ""
    return Format("vk{:02X}sc{:03X}", vk, sc)
  }

  static IsMouseKey(keyId) => SwapRules.MOUSE_KEYS.Has(StrLower(keyId))
  static IsWheel(keyId) => InStr(keyId, "Wheel") = 1
  static IsModifier(keyId) {
    if (!RegExMatch(keyId, "^vk([0-9A-F]{2})", &match))
      return false
    return SwapRules.MODIFIER_VKS.Has(Integer("0x" match[1]))
  }

  ; The readable name of a key id, for messages.
  static KeyLabel(keyId) {
    if SwapRules.IsMouseKey(keyId)
      return keyId
    try {
      name := GetKeyName(keyId)
      if (name != "")
        return StrLen(name) = 1 ? StrUpper(name) : name
    }
    return keyId
  }

  static ScopesOverlap(firstApps, secondApps) {
    if (!firstApps.Length || !secondApps.Length)
      return true
    for app in firstApps
      for other in secondApps
        if (app = other)
          return true
    return false
  }

  _error(idx, text) => this.Problems[idx]["errors"].Push(text)
  _warning(idx, text) => this.Problems[idx]["warnings"].Push(text)

  _check() {
    if (this.Rules.Length > SwapRules.MAX_RULES)
      this._error(SwapRules.MAX_RULES + 1, "Keep at most " SwapRules.MAX_RULES " rules.")
    for idx, rule in this.Rules {
      fromId := SwapRules.KeyId(rule["from"])
      toId := SwapRules.KeyId(rule["to"])
      rule["fromId"] := fromId, rule["toId"] := toId
      if (rule["from"] = "")
        this._error(idx, "Choose the key or button to change.")
      else if (fromId = "")
        this._error(idx, '"' rule["from"] '" is not a key name.')
      if (rule["to"] = "")
        this._error(idx, "Choose what the key sends.")
      else if (toId = "")
        this._error(idx, '"' rule["to"] '" is not a key name.')
      for app in rule["apps"] {
        if (!RegExMatch(app, "^[^\\/:*?`"<>|]+\.exe$"))
          this._error(idx, 'Write a program file name such as chrome.exe, not "' app '".')
      }
      if (fromId = "" || toId = "")
        continue
      if (fromId = toId) {
        this._error(idx, "A key cannot be changed to itself.")
        continue
      }
      if (SwapRules.IsModifier(fromId) || SwapRules.IsModifier(toId))
        this._error(idx, "Ctrl, Shift, Alt and Win cannot be changed here: every shortcut uses them.")
      ; The left button is never lost: it may only trade places with the right button.
      if ((fromId = "LButton" || (rule["mode"] = "swap" && toId = "LButton")) && !(rule["mode"] = "swap" && (fromId = "RButton" || toId = "RButton")))
        this._error(idx, "The left button can only be swapped with the right button, so a left click always stays.")
      if ((fromId = "LButton" || toId = "LButton") && rule["mode"] = "swap" && !this._hasSuspendHotkey)
        this._error(idx, "Set the Suspend App hotkey on the General page first. It turns all rules off if the swapped buttons get in the way.")
      for keyId in (rule["mode"] = "swap" ? [fromId, toId] : [fromId]) {
        if this._protected.Has(keyId)
          this._error(idx, this._protected[keyId])
      }
    }
    this._ownErrors := Map()
    for idx, problem in this.Problems
      if problem["errors"].Length
        this._ownErrors[idx] := true
    this._checkConflicts()
    this._checkLoops()
  }

  ; Directed changes of enabled rules without errors of their own: Array of Map(idx, physical, logical).
  ; Conflicts and loops are looked for only between such rules, so one bad rule does not mark the good ones.
  _edges() {
    edges := []
    for idx, rule in this.Rules {
      if (!rule["enabled"] || rule.Get("fromId", "") = "" || rule.Get("toId", "") = "" || rule["fromId"] = rule["toId"] || this._ownErrors.Has(idx))
        continue
      edges.Push(Map("idx", idx, "physical", rule["fromId"], "logical", rule["toId"]))
      if (rule["mode"] = "swap")
        edges.Push(Map("idx", idx, "physical", rule["toId"], "logical", rule["fromId"]))
    }
    return edges
  }

  _checkConflicts() {
    edges := this._edges()
    for first in edges {
      for second in edges {
        if (second["idx"] <= first["idx"] || first["physical"] != second["physical"])
          continue
        if !SwapRules.ScopesOverlap(this.Rules[first["idx"]]["apps"], this.Rules[second["idx"]]["apps"])
          continue
        this._error(second["idx"], SwapRules.KeyLabel(first["physical"]) " is already changed by rule " first["idx"] ".")
      }
    }
  }

  ; A loop is a circle of changes, such as A -> B, B -> C, C -> A. The two changes of one swap rule are not a loop.
  _checkLoops() {
    edges := this._edges()
    reported := Map()
    for start in edges {
      path := [start]
      this._walk(edges, start, path, reported)
    }
  }

  _walk(edges, start, path, reported) {
    last := path[path.Length]
    for next in edges {
      if (next["physical"] != last["logical"] || !SwapRules.ScopesOverlap(this.Rules[next["idx"]]["apps"], this.Rules[last["idx"]]["apps"]))
        continue
      if (next["physical"] = start["physical"] && next = start)
        continue
      if (next["logical"] = start["physical"]) {
        circle := path.Clone()
        circle.Push(next)
        if (circle.Length = 2 && circle[1]["idx"] = circle[2]["idx"])
          continue
        this._reportLoop(circle, reported)
        continue
      }
      inPath := false
      for step in path
        if (step["physical"] = next["physical"])
          inPath := true
      if (inPath || path.Length > SwapRules.MAX_RULES * 2)
        continue
      path.Push(next)
      this._walk(edges, start, path, reported)
      path.Pop()
    }
  }

  _reportLoop(circle, reported) {
    text := SwapRules.KeyLabel(circle[1]["physical"])
    for step in circle
      text .= " -> " SwapRules.KeyLabel(step["logical"])
    for step in circle {
      if reported.Has(step["idx"])
        continue
      reported[step["idx"]] := true
      this._error(step["idx"], "These rules make a loop: " text ". Use one swap rule to trade two keys.")
    }
  }

  _buildMappings() {
    this._mappings := []
    for edge in this._edges() {
      rule := this.Rules[edge["idx"]]
      if this.Problems[edge["idx"]]["errors"].Length
        continue
      this._mappings.Push(Map("rule", edge["idx"], "physical", edge["physical"], "logical", edge["logical"], "apps", rule["apps"]))
    }
  }

  ; The AutoHotkey key name of a key id, as hotkeys write it: "XButton2", "NumpadEnd", "a".
  static KeyName(keyId) {
    if SwapRules.IsMouseKey(keyId)
      return keyId
    try {
      name := GetKeyName(keyId)
      if (name != "")
        return name
    }
    return keyId
  }

  ; The key name to register for a key id: mouse names as they are, keyboard keys as vkNNscNNN.
  static NativeKeyName(keyId) => keyId

  ; Splits a hotkey name into prefix symbols, key, and " up". Returns 0 for "A & B" combinations or names without a key.
  static ParseHotkey(hotkeyText) {
    text := Trim("" hotkeyText)
    if (InStr(text, "&") && RegExMatch(text, "\S\s*&\s*\S"))
      return 0
    if (!RegExMatch(text, "i)^([~*$<>^!+#]*)(.+?)(\s+up)?$", &match))
      return 0
    keyId := SwapRules.KeyId(match[2])
    if (keyId = "")
      return 0
    return Map("prefix", match[1], "key", match[2], "keyId", keyId, "up", match[3] != "")
  }

  ; Logical keys that a rule changes: the keys that hotkeys move away from or to.
  TouchesKey(keyId) {
    for mapping in this._mappings
      if (mapping["physical"] = keyId || mapping["logical"] = keyId)
        return true
    return false
  }

  ; Where a hotkey on a logical key must be registered while the rules are on.
  ; Returns 0 when nothing changes, else an Array of Map(name, physical, logical, apps, exceptApps, passThrough, up).
  ; apps: the variant works only in these programs (empty: everywhere). exceptApps: the variant works everywhere except in these programs.
  ; A "~" pass-through variant loses "~": the plugin presses the logical key itself, because the physical key would pass through unchanged.
  NativeVariants(hotkeyText) {
    parsed := SwapRules.ParseHotkey(hotkeyText)
    if (!parsed || !this.TouchesKey(parsed["keyId"]))
      return 0
    logical := parsed["keyId"]
    passThrough := InStr(parsed["prefix"], "~") > 0
    prefix := StrReplace(parsed["prefix"], "~")
    upText := parsed["up"] ? " up" : ""
    variants := []
    changedIn := []
    changedEverywhere := false
    for mapping in this._mappings {
      if (mapping["physical"] = logical) {
        if (!mapping["apps"].Length)
          changedEverywhere := true
        for app in mapping["apps"]
          changedIn.Push(app)
      }
      if (mapping["logical"] != logical)
        continue
      variants.Push(Map("name", prefix SwapRules.NativeKeyName(mapping["physical"]) upText, "physical", mapping["physical"], "logical", logical, "apps", mapping["apps"], "exceptApps", [], "passThrough", passThrough, "up", parsed["up"]))
    }
    ; The key itself keeps its hotkey where no rule changes it.
    if (!changedEverywhere)
      variants.Push(Map("name", parsed["prefix"] parsed["key"] upText, "physical", logical, "logical", logical, "apps", [], "exceptApps", changedIn, "passThrough", false, "up", parsed["up"], "identity", true))
    return variants
  }

  ; The logical hotkey of a recorded physical hotkey, for rules that work in every program. Returns the text unchanged when no rule applies.
  LogicalHotkey(hotkeyText) {
    parsed := SwapRules.ParseHotkey(hotkeyText)
    if !parsed
      return hotkeyText
    for mapping in this._mappings {
      if (mapping["physical"] = parsed["keyId"] && !mapping["apps"].Length)
        return parsed["prefix"] SwapRules.KeyName(mapping["logical"]) (parsed["up"] ? " up" : "")
    }
    return hotkeyText
  }

  ; Warnings about the app's hotkeys. hotkeys: Map of hotkey -> action text. routerOwns: a function(hotkeyText) -> true when
  ; the workspace input router handles that key itself.
  AddHotkeyWarnings(hotkeys, routerOwns := 0) {
    for idx, rule in this.Rules {
      if (!rule["enabled"] || this.Problems[idx]["errors"].Length)
        continue
      keys := rule["mode"] = "swap" ? [rule["fromId"], rule["toId"]] : [rule["fromId"]]
      for hotkeyText, actionText in hotkeys {
        if (InStr(hotkeyText, "&") && RegExMatch(hotkeyText, "\S\s*&\s*\S")) {
          for part in StrSplit(hotkeyText, "&") {
            partInfo := SwapRules.ParseHotkey(Trim(part))
            if (partInfo && (partInfo["keyId"] = rule["fromId"] || partInfo["keyId"] = rule["toId"]))
              this._warning(idx, "The hotkey " hotkeyText " uses a changed key. Combinations with & stay on the physical keys.")
          }
          continue
        }
        parsed := SwapRules.ParseHotkey(hotkeyText)
        if (!parsed)
          continue
        if (RegExMatch(actionText, "i)^\s*RemapKeyTo\s*\(") && (parsed["keyId"] = rule["fromId"] || parsed["keyId"] = rule["toId"]))
          this._warning(idx, "The hotkey " hotkeyText " already changes this key with " Trim(actionText) ". It moves with the rule to the key that now sends " SwapRules.KeyLabel(parsed["keyId"]) ".")
        if (rule["mode"] = "remap" && parsed["keyId"] = rule["fromId"] && !this._isProduced(rule["fromId"], rule["apps"]))
          this._warning(idx, "The hotkey " hotkeyText " (" Trim(actionText) ") stops working" (rule["apps"].Length ? " in these programs" : "") ": no key sends " SwapRules.KeyLabel(rule["fromId"]) " while this rule is on.")
      }
      if (IsObject(routerOwns)) {
        for keyId in keys {
          if (routerOwns.Call(SwapRules.KeyLabel(keyId)))
            this._warning(idx, "Workspaces handles " SwapRules.KeyLabel(keyId) " itself and still sees the physical key.")
        }
      }
      if (rule["mode"] = "swap" && (rule["fromId"] = "LButton" || rule["toId"] = "LButton"))
        this._warning(idx, "Programs and Windows still see a physical button in some places, for example while you drag in Win Drag. Suspend App turns all rules off.")
    }
  }

  _isProduced(keyId, apps) {
    for mapping in this._mappings
      if (mapping["logical"] = keyId && SwapRules.ScopesOverlap(mapping["apps"], apps))
        return true
    return false
  }

  ; Rules and problems for the settings page.
  ToSettings() {
    rules := []
    for idx, rule in this.Rules
      rules.Push(Map("from", rule["from"], "to", rule["to"], "mode", rule["mode"], "apps", rule["apps"], "enabled", rule["enabled"], "errors", this.Problems[idx]["errors"], "warnings", this.Problems[idx]["warnings"]))
    return rules
  }

  ; Rules as saved in the config: without problems and key ids.
  ToConfig() {
    rules := []
    for rule in this.Rules
      rules.Push(Map("from", rule["from"], "to", rule["to"], "mode", rule["mode"], "apps", rule["apps"], "enabled", rule["enabled"]))
    return rules
  }
}
