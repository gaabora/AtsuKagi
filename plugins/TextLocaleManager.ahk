class TextLocaleManager extends AKPlugin { ; TODO: needs review, maybe some fixes
  KEY_MAPPING_DICT := Map()
  USER_KEYBOARD_LAYOUTS := []
  SUPPORTED_USER_LAYOUTS := Map()
  SUPPORTED_LAYOUT_PAIRS := []
  TEXT_LAYOUT_ALIASES := Map("EN", "EN", "ENG", "EN", "RU", "RU", "RUS", "RU")
  SUPPORTED_TEXT_LAYOUT_KLIDS := Map("EN", Map("00000409", true), "RU", Map("00000419", true))
  IMPLICIT_LINE_COPY_PROCESSES := Map("Code.exe", true, "Code - Insiders.exe", true, "VSCodium.exe", true, "Cursor.exe", true) ; TODO: make configurable by using some named blocklist with simple understandable description

  HOTKEY_CTRL_C := '^{vk43}'
  HOTKEY_CTRL_X := '^{vk58}'
  HOTKEY_CTRL_V := '^{vk56}'
  HOTKEY_SHIFT_LEFT := '+{Left}'
  HOTKEY_Shift_RIGHT := '+{Right}'
  HOTKEY_CTRL_SHIFT_LEFT := '^+{Left}'
  HOTKEY_CTRL_SHIFT_RIGHT := '^+{Right}'

  static TIP_MS := 1000
  ; After a pause this long the next letter shows the tip again.
  static TYPING_PAUSE_MS := 5000
  ; A to Z and the sign keys, which are letters too in many layouts, for example Russian.
  static LETTER_KEYS := [[0x41, 0x5A], [0xBA, 0xC0], [0xDB, 0xDF], [0xE2, 0xE2]]

  ; The layout of a window without a rule (0: it keeps its layout), and the window patterns of the rules. Each pattern has the property layoutData.
  _defaultLayout := 0
  _layoutPatterns := []
  _foregroundHook := 0
  _typingHook := 0
  ; The time of the last letter in this window. 0: the next letter is the first one.
  _typedAt := 0
  _hadCapsLock := false
  _typingTip := {idx: 0, shownAt: 0}

  ; ── Descriptor API (Phase 1+) ─────────────────────────────────────────────────
  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "TextLocaleManager",
        "title", "Text Locale Manager",
        "description", "Manage multiple keyboard layouts: detect current layout, switch layouts, fix mistyped text between layouts",
        "category", "Input Management"
      ),
      "page", Map(
        "description", "Configure keyboard layout switching and text conversion",
        "icon", "icons10-translation"
      ),
      "config", [
        Map("key", "DefaultLayout", "label", "Default layout", "description", "A window without a rule gets this layout each time it becomes active", "type", "string", "control", "select", "choice", "list", "options", this._defaultLayoutChoices(), "default", "", "section", "Automatic layout"),
        Map("key", "LayoutRules", "label", "Layouts for programs", "description", "A window of the list gets its own layout each time it becomes active. You can still switch by hand", "type", "string", "control", "layout-rules", "options", this._keyboardLayoutChoices(), "default", "[]", "section", "Automatic layout"),
        Map("key", "ShowTypingTip", "label", "Show the layout when typing starts", "description", "A short tip with the layout and Caps Lock at the first letter in a window, after a pause of 5 seconds and after a change of Caps Lock", "type", "boolean", "control", "switch", "default", true, "section", "Typing")
      ],
      "actions", [
        Map(
          "action", "ShowCurrentKeyboardLayout",
          "label", "Show current keyboard layout",
          "description", "Display the name of the currently active keyboard layout",
          "params", [],
          "category", "Layout Management"
        ),
        Map(
          "action", "ShowUsersKeyboardLayouts",
          "label", "Show user's keyboard layouts",
          "description", "Display all keyboard layouts installed for the current user",
          "params", [],
          "category", "Layout Management"
        ),
        Map(
          "action", "GetCurrentKeyboardLayoutName",
          "label", "Get current keyboard layout name",
          "description", "Return the name of the currently active keyboard layout",
          "params", [],
          "category", "Layout Management"
        ),
        Map(
          "action", "SwitchKeyboardLayout",
          "label", "Switch keyboard layout",
          "description", "Switch to a specified keyboard layout by name or ID",
          "params", [Map("name", "layoutNameOrId", "label", "Layout", "description", "Name or ID of a keyboard layout. Empty is the next one", "type", "layout", "default", "", "defaultLabel", "Next layout", "choices", this._keyboardLayoutChoices())],
          "category", "Layout Management"
        ),
        Map(
          "action", "SwapTextLayout",
          "label", "Swap text layout",
          "description", "Convert text from one keyboard layout to another (e.g., EN to RU)",
          "params", [Map("name", "incorrectText", "label", "Text", "type", "string"), Map("name", "layoutA", "label", "First layout", "description", "For example EN", "type", "layout", "choices", this._textLayoutChoices()), Map("name", "layoutB", "label", "Second layout", "description", "For example RU", "type", "layout", "choices", this._textLayoutChoices())],
          "category", "Text Conversion"
        ),
        Map(
          "action", "SwitchSelectedTextLayout",
          "label", "Switch selected text layout",
          "description", "Fix mistyped selected text by converting between two keyboard layouts",
          "params", [Map("name", "layoutA", "label", "First layout", "description", "For example EN. Choose both layouts or none", "type", "layout", "default", "", "defaultLabel", "Automatic", "choices", this._textLayoutChoices()), Map("name", "layoutB", "label", "Second layout", "description", "For example RU. Choose both layouts or none", "type", "layout", "default", "", "defaultLabel", "Automatic", "choices", this._textLayoutChoices())],
          "category", "Text Conversion"
        ),
        Map(
          "action", "SwitchSelectedTextCase",
          "label", "Switch selected text case",
          "description", "Change case of selected text (uppercase, lowercase, title case, etc.)",
          "params", [],
          "category", "Text Conversion"
        )
      ],
      "hooks", []
    )
  }

  _processPluginConfig() {
    ; Apply descriptor defaults, then any additional processing if needed
    this.__ApplyDefaultConfig()
  }

  _init() {

    this.KEY_MAPPING_DICT['EN-RU'] := Map()
    
    ; Groups prioritize layout detection by certainty:
    ; - The first group contains unique symbols highly indicative of the layout (e.g., '~', '#', 'Q', 'W' for EN).
    ; - The next groups include symbols that help distinguish layouts but with decreasing certainty (e.g., 'Ж', 'Э' for RU).
    ; - Groups are ordered from most to least reliable, allowing fast, accurate layout detection with minimal comparisons.
    this.KEY_MAPPING_DICT['EN-RU']['EN'] := ["~#QWERTYUIOP{}ASDFGHJKLZXCVBNM<>``qwertyuiop[]asdfghjkl'zxcvbnm", ':";,.', '@$^&|', '?/']
    this.KEY_MAPPING_DICT['EN-RU']['RU'] := ["Ё№ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЯЧСМИТЬБЮёйцукенгшщзхъфывапролдэячсмить",  'ЖЭжбю', '";:?/', ',.']

    this.WHITESPACE_SYMBOLS := " `t`n"

    this.USER_KEYBOARD_LAYOUTS := this._getUsersKeyboardLayouts()
    this._refreshSupportedLayoutPairs()
  }

  OnPluginsReady() {
    this._readLayoutRules()
    this._watchTyping()
    this._foregroundCallback := CallbackCreate(ObjBindMethod(this, "_onForegroundEvent"), , 7)
    ; Only the change of the active window, without the windows of Haribol (WINEVENT_SKIPOWNPROCESS).
    this._foregroundHook := DllCall("SetWinEventHook", "UInt", 3, "UInt", 3, "Ptr", 0, "Ptr", this._foregroundCallback, "UInt", 0, "UInt", 0, "UInt", 2, "Ptr")
    OnExit(ObjBindMethod(this, "_stopAutoLayout"))
  }

  OnConfigChanged(key, value) {
    if (key = "ShowTypingTip")
      this._watchTyping()
    else
      this._readLayoutRules()
  }

  _stopAutoLayout(*) {
    if (this._foregroundHook)
      DllCall("UnhookWinEvent", "Ptr", this._foregroundHook)
    this._foregroundHook := 0
    if (this._typingHook)
      this._typingHook.Stop()
    this._typingHook := 0
  }

  ; The layout of the active window. native/core/src/auto_layout.rs has the same rules.
  ; LayoutRules is a JSON list, for example [{"window":"exe:Telegram.exe","layout":"RUS"}]. A wrong rule is skipped and the others work.
  _readLayoutRules() {
    this._defaultLayout := Trim("" this.Config["DefaultLayout"]) = "" ? 0 : this._layoutOfRule(this.Config["DefaultLayout"])
    this._layoutPatterns := []
    rulesText := Trim("" this.Config["LayoutRules"])
    if (rulesText = "")
      return
    rules := 0
    try rules := jsongo.Parse(rulesText)
    if (!(rules is Array))
      return this._warnLayoutRule("the layout rules are not a JSON list")
    for rule in rules {
      patterns := rule is Map ? WindowPatterns.Parse([rule.Get("window", "")]) : []
      if (!patterns.Length) {
        this._warnLayoutRule("a layout rule has no window")
        continue
      }
      pattern := patterns[1]
      if (pattern.HasOwnProp("problem")) {
        this._warnLayoutRule(pattern.problem)
        continue
      }
      if (pattern.layoutData := this._layoutOfRule(rule.Get("layout", "")))
        this._layoutPatterns.Push(pattern)
    }
  }

  _layoutOfRule(layoutNameOrId) {
    layoutData := 0
    if (Trim("" layoutNameOrId) != "")
      try layoutData := this._resolveInstalledKeyboardLayout(layoutNameOrId)
    if (!layoutData)
      this._warnLayoutRule('the layout "' layoutNameOrId '" is not known or was not added for the current user')
    return layoutData
  }

  _warnLayoutRule(problem) {
    this.outputDebugLine(AKBase.LOG_WARNING, "Automatic layout: " problem, Map("source", "TextLocaleManager", "settingRef", Map("page", "plugin-TextLocaleManager")))
  }

  _onForegroundEvent(hookHandle, eventId, windowHwnd, *) {
    this._typedAt := 0
    if (windowHwnd)
      SetTimer(() => this._followWindow(windowHwnd), -1)
  }

  ; When the focus is already in another window, that window has its own event.
  _followWindow(windowHwnd) {
    if (A_IsSuspended || DllCall("GetForegroundWindow", "Ptr") != windowHwnd)
      return
    try this._applyWindowLayout(windowHwnd)
    catch Error as err
      this._warnLayoutRule(err.Message)
  }

  ; The window gets the layout of its rule each time it becomes active. The desktop, the taskbar, the start menu and the window switcher get none.
  _applyWindowLayout(windowHwnd, windows := WindowReader) {
    if ((!this._defaultLayout && !this._layoutPatterns.Length) || WindowLists.FitsBuiltIn(windowHwnd, "", windows))
      return
    pattern := WindowPatterns.Best(this._layoutPatterns, windowHwnd, windows)
    layoutData := pattern ? pattern.layoutData : this._defaultLayout
    if (layoutData && this._normalizeKeyboardLayoutHandle(this._getKeyboardLayoutCode()) != this._normalizeKeyboardLayoutHandle(layoutData.hkl))
      this._requestKeyboardLayout(layoutData.hkl, KeyboardInputFlags.INPUTLANGCHANGE_SYSCHARSET, this._getKeyboardLayoutTargetHwnd())
  }

  ; The tip when typing starts. The hook lets all keys pass, collects no text (L0) and ignores keys that Haribol sends (I1). It only tells that a letter key went down.
  _watchTyping() {
    if (this._typingHook)
      this._typingHook.Stop()
    this._typingHook := 0
    if (!this.Config["ShowTypingTip"])
      return
    letterKeys := ""
    for range in TextLocaleManager.LETTER_KEYS {
      loop range[2] - range[1] + 1
        letterKeys .= "{vk" Format("{:X}", range[1] + A_Index - 1) "}"
    }
    this._typingHook := InputHook("V L0 I1")
    this._typingHook.KeyOpt(letterKeys, "N")
    this._typingHook.OnKeyDown := (*) => this._onLetterKey()
    this._typingHook.Start()
  }

  ; A shortcut with Ctrl, Alt or Win is no typing.
  _onLetterKey() {
    if (!A_IsSuspended && !GetKeyState("Ctrl") && !GetKeyState("Alt") && !GetKeyState("LWin") && !GetKeyState("RWin"))
      this._onTyping(A_TickCount, GetKeyState("CapsLock", "T"))
  }

  ; The tip shows at the first letter in a window, after a pause and after a change of Caps Lock.
  _onTyping(now, hasCapsLock) {
    isStart := !this._typedAt || now - this._typedAt >= TextLocaleManager.TYPING_PAUSE_MS || hasCapsLock != this._hadCapsLock
    this._typedAt := now
    this._hadCapsLock := hasCapsLock
    if (isStart)
      this._showTypingTip(this.GetCurrentKeyboardLayoutName() (hasCapsLock ? " CAPS" : ""))
  }

  ; Under the text cursor, or near the pointer when the program does not tell where its text cursor is. A tip that still shows is replaced.
  _showTypingTip(text) {
    caret := this._caretPlace()
    idx := this._typingTip.idx && A_TickCount - this._typingTip.shownAt < TextLocaleManager.TIP_MS ? this._typingTip.idx : 0
    this._typingTip := {idx: this.ToolTip(text, caret ? caret.x : -1, caret ? caret.y + 4 : -1, TextLocaleManager.TIP_MS, idx), shownAt: A_TickCount}
  }

  ; The place under the text cursor on the screen, or 0.
  _caretPlace() {
    ; GUITHREADINFO: the window of the text cursor, and after it the rectangle of the text cursor in this window.
    caretOffset := 8 + 5 * A_PtrSize
    rectOffset := caretOffset + A_PtrSize
    info := Buffer(rectOffset + 16, 0)
    NumPut("UInt", info.Size, info)
    if (!DllCall("GetGUIThreadInfo", "UInt", 0, "Ptr", info) || !(caretHwnd := NumGet(info, caretOffset, "Ptr")))
      return 0
    if (NumGet(info, rectOffset + 12, "Int") - NumGet(info, rectOffset + 4, "Int") <= 1)
      return 0
    point := Buffer(8)
    NumPut("Int", NumGet(info, rectOffset, "Int"), "Int", NumGet(info, rectOffset + 12, "Int"), point)
    return DllCall("ClientToScreen", "Ptr", caretHwnd, "Ptr", point) ? {x: NumGet(point, 0, "Int"), y: NumGet(point, 4, "Int")} : 0
  }

  SwapTextLayout(incorrectText, layoutA, layoutB) { ;;;
    layoutA := this._resolveTextLayoutName(layoutA)
    layoutB := this._resolveTextLayoutName(layoutB)
    oldLayout := ''
    newLayout := this._detectLayout(incorrectText, layoutA, layoutB)
    newText := ''

    if (newLayout = '')
      return {newText: incorrectText, newLayout: ''}

    Loop Parse, incorrectText
    {
      currentSymbol := A_LoopField

      if (newLayout = layoutA) {
        oldLayout := layoutB
        convertedSymbol := this._convertSymbol(currentSymbol, oldLayout, newLayout)
        if (convertedSymbol = currentSymbol) {
          convertedSymbol := this._convertSymbol(currentSymbol, newLayout, oldLayout)
          if (convertedSymbol != currentSymbol) {
            newLayout := oldLayout
          }
        }
        newText .= convertedSymbol
      } else if (newLayout = layoutB) {
        oldLayout := layoutA
        convertedSymbol := this._convertSymbol(currentSymbol, oldLayout, newLayout)
        if (convertedSymbol = currentSymbol) {
          convertedSymbol := this._convertSymbol(currentSymbol, newLayout, oldLayout)
          if (convertedSymbol != currentSymbol) {
            newLayout := oldLayout
          }
        }
        newText .= convertedSymbol
      } else {
        newText .= currentSymbol
      }

    }

    return {newText: newText, newLayout: newLayout}
  }

  ShowCurrentKeyboardLayout() { ;;;
    MouseGetPos(&x, &y)
    offset := 12
    this.ToolTip(this.GetCurrentKeyboardLayoutName(), offset + x, offset + y)
  }

  ShowUsersKeyboardLayouts() { ;;;
    outputText := ''
    for (layoutData in this._getUsersKeyboardLayouts()) {
      textLayoutName := this._resolveInstalledTextLayoutName(layoutData)
      supportText := (textLayoutName != '') ? 'supported as ' . textLayoutName : 'unsupported'
      outputText .= layoutData.name . ' (' . layoutData.alias . ' ' . layoutData.value . ') - ' . supportText . '`n'
    }
    this.ShowInfo(outputText)
  }

  GetCurrentKeyboardLayoutName() { ;;;
    return INPUT_LOCALES.GetKeyboardLayoutName(this._getKeyboardLayoutCode())
  }

  SwitchKeyboardLayout(layoutNameOrId:='') { ;;;
    targetHwnd := this._getKeyboardLayoutTargetHwnd()
    isNextLayout := !IsNumber(layoutNameOrId) && Trim("" layoutNameOrId) = ""
    if (isNextLayout) {
      this._requestKeyboardLayout(0, KeyboardInputFlags.INPUTLANGCHANGE_FORWARD, targetHwnd)
    } else {
      layoutData := this._resolveInstalledKeyboardLayout(layoutNameOrId)
      if (!layoutData)
        throw TypeError('Keyboard layout ' . layoutNameOrId . ' is not valid or was not added for current user')
      this._requestKeyboardLayout(layoutData.hkl, KeyboardInputFlags.INPUTLANGCHANGE_SYSCHARSET, targetHwnd)
    }

    this.ShowCurrentKeyboardLayout()
  }

  SwitchSelectedTextLayout(params*) { ;;;
    layoutPair := this._getTextLayoutPair(params*)
    if (!layoutPair)
      return

    selectedText := this._getSelectedText()
    if (selectedText = '')
      return

    converted := this.SwapTextLayout(selectedText, layoutPair.layoutA, layoutPair.layoutB)
    if (converted.newLayout = '' || converted.newText = selectedText)
      return

    targetLayoutData := this._getPairLayoutData(layoutPair, converted.newLayout)
    if (!targetLayoutData || !targetLayoutData.hkl)
      return

    targetHwnd := this._getKeyboardLayoutTargetHwnd()
    this._putText(converted.newText)
    this._requestKeyboardLayout(targetLayoutData.hkl, KeyboardInputFlags.INPUTLANGCHANGE_SYSCHARSET, targetHwnd)
    this.ShowCurrentKeyboardLayout()
  }

  SwitchSelectedTextCase() { ;;;
    textCase := Menu()
    ; TODO: refactor to support translations
    textCase.Add("&UPPERCASE", ChangeCaseMenuHandler)
    textCase.Add("&lowercase", ChangeCaseMenuHandler)
    textCase.Add("&Title Case", ChangeCaseMenuHandler)
    textCase.Add("&Sentence case", ChangeCaseMenuHandler)
    textCase.Add()
    textCase.Add("&Windows linebreaks", ChangeCaseMenuHandler)
    textCase.Add("&Unix linebreaks", ChangeCaseMenuHandler)
    textCase.Add("Remove &duplicating spaces", ChangeCaseMenuHandler)
    textCase.Add("Remove traili&ng whitespace", ChangeCaseMenuHandler)
    textCase.Add("&Whitespace mess > single space", ChangeCaseMenuHandler)
    textCase.Add()
    textCase.Add("Re&verse", ChangeCaseMenuHandler)

    selectedText := this._getSelectedText()
    changedText := selectedText
    
    textCase.Show()

    ReplaceUsingMapping(replaceMap, text) {
      changedText := text
      for search, replace in replaceMap {
        Loop {
          changedText := StrReplace(changedText, search, replace, , &replacedCount)
          if (replacedCount = 0 || changedText = text)
            break
        }
      }
      return changedText
    }

    ChangeCaseMenuHandler(itemName, itemIdx, opts*) {
      ; TODO: refactor based on CHANGE_CASE (make port of node CHANGE-CASE)
      switch (itemName) {
        case "&UPPERCASE":
          changedText := StrUpper(selectedText)

        case "&lowercase":
          changedText := StrLower(changedText)

        case "&Title Case":
          changedText := StrTitle(changedText)

        case "&Sentence case":
          changedText := StrLower(changedText)
          Loop {
            changedText := RegExReplace(changedText, "((?:^|[.!?]\s+)[a-z])", "$u1", &replacedCount)
            if (replacedCount = 0)
              break 
          }

        case "&Windows linebreaks":
          changedText := RegExReplace(changedText, '\R', '`r`n', &replacedCount)

        case "&Unix linebreaks":
          changedText := RegExReplace(changedText, '\R', '`n', &replacedCount)

        case "Remove &duplicating spaces":
          Loop {
            changedText := StrReplace(changedText, '  ', ' ',, &replacedCount)
            if (replacedCount = 0)
              break 
          }

        case "Remove traili&ng whitespace":
          replaceMap := Map(' `r`n', '`r`n', ' `n', '`n', '`t`r`n', '`r`n', '`t`n', '`n')
          changedText := ReplaceUsingMapping(replaceMap, changedText)

        case "&Whitespace mess > single space":
          replaceMap := Map('`t', ' ', '  ', ' ')
          changedText := ReplaceUsingMapping(replaceMap, changedText)

        case "Re&verse":
          tempText := ''
          changedText := StrReplace(changedText, "`r`n", Chr(29))
          Loop Parse, changedText
            tempText := A_LoopField . tempText
          changedText := StrReplace(tempText, Chr(29), "`r`n")
  
        default:
          throw Error('Unregistered itemName: ' . itemName)
      }
      this._putText(changedText)
    }
  }

  ; Installed keyboard layouts for the settings page. The list is empty until the plugin has started.
  _keyboardLayoutChoices() {
    choices := []
    if (!HasProp(this, "USER_KEYBOARD_LAYOUTS"))
      return choices
    languageCounts := Map()
    for layoutData in this.USER_KEYBOARD_LAYOUTS
      languageCounts[layoutData.value & 0xFFFF] := languageCounts.Get(layoutData.value & 0xFFFF, 0) + 1
    for layoutData in this.USER_KEYBOARD_LAYOUTS {
      ; A short name such as ENG is enough when only one layout has this language.
      isNamed := INPUT_LOCALES.LAYOUTS.HasOwnProp(layoutData.name) && layoutData.value = INPUT_LOCALES.LAYOUTS.%layoutData.name% && languageCounts[layoutData.value & 0xFFFF] = 1
      layoutId := isNamed ? layoutData.name : layoutData.alias
      choices.Push(Map("value", layoutId, "label", this._languageName(layoutData.value & 0xFFFF) " (" layoutId ")"))
    }
    return choices
  }

  _defaultLayoutChoices() => [Map("value", "", "label", "Do not switch"), this._keyboardLayoutChoices()*]

  ; Layouts that text can be converted between, and that are installed.
  _textLayoutChoices() {
    choices := []
    if (!HasProp(this, "SUPPORTED_USER_LAYOUTS"))
      return choices
    for textLayoutName, layoutData in this.SUPPORTED_USER_LAYOUTS
      choices.Push(Map("value", textLayoutName, "label", this._languageName(layoutData.value & 0xFFFF) " (" textLayoutName ")"))
    return choices
  }

  _languageName(languageId) {
    static LOCALE_SENGLISHLANGUAGENAME := 0x1001
    nameBuffer := Buffer(256, 0)
    length := DllCall("Kernel32.dll\GetLocaleInfoW", "UInt", languageId, "UInt", LOCALE_SENGLISHLANGUAGENAME, "Ptr", nameBuffer, "Int", 128, "Int")
    return length ? StrGet(nameBuffer) : "Layout"
  }

  _getSelectedText() {
    ; Check named blocklist for windows where Ctrl+C should not be sent
    MouseGetPos(,, &hwnd)
    if (this.IsInBlocklist('NoCtrlCHotkey', hwnd)) {
      this.outputDebugLine(AKBase.LOG_NOTICE, '_getSelectedText: skipped Ctrl+C for blocklisted window')
      return ''
    }

    clipboardBackup := ClipboardAll()
    A_Clipboard := ''
    SendInput(this.HOTKEY_CTRL_C)
    selectedText := (ClipWait(1) && A_Clipboard != '')
      ? A_Clipboard
      : ''
    A_Clipboard := clipboardBackup
    if (selectedText != '' && this._isLikelyImplicitLineCopy(selectedText))
      return ''
    return selectedText
  }

  _isLikelyImplicitLineCopy(text, processName := '') {
    text := "" text
    if (!RegExMatch(text, "^[^\r\n]*\R$"))
      return false
    processName := Trim("" processName)
    if (processName = '') {
      try processName := WinGetProcessName("A")
      catch {
        processName := ''
      }
    }
    return processName != '' && this.IMPLICIT_LINE_COPY_PROCESSES.Has(processName)
  }

  _putText(text) {
    clipboardBackup := ClipboardAll() 
    Sleep(20)
    A_Clipboard := text
    Send(this.HOTKEY_CTRL_V)
    Sleep(100)
    A_Clipboard := clipboardBackup
  }

  _getHeyMapDict(layoutA, layoutB) {
    layoutA := this._resolveTextLayoutName(layoutA)
    layoutB := this._resolveTextLayoutName(layoutB)
    combA := layoutA . '-' . layoutB
    if (this.KEY_MAPPING_DICT.Has(combA))
      return this.KEY_MAPPING_DICT[combA]
    combB := layoutB . '-' . layoutA
    if (this.KEY_MAPPING_DICT.Has(combB))
      return this.KEY_MAPPING_DICT[combB]
    throw Error('No key mapping dictionaries found for layouts combinations ' . combA . ', ' . combB)
  }

  _detectLayout(text, layoutA, layoutB) {
    layoutA := this._resolveTextLayoutName(layoutA)
    layoutB := this._resolveTextLayoutName(layoutB)
    keyMapDict := this._getHeyMapDict(layoutA, layoutB)

    Loop Parse, text
    {
      currentSymbol := A_LoopField
      symbolLayout := this._getSymbolTextLayout(currentSymbol, keyMapDict, layoutA, layoutB)
      if (symbolLayout = layoutA)
        return layoutB
      if (symbolLayout = layoutB)
        return layoutA
    }
    return ''
  }

  _getSymbolTextLayout(symbol, keyMapDict, layoutA, layoutB) {
    isInLayoutA := this._isSymbolInTextLayout(symbol, keyMapDict[layoutA])
    isInLayoutB := this._isSymbolInTextLayout(symbol, keyMapDict[layoutB])
    if (isInLayoutA = isInLayoutB)
      return ''
    return isInLayoutA ? layoutA : layoutB
  }

  _isSymbolInTextLayout(symbol, layoutGroups) {
    for layoutGroup in layoutGroups {
      if (InStr(layoutGroup, symbol, true))
        return true
    }
    return false
  }

  _getTextLayoutPair(params*) {
    if (params.Length = 0)
      return this.SUPPORTED_LAYOUT_PAIRS.Length ? this.SUPPORTED_LAYOUT_PAIRS[1] : false
    if (params.Length != 2)
      throw ValueError('Both text layout names are required')
    layoutAParam := Trim("" params[1])
    layoutBParam := Trim("" params[2])
    if (layoutAParam = "" && layoutBParam = "")
      return this.SUPPORTED_LAYOUT_PAIRS.Length ? this.SUPPORTED_LAYOUT_PAIRS[1] : false
    if (layoutAParam = "" || layoutBParam = "")
      throw ValueError('Both text layout names are required')
    layoutA := this._resolveTextLayoutName(layoutAParam)
    layoutB := this._resolveTextLayoutName(layoutBParam)
    return this._createSupportedLayoutPair(layoutA, layoutB)
  }

  _refreshSupportedLayoutPairs() {
    this.SUPPORTED_USER_LAYOUTS := Map()
    this.SUPPORTED_LAYOUT_PAIRS := []
    for (layoutData in this.USER_KEYBOARD_LAYOUTS) {
      textLayoutName := this._resolveInstalledTextLayoutName(layoutData)
      if (textLayoutName != '')
        this.SUPPORTED_USER_LAYOUTS[textLayoutName] := layoutData
    }
    layoutPair := this._createSupportedLayoutPair("EN", "RU")
    if (layoutPair)
      this.SUPPORTED_LAYOUT_PAIRS.Push(layoutPair)
  }

  _createSupportedLayoutPair(layoutA, layoutB) {
    if (!this.SUPPORTED_USER_LAYOUTS.Has(layoutA) || !this.SUPPORTED_USER_LAYOUTS.Has(layoutB))
      return false
    installedLayoutA := this.SUPPORTED_USER_LAYOUTS[layoutA]
    installedLayoutB := this.SUPPORTED_USER_LAYOUTS[layoutB]
    if (!installedLayoutA.hkl || !installedLayoutB.hkl)
      return false
    try this._getHeyMapDict(layoutA, layoutB)
    catch
      return false
    return {
      layoutA: layoutA,
      layoutB: layoutB,
      installedLayoutA: installedLayoutA,
      installedLayoutB: installedLayoutB
    }
  }

  _getPairLayoutData(layoutPair, textLayoutName) {
    if (layoutPair.layoutA = textLayoutName)
      return layoutPair.installedLayoutA
    if (layoutPair.layoutB = textLayoutName)
      return layoutPair.installedLayoutB
    return false
  }

  _resolveInstalledTextLayoutName(layoutData) {
    if (!layoutData.HasOwnProp("klid") || !layoutData.HasOwnProp("hkl") || layoutData.klid = '' || !layoutData.hkl)
      return ''
    layoutKlid := StrUpper(layoutData.klid)
    for textLayoutName, supportedKlids in this.SUPPORTED_TEXT_LAYOUT_KLIDS {
      if (supportedKlids.Has(layoutKlid))
        return textLayoutName
    }
    return ''
  }

  _resolveTextLayoutName(layoutName) {
    layoutName := StrUpper(Trim("" layoutName))
    if (layoutName = '')
      return ''
    if (this.TEXT_LAYOUT_ALIASES.Has(layoutName))
      return this.TEXT_LAYOUT_ALIASES[layoutName]
    throw ValueError('Unknown text conversion layout ' . layoutName)
  }

  _resolveInstalledKeyboardLayout(layoutNameOrId) {
    requestedLayoutId := IsNumber(layoutNameOrId) ? layoutNameOrId : INPUT_LOCALES.GetLayoutCodeNumber(layoutNameOrId)
    normalizedRequestedHkl := this._normalizeKeyboardLayoutHandle(requestedLayoutId)
    for layoutData in this.USER_KEYBOARD_LAYOUTS {
      if (layoutData.hkl && (layoutData.value = requestedLayoutId || this._normalizeKeyboardLayoutHandle(layoutData.hkl) = normalizedRequestedHkl))
        return layoutData
    }
    return false
  }

  _getKeyboardLayoutTargetHwnd() {
    targetHwnd := 0
    try targetHwnd := ControlGetFocus("A")
    if (!targetHwnd)
      targetHwnd := WinExist("A")
    if (!targetHwnd)
      throw TargetError('Active window or focused control not found')
    return targetHwnd
  }

  _requestKeyboardLayout(layoutHkl, requestFlags, targetHwnd) {
    ; Wait a short time only. The default is 5 s, and all of Haribol stops while a busy program does not answer. The program still gets the message later.
    try SendMessage(KeyboardInputFlags.WM_INPUTLANGCHANGEREQUEST, requestFlags, layoutHkl,, "ahk_id " . targetHwnd,,,, 300)
    catch TimeoutError
      this.outputDebugLine(AKBase.LOG_WARNING, "The active window did not answer the keyboard layout request in time")
  }
  
  _getUsersKeyboardLayouts() {
    keyboardLayouts := []
    activeHandlesByLanguage := Map()
    for keyboardLayoutHkl in this._getActiveKeyboardLayoutHandles() {
      normalizedHkl := this._normalizeKeyboardLayoutHandle(keyboardLayoutHkl)
      languageId := normalizedHkl & 0xFFFF
      if (!activeHandlesByLanguage.Has(languageId))
        activeHandlesByLanguage[languageId] := []
      activeHandlesByLanguage[languageId].Push(keyboardLayoutHkl)
    }

    configuredKlids := this._getConfiguredKeyboardLayoutKlids()
    configuredKlidsByLanguage := Map()
    for layoutKlid in configuredKlids {
      languageId := Integer("0x" layoutKlid) & 0xFFFF
      if (!configuredKlidsByLanguage.Has(languageId))
        configuredKlidsByLanguage[languageId] := []
      configuredKlidsByLanguage[languageId].Push(layoutKlid)
    }

    for layoutKlid in configuredKlids {
      layoutValue := Integer("0x" layoutKlid)
      languageId := layoutValue & 0xFFFF
      matchingActiveHandles := activeHandlesByLanguage.Has(languageId) ? activeHandlesByLanguage[languageId] : []
      matchingConfiguredKlids := configuredKlidsByLanguage[languageId]
      keyboardLayoutHkl := (matchingActiveHandles.Length = 1 && matchingConfiguredKlids.Length = 1) ? matchingActiveHandles[1] : 0
      layoutName := INPUT_LOCALES.GetKeyboardLayoutName(languageId)
      keyboardLayouts.Push({alias: '0x' . layoutKlid, klid: layoutKlid, name: layoutName, value: layoutValue, hkl: keyboardLayoutHkl})
    }
    return keyboardLayouts
  }

  _getConfiguredKeyboardLayoutKlids() {
    configuredKlids := []
    configuredKlidsSet := Map()
    Loop Reg, "HKCU\Keyboard Layout\Preload", "V"
    {
      layoutKlid := StrUpper(Trim("" RegRead()))
      try layoutKlid := StrUpper(Trim("" RegRead("HKCU\Keyboard Layout\Substitutes", layoutKlid)))
      if (!RegExMatch(layoutKlid, "^[0-9A-F]{8}$") || configuredKlidsSet.Has(layoutKlid))
        continue
      configuredKlidsSet[layoutKlid] := true
      configuredKlids.Push(layoutKlid)
    }
    return configuredKlids
  }

  _getActiveKeyboardLayoutHandles() {
    keyboardLayoutHandles := []
    layoutCount := DllCall("User32.dll\GetKeyboardLayoutList", "Int", 0, "Ptr", 0, "Int")
    if (layoutCount <= 0)
      return keyboardLayoutHandles
    layoutBuffer := Buffer(layoutCount * A_PtrSize)
    copiedLayoutCount := DllCall("User32.dll\GetKeyboardLayoutList", "Int", layoutCount, "Ptr", layoutBuffer.Ptr, "Int")
    Loop copiedLayoutCount
      keyboardLayoutHandles.Push(NumGet(layoutBuffer, (A_Index - 1) * A_PtrSize, "Ptr"))
    return keyboardLayoutHandles
  }

  _normalizeKeyboardLayoutHandle(keyboardLayoutHkl) {
    return keyboardLayoutHkl & 0xFFFFFFFF
  }

  _convertSymbol(currentSymbol, fromLayout, toLayout) {
    keyMapDict := this._getHeyMapDict(fromLayout, toLayout)
    for (idx, fromGroup in keyMapDict[fromLayout]) {
      dictIdx := InStr(fromGroup, currentSymbol, true)
      if (dictIdx > 0) {
        return SubStr(keyMapDict[toLayout][idx], dictIdx, 1)
      }
    }
    return currentSymbol
  }

  _getKeyboardLayoutCode() {
    activeWindow := WinExist("A")
    threadId := DllCall("User32.dll\GetWindowThreadProcessId", "Ptr", activeWindow, "Ptr", 0, "UInt")
    codeNumber := DllCall("User32.dll\GetKeyboardLayout", "UInt", threadId, "Ptr")
    return codeNumber
  }
}

