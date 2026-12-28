/**
 * HotkeyRecorder - Low-level keyboard hook recorder for capturing hotkeys
 * 
 * Ports v1 Hotkey library logic (from tmp/Hotkey-master/Hotkey.ahk) to AHK v2
 * Captures keyboard, mouse, and joystick input at the system level
 * 
 * Usage:
 *   recorder := HotkeyRecorder()
 *   recorder.OnKeyRecorded := (raw, display, isFinal) => MsgBox(display)  ; isFinal: the combination is complete
 *   recorder.StartRecording({keyboard: true, mouse: true, lrModifiers: true})
 *   ; ... wait for keys ...
 *   recorder.StopRecording()
 */

class HotkeyRecorder {
    
    ; ============================================================================
    ; STATIC LOOKUPS
    ; ============================================================================
    
    static MODIFIER_VK_MAP := Map(
        "vkA4", "LAlt",      "vkA5", "RAlt",
        "vkA2", "LCtrl",     "vkA3", "RCtrl",
        "vkA0", "LShift",    "vkA1", "RShift",
        "vk5B", "LWin",      "vk5C", "RWin"
    )
    
    static SYMBOL_VK_MAP := Map(
        "vkBB", "=",     "vkBC", ",",     "vkBD", "-",     "vkBE", ".",     "vkBF", "/",
        "vkC0", "``",    "vkBA", ";",     "vkDB", "[",     "vkDC", "\",     "vkDD", "]",
        "vkDE", "'"
    )
    
    static PREFIX_MAP := Map(
        "LAlt", "<!",      "RAlt", ">!",
        "LCtrl", "<^",     "RCtrl", ">^",
        "LShift", "<+",    "RShift", ">+",
        "LWin", "<#",      "RWin", ">#"
    )

    static SPECIAL_KEY_DISPLAY_MAP := Map(
        "LButton", "Mouse Left",
        "RButton", "Mouse Right",
        "MButton", "Mouse Middle",
        "WheelUp", "Mouse Wheel Up",
        "WheelDown", "Mouse Wheel Down",
        "WheelLeft", "Mouse Wheel Left",
        "WheelRight", "Mouse Wheel Right",
        "XButton1", "Mouse Button 4",
        "XButton2", "Mouse Button 5"
    )
    
    static WH_KEYBOARD_LL := 13
    static WH_MOUSE_LL := 14
    static WM_KEYDOWN := 0x100
    static WM_KEYUP := 0x101
    static WM_SYSKEYDOWN := 0x104
    static WM_SYSKEYUP := 0x105
    static WM_LBUTTONDOWN := 0x201
    static WM_LBUTTONUP := 0x202
    static WM_RBUTTONDOWN := 0x204
    static WM_RBUTTONUP := 0x205
    static WM_MBUTTONDOWN := 0x207
    static WM_MBUTTONUP := 0x208
    static WM_MOUSEWHEEL := 0x20A
    static WM_XBUTTONDOWN := 0x20B
    static WM_XBUTTONUP := 0x20C
    static WM_MOUSEHWHEEL := 0x20E
    
    static KBDLLHOOKSTRUCT_SIZE := 16
    static MSLLHOOKSTRUCT_SIZE := 20
    
    ; ============================================================================
    ; INSTANCE VARIABLES
    ; ============================================================================
    
    IsRecording := false
    OnKeyRecorded := unset  ; Callback: func(rawHotkey, displayString, isFinal)
    
    __New() {
        this.hookHandle := 0
        this.mouseHookHandle := 0
        this.joyPollFn := this._PollJoystick.Bind(this)
        this.lastJoyKey := ""
        
        ; State machine for modifier tracking
        this.modifierState := Map()
        this.currentRaw := ""
        this.currentDisplay := ""
        this.lastKeyName := ""
        ; The modifiers at the last modifier press, for a result of modifiers alone.
        this.heldModifiers := ""
        this.isFinal := false

        ; Options
        this.options := Map(
            "keyboard", true,
            "mouse", true,
            "joystick", true,
            "lrModifiers", false,
            "wildcard", false,
            "passthrough", false,
            "markOnly", false
        )
        
        ; Callback storage (to keep alive)
        this.keyboardCallback := CallbackCreate(this._LowLevelKeyboardProc.Bind(this), "F", 3)
        this.mouseCallback := CallbackCreate(this._LowLevelMouseProc.Bind(this), "F", 3)
    }
    
    ; ============================================================================
    ; PUBLIC API
    ; ============================================================================
    
    StartRecording(optionsParam := unset) {
        if (this.IsRecording) {
            return false
        }
        
        ; Merge options
        if (optionsParam is Map) {
            for key, value in optionsParam {
                if (this.options.Has(key)) {
                    this.options.Set(key, value)
                }
            }
        }
        
        this.IsRecording := true
        this.currentRaw := ""
        this.currentDisplay := ""
        this.lastKeyName := ""
        this.lastJoyKey := ""
        this.modifierState := Map()
        this.heldModifiers := ""
        this.isFinal := false

        ; Install keyboard hook
        if (this.options.Get("keyboard")) {
            hModule := DllCall("GetModuleHandle", "Ptr", 0, "Ptr")
            this.hookHandle := DllCall("SetWindowsHookExW", 
                "Int", HotkeyRecorder.WH_KEYBOARD_LL,
                "Ptr", this.keyboardCallback,
                "Ptr", hModule,
                "UInt", 0,
                "Ptr", 0
            )
            if (!this.hookHandle) {
                this.IsRecording := false
                return false
            }
        }
        
        ; Install mouse hook if enabled
        if (this.options.Get("mouse")) {
            hModule := DllCall("GetModuleHandle", "Ptr", 0, "Ptr")
            this.mouseHookHandle := DllCall("SetWindowsHookExW", 
                "Int", HotkeyRecorder.WH_MOUSE_LL,
                "Ptr", this.mouseCallback,
                "Ptr", hModule,
                "UInt", 0,
                "Ptr", 0
            )
            if (!this.mouseHookHandle && !this.hookHandle) {
                this.IsRecording := false
                return false
            }
        }

        if (this.options.Get("joystick"))
            SetTimer(this.joyPollFn, 30)
        else
            SetTimer(this.joyPollFn, 0)
        
        return true
    }
    
    StopRecording() {
        if (!this.IsRecording) {
            return false
        }
        
        ; Uninstall hooks
        if (this.hookHandle) {
            DllCall("UnhookWindowsHookEx", "Ptr", this.hookHandle)
            this.hookHandle := 0
        }
        if (this.mouseHookHandle) {
            DllCall("UnhookWindowsHookEx", "Ptr", this.mouseHookHandle)
            this.mouseHookHandle := 0
        }

        SetTimer(this.joyPollFn, 0)
        this.lastJoyKey := ""
        
        this.IsRecording := false
        
        return true
    }
    
    GetResult() {
        return Map(
            "raw", this.currentRaw,
            "display", this.currentDisplay
        )
    }
    
    ; ============================================================================
    ; HOOK CALLBACKS (called by Windows)
    ; ============================================================================
    
    _LowLevelKeyboardProc(nCode, wParam, lParam) {
        if (!this.IsRecording || !this.options.Get("keyboard")) {
            return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
        }
        
        if (nCode >= 0) {
            ; Extract VK and SC from KBDLLHOOKSTRUCT
            vkCode := Format("vk{:X}", NumGet(lParam, 0, "UInt"))
            ; LLKHF_EXTENDED (bit 0 of flags) tells Enter from NumpadEnter and Insert from NumpadIns.
            scanCode := Format("sc{:03X}", NumGet(lParam, 4, "UInt") | ((NumGet(lParam, 8, "UInt") & 1) ? 0x100 : 0))
            
            ; Process key immediately (synchronously)
            isKeyDown := (wParam = HotkeyRecorder.WM_KEYDOWN || wParam = HotkeyRecorder.WM_SYSKEYDOWN)
            this._ProcessKeyboardEvent({
                vk: vkCode,
                sc: scanCode,
                isDown: isKeyDown
            })

            ; Let the event continue through the hook chain.
            return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
        }
        
        return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
    }
    
    _LowLevelMouseProc(nCode, wParam, lParam) {
        if (!this.IsRecording || !this.options.Get("mouse")) {
            return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
        }
        
        if (nCode >= 0) {
            ; Process mouse event immediately (synchronously)
            isMouseDown := (wParam = HotkeyRecorder.WM_LBUTTONDOWN 
                         || wParam = HotkeyRecorder.WM_RBUTTONDOWN 
                         || wParam = HotkeyRecorder.WM_MBUTTONDOWN)
            
            mouseButton := ""
            if (wParam = HotkeyRecorder.WM_LBUTTONDOWN || wParam = HotkeyRecorder.WM_LBUTTONUP) {
                mouseButton := "LButton"
            } else if (wParam = HotkeyRecorder.WM_RBUTTONDOWN || wParam = HotkeyRecorder.WM_RBUTTONUP) {
                mouseButton := "RButton"
            } else if (wParam = HotkeyRecorder.WM_MBUTTONDOWN || wParam = HotkeyRecorder.WM_MBUTTONUP) {
                mouseButton := "MButton"
            } else if (wParam = HotkeyRecorder.WM_MOUSEWHEEL) {
                mouseData := NumGet(lParam, 8, "UInt")
                delta := (mouseData >> 16) & 0xFFFF
                if (delta >= 0x8000)
                    delta -= 0x10000
                mouseButton := (delta > 0) ? "WheelUp" : "WheelDown"
                isMouseDown := true
            } else if (wParam = HotkeyRecorder.WM_MOUSEHWHEEL) {
                mouseData := NumGet(lParam, 8, "UInt")
                delta := (mouseData >> 16) & 0xFFFF
                if (delta >= 0x8000)
                    delta -= 0x10000
                mouseButton := (delta > 0) ? "WheelRight" : "WheelLeft"
                isMouseDown := true
            } else if (wParam = HotkeyRecorder.WM_XBUTTONDOWN || wParam = HotkeyRecorder.WM_XBUTTONUP) {
                ; The high word of mouseData is 1 for XButton1 and 2 for XButton2.
                xButton := (NumGet(lParam, 8, "UInt") >> 16) & 0xFFFF
                mouseButton := xButton = 1 ? "XButton1" : xButton = 2 ? "XButton2" : ""
                isMouseDown := wParam = HotkeyRecorder.WM_XBUTTONDOWN
            }
            
            if (mouseButton) {
                this._ProcessMouseEvent({
                    button: mouseButton,
                    isDown: isMouseDown
                })
            }

            ; Let the event continue through the hook chain.
            return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
        }
        
        return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
    }
    
    ; ============================================================================
    ; EVENT PROCESSING (synchronous - called directly from hook)
    ; ============================================================================
    
    ; Each report has a "final" flag. A modifier press or release is not final: it only shows the keys that are held now (the text can be empty).
    ; The first key that is not a modifier is final. With markOnly, the release of the last modifier is final and gives all modifiers that were held together.
    _ProcessKeyboardEvent(event) {
        vk := event.vk
        sc := event.sc
        isDown := event.isDown

        if (HotkeyRecorder.MODIFIER_VK_MAP.Has(vk)) {
            modName := HotkeyRecorder.MODIFIER_VK_MAP.Get(vk)
            if (isDown) {
                ; A held key repeats its press: nothing changes.
                if (this.modifierState.Has(modName))
                    return
                this.modifierState.Set(modName, true)
                this.heldModifiers := this._BuildPrefix()
                this._Report(this.heldModifiers, false)
                return
            }
            if (!this.modifierState.Has(modName))
                return
            this.modifierState.Delete(modName)
            prefix := this._BuildPrefix()
            if (prefix = "" && this.options.Get("markOnly") && this.lastKeyName = "" && this.heldModifiers != "") {
                this._Report(this.heldModifiers, true)
                return
            }
            this._Report(prefix, false)
            return
        }
        if (!isDown)
            return
        keyName := this._VkToKeyName(vk, sc)
        if (!keyName)
            return
        this.lastKeyName := keyName
        this._Report(this._BuildPrefix() . keyName, true)
    }

    ; The left and right mouse buttons are never recorded: they click the buttons of the window, for example Cancel. The mini keyboard chooses them.
    _ProcessMouseEvent(event) {
        if (!event.isDown || event.button = "LButton" || event.button = "RButton")
            return
        this.lastKeyName := event.button
        this._Report(this._BuildPrefix() . event.button, true)
    }

    _Report(rawHotkey, isFinal) {
        this.currentRaw := rawHotkey
        this.currentDisplay := this._ToDisplayString(rawHotkey)
        this.isFinal := isFinal
        this._InvokeCallback()
    }

    _PollJoystick() {
        if (!this.IsRecording || !this.options.Get("joystick"))
            return

        foundKey := ""
        loop 4 {
            device := A_Index

            ; Buttons first (most reliable for hotkeys).
            loop 32 {
                keyName := device "Joy" A_Index
                if (GetKeyState(keyName, "P")) {
                    foundKey := keyName
                    break 2
                }
            }

            ; POV hat / D-pad.
            povKey := device "JoyPOV"
            povValue := GetKeyState(povKey)
            if (povValue != "" && povValue != -1) {
                foundKey := povKey
                break
            }

            ; Axes near extremes.
            for (_, axis in ["X", "Y", "Z", "R", "U", "V"]) {
                axisKey := device "Joy" axis
                axisValue := GetKeyState(axisKey)
                if (axisValue = "")
                    continue
                if (axisValue <= 15 || axisValue >= 85) {
                    foundKey := axisKey
                    break 2
                }
            }
        }

        if (!foundKey) {
            this.lastJoyKey := ""
            return
        }

        if (foundKey = this.lastJoyKey)
            return

        this.lastJoyKey := foundKey
        this.lastKeyName := foundKey
        this._Report(this._BuildPrefix() . foundKey, true)
    }
    
    ; ============================================================================
    ; HELPER METHODS
    ; ============================================================================
    
    _VkToKeyName(vk, sc) {
        ; Check for symbol keys (layout-independent via scan code behavior)
        if (HotkeyRecorder.SYMBOL_VK_MAP.Has(vk)) {
            return HotkeyRecorder.SYMBOL_VK_MAP.Get(vk)
        }
        ; Letters and digits by the key, not by the layout: GetKeyName gives "у" for the E key in the Russian layout.
        ; "E" works in every layout, because AHK takes vk41-vk5A for a letter that the layout does not have.
        vkNumber := Integer("0x" SubStr(vk, 3))
        if ((vkNumber >= 0x30 && vkNumber <= 0x39) || (vkNumber >= 0x41 && vkNumber <= 0x5A))
            return Chr(vkNumber)
        
        ; Use GetKeyName for standard keys (handles A-Z, function keys, navigation, etc.)
        ; Enter and the navigation keys share a VK with the NumPad keys: the scan code with the extended bit names the right one (NumpadEnter, NumpadIns, NumpadEnd...).
        keyName := RegExMatch(vk, "i)^vk(0D|0C|2[1-8]|2D|2E)$") && sc != "sc000" ? GetKeyName(vk . sc) : GetKeyName(vk)
        
        if (!keyName) {
            ; Fallback: try scan code format
            return sc
        }
        
        ; Uppercase single-letter keys
        if (StrLen(keyName) = 1) {
            return Format("{:U}", keyName)
        }
        
        return keyName
    }
    
    _BuildPrefix() {
        prefix := ""
        
        ; Build prefix from currently pressed modifiers
        ; Use left/right distinction if enabled
        if (this.options.Get("lrModifiers")) {
            if (this.modifierState.Has("LCtrl"))
                prefix .= "<^"
            if (this.modifierState.Has("RCtrl"))
                prefix .= ">^"
            if (this.modifierState.Has("LAlt"))
                prefix .= "<!"
            if (this.modifierState.Has("RAlt"))
                prefix .= ">!"
            if (this.modifierState.Has("LShift"))
                prefix .= "<+"
            if (this.modifierState.Has("RShift"))
                prefix .= ">+"
            if (this.modifierState.Has("LWin"))
                prefix .= "<#"
            if (this.modifierState.Has("RWin"))
                prefix .= ">#"
        } else {
            ; Collapse L/R modifiers to generic notation
            if (this.modifierState.Has("LCtrl") || this.modifierState.Has("RCtrl"))
                prefix .= "^"
            if (this.modifierState.Has("LAlt") || this.modifierState.Has("RAlt"))
                prefix .= "!"
            if (this.modifierState.Has("LShift") || this.modifierState.Has("RShift"))
                prefix .= "+"
            if (this.modifierState.Has("LWin") || this.modifierState.Has("RWin"))
                prefix .= "#"
        }
        
        return prefix
    }
    
    _ToDisplayString(rawHotkey) {
        if (!rawHotkey) {
            return ""
        }
        
        result := ""
        i := 1
        len := StrLen(rawHotkey)
        
        ; Parse prefixes
        while (i <= len) {
            oneChar := SubStr(rawHotkey, i, 1)
            
            if (oneChar = "<" && i < len) {
                nextChar := SubStr(rawHotkey, i + 1, 1)
                if (nextChar = "^") {
                    result .= "LCtrl + "
                    i += 2
                } else if (nextChar = "!") {
                    result .= "LAlt + "
                    i += 2
                } else if (nextChar = "+") {
                    result .= "LShift + "
                    i += 2
                } else if (nextChar = "#") {
                    result .= "LWin + "
                    i += 2
                } else {
                    i += 1
                }
            } else if (oneChar = ">" && i < len) {
                nextChar := SubStr(rawHotkey, i + 1, 1)
                if (nextChar = "^") {
                    result .= "RCtrl + "
                    i += 2
                } else if (nextChar = "!") {
                    result .= "RAlt + "
                    i += 2
                } else if (nextChar = "+") {
                    result .= "RShift + "
                    i += 2
                } else if (nextChar = "#") {
                    result .= "RWin + "
                    i += 2
                } else {
                    i += 1
                }
            } else if (oneChar = "^") {
                result .= "Ctrl + "
                i += 1
            } else if (oneChar = "!") {
                result .= "Alt + "
                i += 1
            } else if (oneChar = "+") {
                result .= "Shift + "
                i += 1
            } else if (oneChar = "#") {
                result .= "Win + "
                i += 1
            } else if (oneChar = "*") {
                result .= "(Wildcard) "
                i += 1
            } else if (oneChar = "~") {
                result .= "(Passthrough) "
                i += 1
            } else {
                break
            }
        }
        
        ; Get remaining key name
        keyPart := SubStr(rawHotkey, i)
        if (keyPart) {
            if (HotkeyRecorder.SPECIAL_KEY_DISPLAY_MAP.Has(keyPart)) {
                keyPart := HotkeyRecorder.SPECIAL_KEY_DISPLAY_MAP.Get(keyPart)
            } else if (RegExMatch(keyPart, "i)^(\d+)Joy(\d+)$", &joyButtonMatch)) {
                keyPart := "Gamepad " joyButtonMatch[1] " Button " joyButtonMatch[2]
            } else if (RegExMatch(keyPart, "i)^(\d+)JoyPOV$", &joyPovMatch)) {
                keyPart := "Gamepad " joyPovMatch[1] " D-Pad"
            } else if (RegExMatch(keyPart, "i)^(\d+)Joy([XYZRUV])$", &joyAxisMatch)) {
                keyPart := "Gamepad " joyAxisMatch[1] " Axis " joyAxisMatch[2]
            } else if (RegExMatch(keyPart, "i)^Joy(\d+)$", &joyLegacyButtonMatch)) {
                keyPart := "Gamepad Button " joyLegacyButtonMatch[1]
            }

            ; Clean up vkXX/scXX format
            if (SubStr(keyPart, 1, 2) = "vk") {
                vkCode := SubStr(keyPart, 1, 4)
                if (HotkeyRecorder.SYMBOL_VK_MAP.Has(vkCode)) {
                    keyPart := HotkeyRecorder.SYMBOL_VK_MAP.Get(vkCode)
                } else {
                    keyName := GetKeyName(vkCode)
                    keyPart := keyName ? keyName : keyPart
                }
            }
            
            ; Remove trailing " + " if no key part
            if (!keyPart || keyPart = "") {
                result := RegExReplace(result, " \+ $", "")
            } else {
                result .= keyPart
            }
        } else {
            result := RegExReplace(result, " \+ $", "")
        }
        
        return result
    }
    
    _InvokeCallback() {
        try
            callback := this.OnKeyRecorded
        catch
            return

        if (!callback is Func)
            return

        try {
            if (callback.IsVariadic || callback.MaxParams >= 3)
                callback.Call(this.currentRaw, this.currentDisplay, this.isFinal)
            else if (callback.MaxParams = 2)
                callback.Call(this.currentRaw, this.currentDisplay)
            else if (callback.MaxParams = 1)
                callback.Call(this.currentRaw)
            else
                callback.Call()
        }
    }
}
