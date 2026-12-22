#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\jsongo.ahk
#Include ..\plugins\SwapButtonsHandler.ahk

; The plugin base of the real program, without OS calls. The plugin under test replaces hotkeys, sending, key state and the active program.
class AKBase {
   static LOG_ERROR := 1, LOG_WARNING := 2, LOG_INFO := 3, LOG_DEBUG := 4
}
class AKPlugin extends AKBase {
   __New(App) {
      this.App := App
   }
   outputDebugLine(*) {
   }
   ShowInfo(*) {
   }
}

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SwapButtonsHandlerTests)
else
   Yunit.Use(YunitWindow).Test(SwapButtonsHandlerTests)

class FakeSwapConfig extends Map {
   saved := 0
   Save() => this.saved += 1
}

class FakeSwapApp {
   __New(rulesJson := "", hotkeys := 0, suspendHotkey := "^#!Esc") {
      this.Config := FakeSwapConfig()
      this.Config["GENERAL"] := Map("SuspendAppHotkey", suspendHotkey)
      this.Config["HOTKEYS"] := IsObject(hotkeys) ? hotkeys : Map()
      this.Config["SwapButtonsHandler"] := Map()
      if (rulesJson != "")
         this.Config["SwapButtonsHandler"]["Rules"] := rulesJson
      this.rebinds := 0
      this.layout := 0
      this.routerKeys := Map()
   }
   RegisterKeyLayout(provider) => this.layout := provider
   RebindAllHotkeys() => this.rebinds += 1
   IsHotkeyOwnedByInputRouter(hotkeyText) => this.routerKeys.Has(hotkeyText)
}

class TestSwapPlugin extends SwapButtonsHandler {
   __New(App) {
      super.__New(App)
      this.hotkeys := []
      this.sent := []
      this.down := Map()
      this.process := "editor.exe"
      this.watching := false
      this._init()
   }
   _hotkey(name, callback, condition) => this.hotkeys.Push(Map("name", name, "callback", callback, "condition", condition))
   _unregister() => this.hotkeys := []
   _send(keys) => this.sent.Push(keys)
   _setWatch(on) => this.watching := on
   _isPhysicallyDown(keyId) => this.down.Has(keyId)
   _activeProcess() => this.process

   ; Runs the rule hotkey of a physical key as AutoHotkey would: only when its condition is true.
   Press(name) {
      for registration in this.hotkeys {
         if (registration["name"] = name && registration["condition"].Call()) {
            registration["callback"].Call()
            return true
         }
      }
      return false
   }
   SentText() {
      text := ""
      for keys in this.sent
         text .= keys " "
      return Trim(text)
   }
}

RulesJson(rules*) => jsongo.Stringify(rules)
Rule(from, to, mode := "swap", apps := 0, enabled := true) => Map("from", from, "to", to, "mode", mode, "apps", IsObject(apps) ? apps : [], "enabled", enabled)
Errors(rules, idx) => rules.Problems[idx]["errors"]
HasText(list, needle) {
   for text in list
      if InStr(text, needle)
         return true
   return false
}
Names(variants) {
   text := ""
   for variant in variants
      text .= variant["name"] (variant["apps"].Length ? "@" variant["apps"][1] : "") (variant["exceptApps"].Length ? "@not-" variant["exceptApps"][1] : "") (variant["passThrough"] ? "+pass" : "") " "
   return Trim(text)
}

class SwapButtonsHandlerTests {
   T01_PluginDescriptorContract() {
      AssertPluginSourceContract("SwapButtonsHandler", ["ToggleSwapRules"], [])
   }