class INPUT_LOCALES {
  static _NEXT := 0x0
  static LAYOUT_ALIASES := {
    EN: "ENG",
    RU: "RUS"
  }
  static LAYOUTS := { 
    ; https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/default-input-locales-for-windows-language-packs?view=windows-11
    ; TODO Add more cases for other layouts
    CHN: 0x0404,
    ENG: 0x0409,
    FIN: 0x040b,
    FRA: 0x040c,
    GER: 0x0407, 
    ITA: 0x0410,
    JAP: 0x0411,
    KOR: 0x0412,
    RUS: 0x0419,
    SPA: 0x0c0a 
  }

  static GetLayoutCodeNumber(layoutName) {
    layoutName := INPUT_LOCALES.ResolveLayoutName(layoutName)
    if (layoutName = '')
      return INPUT_LOCALES._NEXT
    try {
      return INPUT_LOCALES.LAYOUTS.%layoutName%
    } catch {
      throw ValueError('Unknown keyboard layout ' . layoutName)
    }
  }

  static ResolveLayoutName(layoutName) {
    layoutName := StrUpper(Trim(layoutName))
    if (layoutName = '')
      return ''
    try {
      return INPUT_LOCALES.LAYOUT_ALIASES.%layoutName%
    } catch {
      return layoutName
    }
  }

  static GetKeyboardLayoutName(layoutCodeNumber) {
    layoutCodeNumberMaskedLow16Bits := layoutCodeNumber & 0xFFFF
    for name, code in INPUT_LOCALES.LAYOUTS.OwnProps() {
      if (code = layoutCodeNumberMaskedLow16Bits)
        return name
    }
    return Format("0x{:x}", layoutCodeNumber)
  }
}
