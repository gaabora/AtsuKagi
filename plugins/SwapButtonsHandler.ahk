#Include SwapButtonsHandler\SwapRules.ahk

; Changes keys and mouse buttons by rules "from -> to": swap trades two keys, remap changes one key. A rule works in every program or only in some.
; Hotkeys follow the rules: a hotkey on XButton2 works on the physical button that now sends XButton2 (AKApp asks NativeVariants).
; Safety: every down sent has its up; held keys are released on rule changes, suspend, exit, a missed release, and when a per-program rule
; leaves its program. Suspend App turns all rules off; rules may not change its keys. Sent keys use SendLevel 0, so no hotkey of the app
; (and no rule) sees them: there are no loops with hotkeys or RemapKeyTo.
class SwapButtonsHandler extends AKPlugin {
  static WATCH_MS := 100

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "SwapButtonsHandler",
        "title", "Swap Buttons Handler",
        "description", "Swap or change keys and mouse buttons, in every program or only in some. Hotkeys follow the changed keys.",
        "category", "Input Management"
      ),
      "page", Map(
        "description", "Rules that swap or change keys and mouse buttons",
        "icon", "icons10-mouse"
      ),
      "config", [],
      "actions", [Map("action", "ToggleSwapRules", "label", "Turn key rules on or off", "description", "Turn all Swap Buttons Handler rules off, or on again", "params", [], "trayLabel", "Key rules on/off")],
      "hooks", []
    )
  }

  _processPluginConfig() {
    ; Rules are saved as JSON in [SwapButtonsHandler] Rules by SaveRulesJson.
  }

  _init() {
    this._held := Map()
    this._registered := []
    this._claims := Map()
    this._paused := false
    this._rules := SwapRules([])
    this._watchFn := ObjBindMethod(this, "_watchHeld")
    OnExit(ObjBindMethod(this, "_onExit"))
  }

  ; Before AKApp binds hotkeys: register the rules, so the hotkeys of the app get the changed names.
  OnPluginsReady() {
    this._apply(false)
    this.App.RegisterKeyLayout(this)
  }

  BeforeAppSuspend() => this.ReleaseAll()

  ; --- Rules ---

  _configRules() {
    text := ""
    try text := Trim("" this.App.Config["SwapButtonsHandler"]["Rules"])
    if (text = "")
      return []
    try {
      rules := jsongo.Parse(text)
      return rules is Array ? rules : []
    } catch Error as failure {
      this.outputDebugLine(AKBase.LOG_WARNING, "Swap rules in the config are not valid JSON and were ignored: " failure.Message, Map("source", "SwapButtonsHandler", "settingRef", Map("page", "plugin-SwapButtonsHandler")))
      return []
    }
  }

  _checkRules(rules) {
    protected := Map()
    suspendHotkey := this._generalValue("SuspendAppHotkey")
    if (suspendHotkey != "") {
      for part in StrSplit(suspendHotkey, "&") {
        parsed := SwapRules.ParseHotkey(Trim(part))
        if parsed
          protected[parsed["keyId"]] := SwapRules.KeyLabel(parsed["keyId"]) " is part of the Suspend App hotkey (" suspendHotkey "). Keep it unchanged, so you can always turn all rules off."
      }
    }
    checked := SwapRules(rules, protected, suspendHotkey != "")
    hotkeys := Map()
    if (this.App.Config.Has("HOTKEYS")) {
      for hotkeyText, actionText in this.App.Config["HOTKEYS"]
        hotkeys[hotkeyText] := actionText
    }
    checked.AddHotkeyWarnings(hotkeys, ObjBindMethod(this.App, "IsHotkeyOwnedByInputRouter"))
    return checked
  }

  _generalValue(key) {
    general := this.App.Config.Has("GENERAL") ? this.App.Config["GENERAL"] : 0
    if !IsObject(general)
      return ""
    try return Trim("" (general is Map ? general.Get(key, "") : (HasProp(general, key) ? general.%key% : "")))
    return ""
  }

  ; Applies the saved rules: releases held keys, registers the rule hotkeys, and rebinds the app hotkeys when rebind is true.
  _apply(rebind := true) {
    this.ReleaseAll()
    this._unregister()
    this._rules := this._checkRules(this._configRules())
    if (!this._rules.IsValid)
      this.outputDebugLine(AKBase.LOG_WARNING, "Some swap rules have problems and are off. Open Swap Buttons Handler to fix them.", Map("source", "SwapButtonsHandler", "settingRef", Map("page", "plugin-SwapButtonsHandler")))
    if (!this._paused)
      this._register()
    if (rebind)
      this.App.RebindAllHotkeys()
  }

  ; --- Settings page ---

  GetRulesJson() => jsongo.Stringify(this._settingsState(this._rules))

  ; payload: JSON {rules: [...]}. Saves only when every rule is valid.
  SaveRulesJson(payload) {
    try parsed := jsongo.Parse(payload)
    catch
      return jsongo.Stringify(Map("ok", false, "error", "The rules are not valid JSON."))
    rules := (parsed is Map && parsed.Has("rules") && parsed["rules"] is Array) ? parsed["rules"] : 0
    if !IsObject(rules)
      return jsongo.Stringify(Map("ok", false, "error", "The rules are missing."))
    checked := this._checkRules(rules)
    if (!checked.IsValid) {
      state := this._settingsState(checked)
      state["ok"] := false
      state["error"] := "Nothing was saved. Fix the rules marked in red."
      return jsongo.Stringify(state)
    }
    this.App.Config["SwapButtonsHandler"]["Rules"] := jsongo.Stringify(checked.ToConfig())
    this.App.Config.Save()
    this._apply(true)
    return jsongo.Stringify(this._settingsState(this._rules))
  }

  _settingsState(checked) => Map("ok", true, "rules", checked.ToSettings(), "paused", this._paused, "suspendHotkey", this._generalValue("SuspendAppHotkey"))

  ; --- Action ---

  ToggleSwapRules() {
    this._paused := !this._paused
    this._apply(true)
    this.ShowInfo(this._paused ? "Key rules are off" : "Key rules are on", "Swap Buttons Handler")
  }

  ; --- Key layout for AKApp ---

  IsKeyLayoutActive() => !this._paused && this._rules.Mappings.Length > 0

  ; Where AKApp registers a hotkey: 0 for no change, or an Array of variants (see SwapRules.NativeVariants).
  NativeVariants(hotkeyText) {
    if !this.IsKeyLayoutActive()
      return 0
    variants := this._rules.NativeVariants(hotkeyText)
    if !variants
      return 0
    for variant in variants {
      variant["condition"] := this._scopeCondition(variant["apps"], variant["exceptApps"])
      this._claim(variant)
    }
    return variants
  }

  ; AKApp turned these variants off.
  ReleaseVariants(variants) {
    for variant in variants {
      name := StrLower(variant["name"])
      if !this._claims.Has(name)
        continue
      list := this._claims[name]
      for idx, claimed in list {
        if (claimed = variant) {
          list.RemoveAt(idx)
          break
        }
      }
      if !list.Length
        this._claims.Delete(name)
    }
  }

  ; AKApp runs this before the action of a changed hotkey. A pass-through hotkey presses the logical key here; an up hotkey releases it.
  OnTranslatedHotkey(variant) {
    if variant.Get("identity", false)
      return
    if variant["up"] {
      this._release(variant["physical"])
      return
    }
    if (variant["passThrough"])
      this._pressOrTap(variant["physical"], variant["logical"], variant["apps"])
  }

  ; The logical hotkey of a recorded physical hotkey: while rules are on, recording XButton1 on a swapped mouse gives XButton2.
  LogicalHotkey(hotkeyText) => this.IsKeyLayoutActive() ? this._rules.LogicalHotkey(hotkeyText) : hotkeyText

  ; A wildcard hotkey of the app on the same physical name takes the key; the rule hotkey steps back there.
  _claim(variant) {
    name := StrLower(variant["name"])
    if !InStr(name, "*")
      return
    if !this._claims.Has(name)
      this._claims[name] := []
    this._claims[name].Push(variant)
  }

  _claimedNow(name) {
    lowered := StrLower(name)
    if !this._claims.Has(lowered)
      return false
    for variant in this._claims[lowered]
      if variant["condition"] = 0 || variant["condition"].Call()
        return true
    return false
  }

  ; 0 for every program, else a function that is true in the right programs.
  _scopeCondition(apps, exceptApps) {
    if (apps.Length)
      return (*) => this._activeIn(apps)
    if (exceptApps.Length)
      return (*) => !this._activeIn(exceptApps)
    return 0
  }

  _activeIn(apps) {
    exe := this._activeProcess()
    if (exe = "")
      return false
    for app in apps
      if (app = exe)
        return true
    return false
  }

  ; --- Rule hotkeys ---

  _register() {
    upKeys := Map()
    for mapping in this._rules.Mappings {
      physical := mapping["physical"]
      name := "*" SwapRules.NativeKeyName(physical)
      this._hotkey(name, ObjBindMethod(this, "_onDown", mapping), this._downCondition(name, this._scopeCondition(mapping["apps"], [])))
      if (!SwapRules.IsWheel(physical) && !upKeys.Has(physical)) {
        upKeys[physical] := true
        this._hotkey(name " up", ObjBindMethod(this, "_onUp", physical), this._heldCondition(physical))
      }
    }
  }

  ; Conditions are made in their own functions: a closure in a loop would share the loop variables.
  _downCondition(name, scope) => (*) => !this._claimedNow(name) && (scope = 0 || scope.Call())

  _heldCondition(physical) => (*) => this._held.Has(physical)

  _hotkey(name, callback, condition) {
    HotIf(condition)
    try {
      Hotkey(name, callback, "On")
      this._registered.Push(Map("name", name, "condition", condition))
    } catch Error as failure {
      this.outputDebugLine(AKBase.LOG_ERROR, "Swap rule hotkey " name " could not be set: " failure.Message, Map("source", "SwapButtonsHandler", "settingRef", Map("page", "plugin-SwapButtonsHandler")))
    } finally HotIf()
  }

  _unregister() {
    for registration in this._registered {
      HotIf(registration["condition"])
      try Hotkey(registration["name"], "Off")
      catch Error as failure
        this.outputDebugLine(AKBase.LOG_DEBUG, "Swap rule hotkey " registration["name"] " could not be turned off: " failure.Message, Map("source", "SwapButtonsHandler"))
      finally HotIf()
    }
    this._registered := []
  }

  _onDown(mapping, *) => this._pressOrTap(mapping["physical"], mapping["logical"], mapping["apps"])

  _onUp(physical, *) => this._release(physical)

  ; A wheel has no release: a wheel step sends a whole press, and a key that sends a wheel step sends it once.
  _pressOrTap(physical, logical, apps) {
    if (SwapRules.IsWheel(physical) || SwapRules.IsWheel(logical)) {
      if (!SwapRules.IsWheel(physical) && this._held.Has(physical))
        return
      this._send("{Blind}{" SwapRules.NativeKeyName(logical) "}")
      return
    }
    ; A key held by repeat sends its down again, as a keyboard does; the up is sent once.
    this._held[physical] := Map("logical", logical, "apps", apps)
    this._send("{Blind}{" SwapRules.NativeKeyName(logical) " down}")
    this._setWatch(true)
  }

  _release(physical) {
    if !this._held.Has(physical)
      return
    logical := this._held[physical]["logical"]
    this._held.Delete(physical)
    this._send("{Blind}{" SwapRules.NativeKeyName(logical) " up}")
    if !this._held.Count
      this._setWatch(false)
  }

  ; Sends the up of every held key. Rule changes, pause, suspend and exit call it.
  ReleaseAll() {
    for physical in [this._held*]
      this._release(physical)
    this._setWatch(false)
  }

  ; A missed release (the up went to another hook, the app was busy) or a per-program rule that left its program releases the key.
  _watchHeld() {
    for physical, entry in this._held.Clone() {
      stillDown := false
      try stillDown := this._isPhysicallyDown(physical)
      if (!stillDown || (entry["apps"].Length && !this._activeIn(entry["apps"])))
        this._release(physical)
    }
    if !this._held.Count
      this._setWatch(false)
  }

  ; --- OS calls, one place each, so tests can replace them ---

  _send(keys) => SendInput(keys)

  _setWatch(on) => SetTimer(this._watchFn, on ? SwapButtonsHandler.WATCH_MS : 0)

  _isPhysicallyDown(keyId) => GetKeyState(SwapRules.NativeKeyName(keyId), "P")

  _activeProcess() {
    try return StrLower(WinGetProcessName("A"))
    return ""
  }

  _onExit(*) {
    this.ReleaseAll()
  }
}