   T02_KeyNamesMeanTheSameKey() {
      Yunit.Assert(SwapRules.KeyId("a") = SwapRules.KeyId("A") && SwapRules.KeyId("a") = SwapRules.KeyId("vk41"), "a, A and vk41 are one key")
      Yunit.Assert(SwapRules.KeyId("xbutton1") = "XButton1" && SwapRules.KeyId("WHEELUP") = "WheelUp", "mouse names keep their usual case")
      Yunit.Assert(SwapRules.KeyId("NumpadEnd") != SwapRules.KeyId("End"), "NumpadEnd and End are different keys")
      Yunit.Assert(SwapRules.KeyId("NoSuchKey") = "" && SwapRules.KeyId("") = "", "an unknown name is not a key")
      Yunit.Assert(SwapRules.IsModifier(SwapRules.KeyId("LCtrl")) && SwapRules.IsModifier(SwapRules.KeyId("RWin")) && !SwapRules.IsModifier(SwapRules.KeyId("CapsLock")), "modifiers are found by virtual key")
   }

   T03_RuleErrorsExplainTheProblem() {
      rules := SwapRules([Rule("XButton1", "XButton1"), Rule("LCtrl", "CapsLock"), Rule("", "F13"), Rule("F14", "NoSuchKey"), Rule("F15", "F16", "remap", ["c:\apps\chrome.exe"])])
      Yunit.Assert(HasText(Errors(rules, 1), "itself"), "a key cannot change to itself")
      Yunit.Assert(HasText(Errors(rules, 2), "Ctrl, Shift, Alt and Win"), "modifiers are refused")
      Yunit.Assert(HasText(Errors(rules, 3), "Choose the key"), "an empty key is refused")
      Yunit.Assert(HasText(Errors(rules, 4), "not a key name"), "an unknown key is refused")
      Yunit.Assert(HasText(Errors(rules, 5), "program file name"), "a path is not a program name")
      Yunit.Assert(!rules.IsValid && !rules.Mappings.Length, "rules with errors change nothing")
   }

   T04_TheLeftButtonIsNeverLost() {
      rules := SwapRules([Rule("LButton", "XButton1", "remap"), Rule("XButton2", "LButton", "swap"), Rule("LButton", "RButton", "swap"), Rule("XButton1", "LButton", "remap")])
      Yunit.Assert(HasText(Errors(rules, 1), "left button") && HasText(Errors(rules, 2), "left button"), "the left button only trades places with the right button")
      Yunit.Assert(!Errors(rules, 3).Length && !Errors(rules, 4).Length, "left and right may swap, and another button may send a left click")
      withoutSuspend := SwapRules([Rule("LButton", "RButton")], Map(), false)
      Yunit.Assert(HasText(Errors(withoutSuspend, 1), "Suspend App"), "swapping the left button needs the Suspend App hotkey as the way back")
      protected := SwapRules([Rule("Esc", "F13"), Rule("F13", "Esc", "remap")], Map(SwapRules.KeyId("Esc"), "Esc is part of the Suspend App hotkey"))
      Yunit.Assert(HasText(Errors(protected, 1), "Suspend App") && !Errors(protected, 2).Length, "a swap may not change a key of the Suspend App hotkey; sending it from another key is fine")
   }

   T05_ConflictsAndLoopsAreRefused() {
      conflict := SwapRules([Rule("XButton1", "XButton2"), Rule("XButton1", "F13", "remap")])
      Yunit.Assert(!Errors(conflict, 1).Length && HasText(Errors(conflict, 2), "already changed by rule 1"), "a second rule on the same key is refused")
      apart := SwapRules([Rule("XButton1", "XButton2", "swap", ["chrome.exe"]), Rule("XButton1", "F13", "remap", ["code.exe"])])
      Yunit.Assert(apart.IsValid, "rules for different programs may change the same key")
      overlap := SwapRules([Rule("XButton1", "XButton2", "swap", ["chrome.exe"]), Rule("XButton1", "F13", "remap")])
      Yunit.Assert(HasText(Errors(overlap, 2), "already changed"), "a rule for every program overlaps a rule for one program")
      circle := SwapRules([Rule("F13", "F14", "remap"), Rule("F14", "F15", "remap"), Rule("F15", "F13", "remap")])
      Yunit.Assert(HasText(Errors(circle, 1), "loop") && HasText(Errors(circle, 2), "loop") && HasText(Errors(circle, 3), "loop"), "a circle of three rules is refused")
      pair := SwapRules([Rule("F13", "F14", "remap"), Rule("F14", "F13", "remap")])
      Yunit.Assert(HasText(Errors(pair, 1), "Use one swap rule"), "two remaps in a circle are refused with a hint")
      chain := SwapRules([Rule("F13", "F14", "remap"), Rule("F14", "F15", "remap")])
      Yunit.Assert(chain.IsValid, "a chain without a circle is fine: sent keys are not changed again")
      Yunit.Assert(SwapRules([Rule("XButton1", "XButton2")]).IsValid, "one swap is not a loop")
      off := SwapRules([Rule("XButton1", "XButton2"), Rule("XButton1", "F13", "remap", 0, false)])
      Yunit.Assert(off.IsValid && off.Mappings.Length = 2, "a rule that is off does not conflict")
   }

   T06_HotkeysMoveWithTheKeys() {
      rules := SwapRules([Rule("XButton1", "XButton2")])
      Yunit.Assert(Names(rules.NativeVariants("XButton2")) = "XButton1", "a hotkey on XButton2 works on the physical XButton1: " Names(rules.NativeVariants("XButton2")))
      Yunit.Assert(Names(rules.NativeVariants("^XButton1")) = "^XButton2", "modifiers stay")
      Yunit.Assert(Names(rules.NativeVariants("~XButton2")) = "XButton1+pass", "a pass-through hotkey loses ~ and the plugin presses the logical key")
      Yunit.Assert(Names(rules.NativeVariants("XButton2 up")) = "XButton1 up", "up hotkeys move too")
      Yunit.Assert(rules.NativeVariants("F1") = 0 && rules.NativeVariants("CapsLock & XButton1") = 0, "other keys and & combinations do not move")
      perApp := SwapRules([Rule("XButton1", "XButton2", "swap", ["chrome.exe"])])
      Yunit.Assert(Names(perApp.NativeVariants("XButton2")) = "XButton1@chrome.exe XButton2@not-chrome.exe", "a rule for one program moves the hotkey only there: " Names(perApp.NativeVariants("XButton2")))
      remap := SwapRules([Rule("F13", "F14", "remap")])
      variants := remap.NativeVariants("F14")
      Yunit.Assert(variants.Length = 2 && variants[1]["physical"] = SwapRules.KeyId("F13") && variants[2]["name"] = "F14", "a hotkey on F14 works on F14 and on F13")
      Yunit.Assert(remap.NativeVariants("F13").Length = 0, "a hotkey on a remapped key has no key left")
   }

   T07_RecordingGivesTheLogicalKey() {
      rules := SwapRules([Rule("XButton1", "XButton2"), Rule("F13", "F14", "remap", ["chrome.exe"])])
      Yunit.Assert(rules.LogicalHotkey("^XButton1") = "^XButton2" && rules.LogicalHotkey("XButton2") = "XButton1", "recording a swapped button gives the button it now sends")
      Yunit.Assert(rules.LogicalHotkey("F13") = "F13" && rules.LogicalHotkey("CapsLock & a") = "CapsLock & a", "rules for some programs and combinations record as pressed")
   }

   T08_WarningsForHotkeysOnChangedKeys() {
      hotkeys := Map("XButton1", "RemapKeyTo(Backspace)", "F13", "ShowInfo(hi)", "CapsLock & XButton2", "DoNothing()")
      rules := SwapRules([Rule("XButton1", "XButton2"), Rule("F13", "F15", "remap")])
      rules.AddHotkeyWarnings(hotkeys, (hotkeyText) => hotkeyText = "F13")
      first := rules.Problems[1]["warnings"], second := rules.Problems[2]["warnings"]
      Yunit.Assert(HasText(first, "RemapKeyTo(Backspace)") && HasText(first, "Combinations with &"), "a RemapKeyTo hotkey and an & combination on a changed key get warnings")
      Yunit.Assert(HasText(second, "stops working") && HasText(second, "Workspaces handles F13"), "a hotkey on a remapped key and a key of Workspaces get warnings")
      Yunit.Assert(rules.IsValid, "warnings do not stop the rules")
   }

   T09_DownAndUpArePaired() {
      app := FakeSwapApp(RulesJson(Rule("XButton1", "XButton2")))
      plugin := TestSwapPlugin(app)
      plugin.OnPluginsReady()
      Yunit.Assert(app.layout = plugin && plugin.hotkeys.Length = 4, "two keys of one swap: a down and an up hotkey each")
      plugin.down["XButton1"] := true
      Yunit.Assert(plugin.Press("*XButton1") && plugin.SentText() = "{Blind}{XButton2 down}" && plugin.watching, "the physical XButton1 sends XButton2 down and starts the watch")
      Yunit.Assert(plugin.Press("*XButton1 up") && plugin.SentText() = "{Blind}{XButton2 down} {Blind}{XButton2 up}" && !plugin.watching, "its release sends XButton2 up")
      Yunit.Assert(!plugin.Press("*XButton1 up"), "a second release finds nothing held and lets the key pass")
      plugin.sent := []
      plugin.Press("*XButton2"), plugin.Press("*XButton2")
      plugin.ReleaseAll()
      Yunit.Assert(plugin.SentText() = "{Blind}{XButton1 down} {Blind}{XButton1 down} {Blind}{XButton1 up}", "a repeated down still gets exactly one up: " plugin.SentText())
   }

   T10_HeldKeysAreReleasedOnEveryWayOut() {
      app := FakeSwapApp(RulesJson(Rule("XButton1", "XButton2"), Rule("F13", "F14", "remap", ["chrome.exe"])))
      plugin := TestSwapPlugin(app)
      plugin.process := "chrome.exe"
      plugin.OnPluginsReady()
      ; A missed release: the physical key is up but no up hotkey ran.
      plugin.Press("*XButton1")
      plugin._watchHeld()
      Yunit.Assert(InStr(plugin.SentText(), "{XButton2 up}") && !plugin._held.Count, "the watch releases a key whose physical key is up")
      ; A per-program rule that leaves its program.
      plugin.sent := []
      plugin.down[SwapRules.KeyId("F13")] := true
      Yunit.Assert(plugin.Press("*" SwapRules.KeyId("F13")), "the F13 rule works in chrome.exe")
      plugin.process := "explorer.exe"
      plugin._watchHeld()
      Yunit.Assert(InStr(plugin.SentText(), " up}") && !plugin._held.Count, "the watch releases the key when another program becomes active")
      Yunit.Assert(!plugin.Press("*" SwapRules.KeyId("F13")), "and the rule does not work outside chrome.exe")
      ; Suspend.
      plugin.process := "chrome.exe", plugin.sent := []
      plugin.down["XButton1"] := true
      plugin.Press("*XButton1")
      plugin.BeforeAppSuspend()
      Yunit.Assert(plugin.SentText() = "{Blind}{XButton2 down} {Blind}{XButton2 up}", "suspend releases held keys")
      ; A rule change.
      plugin.sent := []
      plugin.Press("*XButton1")
      plugin.SaveRulesJson(jsongo.Stringify(Map("rules", [Rule("XButton1", "XButton2", "swap", 0, false)])))
      Yunit.Assert(plugin.SentText() = "{Blind}{XButton2 down} {Blind}{XButton2 up}" && !plugin.hotkeys.Length, "saving rules releases held keys first; a rule that is off has no hotkeys")
      Yunit.Assert(app.rebinds = 1 && app.Config.saved = 1, "saving rebinds the app hotkeys once")
   }

   T11_InvalidRulesAreNotSaved() {
      app := FakeSwapApp(RulesJson(Rule("XButton1", "XButton2")))
      plugin := TestSwapPlugin(app)
      plugin.OnPluginsReady()
      before := app.Config["SwapButtonsHandler"]["Rules"]
      reply := jsongo.Parse(plugin.SaveRulesJson(jsongo.Stringify(Map("rules", [Rule("XButton1", "XButton2"), Rule("XButton2", "F13", "remap")]))))
      Yunit.Assert(!reply["ok"] && InStr(reply["error"], "Nothing was saved"), "a conflict is not saved")
      Yunit.Assert(HasText(reply["rules"][2]["errors"], "already changed by rule 1"), "the reply marks the rule with the problem")
      Yunit.Assert(app.Config["SwapButtonsHandler"]["Rules"] = before && app.Config.saved = 0 && app.rebinds = 0, "the saved rules and hotkeys stay as they were")
      Yunit.Assert(plugin.hotkeys.Length = 4, "the old rules keep working")
   }

   T12_PauseTurnsEverythingOff() {
      app := FakeSwapApp(RulesJson(Rule("XButton1", "XButton2")))
      plugin := TestSwapPlugin(app)
      plugin.OnPluginsReady()
      plugin.down["XButton1"] := true
      plugin.Press("*XButton1")
      plugin.ToggleSwapRules()
      Yunit.Assert(!plugin.hotkeys.Length && !plugin._held.Count && !plugin.IsKeyLayoutActive() && plugin.NativeVariants("XButton2") = 0, "pause releases keys, removes rule hotkeys and moves hotkeys back")
      plugin.ToggleSwapRules()
      Yunit.Assert(plugin.hotkeys.Length = 4 && plugin.IsKeyLayoutActive() && app.rebinds = 2, "on again restores the rules and rebinds hotkeys")
   }

   T13_AnAppWildcardHotkeyTakesThePhysicalKey() {
      app := FakeSwapApp(RulesJson(Rule("XButton1", "XButton2")))
      plugin := TestSwapPlugin(app)
      plugin.OnPluginsReady()
      Yunit.Assert(plugin.Press("*XButton1"), "the rule hotkey works while no app hotkey claims *XButton1")
      plugin.ReleaseAll()
      variants := plugin.NativeVariants("*XButton2")
      Yunit.Assert(!plugin.Press("*XButton1"), "an app hotkey *XButton2 moved to *XButton1 takes the key, so both do not fire")
      plugin.ReleaseVariants(variants)
      Yunit.Assert(plugin.Press("*XButton1"), "after the app hotkey is turned off the rule works again")
      plugin.ReleaseAll()
   }

   T14_PassThroughHotkeysPressTheLogicalKey() {
      app := FakeSwapApp(RulesJson(Rule("XButton1", "XButton2")))
      plugin := TestSwapPlugin(app)
      plugin.OnPluginsReady()
      variants := plugin.NativeVariants("~XButton2")
      plugin.down["XButton1"] := true
      plugin.OnTranslatedHotkey(variants[1])
      Yunit.Assert(plugin.SentText() = "{Blind}{XButton2 down}" && plugin._held.Has("XButton1"), "a pass-through hotkey sends the logical button, not the physical one")
      upVariants := plugin.NativeVariants("XButton2 up")
      plugin.OnTranslatedHotkey(upVariants[1])
      Yunit.Assert(plugin.SentText() = "{Blind}{XButton2 down} {Blind}{XButton2 up}" && !plugin._held.Count, "an up hotkey of the app releases it")
   }

   T15_WheelsHaveNoRelease() {
      app := FakeSwapApp(RulesJson(Rule("XButton1", "WheelDown", "remap"), Rule("WheelUp", "F13", "remap")))
      plugin := TestSwapPlugin(app)
      plugin.OnPluginsReady()
      plugin.Press("*XButton1")
      plugin.Press("*WheelUp")
      Yunit.Assert(plugin.SentText() = "{Blind}{WheelDown} {Blind}{" SwapRules.KeyId("F13") "}" && !plugin._held.Count, "wheel steps send whole presses and hold nothing: " plugin.SentText())
   }
}
