#Include TrayIconActions.ahk
#Include ActionFormat.ahk
#Include HotkeyExclusions.ahk
#Include WindowLists.ahk
#Include ThemeFiles.ahk
#Include ..\plugins\SyntheticWorkspaces\SettingsDescriptor.ahk
#Include ..\plugins\SyntheticWorkspaces\SettingsService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\StateFileBackend.ahk

class AKApp extends AKBase {
  static WM_INITMENUPOPUP := 0x0117
  ; public (let's agree on PascalCase)
  AvailableActions := Map()
  InputRouter := 0
  ; AvailableHooks := Map() ; TODO: maybe implement when needed, currently unused
  ActionDeprecationMap := Map()  

  TrayIconDefault := A_ScriptDir "/assets/app.ico"
  TrayIconDisabled := A_ScriptDir "/assets/disabled.ico"
  HotkeyThrottlingTimeout := 50
  ScriptName := 'AKApp'
  DynamicPluginsAutogenFilePath := "dynamicPlugins.ahk"
  ; private (let's agree on _camelCase)
  _addedLibs := Map()
  _configFile := A_ScriptDir "\config.ini"
  _configFileDefault := A_ScriptDir "\config.ini"
  _assignedHotkeys := Map()
  ; _startMenuSuppressHotkeys := Map()
  _toolTipIdsArr := Map()
  _toolTipGuis := Map()
  _warnedDeprecatedActions := Map()
  _warnedActionCollisions := Map()
  _warnedActionNaming := Map()
  _pluginsReadyNotified := false
  _inputBindingOwner := 0
  _inputBindingsRefresh := 0
  _inputRecording := false
  _keyLayout := 0
  _translatedRuns := Map()
  _windows := WindowReader          ; reads windows for exclusions and lists; tests give a fake
  
  ; Plugin metadata registries
  _pluginRegistry := Map()        ; pluginId -> descriptor
  _actionRegistry := Map()        ; actionName -> actionDescriptor
  _pluginConfigRegistry := Map()  ; pluginId -> configSchema[]
  _trayActionByLabel := Map()
  _trayMenuExtensions := Map()
  _trayMenuExtensionHandles := Map()
  _trayMenuOpenFn := 0
  _trayMenuReady := false
  _trayIconActions := 0
  _generalTypeIndex := 0
  _pluginTypeIndex := 0
  _syntheticWorkspaceSettings := 0
  _syntheticWorkspaceStartupError := ""
  _pluginStartupStages := Map()
  _pluginStartupErrors := Map()
  _startupTraceEnabled := false
  _errorShownAt := Map()

  __New(ConfigFile:=0) {
    this._startupTraceEnabled := ArrayContains(A_Args, "--startup-trace")
    OnError(ObjBindMethod(this, "_onUnhandledError"))
    this._writeStartupTrace("STARTUP BEGIN")
    this.ActionDeprecationMap["RemapTo"] := "RemapKeyTo"

    Loop 20 {
      this._toolTipIdsArr[A_Index] := 0
    }

    this._configFile := (ConfigFile=0) ? this._configFileDefault : ConfigFile
    this.ScriptName := SubStr(A_ScriptName, 1, -4)

    this._initConfig(this._configFile)
    
    this._initGUI()
    this._initPlugins()
    this._initTrayMenu()
    this._trayIconActions := TrayIconActions(this)
    this._trayIconActions.Start()
    ; this._initLaunchMenu()

    this._bindControlHotkeys()

    ; Without this, AutoHotkey allows only 70 hotkeys in 2 seconds (a held key, a fast wheel). Then it asks in a dialog, which is often behind other windows, and no hotkey works until the user answers.
    A_HotkeyInterval := Integer(this.Config.GENERAL.HotkeyInterval)
    A_MaxHotkeysPerInterval := Integer(this.Config.GENERAL.MaxHotkeysPerInterval)

    this._setTimer("_toolTipOff", 100)
  }

  _validateHotkeysConfig() {
    problems := []
    seenHotkeys := Map()
    if (!this.Config.Has("HOTKEYS"))
      return problems

    for hotkey, actionText in this.Config.HOTKEYS {
      if (Trim(hotkey) = "") {
        problems.Push("[HOTKEYS] empty hotkey key for action '" actionText "'")
        continue
      }

      for actionProblem in this.GetActionProblems(actionText)
        problems.Push("[HOTKEYS] '" hotkey "' is off: " actionProblem["message"])

      if (this.IsHotkeyOwnedByInputRouter(hotkey))
        continue

      universalHotkey := convertToUniversalVkHotkey(hotkey)
      if (seenHotkeys.Has(universalHotkey)) {
        problems.Push("[HOTKEYS] duplicate hotkey mapping for '" hotkey "' and '" seenHotkeys[universalHotkey] "' (resolved to " universalHotkey ")")
      } else {
        seenHotkeys[universalHotkey] := hotkey
      }
    }
    return problems
  }

  _updateStartupDiagnostics() {
    pluginsCount := this._addedLibs.Count
    actionsCount := this.AvailableActions.Count
    hotkeysCount := this._assignedHotkeys.Count
    this.outputDebugLine(AKApp.LOG_DEBUG, "Startup diagnostics: plugins=" pluginsCount ", actions=" actionsCount ", hotkeys=" hotkeysCount)
  }

  TestActions() {
    total := this.AvailableActions.Count
    current := 0
    for key, action in this.AvailableActions {
      current += 1
      handlerFn := action['handlerFn']
      Loop {
        Result := MsgBox("[" current "/" total "]`nTesting " action['className'] ' ' action['description'] '. Press "Retry" to run the action.',, "AbortRetryIgnore")
        if Result = "Abort"
          break 2
        if Result = "Retry"
          this.outputDebugLine(AKApp.LOG_DEBUG, 'OUTPUT: ' handlerFn() ' from ' action['className'] ' ' action['description'])
        if Result = "Ignore"
          break
      }
    }
  }

  ; helpText := "Enabled hotkeys:`n"

  ;   usedActions := Map()
  ;   for key, action in this.AvailableActions {
  ;     functionName := this._parseActionInfo(action['description']).fnName
  ;     usedActions[functionName] := Map(
  ;       'className', action['className'],
  ;       'description', action['description'],
  ;       'assignedHotkeys', [],
  ;     )
  ;   }

  ;   for key, hkDef in this._assignedHotkeys {
  ;     functionName := functionName := this._parseActionInfo(hkDef['action']).fnName
  ;     if (usedActions.Has(functionName)) {
  ;       usedActions[functionName]['assignedHotkeys'].Push([hkDef['readable']])
  ;     } else {
  ;       this.outputDebugLine(AKApp.LOG_WARNING, hkDef['action'] ' was not found')
  ;     }
  ;     helpText .= hkDef['readable'] ' (' hkDef['original'] ') ' hkDef['action'] '`n'
  ;   }
    
  ;   helpText .= "`nNot used actions:`n"
  ;   for functionName, usedAction in usedActions {
  ;     if (usedAction['assignedHotkeys'].Length = 0) {
  ;       helpText .= usedAction['className'] '.' usedAction['description'] '`n'
  ;     }
  ;   }

  _initPlugins() {
    availablePlugins := this._getAvailablePlugins()
    disabledPlugins := this._getDisabledPlugins()
    dynamicPlugins := this._getDynamicallyEnabledPlugins()
    
    requiredPlugins := []
    for plugin in availablePlugins {
      if (!ArrayContains(disabledPlugins, plugin)) {
        requiredPlugins.Push(plugin)
      }
    }

    if (Join(requiredPlugins, ',') != Join(dynamicPlugins, ',')) {
      try this._generateDynamicPlugins(requiredPlugins)
      catch Error as writeError {
        ; No reload: the old file is complete, so this run goes on with the plugins of the last start.
        this.outputDebugLine(AKApp.LOG_ERROR, "The plugin list file " this.DynamicPluginsAutogenFilePath " could not be saved: " writeError.Message, Map("source", "core", "settingRef", Map("page", "plugins")))
        try this.ShowInfo("The plugin list could not be saved, so a change of the enabled plugins is not applied. Check that the Haribol folder is not read-only, then reload. Open Logs for details.", "Plugins", 8000, "warning")
        return
      }
      this.ReloadApp()
    }
  }
  _getAvailablePlugins() {
    plugins := []
    Loop Files, "./plugins/*.ahk" {
      pluginName := RegExReplace(A_LoopFileName, "\.ahk$")
      plugins.Push(pluginName)
    }
    return plugins
  }
  _getDisabledPlugins() {
    return StrSplit(this.Config.GENERAL.DisabledPlugins, ",", " ")
  }
  _getDynamicallyEnabledPlugins() {
    plugins := []
    if FileExist(this.DynamicPluginsAutogenFilePath) {
      for line in StrSplit(FileRead(this.DynamicPluginsAutogenFilePath), "`n", " ") {
        if RegExMatch(line, "APP\.AddPlugin\('([^']+)'.*?\)", &match) {
          plugins.Push(match[1])
        }
      }
    }
    return plugins
  }
  _generateDynamicPlugins(pluginsArray) {
    outputFile := this.DynamicPluginsAutogenFilePath

    fileContent := "; this file is autogenerated on launch`n"
    for pluginName in pluginsArray {
      fileContent .= "if FileExist('plugins/" pluginName ".ahk') {`n  #Include plugins/" pluginName ".ahk`n  APP.AddPlugin('" pluginName "')`n}`n"
    }
    ; The script includes this file at each start. A failed write keeps the complete old file, so the application can still start.
    AtomicFile.WriteText(outputFile, fileContent, "UTF-8-RAW")
  }

  _getPluginDebugOverrides() {
    overrides := Map()
    if (!this.Config.Has("PLUGIN_DEBUG"))
      return overrides

    for pluginId, configuredLevel in this.Config.PLUGIN_DEBUG {
      try level := Integer(configuredLevel)
      catch
        continue
      if (level >= AKApp.LOG_ERROR && level <= AKApp.LOG_TRACE)
        overrides[pluginId] := level
    }
    return overrides
  }

  _getPluginDebugLevel(pluginId) {
    overrides := this._getPluginDebugOverrides()
    return overrides.Has(pluginId) ? overrides[pluginId] : Integer(this.Config.GENERAL.DebugLevel)
  }

  ; ── General Settings Metadata Helpers ─────────────────────────────────────────
  ; Descriptor-style source of truth (mirrors plugin __DescribePlugin() pattern)
  __DescribeGeneralSettings() {
    return Map(
      "page", Map(
        "id", "general",
        "title", "General",
        "description", "Core application settings",
        "icon", "icons10-settings",
        "navOrder", 0,
        "enableDynamicRender", true
      ),
      "fields", [
        Map("key", "WelcomeMessage", "label", "Welcome Message", "description", "Message shown on app startup", "type", "string", "control", "text", "default", "Haribol!", "section", "General"),
        Map("key", "DarkTheme", "label", "Theme", "description", "", "type", "integer", "control", "select", "default", -1, "section", "General", "options", [Map("value", -1, "label", "Auto (follow system)"), Map("value", 1, "label", "KoMandir"), Map("value", 2, "label", "Rachana"), Map("value", 3, "label", "Shravanam"), Map("value", 4, "label", "Dark"), Map("value", 0, "label", "Light")]),
        Map("key", "UIScalingPercent", "label", "UI Scale", "description", "Scale the settings UI display", "type", "integer", "control", "select", "default", 75, "section", "General", "options", [
          Map("value", 75, "label", "75%"),
          Map("value", 80, "label", "80%"),
          Map("value", 85, "label", "85%"),
          Map("value", 90, "label", "90%"),
          Map("value", 95, "label", "95%"),
          Map("value", 100, "label", "100%"),
          Map("value", 110, "label", "110%"),
          Map("value", 125, "label", "125%"),
          Map("value", 150, "label", "150%"),
        ]),
        Map("key", "SettingsUi", "label", "Settings window", "description", "Which settings page opens. The new page needs a build in ui/dist. Applies the next time settings open.", "type", "string", "control", "select", "default", "legacy", "section", "General", "options", [
          Map("value", "legacy", "label", "Classic"),
          Map("value", "svelte", "label", "New (preview)"),
        ]),
        Map("key", "DebugLevel", "label", "Debug Level", "description", "0 = Error .. 5 = Trace", "type", "integer", "control", "select", "default", A_IsCompiled ? 0 : 5, "section", "General", "options", [
          Map("value", 0, "label", "0 - Error"),
          Map("value", 1, "label", "1 - Warning"),
          Map("value", 2, "label", "2 - Notice"),
          Map("value", 3, "label", "3 - Info"),
          Map("value", 4, "label", "4 - Debug"),
          Map("value", 5, "label", "5 - Trace")
        ]),
        Map("key", "LogToFile", "label", "Log to file", "description", "Also write the log to logs\haribol-<start time>.log. The files of the last 3 runs stay.", "type", "boolean", "control", "switch", "default", 0, "section", "General"),
        Map("key", "ShowErrorWindow", "label", "Show AutoHotkey error window", "description", "Show the error window of AutoHotkey for an error that no code catches. Off: a short notification. The error goes to logs\errors.log in both cases", "type", "boolean", "control", "switch", "default", 0, "section", "General"),
        Map("key", "ToolTipTimeoutMs", "label", "Tooltip Timeout (ms)", "description", "Timeout for tooltip auto-hide", "type", "integer", "control", "range", "default", 1000, "section", "General", "validation", Map("min", 100, "max", 10000, "step", 100)),
        Map("key", "StartupSound", "label", "Startup Sound", "description", "Sound file played when app starts", "type", "path", "control", "path", "default", "Assets/mixkit-light-button-2580.wav", "section", "Sounds"),
        Map("key", "NotificationSound", "label", "Notification Sound", "description", "Sound file used for notifications", "type", "path", "control", "path", "default", "Assets/mixkit-light-button-2580.wav", "section", "Sounds"),
        Map("key", "NotificationPosition", "label", "Position", "description", "Screen corner or edge used for notifications", "type", "string", "control", "select", "default", "br", "section", "Notifications", "options", [
          Map("value", "br", "label", "Bottom right"),
          Map("value", "bc", "label", "Bottom center"),
          Map("value", "bl", "label", "Bottom left"),
          Map("value", "tr", "label", "Top right"),
          Map("value", "tc", "label", "Top center"),
          Map("value", "tl", "label", "Top left"),
          Map("value", "ct", "label", "Center")
        ]),
        Map("key", "NotificationDurationMs", "label", "Duration (ms)", "description", "Default time before a notification closes", "type", "integer", "control", "range", "default", 2500, "section", "Notifications", "validation", Map("min", 500, "max", 10000, "step", 250)),
        Map("key", "NotificationFontFace", "label", "Font", "description", "Font family used for notification text", "type", "string", "control", "text", "default", "Segoe UI", "section", "Notifications"),
        Map("key", "NotificationTitleFontSize", "label", "Title size", "description", "Title font size in points", "type", "integer", "control", "range", "default", 11, "section", "Notifications", "validation", Map("min", 8, "max", 24, "step", 1)),
        Map("key", "NotificationMessageFontSize", "label", "Message size", "description", "Message font size in points", "type", "integer", "control", "range", "default", 10, "section", "Notifications", "validation", Map("min", 8, "max", 24, "step", 1)),
        Map("key", "NotificationPaddingX", "label", "Horizontal padding (px)", "description", "Space inside the left and right edges", "type", "integer", "control", "range", "default", 18, "section", "Notifications", "validation", Map("min", 4, "max", 40, "step", 1)),
        Map("key", "NotificationPaddingY", "label", "Vertical padding (px)", "description", "Space inside the top and bottom edges", "type", "integer", "control", "range", "default", 12, "section", "Notifications", "validation", Map("min", 4, "max", 32, "step", 1)),
        Map("key", "NotificationMaxWidth", "label", "Maximum width (px)", "description", "Long messages wrap at this notification width", "type", "integer", "control", "range", "default", 520, "section", "Notifications", "validation", Map("min", 240, "max", 900, "step", 20)),
        Map("key", "NotificationCornerRadius", "label", "Corner radius (px)", "description", "Rounded corner radius in pixels", "type", "integer", "control", "range", "default", 10, "section", "Notifications", "validation", Map("min", 0, "max", 24, "step", 1)),
        Map("key", "NotificationShowBorder", "label", "Border", "description", "Draw a thin border around notification cards", "type", "boolean", "control", "switch", "default", 1, "section", "Notifications"),
        Map("key", "ReloadAppHotkey", "label", "Reload App", "description", "Global hotkey to reload the app. It works in every window", "type", "hotkey", "control", "hotkey", "default", "^#!Backspace", "section", "App Hotkeys"),
        Map("key", "SuspendAppHotkey", "label", "Suspend App", "description", "Global hotkey to suspend the app. It works in every window", "type", "hotkey", "control", "hotkey", "default", "^#!Esc", "section", "App Hotkeys"),
        TrayIconActions.DescribeFields()*
      ]
    )
  }

  GetGeneralConfigSchema() {
    descriptor := this.__DescribeGeneralSettings()
    return descriptor.Has("fields") ? descriptor["fields"] : []
  }

  GetGeneralConfigValues() {
    cfg := this.Config.Has("GENERAL") ? this.Config.GENERAL : Map()
    schema := this.GetGeneralConfigSchema()
    values := []

    for fieldDesc in schema {
      field := Map()
      for k, v in fieldDesc {
        field[k] := v
      }

      key := field.Has("key") ? field["key"] : ""
      if (key && cfg.Has(key)) {
        field["value"] := cfg[key]
      } else if (field.Has("default")) {
        field["value"] := field["default"]
      } else {
        field["value"] := ""
      }

      if (!field.Has("scope"))
        field["scope"] := "general"
      if (!field.Has("pluginId"))
        field["pluginId"] := "GENERAL"

      values.Push(field)
    }

    return values
  }

  GetGeneralSettingsPage() {
    descriptor := this.__DescribeGeneralSettings()
    pageDesc := descriptor.Has("page") ? descriptor["page"] : Map()

    page := Map(
      "id", pageDesc.Has("id") ? pageDesc["id"] : "general",
      "title", pageDesc.Has("title") ? pageDesc["title"] : "General",
      "description", pageDesc.Has("description") ? pageDesc["description"] : "",
      "icon", pageDesc.Has("icon") ? pageDesc["icon"] : "icons10-settings",
      "navOrder", pageDesc.Has("navOrder") ? pageDesc["navOrder"] : 0,
      "enableDynamicRender", pageDesc.Has("enableDynamicRender") ? pageDesc["enableDynamicRender"] : false,
      "enabled", true,
      "sections", this._buildGeneralSections(this.GetGeneralConfigValues()),
      "actions", this._pluginRegistry.Has("GeneralHandlers") ? this._buildPluginActions("GeneralHandlers", this._pluginRegistry["GeneralHandlers"]) : []
    )

    return page
  }

  _buildGeneralSections(fields) {
    sections := []
    sectionMap := Map()
    sectionOrder := []

    for field in fields {
      sectionId := field.Has("section") ? field["section"] : "General"
      if (!sectionMap.Has(sectionId)) {
        sectionMap[sectionId] := []
        sectionOrder.Push(sectionId)
      }
      sectionMap[sectionId].Push(field)
    }

    for sectionId in sectionOrder {
      sections.Push(Map(
        "id", sectionId,
        "title", sectionId,
        "fields", sectionMap[sectionId]
      ))
    }

    return sections
  }

  ; ── Plugin Settings Metadata Helpers ───────────────────────────────────────────
  ; Get all plugin pages (descriptors with settings pages) for the UI
  GetPluginSettingsPages() {
    pages := []
    disabledPlugins := this._getDisabledPlugins()
    descriptors := this._pluginRegistry.Clone()
    if (!descriptors.Has("SyntheticWorkspaces") && !ArrayContains(disabledPlugins, "SyntheticWorkspaces") && ArrayContains(this._getAvailablePlugins(), "SyntheticWorkspaces"))
      descriptors["SyntheticWorkspaces"] := SyntheticWorkspaceSettingsDescriptor.Describe()
    
    for pluginId, descriptor in descriptors {
      if (!descriptor.Has("page"))
        continue
      
      settingsPage := descriptor["page"]
      if (settingsPage.Has("hidden") && settingsPage["hidden"])
        continue
      
      ; Determine if plugin is enabled (match by ID or class name)
      isEnabled := true
      for disabledName in disabledPlugins {
        if (disabledName = pluginId) {
          isEnabled := false
          break
        }
      }
      if (!isEnabled)
        continue
      
      ; Build page model
      page := Map(
        "id", pluginId,
        "enabled", isEnabled
      )
      
      if (descriptor.Has("plugin")) {
        pluginDesc := descriptor["plugin"]
        if (pluginDesc.Has("title"))
          page["title"] := pluginDesc["title"]
        if (pluginDesc.Has("description"))
          page["description"] := pluginDesc["description"]
        if (pluginDesc.Has("icon"))
          page["icon"] := pluginDesc["icon"]
      }
      
      if (settingsPage.Has("description"))
        page["description"] := settingsPage["description"]
      if (settingsPage.Has("icon"))
        page["icon"] := settingsPage["icon"]
      if (settingsPage.Has("navOrder"))
        page["navOrder"] := settingsPage["navOrder"]
      else
        page["navOrder"] := 100
      
      ; Add current config values and schema
      page["sections"] := this._buildPluginSections(pluginId, descriptor)
      page["actions"] := this._buildPluginActions(pluginId, descriptor)
      
      pages.Push(page)
    }
    return pages
  }

  ; Build sections for a plugin settings page
  _buildPluginSections(pluginId, descriptor) {
    sections := []
    configSchema := descriptor.Has("config") ? descriptor["config"] : []
    sectionMap := Map() ; group fields by section
    
    ; Find the plugin instance (use className which may differ from pluginId)
    pluginInstance := 0
    for className, instance in this._addedLibs {
      if (instance.__GetPluginDescriptor().Has("plugin") && instance.__GetPluginDescriptor()["plugin"].Has("id")) {
        if (instance.__GetPluginDescriptor()["plugin"]["id"] = pluginId) {
          pluginInstance := instance
          break
        }
      }
    }
    pluginConfig := IsObject(pluginInstance) ? pluginInstance.Config : (this.Config.Has(pluginId) ? this.Config[pluginId] : 0)
    
    for fieldDesc in configSchema {
      if (!fieldDesc.Has("section"))
        continue
      
      sectionId := fieldDesc["section"]
      if (!sectionMap.Has(sectionId)) {
        sectionMap[sectionId] := []
      }
      sectionMap[sectionId].Push(fieldDesc)
    }
    
    ; Convert to array of sections
    for sectionId, fields in sectionMap {
      section := Map(
        "id", sectionId,
        "title", sectionId,
        "fields", []
      )
      
      for fieldDesc in fields {
        fieldKey := fieldDesc.Has("key") ? fieldDesc["key"] : ""
        currentValue := fieldDesc.Get("default", "")
        if (fieldKey && IsObject(pluginConfig) && HasMethod(pluginConfig, "Has") && pluginConfig.Has(fieldKey))
          currentValue := pluginConfig[fieldKey]
        fieldType := fieldDesc.Has("type") ? fieldDesc["type"] : "string"
        fieldControl := fieldDesc.Has("control") ? fieldDesc["control"] : ""
        if (fieldControl = "") {
          if (fieldType = "boolean")
            fieldControl := "switch"
          else if (fieldType = "integer" || fieldType = "number")
            fieldControl := "number"
          else if (fieldType = "hotkey")
            fieldControl := "hotkey"
          else if (fieldType = "modifiers")
            fieldControl := "modifiers"
          else if (fieldType = "color")
            fieldControl := "color"
          else
            fieldControl := "text"
        }
        
        field := Map(
          "pluginId", pluginId,
          "key", fieldKey,
          "label", fieldDesc.Has("label") ? fieldDesc["label"] : fieldKey,
          "description", fieldDesc.Has("description") ? fieldDesc["description"] : "",
          "type", fieldType,
          "control", fieldControl,
          "default", fieldDesc.Has("default") ? fieldDesc["default"] : "",
          "value", currentValue,
          "scope", fieldDesc.Has("scope") ? fieldDesc["scope"] : "plugin",
          "validation", fieldDesc.Has("validation") ? fieldDesc["validation"] : {},
          "options", fieldDesc.Has("options") ? fieldDesc["options"] : []
        )
        ; "keyKind" (modifiers, key or keys) asks the new settings window for a key control and keeps "control" for the old one, which does not know it.
        if (fieldDesc.Has("keyKind"))
          field["keyKind"] := fieldDesc["keyKind"]
        section["fields"].Push(field)
      }
      
      sections.Push(section)
    }
    
    return sections
  }

  ; Build actions list for a plugin settings page
  _buildPluginActions(pluginId, descriptor) {
    actions := []
    actionDefs := descriptor.Has("actions") ? descriptor["actions"] : []
    hotkeysCfg := this.Config.Has("HOTKEYS") ? this.Config.HOTKEYS : 0
    
    for actionDesc in actionDefs {
      actionName := actionDesc.Has("action") ? actionDesc["action"] : ""
      assignedHotkeys := []
      if (hotkeysCfg) {
        for hk, actionText in hotkeysCfg {
          info := this._parseActionInfo(actionText)
          if (info.fnName = actionName)
            assignedHotkeys.Push(convertToReadableHotkey(hk))
        }
      }

      action := Map(
        "action", actionName,
        "label", actionDesc.Has("label") ? actionDesc["label"] : "",
        "description", actionDesc.Has("description") ? actionDesc["description"] : "",
        "category", actionDesc.Has("category") ? actionDesc["category"] : "",
        "firstArgChoices", ActionFormat.FirstArgChoices(actionDesc),
        "params", ActionFormat.Fields(actionDesc),
        "hotkeys", assignedHotkeys
      )
      if (actionDesc.Has("target"))
        action["target"] := actionDesc["target"]
      
      if (action["action"]) {
        actions.Push(action)
      }
    }
    
    return actions
  }

  AddPlugin(className, debug:="") {
    this.ReportPluginStartupStage(className, "Creating plugin")
    try {
      libObj := %className%(this)
      if (!IsObject(libObj))
        throw Error("Unable to create plugin instance")
      this.ReportPluginStartupStage(className, "Setting plugin log level")
      libObj.Debug(debug = "" ? this._getPluginDebugLevel(className) : debug)
      this.ReportPluginStartupStage(className, "Reading plugin settings")
      libObj._processPluginConfig()
      this.ReportPluginStartupStage(className, "Starting plugin")
      libObj._init()
    } catch Error as loadError {
      startupStage := this._pluginStartupStages.Get(className, "Starting plugin")
      if (this._pluginStartupStages.Has(className))
        this._pluginStartupStages.Delete(className)
      if (className = "SyntheticWorkspaces")
        this._syntheticWorkspaceStartupError := "Synthetic Workspaces could not start. Last stage: " startupStage ". Open Logs for details."
      errorDetails := "Plugin failed to load: " className "`n" Type(loadError) ": " loadError.Message "`nFile: " loadError.File "`nLine: " loadError.Line "`nWhat: " loadError.What "`nExtra: " loadError.Extra "`nStack:`n" loadError.Stack
      errorDetails .= "`nStartup stage: " startupStage
      try errorDetails .= "`nNumber: " loadError.Number
      this._pluginStartupErrors[className] := errorDetails
      this._writeStartupTrace("STARTUP ERROR | " className "`n" errorDetails)
      try this.outputDebugLine(AKApp.LOG_ERROR, errorDetails, Map("source", className, "settingRef", Map("page", "plugins")))
      catch
        OutputDebug(errorDetails)
      try this.ShowInfo(className " could not start. Other plugins can still run. Open Logs for details.", "Plugin failed to load", 8000, "error")
      return false
    }
    if (className = "SyntheticWorkspaces")
      this._syntheticWorkspaceStartupError := ""
    this.ReportPluginStartupStage(className, "Registering plugin actions")
    this._addedLibs[className] := libObj
    
    ; Register plugin descriptor metadata
    descriptor := libObj.__GetPluginDescriptor()
    if (descriptor && descriptor.Count > 0) {
      pluginId := descriptor.Has("plugin") && descriptor["plugin"].Has("id") ? descriptor["plugin"]["id"] : className
      this._pluginRegistry[pluginId] := descriptor
      
      ; Register actions from descriptor
      actionDefs := libObj.__GetActionDefinitions()
      for actionDesc in actionDefs {
        if (actionDesc.Has("action")) {
          actionName := actionDesc["action"]
          this._actionRegistry[actionName] := actionDesc
        }
      }
      
      ; Register config schema
      configSchema := libObj.__GetConfigSchema()
      if (configSchema.Length > 0) {
        this._pluginConfigRegistry[pluginId] := configSchema
      }
    }

    actions := libObj.__ActionsHelp()
    for actionString, description in actions {
      this._registerAction(libObj, actionString, className, description)
    }
    if (this._pluginStartupStages.Has(className))
      this._pluginStartupStages.Delete(className)
    if (this._pluginStartupErrors.Has(className))
      this._pluginStartupErrors.Delete(className)
    this.outputDebugLine(AKApp.LOG_INFO, "Plugin loaded: " className, Map("source", className, "settingRef", Map("page", "plugins")))
    return true
  }

  ReportPluginStartupStage(pluginId, stage) {
    if (Type(pluginId) != "String" || Type(stage) != "String" || this._addedLibs.Has(pluginId))
      return false
    stageText := SubStr(Trim(RegExReplace(stage, "[\r\n]+", " ")), 1, 160)
    if (pluginId = "" || stageText = "" || this._pluginStartupStages.Get(pluginId, "") = stageText)
      return false
    this._pluginStartupStages[pluginId] := stageText
    this._writeStartupTrace("STARTUP STAGE | " pluginId " | " stageText)
    logLevel := RegExMatch(stageText, "^Reading (?:window metadata|window app identity|the window app icon): ") ? AKApp.LOG_TRACE : AKApp.LOG_DEBUG
    try this.outputDebugLine(logLevel, "Plugin startup: " pluginId " - " stageText, Map("source", pluginId))
    return true
  }

  _writeStartupTrace(message) {
    if (!this._startupTraceEnabled)
      return false
    try {
      this._appendStartupTrace(A_TickCount " | " message "`n")
      return true
    } catch {
      return false
    }
  }

  _appendStartupTrace(text) {
    FileAppend(text, "*", "UTF-8")
  }
  
  BindAllHotkeys() {
    this._notifyPluginsReady()
    this._refreshRoutedInputBindings()
    if (IsObject(this._overviewRightButtonHotIf("RButton")))
      this._bindControlHotkeys(true)
    runHotkeyActionFn := this._runHotkeyAction.bind(this)
    configProblems := this._validateHotkeysConfig()
    AKBase._hasBindingProblems := (configProblems.Length > 0)
    for problem in configProblems {
      this.outputDebugLine(AKApp.LOG_WARNING, problem, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys")))
    }
    if (configProblems.Length > 0) {
      this.outputDebugLine(AKApp.LOG_ERROR, "Hotkey binding validation found " configProblems.Length " problem(s)", Map("source", "hotkeys", "settingRef", Map("page", "hotkeys")))
    }

    if (this.Config.Has("HOTKEYS")) {
      For k, v In this.Config.HOTKEYS {
        this.BindHotkey(k, runHotkeyActionFn, v, , this._savedExclusions(k))
      }
    }
    if (configProblems.Length = 0)
      this.outputDebugLine(AKApp.LOG_INFO, "Hotkey binding validation passed", Map("source", "hotkeys"))
    this._updateStartupDiagnostics()
    if (HasProp(this, "GUI") && IsObject(this.GUI) && HasMethod(this.GUI, "RefreshSettingsState"))
      try this.GUI.RefreshSettingsState()
    this._writeStartupTrace("STARTUP COMPLETE | plugins=" this._addedLibs.Count)
  }

  _notifyPluginsReady() {
    if (this._pluginsReadyNotified)
      return
    this._pluginsReadyNotified := true
    for className, pluginInstance in this._addedLibs {
      try pluginInstance.OnPluginsReady()
      catch Error as readyError
        this.outputDebugLine(AKApp.LOG_ERROR, "Plugin ready callback failed: " className " - " readyError.Message, Map("source", className, "settingRef", Map("page", "plugins")))
    }
  }

  UnbindAllHotkeys() {
    toUnbind := []
    for hotkey in this._assignedHotkeys
      toUnbind.Push(hotkey)
    for hotkey in toUnbind
      this._turnOffHotkey(hotkey)
  }

  RebindAllHotkeys() {
    this.UnbindAllHotkeys()
    this._bindControlHotkeys()
    this.BindAllHotkeys()
  }

  RefreshInputOwnedHotkeys() {
    bindings := []
    if (this.Config.Has("GENERAL")) {
      for settingKey, actionName in Map("ReloadAppHotkey", "ReloadApp", "SuspendAppHotkey", "ToggleAppSuspend") {
        general := this.Config.GENERAL
        hotkeyText := general is Map ? general.Get(settingKey, "") : HasProp(general, settingKey) ? general.%settingKey% : ""
        if (hotkeyText != "")
          bindings.Push([hotkeyText, this.%actionName%.Bind(this), actionName, actionName = "ToggleAppSuspend" ? "On S" : "On"])
      }
    }
    if (this.Config.Has("HOTKEYS")) {
      callback := this._runHotkeyAction.Bind(this)
      for hotkeyText, actionText in this.Config.HOTKEYS
        bindings.Push([hotkeyText, callback, actionText, "On", this._savedExclusions(hotkeyText)])
    }
    for binding in bindings {
      universalHotkey := convertToUniversalVkHotkey(binding[1])
      if (this.IsHotkeyOwnedByInputRouter(binding[1])) {
        if (this._assignedHotkeys.Has(universalHotkey))
          this._turnOffHotkey(universalHotkey)
      } else if (!this._assignedHotkeys.Has(universalHotkey))
        this.BindHotkey(binding*)
    }
  }

  ApplySettings(oldDisabledPlugins := "") {
    debugLevel := Integer(this.Config.GENERAL.DebugLevel)
    this.Debug(debugLevel)

    for className, libObj in this._addedLibs {
      libObj.Debug(this._getPluginDebugLevel(className))
    }

    this.RebindAllHotkeys()
    this._initTrayMenu()
    this.GUI.ApplyThemeMode()

    if (oldDisabledPlugins != this.Config.GENERAL.DisabledPlugins) {
      availablePlugins := this._getAvailablePlugins()
      disabledPlugins := this._getDisabledPlugins()
      requiredPlugins := []
      for plugin in availablePlugins {
        if (!ArrayContains(disabledPlugins, plugin)) {
          requiredPlugins.Push(plugin)
        }
      }
      this._generateDynamicPlugins(requiredPlugins)
      this.ShowNotice("Plugin enable or disable changes were saved and will apply on next reload", "Settings")
      return
    }

    this.ShowInfo("Settings saved")
  }

  ReloadApp(some*) {
    this.ShowInfo("Reloading " this.ScriptName " ...")
    sleep 1000
    Reload
    return
  }

  ToggleAppSuspend(some*) {
    this.SetAppHotkeysSuspended(!A_IsSuspended)
    this.UpdateAppSuspendedStatus()
  }

  SetAppHotkeysSuspended(suspended) {
    suspended := !!suspended
    if (suspended = !!A_IsSuspended)
      return false
    if (suspended) {
      this._runPluginLifecycleHook("BeforeAppSuspend")
      Suspend(true)
    } else {
      Suspend(false)
      this._runPluginLifecycleHook("AfterAppResume")
    }
    return true
  }

  _runPluginLifecycleHook(methodName) {
    failedPlugins := []
    for className, libObj in this._addedLibs {
      if (!HasMethod(libObj, methodName))
        continue
      try libObj.%methodName%()
      catch Error as lifecycleError {
        failedPlugins.Push(className)
        this.outputDebugLine(AKApp.LOG_ERROR, "Plugin lifecycle hook failed: " className "." methodName " - " lifecycleError.Message, Map("source", className))
      }
    }
    if (failedPlugins.Length)
      this.ShowInfo("A plugin could not finish suspend or resume cleanup. It was stopped for safety. Open Logs for details.", "Plugin cleanup failed", 7000, "error")
    return failedPlugins.Length = 0
  }

  UpdateAppSuspendedStatus() {
    Tray:= A_TrayMenu
    if (A_IsSuspended) {
      
      TraySetIcon(this.TrayIconDisabled, 1, true)
      Tray.Check("Disable")
      this.ShowInfo(this.ScriptName " DISABLED")
    } else {
      TraySetIcon(this.TrayIconDefault, 1, false)
      Tray.Uncheck("Disable")
      this.ShowInfo(this.ScriptName " ENABLED")
    }
    return
  }

  SoundPlay(fileName) {
    SoundPlay(fileName)
  }

  ToolTip(text, x:=-1, y:=-1, msec:=1000, forceIdx:=0) {
    idx := (forceIdx = 0) ? this._getFreeTooltipId() : forceIdx

    if (text = "") {
      this._hideToolTip(idx)
      return idx
    }

    this._normalizeToolTipPosition(&x, &y)

    state := this._toolTipGuis.Has(idx) ? this._toolTipGuis[idx] : false
    if (!IsObject(state) || state.text != text) {
      this._destroyToolTip(idx)
      tipGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20 +E0x08000000")
      tipGui.BackColor := "1A1A2E"
      tipGui.MarginX := 12
      tipGui.MarginY := 8
      tipGui.SetFont("s10 cE0E0E0", "Segoe UI")

      textOptions := "Center"
      for line in StrSplit(text, "`n") {
        if (StrLen(line) > 60) {
          textOptions .= " w360"
          break
        }
      }
      tipGui.Add("Text", textOptions, text)
      tipGui.Show("AutoSize Hide NoActivate")
      WinSetTransparent(235, "ahk_id " tipGui.Hwnd)
      tipGui.GetPos(,, &tipWidth, &tipHeight)
      try WinSetRegion("0-0 W" tipWidth " H" tipHeight " R8-8", "ahk_id " tipGui.Hwnd)
      state := {
        gui: tipGui,
        text: text,
        width: tipWidth,
        height: tipHeight
      }
      this._toolTipGuis[idx] := state
    }

    this._clampToolTipPosition(&x, &y, state.width, state.height)
    state.gui.Show("x" Round(x) " y" Round(y) " NoActivate")
    expireTime := A_TickCount + msec
    this._toolTipIdsArr[idx] := expireTime
    return idx
  }

  ; Exclusions is the JSON text of the windows where the hotkey is off (HotkeyExclusions.ahk), or "".
  BindHotkey(KeyCombination, HandlerFn, ActionName:='', Options:='On', Exclusions:='') {
    if (this.IsHotkeyOwnedByInputRouter(KeyCombination))
      return 0
    handlerFnType := Type(HandlerFn)
    if (handlerFnType != 'BoundFunc')
      throw TypeError("HandlerFn parameter must be of type BoundFunc, but got " . handlerFnType)

    actionInfo := this._parseActionInfo(ActionName)
   
    hkDef := Map()
    hkDef['original'] := KeyCombination
    hkDef['universal'] := convertToUniversalVkHotkey(KeyCombination)
    hkDef['readable'] := convertToReadableHotkey(KeyCombination)
    hkDef['action'] := ActionName
    hkDef['handler'] := this._getActionHandler(actionInfo.fnName)
    hkDef['params'] := actionInfo.params

    universalHotkey := (KeyCombination = hkDef['universal']) ? '' : ' (' hkDef['universal'] ')'
    debugText := 'BindHotkey ' KeyCombination . universalHotkey ' [ ' hkDef['readable'] ' ] ' hkDef['action']

    if (hkDef['action'] != '' && !this._actionExists(actionInfo.fnName)) {
      hotkeyError := this._unknownActionMessage(actionInfo.fnName)
      errorText := 'ERROR: ' . debugText . ' FAILED: ' . hotkeyError
      this.outputDebugLine(AKApp.LOG_ERROR, errorText, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys")))
      return errorText
    } 

    if (hkDef['action'] != '' && (problems := this.GetActionProblems(ActionName)).Length) {
      errorText := 'ERROR: ' . debugText . ' FAILED: ' . problems[1]["message"]
      this.outputDebugLine(AKApp.LOG_ERROR, errorText, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys", "hotKey", KeyCombination)))
      return errorText
    }

    exclusionContext := this._exclusionCondition(KeyCombination, actionInfo, Exclusions)
    overviewContext := this._overviewRightButtonHotIf(KeyCombination)
    ; A key layout (Swap Buttons Handler) may move the hotkey to the physical keys that now send its key. The overview gesture keeps its own condition.
    variants := (!IsObject(overviewContext) && IsObject(this._keyLayout)) ? this._keyLayoutVariants(hkDef['universal']) : 0
    if (IsObject(variants)) {
      ; The layout keeps these variant objects for its own rules, so an excluded window also gives the key back to the swap rule.
      for variant in variants
        variant["condition"] := HotkeyExclusions.Both(variant.Get("condition", 0), exclusionContext)
      return this._bindHotkeyVariants(hkDef, variants, HandlerFn, Options, debugText)
    }
    hotkeyContext := HotkeyExclusions.Both(overviewContext, exclusionContext)
    try {
      if (IsObject(hotkeyContext))
        hkDef['hotIf'] := hotkeyContext
      this._nativeHotkey(hotkeyContext, hkDef['universal'], HandlerFn, Options)
    }
    catch Error as err {
      hotkeyError := Format("{1}: {2}.`n`nFile:`t{3}`nLine:`t{4}`nWhat:`t{5}`nStack:`n{6}"
        , type(err), err.Message, err.File, err.Line, err.What, err.Stack)
      errorText := "ERROR: " . debugText . " FAILED: " . hotkeyError
      this.outputDebugLine(AKApp.LOG_ERROR, errorText, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys")))
      return errorText
    }

    this._assignedHotkeys[hkDef['universal']] := hkDef
    this.outputDebugLine(AKApp.LOG_DEBUG, debugText " OK")
    return 0
  }

  ; --- Window exclusions of a hotkey ---

  ; The JSON text that is saved for a hotkey, or "".
  _savedExclusions(hotkeyText) {
    return this.Config.Has("HOTKEY_EXCLUSIONS") && this.Config["HOTKEY_EXCLUSIONS"].Has(hotkeyText) ? "" this.Config["HOTKEY_EXCLUSIONS"][hotkeyText] : ""
  }

  ; The HotIf function of a hotkey with exclusions, else 0. The lists are read here, so a key press does no parsing. A wrong text or list name goes to Logs and the hotkey works.
  _exclusionCondition(hotkeyText, actionInfo, exclusions) {
    read := HotkeyExclusions.Read(exclusions)
    logMeta := Map("source", "hotkeys", "settingRef", Map("page", "hotkeys", "hotKey", hotkeyText))
    if (read.problem != "")
      this.outputDebugLine(AKApp.LOG_WARNING, "The window exclusions of " hotkeyText " are ignored: " read.problem, logMeta)
    if (!read.value)
      return 0
    patterns := WindowPatterns.Parse(read.value["windows"])
    for listName in read.value["lists"] {
      if ((listText := this._windowListText(listName)) is String)
        patterns.Push(WindowPatterns.ParseList(listText)*)
      else
        this.outputDebugLine(AKApp.LOG_WARNING, "The hotkey " hotkeyText " uses a window list that does not exist: " listName, logMeta)
    }
    if (!patterns.Length)
      return 0
    window := read.value["check"]
    if (window = "auto")
      window := HotkeyExclusions.AutoWindow(hotkeyText, this._actionRegistry.Get(actionInfo.fnName, 0), actionInfo.params)
    return HotkeyExclusions.Condition(window, patterns, this._windows)
  }

  ; Hotkeys for the settings page. "routed" keys belong to an input router, which has no window exclusions.
  GetHotkeysForSettings() {
    hotkeys := []
    for entry in this._hotkeyEntriesFromConfig() {
      item := Map("hotKey", entry["hotKey"], "action", entry["action"], "routed", this.IsHotkeyOwnedByInputRouter(entry["hotKey"]))
      if (value := HotkeyExclusions.Read(entry["exclusions"]).value)
        item["exclusions"] := value
      hotkeys.Push(item)
    }
    return hotkeys
  }

  _themeFiles() {
    SplitPath(this.GetConfigFilePath(), , &configDirectory)
    return ThemeFiles(configDirectory = "" ? A_ScriptDir : configDirectory)
  }

  ; The text of theme.ini: the colors that the user changed in the theme editor. "" when there are none.
  GetOwnThemeForSettings() {
    try return this._themeFiles().ActiveText()
    catch as err
      this.outputDebugLine(AKApp.LOG_WARNING, "Cannot read the own theme colors: " err.Message, Map("source", "core"))
    return ""
  }

  GetThemeFilesForSettings() {
    try return this._jsonAtomicResult(true, "", Map("themes", this._themeFiles().List()))
    catch as err
      return this._jsonAtomicResult(false, "Cannot read the themes folder: " err.Message)
  }

  SaveOwnTheme(text) => this._changeThemeFiles(files => files.SaveActive("" text))
  SaveThemeFile(name, text) => this._changeThemeFiles(files => files.Save("" name, "" text))
  DeleteThemeFile(name) => this._changeThemeFiles(files => files.Delete("" name))

  _changeThemeFiles(change) {
    try {
      change(this._themeFiles())
      return this._jsonAtomicResult(true)
    } catch as err
      return this._jsonAtomicResult(false, err.Message)
  }

  ; Window lists for the settings page: Map("name", "windows"), and "usedBy" for a list that keeps its name. The built-in lists come last and have "builtIn".
  GetWindowListsForSettings() {
    lists := []
    configLists := this.Config.Has("BLOCKLISTS") ? this.Config["BLOCKLISTS"] : Map()
    for source in [configLists, WindowLists.BUILT_IN] {
      for listName, listText in source {
        windowTexts := []
        for pattern in WindowPatterns.ParseList(listText)
          windowTexts.Push(pattern.kind ":" pattern.text)
        list := Map("name", "" listName, "windows", windowTexts, "usedBy", WindowLists.FIXED.Get("" listName, ""))
        if (source = WindowLists.BUILT_IN)
          list["usedBy"] := "Built in: windows of Windows itself. They come with the app and cannot change.", list["builtIn"] := true
        lists.Push(list)
      }
    }
    return lists
  }

  ; Adds a list (oldName "") or saves another name and other windows. A new name goes to every hotkey that uses the list, in the same save.
  SaveWindowList(oldName, name, windowsJson) {
    oldName := Trim("" oldName)
    name := Trim("" name)
    lists := this._windowLists()
    if (WindowLists.BUILT_IN.Has(oldName))
      return this._jsonAtomicResult(false, "This list is built in and cannot change.")
    if (oldName != "" && !lists.Has(oldName))
      return this._jsonAtomicResult(false, "This list does not exist any more: " oldName)
    if (oldName != "" && WindowLists.FIXED.Has(oldName) && !(name == oldName))
      return this._jsonAtomicResult(false, "This list keeps its name. " WindowLists.FIXED[oldName])
    if (oldName != "")
      lists.Delete(oldName)
    windowTexts := 0
    try windowTexts := jsongo.Parse("" windowsJson)
    written := windowTexts is Array ? WindowLists.Write(windowTexts) : {text: "", problem: "The windows of the list could not be read."}
    problem := WindowLists.NameProblem(name, lists)
    if (problem = "")
      problem := written.problem
    if (problem != "")
      return this._jsonAtomicResult(false, problem)
    lists[name] := written.text
    return this._saveWindowLists(lists, oldName = "" ? name : oldName, name)
  }

  ; Deletes a list, also from the exclusions of hotkeys. An action text keeps the name: a list that does not exist has no windows.
  DeleteWindowList(name) {
    name := Trim("" name)
    lists := this._windowLists()
    if (WindowLists.BUILT_IN.Has(name))
      return this._jsonAtomicResult(false, "This list is built in and cannot be deleted.")
    if (!lists.Has(name))
      return this._jsonAtomicResult(false, "This list does not exist any more: " name)
    if (WindowLists.FIXED.Has(name))
      return this._jsonAtomicResult(false, "This list cannot be deleted. " WindowLists.FIXED[name])
    lists.Delete(name)
    return this._saveWindowLists(lists, name, "")
  }

  _windowLists() {
    lists := Map()
    if (this.Config.Has("BLOCKLISTS")) {
      for listName, listText in this.Config["BLOCKLISTS"]
        lists["" listName] := "" listText
    }
    return lists
  }

  ; Saves the lists and the hotkeys that use changedName, which is newName now ("" when it is deleted). Then it binds these hotkeys again, because a condition holds the windows it was made with.
  _saveWindowLists(lists, changedName, newName) {
    entries := this._hotkeyEntriesFromConfig()
    changedEntries := []
    definitionOf := (actionName) => this._actionRegistry.Get(actionName, 0)
    for entry in entries {
      isUsed := false
      if (value := HotkeyExclusions.Read(entry["exclusions"]).value) {
        listNames := []
        for listName in value["lists"] {
          isUsed := isUsed || listName == changedName
          if (!(listName == changedName))
            listNames.Push(listName)
          else if (newName != "")
            listNames.Push(newName)
        }
        if (isUsed && !(newName == changedName)) {
          value["lists"] := listNames
          entry["exclusions"] := HotkeyExclusions.Write(value)
        }
      }
      if (newName != "" && !(newName == changedName)) {
        actionText := WindowLists.RenameInAction(entry["action"], changedName, newName, definitionOf)
        isUsed := isUsed || !(actionText == entry["action"])
        entry["action"] := actionText
      }
      if (isUsed)
        changedEntries.Push(entry)
    }
    this.Config["BLOCKLISTS"] := lists
    if (changedEntries.Length)
      this._saveHotkeyEntries(entries)
    this.Config.Save()
    runHotkeyActionFn := this._runHotkeyAction.Bind(this)
    for entry in changedEntries {
      this._unbindAssignedHotkeyByRaw(entry["hotKey"])
      this.BindHotkey(entry["hotKey"], runHotkeyActionFn, entry["action"], , entry["exclusions"])
    }
    this.outputDebugLine(AKApp.LOG_NOTICE, (newName = "" ? "Window list deleted: " : "Window list saved: ") (newName = "" || newName == changedName ? changedName : changedName " -> " newName), Map("source", "hotkeys"))
    return this._jsonAtomicResult(true, "", Map("windowLists", this.GetWindowListsForSettings(), "hotkeys", this.GetHotkeysForSettings()))
  }

  ; Open programs for "Add open window". It only reads.
  GetOpenWindowsForSettings() {
    try return this._jsonAtomicResult(true, "", Map("windows", WindowPatterns.Programs(this._windows.OpenWindows())))
    catch Error as readError
      return this._jsonAtomicResult(false, "The open windows could not be read: " readError.Message)
  }

  ; --- Key layout: hotkeys follow keys that a plugin changed ---
  ; The provider has IsKeyLayoutActive(), NativeVariants(universalHotkey), ReleaseVariants(variants), OnTranslatedHotkey(variant)
  ; and LogicalHotkey(recordedHotkey). Register it before hotkeys are bound; it calls RebindAllHotkeys after its rules change.
  RegisterKeyLayout(provider) {
    if (IsObject(this._keyLayout) && this._keyLayout != provider)
      throw Error("The app already has a key layout")
    this._keyLayout := provider
    return true
  }

  UnregisterKeyLayout(provider) {
    if (!IsObject(this._keyLayout) || this._keyLayout != provider)
      return false
    this._keyLayout := 0
    return true
  }

  ; The hotkey as the user recorded it, in logical keys: on swapped buttons the physical XButton1 records as XButton2.
  LogicalHotkeyForRecording(hotkeyText) {
    if (!IsObject(this._keyLayout))
      return hotkeyText
    try return this._keyLayout.LogicalHotkey(hotkeyText)
    return hotkeyText
  }

  _keyLayoutVariants(universalHotkey) {
    try {
      if (!this._keyLayout.IsKeyLayoutActive())
        return 0
      return this._keyLayout.NativeVariants(universalHotkey)
    } catch Error as layoutError {
      this.outputDebugLine(AKApp.LOG_ERROR, "Key layout failed for " universalHotkey ", the hotkey stays on its own key: " layoutError.Message, Map("source", "hotkeys"))
      return 0
    }
  }

  ; Registers one native hotkey per variant, each in its own HotIf condition. All or nothing: a failure turns the others off again.
  _bindHotkeyVariants(hkDef, variants, HandlerFn, Options, debugText) {
    bound := []
    for variant in variants {
      condition := variant.Get("condition", 0)
      handler := ObjBindMethod(this, "_runTranslatedHotkey", hkDef['universal'], HandlerFn, variant)
      try {
        this._nativeHotkey(condition, variant["name"], handler, Options)
        bound.Push(variant)
      } catch Error as err {
        for done in bound
          this._turnOffNativeVariant(done)
        try this._keyLayout.ReleaseVariants(variants)
        errorText := "ERROR: " debugText " as " variant["name"] " FAILED: " err.Message
        this.outputDebugLine(AKApp.LOG_ERROR, errorText, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys")))
        return errorText
      }
    }
    hkDef['variants'] := variants
    this._assignedHotkeys[hkDef['universal']] := hkDef
    names := ""
    for variant in variants
      names .= (names = "" ? "" : ", ") variant["name"]
    this.outputDebugLine(AKApp.LOG_DEBUG, debugText " OK on " names)
    return 0
  }

  ; Calls Hotkey(...) in its own HotIf condition, 0 for every window. Windows finds a hotkey only with the same condition object, also to turn it off.
  _nativeHotkey(condition, params*) {
    if (IsObject(condition))
      HotIf(condition)
    else HotIf()
    try Hotkey(params*)
    finally HotIf()
  }

  _turnOffNativeVariant(variant) {
    this._nativeHotkey(variant.Get("condition", 0), variant["name"], "Off")
  }

  ; Runs the action of a moved hotkey. A_ThisHotkey is the physical name; _translatedRuns gives the configured hotkey back while it runs.
  _runTranslatedHotkey(universalHotkey, handlerFn, variant, params*) {
    try this._keyLayout.OnTranslatedHotkey(variant)
    catch Error as layoutError
      this.outputDebugLine(AKApp.LOG_ERROR, "Key layout failed before " universalHotkey ": " layoutError.Message, Map("source", "hotkeys"))
    native := A_ThisHotkey
    previous := this._translatedRuns.Get(native, "")
    this._translatedRuns[native] := universalHotkey
    try return handlerFn(params*)
    finally {
      if (previous = "")
        this._translatedRuns.Delete(native)
      else this._translatedRuns[native] := previous
    }
  }

  _overviewRightButtonHotIf(hotkeyText) {
    if (!RegExMatch(hotkeyText, "i)(?:^|[\s~*$<>!^+#&])RButton(?=\s|$)") || !this._addedLibs.Has("SyntheticWorkspaces"))
      return 0
    plugin := this._addedLibs["SyntheticWorkspaces"]
    return HasMethod(plugin, "GetOverviewRightButtonContext") ? plugin.GetOverviewRightButtonContext() : 0
  }

  RegisterInputRouter(router, bindingOwner, refreshCallback) {
    if (IsObject(this.InputRouter) && this.InputRouter != router)
      throw Error("The app already has an input router")
    this.InputRouter := router
    this._inputBindingOwner := bindingOwner
    this._inputBindingsRefresh := refreshCallback
    router.SetBlocked("hotkey-recording", this._inputRecording)
    for hotkeyText, hotkeyDefinition in this._assignedHotkeys.Clone() {
      if (bindingOwner.Call(hotkeyDefinition["original"]))
        this._turnOffHotkey(hotkeyText)
    }
    return true
  }

  UnregisterInputRouter(router) {
    if (!IsObject(this.InputRouter) || this.InputRouter != router)
      return false
    this.InputRouter := 0
    this._inputBindingOwner := 0
    this._inputBindingsRefresh := 0
    return true
  }

  IsHotkeyOwnedByInputRouter(hotkeyText) {
    return IsObject(this._inputBindingOwner) && !!this._inputBindingOwner.Call(hotkeyText)
  }

  SetInputRecording(active) {
    this._inputRecording := !!active
    if (IsObject(this.InputRouter))
      this.InputRouter.SetBlocked("hotkey-recording", this._inputRecording)
    if (!this._inputRecording)
      this._refreshRoutedInputBindings()
  }

  IsInputRoutingBlocked() {
    return this._inputRecording || A_IsSuspended
  }

  _refreshRoutedInputBindings() {
    if (IsObject(this._inputBindingsRefresh))
      this._inputBindingsRefresh.Call()
  }

  RunAction(ActionString) {
    actionInfo := this._parseActionInfo(ActionString)
    actionHandler := this._getActionHandler(actionInfo.fnName)
    return this._callActionHandler(actionHandler, actionInfo.params, ActionString, this._getCurrentHotkeyLabel())
  }

  RunActionWithResult(ActionString, notifyOnError:=true, parameters?) {
    actionInfo := this._parseActionInfo(ActionString)
    if (IsSet(parameters))
      actionInfo.params := parameters
    if (actionInfo.fnName = "") {
      actionError := Error("Action cannot be empty")
      this._handleActionError(actionError, ActionString, "core", notifyOnError)
      return Map("ok", false, "error", actionError.Message, "errorType", Type(actionError))
    }
    if (!this._actionExists(actionInfo.fnName)) {
      this._reportUnknownAction(actionInfo.fnName, notifyOnError)
      return Map("ok", false, "error", this._unknownActionMessage(actionInfo.fnName), "errorType", "Error")
    }
    actionHandler := this._getActionHandler(actionInfo.fnName)
    executionResult := this._callActionHandlerWithResult(actionHandler, actionInfo.params, ActionString, this._getCurrentHotkeyLabel(), notifyOnError)
    if (executionResult["ok"] && executionResult["value"] is Map && executionResult["value"].Has("ok"))
      return executionResult["value"]
    return executionResult
  }

  IsActionAvailable(ActionString) {
    actionInfo := this._parseActionInfo(ActionString)
    return actionInfo.fnName != "" && this._actionExists(actionInfo.fnName)
  }

  ; Checks the name, the values and the nested actions of an action text. Each problem is Map("parameter", name or "", "path", "outer.inner", "message").
  ; parameters are separate values in order, as in RunActionWithResult.
  GetActionProblems(ActionString, parameters?) {
    actionInfo := this._parseActionInfo(ActionString)
    if (actionInfo.fnName = "")
      return [Map("parameter", "", "path", "", "message", "Action cannot be empty")]
    if (!this._actionExists(actionInfo.fnName))
      return [Map("parameter", "", "path", "", "message", this._unknownActionMessage(actionInfo.fnName))]
    return IsSet(parameters) ? this._actionArgumentProblems(actionInfo.fnName, parameters) : this._actionArgumentProblems(actionInfo.fnName, actionInfo.params, actionInfo.problems)
  }

  GetAvailableActionNames() {
    actionNames := []
    for actionName, actionDefinition in this.AvailableActions
      actionNames.Push(actionName)
    return actionNames
  }

  GetAvailableActionDefinitions() {
    definitions := []
    for actionName in this.GetAvailableActionNames() {
      if (!this._actionRegistry.Has(actionName))
        continue
      definition := this._actionRegistry[actionName].Clone()
      definition["params"] := definition.Get("params", []).Clone()
      definitions.Push(definition)
    }
    return definitions
  }

  GetConfigFilePath() {
    return this._configFile
  }

  IsWindowBlocklisted(hwnd:=0, method:='') {
    windowClass := GetWindowClass(hwnd)
    
    ; Check named blocklist if method maps to one
    if (RegExMatch(method, '(\w+)\.\w+\.(\S+)', &match)) {
      actionName := match[1]
    }

    ; Check the legacy global blocklist. A window that closes at this moment has an empty class, and InStr does not accept an empty string.
    isBlocklisted := windowClass != "" && (InStr(this.Config.GENERAL.BlocklistGlobalWindowClasses, windowClass, false) != 0)

    ; Also check the named "Global" blocklist
    if (!isBlocklisted)
      isBlocklisted := this.IsInBlocklist('Global', hwnd)

    if (isBlocklisted) this.outputDebugLine(AKApp.LOG_TRACE, ((isBlocklisted) ? "BLOCKLISTED " : "OK ") '' windowClass " hwnd=" hwnd)
    return isBlocklisted
  }

  ; Check if a window matches any pattern in a named blocklist.
  ; Blocklists are defined in [BLOCKLISTS] config section.
  ; Pattern formats: "ClassName", "class:ClassName", "exe:Process.exe", "path:substring", "title:substring" (WindowPatterns.ahk)
  IsInBlocklist(blocklistName, hwnd:=0) {
    if (!((listText := this._windowListText(blocklistName)) is String))
      return false
    return WindowPatterns.Matches(WindowPatterns.ParseList(listText), hwnd ? hwnd : this._windows.UnderCursor(), this._windows)
  }

  ; The windows of a built-in list or of a list of [BLOCKLISTS], or 0 when there is no such list.
  _windowListText(listName) {
    if (WindowLists.BUILT_IN.Has(listName))
      return WindowLists.BUILT_IN[listName]
    return this.Config.Has("BLOCKLISTS") && this.Config["BLOCKLISTS"].Has(listName) ? "" this.Config["BLOCKLISTS"][listName] : 0
  }


  _setTimer(method, period) {
    fn := this.%method%.bind(this)
    SetTimer(fn,period)
    return &fn ; TODO: make fns to delete timers
  }

  _toolTipOff() {
    for idx, val in this._toolTipIdsArr {
      if (val > 0 && A_TickCount >= val) {
        this._hideToolTip(idx)
      }
    }
  }

  _hideToolTip(idx) {
    if (this._toolTipGuis.Has(idx))
      try this._toolTipGuis[idx].gui.Hide()
    this._toolTipIdsArr[idx] := 0
  }

  _destroyToolTip(idx) {
    if (this._toolTipGuis.Has(idx)) {
      try this._toolTipGuis[idx].gui.Destroy()
      this._toolTipGuis.Delete(idx)
    }
    this._toolTipIdsArr[idx] := 0
  }

  _clampToolTipPosition(&x, &y, width, height) {
    monitorIndex := WindowInfo.MonitorAt(x, y) || MonitorGetPrimary()
    MonitorGetWorkArea(monitorIndex, &left, &top, &right, &bottom)
    x := Max(left, Min(x, right - width))
    y := Max(top, Min(y, bottom - height))
  }

  _normalizeToolTipPosition(&x, &y) {
    if (x = -1 || y = -1) {
      point := Buffer(8, 0)
      DllCall("GetCursorPos", "Ptr", point.Ptr)
      if (x = -1)
        x := NumGet(point, 0, "Int") + 16
      if (y = -1)
        y := NumGet(point, 4, "Int") + 16
      return
    }

    activeHwnd := WinExist("A")
    if (!activeHwnd || A_CoordModeToolTip = "Screen")
      return

    if (A_CoordModeToolTip = "Client") {
      point := Buffer(8, 0)
      NumPut("Int", x, "Int", y, point)
      if (DllCall("ClientToScreen", "Ptr", activeHwnd, "Ptr", point.Ptr)) {
        x := NumGet(point, 0, "Int")
        y := NumGet(point, 4, "Int")
      }
      return
    }

    if (A_CoordModeToolTip = "Window") {
      WinGetPos(&windowX, &windowY,,, "ahk_id " activeHwnd)
      x += windowX
      y += windowY
    }
  }

  _getFreeTooltipId() {
    closestIdx := 1
    closestVal := A_TickCount + 10000
    for idx, val in this._toolTipIdsArr {
      if val = 0
        return idx
      if (closestVal > val) {
        closestVal := val
        closestIdx := idx
      }
    }
    return closestIdx
  }

  _initGUI() {
    this.GUI :=  AKGui(this)
  }

  _unbindAssignedHotkeyByAction(actionName) {
    target := Trim("" actionName)
    if (target = "")
      return

    toDelete := []
    for hotkey, hkDef in this._assignedHotkeys {
      if (!IsObject(hkDef) || !hkDef.Has("action"))
        continue
      if ("" hkDef["action"] != target)
        continue
      toDelete.Push(hotkey)
    }

    for hotkey in toDelete
      this._turnOffHotkey(hotkey)
  }

  _rebindControlHotkeys() {
    this._unbindAssignedHotkeyByAction("ReloadApp")
    this._unbindAssignedHotkeyByAction("ToggleAppSuspend")
    this._bindControlHotkeys()
  }

  _bindControlHotkeys(overviewPointerOnly:=false) {
    for settingName, actionName in Map("ReloadAppHotkey", "ReloadApp", "SuspendAppHotkey", "ToggleAppSuspend") {
      if (!this.AvailableActions.Has(actionName))
        this._registerAction(this, actionName, "", actionName)
      hotkeyText := this.Config.GENERAL.%settingName%
      if (hotkeyText = "")
        continue
      if (overviewPointerOnly) {
        if (!IsObject(this._overviewRightButtonHotIf(hotkeyText)))
          continue
        assignedName := convertToUniversalVkHotkey(hotkeyText)
        if (this._assignedHotkeys.Has(assignedName)) {
          if (this._assignedHotkeys[assignedName].Has("hotIf"))
            continue
          this._turnOffHotkey(assignedName)
          if (this._assignedHotkeys.Has(assignedName))
            continue
        }
      }
      this.BindHotkey(hotkeyText, this.%actionName%.Bind(this), actionName, actionName = "ToggleAppSuspend" ? "On S" : "On") ; FIXME: On S - what is 'S'?
    }
  }

  RegisterTrayMenuExtension(extensionId, title, getItemsFn) {
    extensionIdText := Trim("" extensionId)
    titleText := Trim("" title)
    if (extensionIdText = "")
      throw ValueError("Tray menu extension ID cannot be empty")
    if (titleText = "")
      throw ValueError("Tray menu extension title cannot be empty")
    if (!IsObject(getItemsFn) || !HasMethod(getItemsFn, "Call"))
      throw TypeError("Tray menu extension item provider must be callable")

    this._trayMenuExtensions[extensionIdText] := Map("title", titleText, "getItemsFn", getItemsFn, "menu", 0, "childMenus", [])
    if (this._trayMenuReady)
      this._initTrayMenu()
    return true
  }

  RefreshTrayMenuExtension(extensionId) {
    extensionIdText := Trim("" extensionId)
    if (!this._trayMenuExtensions.Has(extensionIdText))
      return false
    return this._rebuildTrayMenuExtension(extensionIdText)
  }

  _initTrayMenu() {
    trayMenu:= A_TrayMenu
    trayMenu.Delete()
    this._trayMenuExtensionHandles := Map()
    fn := this._trayMenuHandler.bind(this)
    if (this.debugLevel = 0)
      trayMenu.Delete() ; V1toV2: not 100% replacement of NoStandard, Only if NoStandard is used at the beginning
    TraySetIcon(this.TrayIconDefault, "1")
    ; this.runMenuHooks() ; TODO
    trayMenu.Add("KeyHistory", fn)
    trayMenu.Add("Test", fn)
    trayMenu.Add()
    trayMenu.Add("Settings", fn)
    if (this._trayMenuExtensions.Count) {
      trayMenu.Add()
      for extensionId, extension in this._trayMenuExtensions {
        extensionMenu := Menu()
        extension["menu"] := extensionMenu
        extension["childMenus"] := []
        trayMenu.Add(StrReplace(extension["title"], "&", "&&"), extensionMenu)
        this._rebuildTrayMenuExtension(extensionId)
      }
    }
    this._trayActionByLabel := Map()
    for actionName, actionDescriptor in this._actionRegistry {
      trayLabel := actionDescriptor.Get("trayLabel", "")
      if (trayLabel = "")
        continue
      if (this._trayActionByLabel.Has(trayLabel)) {
        this.outputDebugLine(AKApp.LOG_WARNING, "Duplicate tray action label skipped: " trayLabel, Map("source", "tray"))
        continue
      }
      this._trayActionByLabel[trayLabel] := actionName
    }
    if (this._trayActionByLabel.Count) {
      trayMenu.Add()
      for trayLabel, actionName in this._trayActionByLabel
        trayMenu.Add(trayLabel, fn)
    }
    trayMenu.Add()
    trayMenu.Add("Reload", fn)
    trayMenu.Add("Disable", fn)
    trayMenu.Add()
    trayMenu.Add("Exit", fn)
    this._trayMenuReady := true
    this._ensureTrayMenuOpenHook()
  }

  _ensureTrayMenuOpenHook() {
    if (IsObject(this._trayMenuOpenFn))
      return
    this._trayMenuOpenFn := this._handleTrayMenuOpening.Bind(this)
    OnMessage(AKApp.WM_INITMENUPOPUP, this._trayMenuOpenFn)
  }

  _handleTrayMenuOpening(menuHandle, *) {
    if (this._trayMenuExtensionHandles.Has(menuHandle))
      this._rebuildTrayMenuExtension(this._trayMenuExtensionHandles[menuHandle])
  }

  _rebuildTrayMenuExtension(extensionId) {
    if (!this._trayMenuExtensions.Has(extensionId))
      return false
    extension := this._trayMenuExtensions[extensionId]
    extensionMenu := extension["menu"]
    if (!IsObject(extensionMenu))
      return false

    extensionMenu.Delete()
    extension["childMenus"] := []
    try items := extension["getItemsFn"].Call()
    catch Error as menuError {
      this.outputDebugLine(AKApp.LOG_ERROR, "Tray menu extension failed: " extensionId " - " menuError.Message, Map("source", "tray"))
      items := []
    }

    addedCount := items is Array ? this._addTrayMenuItems(extensionMenu, items, extension["childMenus"]) : 0
    if (addedCount = 0)
      this._addDisabledTrayMenuItem(extensionMenu, "No items")
    this._trayMenuExtensionHandles[extensionMenu.Handle] := extensionId
    return true
  }

  _addTrayMenuItems(targetMenu, items, childMenus) {
    addedCount := 0
    for item in items {
      if (!(item is Map))
        continue
      if (item.Get("separator", false)) {
        targetMenu.Add()
        addedCount += 1
        continue
      }

      label := Trim("" item.Get("label", ""))
      if (label = "")
        continue
      displayLabel := StrReplace(label, "&", "&&")
      if (item.Has("items") && item["items"] is Array) {
        childMenu := Menu()
        childMenus.Push(childMenu)
        childCount := this._addTrayMenuItems(childMenu, item["items"], childMenus)
        if (childCount = 0)
          this._addDisabledTrayMenuItem(childMenu, "No items")
        targetMenu.Insert("", displayLabel, childMenu)
      } else {
        callback := item.Get("callback", this._ignoreTrayMenuItem.Bind(this))
        if (!IsObject(callback) || !HasMethod(callback, "Call"))
          callback := this._ignoreTrayMenuItem.Bind(this)
        targetMenu.Insert("", displayLabel, callback)
      }

      addedCount += 1
      itemPosition := addedCount "&"
      if (!item.Get("enabled", true))
        targetMenu.Disable(itemPosition)
      if (item.Get("checked", false))
        targetMenu.Check(itemPosition)
    }
    return addedCount
  }

  _addDisabledTrayMenuItem(targetMenu, label) {
    targetMenu.Insert("", StrReplace(label, "&", "&&"), this._ignoreTrayMenuItem.Bind(this))
    targetMenu.Disable("1&")
  }

  _ignoreTrayMenuItem(*) {
  }

  _trayMenuHandler(ItemName, ItemPos, TheMenu) {
    if (this._trayActionByLabel.Has(ItemName)) {
      this.RunAction(this._trayActionByLabel[ItemName])
      return
    }
    switch (ItemName) {
      case "Test":
        this.TestActions()
        return
      case "KeyHistory":
        KeyHistory
        return
      case "Settings":
        this.GUI.ShowSettings()
        return
      case "Reload":
        this.ReloadApp()
        return
      case "Disable":
        this.ToggleAppSuspend()
        return
      case "Exit":
        ExitApp
        return
      Default:
        this.ShowInfo("no action for " ItemName)
        return
    }
  }

  _initLaunchMenu() {
    static WM_TRAYMESSAGE := 0x404

    static WM_MOUSEMOVE   := 0x200
    static WM_LBUTTONDOWN := 0x201
    static WM_LBUTTONUP   := 0x202
    static WM_RBUTTONDOWN := 0x204
    static WM_RBUTTONUP   := 0x205
    static WM_MBUTTONDOWN := 0x207
    static WM_MBUTTONUP   := 0x208

    this.MyMenu := Menu()
    this.DropGui := Gui("+AlwaysOnTop -Caption +ToolWindow", "DropTarget")
    fn := this._launchMenuHandler.bind(this)

    this.MyMenu.Add("Item 1", fn)
    this.MyMenu.Add("Item 2", fn)
    this.MyMenu.Add()

    Submenu1 := Menu()
    Submenu1.Add("Item A", fn)
    Submenu1.Add("Item B", fn)

    this.MyMenu.Add("My Submenu", Submenu1)

    this.MyMenu.Add()
    this.MyMenu.Add("Item 3", fn)

    ; Create invisible drag target GUI
    this.DropGui.OnEvent("DropFiles", this._handleDrop.bind(this))
    this.DropGui.Show("w100 h100 x99 y99") ; Invisible, off-screen

    OnMessage(WM_TRAYMESSAGE, _trayIconMouseEventHandler)
    _trayIconMouseEventHandler(wParam, lParam, nMsg, hwnd) {
      switch (lParam) {
        case WM_LBUTTONUP:
          this.MyMenu.Show()
          return 1
      }
    }
  }

  _handleDrop(GuiObj, Ctrl, FileArray, X, Y) {
    for file in FileArray {
      this.MyMenu.Add(file, this._launchMenuHandler.bind(this))
    }
    this.MyMenu.Show()
  }

  _launchMenuHandler(ItemName, ItemPos, TheMenu) {
    switch (ItemName) {
      case "Test":
        this.TestActions()
        return

      Default:
        this.ShowInfo("no action for " ItemName)
        return
    }
  }

  _initConfig(ConfigFile) {
    ; FileDelete(ConfigFile) ; FIXME: for debug, REMOVE BEFORE RELEASE!

    if !FileExist(ConfigFile) {
      DefaultSettings := ''
      FileAppend(DefaultSettings, ConfigFile)
    }

    this.Config := IniFile(ConfigFile)

    if (!this.Config.Has("GENERAL"))
      this.Config.GENERAL := {} 
    ProcessGeneralConfigSection(this.Config.GENERAL)
    this.Debug(Integer(this.Config.GENERAL.DebugLevel))
    AKBase.SetLogFile(this.Config.GENERAL.LogToFile, A_ScriptDir "\logs")
    AKBase.ConfigureNotifications(this.Config.GENERAL)
    
    if (!this.Config.Has("THEME"))
      this.Config.THEME := {} 
    ProcessThemeConfigSection(this.Config.THEME)
    
    if (!this.Config.Has("BLOCKLISTS"))
      this.Config.BLOCKLISTS := GetDefaultWindowLists()
    ProcessBlocklistsConfigSection(this.Config.BLOCKLISTS)

    if (!this.Config.Has("HOTKEYS")) {
      this.Config.HOTKEYS := GetDefaultHotkeysConfig()
      this._saveExclusions(GetDefaultHotkeyExclusions())
    }

    this.outputDebugLine(AKApp.LOG_INFO, "Config loaded from " ConfigFile, Map("source", "core"))
  }

  ApplyEncodedSettings(generalEncoded, disabledPlugins, pluginConfigEncoded, hotkeysEncoded:="") {
    cfg := this.Config
    oldDisabledPlugins := cfg.GENERAL.DisabledPlugins

    if (!this._applyEncodedHotkeysConfig("" hotkeysEncoded))
      return false
    this._applyEncodedGeneralConfig("" generalEncoded)
    cfg.GENERAL.DisabledPlugins := "" disabledPlugins
    this._applyEncodedPluginConfig("" pluginConfigEncoded)

    cfg.Save()
    this.ApplySettings(oldDisabledPlugins)
  }

  ApplySettingsPayload(jsonPayload) {
    payloadText := "" jsonPayload
    if (Trim(payloadText) = "")
      return

    try payload := jsongo.Parse(payloadText)
    catch as err {

      this.outputDebugLine(AKApp.LOG_WARNING, "Invalid JSON settings payload: " err.Message)
      this.outputDebugLine(AKApp.LOG_DEBUG, payloadText)
      return
    }

    if (!IsObject(payload) || !(payload is Map)) {
      this.outputDebugLine(AKApp.LOG_WARNING, "Invalid settings payload object")
      return
    }

    cfg := this.Config
    oldDisabledPlugins := cfg.GENERAL.DisabledPlugins

    if (payload.Has("hotkeys") && payload["hotkeys"] is Array && !this._applyHotkeysObject(payload["hotkeys"]))
      return false

    if (payload.Has("general") && IsObject(payload["general"]) && payload["general"] is Map)
      this._applyGeneralConfigObject(payload["general"])

    if (payload.Has("disabledPlugins") && payload["disabledPlugins"] is Array) {
      parts := []
      for item in payload["disabledPlugins"] {
        name := Trim("" item)
        if (name != "")
          parts.Push(name)
      }
      cfg.GENERAL.DisabledPlugins := Join(parts, ",")
    }

    if (payload.Has("pluginConfigs") && IsObject(payload["pluginConfigs"]) && payload["pluginConfigs"] is Map)
      this._applyPluginConfigObject(payload["pluginConfigs"])

    cfg.Save()
    this.ApplySettings(oldDisabledPlugins)
    return true
  }

  _jsonAtomicResult(ok := true, error := "", extra := 0) {
    result := Map("ok", !!ok)
    if (!ok && error != "")
      result["error"] := "" error
    if (IsObject(extra) && extra is Map) {
      for k, v in extra {
        result[k] := v
      }
    }
    return jsongo.Stringify(result)
  }

  _parseAtomicValue(payload) {
    payloadText := "" payload
    try return jsongo.Parse(payloadText)
    catch {
      return payloadText
    }
  }

  _findPluginInstanceById(pluginId) {
    pluginIdText := Trim("" pluginId)
    if (pluginIdText = "")
      return 0

    if (this._addedLibs.Has(pluginIdText))
      return this._addedLibs[pluginIdText]

    for className, instance in this._addedLibs {
      desc := instance.__GetPluginDescriptor()
      if (desc && desc.Has("plugin") && desc["plugin"].Has("id") && ("" desc["plugin"]["id"] = pluginIdText))
        return instance
    }
    return 0
  }

  GetAutomationsForSettings() {
    pluginInstance := this._findPluginInstanceById("Automations")
    if (!pluginInstance || !HasMethod(pluginInstance, "GetAutomationsJson"))
      return this._jsonAtomicResult(false, "Automations plugin is not loaded")
    return pluginInstance.GetAutomationsJson()
  }

  ; Swap Buttons Handler rules for the settings page. Both return JSON with ok, rules (with errors and warnings per rule), and paused.
  GetSwapRulesForSettings() {
    pluginInstance := this._findPluginInstanceById("SwapButtonsHandler")
    if (!pluginInstance || !HasMethod(pluginInstance, "GetRulesJson"))
      return this._jsonAtomicResult(false, "Swap Buttons Handler plugin is not loaded")
    return pluginInstance.GetRulesJson()
  }

  SaveSwapRulesFromSettings(payload) {
    pluginInstance := this._findPluginInstanceById("SwapButtonsHandler")
    if (!pluginInstance || !HasMethod(pluginInstance, "SaveRulesJson"))
      return this._jsonAtomicResult(false, "Swap Buttons Handler plugin is not loaded")
    try return pluginInstance.SaveRulesJson(payload)
    catch Error as saveError {
      this.outputDebugLine(AKApp.LOG_ERROR, "Saving swap rules failed: " saveError.Message, Map("source", "SwapButtonsHandler", "settingRef", Map("page", "plugin-SwapButtonsHandler")))
      return this._jsonAtomicResult(false, saveError.Message)
    }
  }

  ; Read-only metrics history for the settings page. Works while collection is off, as long as the history file exists.
  GetMetricsHistoryForSettings(requestText) {
    pluginInstance := this._findPluginInstanceById("MetricsLogger")
    if (!pluginInstance || !HasMethod(pluginInstance, "GetHistoryJson"))
      return this._jsonAtomicResult(false, "Metrics Logger plugin is not loaded")
    return pluginInstance.GetHistoryJson(requestText)
  }

  GetDriveVolumesForSettings() {
    pluginInstance := this._findPluginInstanceById("MetricsLogger")
    if (!pluginInstance || !HasMethod(pluginInstance, "GetDriveVolumesJson"))
      return this._jsonAtomicResult(false, "Metrics Logger plugin is not loaded")
    return pluginInstance.GetDriveVolumesJson()
  }

  GetSyntheticWorkspaceSettingsService() {
    if (!IsObject(this._syntheticWorkspaceSettings)) {
      SplitPath(this.GetConfigFilePath(), , &configDirectory)
      if (configDirectory = "")
        configDirectory := A_ScriptDir
      stateStore := SyntheticWorkspaceStateStore(WindowsSyntheticWorkspaceStateFileBackend(configDirectory "\synthetic-workspaces.json"))
      stateStore.Load()
      this._syntheticWorkspaceSettings := SyntheticWorkspaceSettingsService(stateStore)
    }
    return this._syntheticWorkspaceSettings
  }

  GetSyntheticWorkspaceSettingsSnapshot() {
    enabled := !ArrayContains(this._getDisabledPlugins(), "SyntheticWorkspaces")
    loaded := this._addedLibs.Has("SyntheticWorkspaces")
    runtimeStatus := loaded && HasMethod(this._addedLibs["SyntheticWorkspaces"], "GetSettingsRuntimeStatus") ? this._addedLibs["SyntheticWorkspaces"].GetSettingsRuntimeStatus() : Map()
    running := !!runtimeStatus.Get("running", false)
    switchingEnabled := !!runtimeStatus.Get("switchingEnabled", false)
    runtimeFailed := !!runtimeStatus.Get("failed", false)
    loading := enabled && this._syntheticWorkspaceStartupError = "" && (this._pluginStartupStages.Has("SyntheticWorkspaces") || (!loaded && !this._pluginsReadyNotified))
    startupStage := loading ? this._pluginStartupStages.Get("SyntheticWorkspaces", "Waiting for plugin startup") : ""
    snapshot := Map("canEdit", false, "error", "", "workspaces", [])
    if ((enabled || running) && !loading) {
      try snapshot := this.GetSyntheticWorkspaceSettingsService().GetSnapshot()
      catch Error as settingsError {
        try this.outputDebugLine(AKApp.LOG_ERROR, "Workspace settings could not be read: " settingsError.Message, Map("source", "SyntheticWorkspaces"))
        snapshot["error"] := "Workspace settings could not be read. Open Logs for details."
      }
    }
    status := "stopped"
    message := "Synthetic Workspaces is not running. Reload the app to start it."
    if (!enabled && !running) {
      status := "disabled"
      message := "Synthetic Workspaces is turned off. Enable it in Plugins, then reload the app."
    } else if (loading) {
      status := "loading"
      message := "Synthetic Workspaces is starting. " startupStage "."
    } else if (this._syntheticWorkspaceStartupError != "") {
      status := "error"
      message := this._syntheticWorkspaceStartupError
    } else if (running) {
      if (A_IsSuspended) {
        status := "stopped"
        message := "Workspaces are paused while Haribol is suspended."
      } else if (switchingEnabled) {
        status := "running"
        message := "Synthetic Workspaces is running."
      } else {
        status := runtimeFailed ? "error" : "stopped"
        message := runtimeFailed ? "Workspace switching stopped after an error. Restore the windows or reload the app." : "Workspace switching is stopped. Reload the app to start it."
      }
    }
    if (enabled && snapshot["error"] != "") {
      status := "error"
      message := snapshot["error"]
    }
    if (!enabled && running)
      message .= " It will stop after the app reloads."
    if (status = "error" && snapshot["error"] = "")
      snapshot["error"] := message
    snapshot["enabled"] := enabled
    snapshot["loaded"] := loaded
    snapshot["running"] := running
    snapshot["switchingEnabled"] := switchingEnabled
    snapshot["overviewBusy"] := !!runtimeStatus.Get("overviewBusy", false)
    snapshot["windowExclusions"] := runtimeStatus.Get("windowExclusions", Map())
    snapshot["status"] := status
    snapshot["message"] := message
    snapshot["startupStage"] := startupStage
    snapshot["canOpenOverview"] := running && switchingEnabled && !A_IsSuspended && this.IsActionAvailable("ShowSyntheticWorkspaceOverview")
    snapshot["canRestoreWindows"] := running && !A_IsSuspended && this.IsActionAvailable("RestoreAllSyntheticWorkspaceWindows")
    snapshot["actionReason"] := snapshot["canOpenOverview"] && snapshot["canRestoreWindows"] ? "" : (A_IsSuspended ? "Resume Haribol before using workspace actions." : message)
    return snapshot
  }

  SaveSyntheticWorkspaceAppearance(payloadJson) {
    try {
      if (Type(payloadJson) != "String")
        throw ValueError("The workspace settings request must be JSON text.")
      payload := SyntheticWorkspaceStateJsonCodec().Parse(payloadJson)
      if (!(payload is Map) || payload.Count != 3)
        throw ValueError("The workspace settings request needs exactly three fields.")
      for fieldName in ["workspaceId", "customName", "customColor"] {
        if (!payload.Has(fieldName) || Type(payload[fieldName]) != "String")
          throw ValueError("The workspace settings request has an invalid field.")
      }
      result := this.GetSyntheticWorkspaceSettingsService().SaveAppearance(payload)
    } catch Error as settingsError {
      try this.outputDebugLine(AKApp.LOG_WARNING, "Workspace settings were not saved: " settingsError.Message, Map("source", "SyntheticWorkspaces"))
      result := Map("ok", false, "error", "The workspace settings request is not valid. Open Logs for details.")
    }
    return this._syntheticWorkspaceSettingsResult(result)
  }

  ResetSyntheticWorkspaceAppearance(workspaceId) {
    try {
      if (Type(workspaceId) != "String" || workspaceId = "")
        throw ValueError("The workspace ID is required.")
      result := this.GetSyntheticWorkspaceSettingsService().ResetAppearance(workspaceId)
    } catch Error as settingsError {
      try this.outputDebugLine(AKApp.LOG_WARNING, "Workspace settings were not reset: " settingsError.Message, Map("source", "SyntheticWorkspaces"))
      result := Map("ok", false, "error", "The workspace settings could not be reset. Open Logs for details.")
    }
    return this._syntheticWorkspaceSettingsResult(result)
  }

  _syntheticWorkspaceSettingsResult(result, snapshot?) {
    result["settings"] := IsSet(snapshot) ? snapshot : this.GetSyntheticWorkspaceSettingsSnapshot()
    return jsongo.Stringify(result)
  }

  RunSyntheticWorkspaceSettingsAction(command) {
    actions := Map("overview", "ShowSyntheticWorkspaceOverview", "restore", "RestoreAllSyntheticWorkspaceWindows")
    if (Type(command) != "String" || !actions.Has(command))
      return this._jsonAtomicResult(false, "Unknown workspace settings action.")
    snapshot := this.GetSyntheticWorkspaceSettingsSnapshot()
    reason := this._syntheticWorkspaceSettingsActionError(command, snapshot)
    if (reason != "")
      return this._syntheticWorkspaceSettingsResult(Map("ok", false, "error", reason), snapshot)
    result := this.RunActionWithResult(actions[command])
    snapshot := this.GetSyntheticWorkspaceSettingsSnapshot()
    safeResult := Map("ok", !!result["ok"])
    if (!result["ok"]) {
      reason := this._syntheticWorkspaceSettingsActionError(command, snapshot)
      safeResult["error"] := reason != "" ? reason : "The workspace action failed. Open Logs for details."
    }
    return this._syntheticWorkspaceSettingsResult(safeResult, snapshot)
  }

  _syntheticWorkspaceSettingsActionError(command, snapshot) {
    if (!snapshot[command = "overview" ? "canOpenOverview" : "canRestoreWindows"])
      return snapshot["actionReason"]
    return command = "overview" && snapshot["overviewBusy"] ? "Wait for the current workspace action to finish, then try again." : ""
  }

  SaveAutomationsFromSettings(payload) {
    pluginInstance := this._findPluginInstanceById("Automations")
    if (!pluginInstance || !HasMethod(pluginInstance, "SaveAutomationsJson"))
      return this._jsonAtomicResult(false, "Automations plugin is not loaded")
    return pluginInstance.SaveAutomationsJson(payload)
  }

  RunAutomationFromSettings(automationId) {
    return this._runAutomationSettingsCommand("RunAutomation", automationId)
  }

  TestAutomationActionFromSettings(automationId) {
    return this._runAutomationSettingsCommand("TestAutomationAction", automationId)
  }

  EnableAutomationFromSettings(automationId) {
    return this._runAutomationSettingsCommand("EnableAutomation", automationId)
  }

  DisableAutomationFromSettings(automationId) {
    return this._runAutomationSettingsCommand("DisableAutomation", automationId)
  }

  ToggleAutomationFromSettings(automationId) {
    return this._runAutomationSettingsCommand("ToggleAutomation", automationId)
  }

  ShowLowBatteryOsdFromSettings() {
    return this._runAutomationSettingsCommandWithoutParams("ShowLowBatteryOsd")
  }

  ShowTimeUntilSleepFromSettings() {
    return this._runAutomationSettingsCommandWithoutParams("ShowTimeUntilSleep")
  }

  _runAutomationSettingsCommand(methodName, automationId) {
    pluginInstance := this._findPluginInstanceById("Automations")
    if (!pluginInstance || !HasMethod(pluginInstance, methodName))
      return this._jsonAtomicResult(false, "Automations plugin is not loaded")
    try return jsongo.Stringify(pluginInstance.%methodName%(automationId))
    catch Error as commandError
      return this._jsonAtomicResult(false, commandError.Message)
  }

  _runAutomationSettingsCommandWithoutParams(methodName) {
    pluginInstance := this._findPluginInstanceById("Automations")
    if (!pluginInstance || !HasMethod(pluginInstance, methodName))
      return this._jsonAtomicResult(false, "Automations plugin is not loaded")
    try return jsongo.Stringify(pluginInstance.%methodName%())
    catch Error as commandError
      return this._jsonAtomicResult(false, commandError.Message)
  }

  SaveGeneralSetting(key, valuePayload) {
    keyText := Trim("" key)
    if (keyText = "")
      return this._jsonAtomicResult(false, "Missing key")

    typeIndex := this._buildGeneralTypeIndex()
    if (!typeIndex.Has(keyText))
      return this._jsonAtomicResult(false, "Unknown [GENERAL] key: " keyText)

    try {
      rawValue := this._parseAtomicValue(valuePayload)
      valueType := typeIndex[keyText]
      coercedValue := this._coerceConfigValue(rawValue, valueType, true)
      if (TrayIconActions.IsKey(keyText) && (problem := this._trayIconActions.Problem(coercedValue)) != "")
        return this._jsonAtomicResult(false, problem, Map("parameterProblems", this.GetActionProblems(coercedValue)))
      this.Config.GENERAL.%keyText% := coercedValue
      this.Config.Save()
      this.outputDebugLine(AKApp.LOG_DEBUG, "Config written to disk", Map("source", "core"))

      if (keyText = "DebugLevel") {
        debugLevel := Integer(coercedValue)
        this.Debug(debugLevel)
        for className, libObj in this._addedLibs {
          libObj.Debug(this._getPluginDebugLevel(className))
        }
      } else if (keyText = "LogToFile") {
        AKBase.SetLogFile(coercedValue, A_ScriptDir "\logs")
      } else if (keyText = "DarkTheme") {
        this.GUI.ApplyThemeMode()
      } else if (keyText = "UIScalingPercent") {
        this.GUI._applyUIScaling(Integer(coercedValue))
      } else if (keyText = "ReloadAppHotkey" || keyText = "SuspendAppHotkey") {
        this._rebindControlHotkeys()
      }

      this.outputDebugLine(AKApp.LOG_DEBUG, "Setting saved: GENERAL" keyText " = " coercedValue, Map("source", "core", "settingRef", Map("page", "general", "key", keyText)))

      return this._jsonAtomicResult(true)
    } catch as err {
      this.outputDebugLine(AKApp.LOG_WARNING, "Failed saving GENERAL" keyText ": " err.Message, Map("source", "core", "settingRef", Map("page", "general", "key", keyText)))
      return this._jsonAtomicResult(false, err.Message)
    }
  }

  SavePluginSetting(pluginId, key, valuePayload) {
    pluginIdText := Trim("" pluginId)
    keyText := Trim("" key)
    if (pluginIdText = "" || keyText = "")
      return this._jsonAtomicResult(false, "Missing pluginId or key")

    try {
      typeIndex := this._buildPluginTypeIndex()
      pluginTypes := typeIndex.Has(pluginIdText) ? typeIndex[pluginIdText] : 0
      valueType := (pluginTypes && pluginTypes.Has(keyText)) ? pluginTypes[keyText] : "string"

      if (!this.Config.Has(pluginIdText))
        this.Config[pluginIdText] := {}

      rawValue := this._parseAtomicValue(valuePayload)
      coercedValue := this._coerceConfigValue(rawValue, valueType, false)
      this.Config[pluginIdText][keyText] := coercedValue
      this.Config.Save()
      this.outputDebugLine(AKApp.LOG_DEBUG, "Config written to disk", Map("source", "core"))

      pluginInstance := this._findPluginInstanceById(pluginIdText)
      if (pluginInstance && HasMethod(pluginInstance, "OnConfigChanged")) {
        try pluginInstance.OnConfigChanged(keyText, coercedValue)
      }

      this.outputDebugLine(AKApp.LOG_DEBUG, "Setting saved: " pluginIdText "." keyText " = " coercedValue, Map("source", pluginIdText, "settingRef", Map("page", "plugin-" pluginIdText, "key", keyText)))

      return this._jsonAtomicResult(true)
    } catch as err {
      this.outputDebugLine(AKApp.LOG_WARNING, "Failed saving " pluginIdText "." keyText ": " err.Message, Map("source", pluginIdText, "settingRef", Map("page", "plugin-" pluginIdText, "key", keyText)))
      return this._jsonAtomicResult(false, err.Message)
    }
  }

  _hotkeyEntriesFromConfig() {
    entries := []
    if (!this.Config.Has("HOTKEYS"))
      this.Config.HOTKEYS := Map()

    for hk, actionText in this.Config.HOTKEYS {
      entries.Push(Map("hotKey", "" hk, "action", "" actionText, "exclusions", this._savedExclusions(hk)))
    }
    return entries
  }

  GetDefaultActionHotkeys() {
    defaults := Map()
    defaultHotkeys := GetDefaultHotkeysConfig()

    for hotkey, actionText in defaultHotkeys {
      actionInfo := this._parseActionInfo(actionText)
      actionName := Trim("" actionInfo.fnName)
      if (actionName = "")
        continue

      if (!defaults.Has(actionName))
        defaults[actionName] := []
      defaults[actionName].Push("" hotkey)
    }

    return defaults
  }

  ; An entry carries its window exclusions, so they move and go away together with the hotkey.
  _saveHotkeyEntries(entries) {
    parsed := Map()
    exclusions := Map()
    for entry in entries {
      hk := entry.Has("hotKey") ? Trim("" entry["hotKey"]) : ""
      actionText := entry.Has("action") ? Trim("" entry["action"]) : ""
      if (!hk || !actionText)
        continue
      parsed[hk] := actionText
      exclusions[hk] := entry.Get("exclusions", "")
    }
    this.Config.HOTKEYS := parsed
    this._saveExclusions(exclusions)
    this._refreshRoutedInputBindings()
  }

  ; exclusions: hotkey -> JSON text. The section exists only while a hotkey has exclusions.
  _saveExclusions(exclusions) {
    used := Map()
    for hotkeyText, exclusionText in exclusions {
      if (exclusionText != "")
        used[hotkeyText] := exclusionText
    }
    if (used.Count)
      this.Config["HOTKEY_EXCLUSIONS"] := used
    else if (this.Config.Has("HOTKEY_EXCLUSIONS"))
      this.Config.Delete("HOTKEY_EXCLUSIONS")
  }

  ; The exclusions of a save from the settings page. "" keeps the saved ones. Returns {text, problem}.
  _newExclusions(exclusions, savedText) {
    if (Trim("" exclusions) = "")
      return {text: savedText, problem: ""}
    read := HotkeyExclusions.Read(exclusions)
    return {text: HotkeyExclusions.Write(read.value), problem: read.problem}
  }

  _turnOffHotkey(hotkeyName) {
    hotkeyText := Trim("" hotkeyName)
    if (!hotkeyText)
      return
    if (this._assignedHotkeys.Has(hotkeyText) && this._assignedHotkeys[hotkeyText].Has("variants")) {
      variants := this._assignedHotkeys[hotkeyText]["variants"]
      failed := ""
      for variant in variants {
        try this._turnOffNativeVariant(variant)
        catch Error as err
          failed .= variant["name"] ": " err.Message " "
      }
      if (failed != "") {
        this.outputDebugLine(AKApp.LOG_DEBUG, "Failed to unbind hotkey " hotkeyText ": " failed, Map("source", "hotkeys"))
        return
      }
      if (IsObject(this._keyLayout))
        try this._keyLayout.ReleaseVariants(variants)
      this._assignedHotkeys.Delete(hotkeyText)
      return
    }
    try {
      this._nativeHotkey(this._assignedHotkeys.Has(hotkeyText) ? this._assignedHotkeys[hotkeyText].Get("hotIf", 0) : 0, hotkeyText, "Off")
      if (this._assignedHotkeys.Has(hotkeyText))
        this._assignedHotkeys.Delete(hotkeyText)
    }
    catch Error as err
      this.outputDebugLine(AKApp.LOG_DEBUG, "Failed to unbind hotkey " hotkeyText ": " err.Message, Map("source", "hotkeys"))
  }

  _findHotkeyEntryIndex(entries, hotKey) {
    hotKeyText := Trim("" hotKey)
    if (!hotKeyText)
      return -1
    wantedUniversal := convertToUniversalVkHotkey(hotKeyText)
    for idx, entry in entries {
      entryHotKey := entry.Has("hotKey") ? Trim("" entry["hotKey"]) : ""
      if (!entryHotKey)
        continue
      if (entryHotKey = hotKeyText || convertToUniversalVkHotkey(entryHotKey) = wantedUniversal)
        return idx - 1
    }
    return -1
  }
  _unbindAssignedHotkeyByRaw(hotKey) {
    hotKeyText := Trim("" hotKey)
    if (!hotKeyText)
      return
    universal := convertToUniversalVkHotkey(hotKeyText)
    if (this._assignedHotkeys.Has(universal))
      this._turnOffHotkey(universal)
    else if (this._assignedHotkeys.Has(hotKeyText))
      this._turnOffHotkey(hotKeyText)
  }

  ; Keys that people need alone for normal work. A hotkey on one of them alone (or Shift with a typing key) takes the key away from every program.
  ; This is the one list of the app: the settings page shows the host's answer, and ui/src/host/riskyHotkeys.ts copies it only for the browser preview.
  static RISKY_KEYS := Map("lbutton", "the left mouse button clicks", "rbutton", "the right mouse button opens menus", "wheelup", "the mouse wheel scrolls", "wheeldown", "the mouse wheel scrolls",
    "space", "you type with it", "enter", "it confirms and starts new lines", "numpadenter", "it confirms and starts new lines", "escape", "it closes and cancels", "tab", "it moves between fields",
    "backspace", "you delete text with it", "delete", "you delete text with it", "up", "you move with it", "down", "you move with it", "left", "you move with it", "right", "you move with it",
    "ctrl", "every shortcut uses it", "lctrl", "every shortcut uses it", "rctrl", "every shortcut uses it", "control", "every shortcut uses it", "lcontrol", "every shortcut uses it", "rcontrol", "every shortcut uses it",
    "shift", "every shortcut uses it", "lshift", "every shortcut uses it", "rshift", "every shortcut uses it", "alt", "every shortcut uses it", "lalt", "every shortcut uses it", "ralt", "every shortcut uses it",
    "lwin", "every shortcut uses it", "rwin", "every shortcut uses it")
  ; Shift with these keys is normal typing and text selection.
  static SHIFT_RISKY_KEYS := Map("space", true, "enter", true, "tab", true, "backspace", true, "delete", true, "up", true, "down", true, "left", true, "right", true, "home", true, "end", true)

  ; Returns why a hotkey is risky, or "" when it is not. Only a key alone is risky, or Shift with a typing key: any other modifier and any "A & B" combination
  ; are safe. A pass-through hotkey (~) is safe, because the program still gets the key. Letters, digits, punctuation and NumPad digits are typing keys.
  static RiskyHotkeyReason(hotKey) {
    text := Trim("" hotKey)
    text := RegExReplace(text, "i)\s+up$")
    if (text = "" || InStr(text, "&") && RegExMatch(text, "\S\s*&\s*\S"))
      return ""
    if (!RegExMatch(text, "^([*~$<>^!+#]*)(.+)$", &parts) || InStr(parts[1], "~"))
      return ""
    modifiers := RegExReplace(parts[1], "[*$<>]")
    keyText := parts[2]
    if (modifiers != "" && RegExReplace(modifiers, "\+") != "")
      return ""
    keyName := ""
    try keyName := GetKeyName(keyText)
    if (keyName = "")
      keyName := keyText
    key := StrLower(keyName)
    typing := StrLen(keyName) = 1 || RegExMatch(key, "^numpad[0-9]$") || key = "numpaddot"
    label := StrLen(keyName) = 1 ? StrUpper(keyName) : keyName
    if (modifiers != "") {
      if (typing || AKApp.SHIFT_RISKY_KEYS.Has(key))
        return "Shift+" label " is normal typing or text selection"
      return ""
    }
    if (typing)
      return label " alone is a key you type with"
    if (AKApp.RISKY_KEYS.Has(key))
      return label " alone is needed in every program: " AKApp.RISKY_KEYS[key]
    return ""
  }
  ; keptHotkey: a hotkey that was already saved (the one being edited or taken). Keeping it is never blocked as risky, so old hotkeys keep working.
  _validateHotkeyEntry(hotKey, actionText, entries, ignoreIndex := -1, allowRiskyHotkeys := false, keptHotkeys := "") {
    problems := []
    hk := Trim("" hotKey)
    actionStr := Trim("" actionText)

    allowDangerous := (allowRiskyHotkeys = true)
    allowText := StrLower(Trim("" allowRiskyHotkeys))
    if (allowText = "1" || allowText = "true")
      allowDangerous := true

    if (!hk)
      problems.Push("Hotkey cannot be empty")
    if (!actionStr)
      problems.Push("Action cannot be empty")

    if (actionStr) {
      for actionProblem in this.GetActionProblems(actionStr)
        problems.Push(actionProblem["message"])
    }

    if (hk) {
      hkUniversal := convertToUniversalVkHotkey(hk)
      for idx, entry in entries {
        if ((idx - 1) = ignoreIndex)
          continue
        existing := entry.Has("hotKey") ? Trim("" entry["hotKey"]) : ""
        if (!existing)
          continue
        if (convertToUniversalVkHotkey(existing) = hkUniversal) {
          problems.Push("Duplicate hotkey: " hk)
          break
        }
      }
    }

    if (hk && !allowDangerous && (reason := AKApp.RiskyHotkeyReason(hk))) {
      kept := false
      for keptHotkey in StrSplit(keptHotkeys, "`n")
        kept := kept || (Trim(keptHotkey) != "" && convertToUniversalVkHotkey(Trim(keptHotkey)) = convertToUniversalVkHotkey(hk))
      if (!kept)
        problems.Push("Risky hotkey blocked: " reason ". Add a modifier such as Ctrl, turn on Passthrough (~) so programs still get the key, or turn on Allow risky keys in More options to save it anyway.")
    }

    return problems
  }

  ; "problems" are the texts to show. "parameterProblems" are the ones about the action, with the parameter names for the form.
  _hotkeyProblemsResult(problems, action) {
    return this._jsonAtomicResult(false, "Hotkey validation failed", Map("problems", problems, "parameterProblems", Trim("" action) = "" ? [] : this.GetActionProblems(Trim("" action))))
  }

  ; Checks an action text for the settings page. It saves and runs nothing.
  CheckActionForSettings(action) {
    problems := this.GetActionProblems(Trim("" action))
    return this._jsonAtomicResult(problems.Length = 0, "", Map("parameterProblems", problems))
  }

  ; exclusions: JSON text of the windows where the hotkey is off. "" keeps the ones of the old hotkey, empty lists remove them.
  SaveHotkey(oldHotKey, hotKey, action, allowRiskyHotkeys := false, exclusions := "") {
    entries := this._hotkeyEntriesFromConfig()
    oldHotKeyText := Trim("" oldHotKey)
    idx := this._findHotkeyEntryIndex(entries, oldHotKeyText)
    if (idx < 0 || idx >= entries.Length)
      return this._jsonAtomicResult(false, oldHotKeyText ? "Hotkey to replace was not found: " oldHotKeyText : "Missing hotkey to replace")

    problems := this._validateHotkeyEntry(hotKey, action, entries, idx, allowRiskyHotkeys, oldHotKeyText)
    if (problems.Length > 0)
      return this._hotkeyProblemsResult(problems, action)

    oldEntry := entries[idx + 1]
    newExclusions := this._newExclusions(exclusions, oldEntry["exclusions"])
    if (newExclusions.problem != "")
      return this._hotkeyProblemsResult(["Window exclusions: " newExclusions.problem], action)
    runHotkeyActionFn := this._runHotkeyAction.bind(this)

    this._unbindAssignedHotkeyByRaw(oldEntry["hotKey"])
    bindResult := this.BindHotkey(hotKey, runHotkeyActionFn, action, , newExclusions.text)
    if (bindResult != 0) {
      ; restore previous binding if replacement failed
      if (oldEntry.Has("hotKey") && oldEntry.Has("action") && oldEntry["hotKey"] != "" && oldEntry["action"] != "")
        this.BindHotkey(oldEntry["hotKey"], runHotkeyActionFn, oldEntry["action"], , oldEntry["exclusions"])
      return this._jsonAtomicResult(false, "Hotkey bind failed", Map("problems", ["" bindResult]))
    }

    entries[idx + 1] := Map("hotKey", "" hotKey, "action", "" action, "exclusions", newExclusions.text)
    this._saveHotkeyEntries(entries)
    this.Config.Save()
    this.outputDebugLine(AKApp.LOG_DEBUG, "Config written to disk", Map("source", "core"))
    this.outputDebugLine(AKApp.LOG_DEBUG, "Hotkey updated: " oldHotKeyText " -> " hotKey " -> " action, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys", "hotKey", hotKey)))
    return this._hotkeySavedResult(hotKey)
  }

  _hotkeySavedResult(hotKey) {
    return this._jsonAtomicResult(true, "", Map("problems", [], "routed", this.IsHotkeyOwnedByInputRouter(hotKey)))
  }

  RemoveHotkey(hotKey) {
    entries := this._hotkeyEntriesFromConfig()
    hotKeyText := Trim("" hotKey)
    idx := this._findHotkeyEntryIndex(entries, hotKeyText)
    if (idx < 0 || idx >= entries.Length)
      return this._jsonAtomicResult(false, hotKeyText ? "Hotkey to remove was not found: " hotKeyText : "Missing hotkey to remove")

    oldEntry := entries[idx + 1]
    this._unbindAssignedHotkeyByRaw(oldEntry["hotKey"])

    entries.RemoveAt(idx + 1)

    this._saveHotkeyEntries(entries)
    this.Config.Save()
    this.outputDebugLine(AKApp.LOG_DEBUG, "Config written to disk", Map("source", "core"))
    this.outputDebugLine(AKApp.LOG_DEBUG, "Hotkey removed: " hotKeyText, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys", "hotKey", hotKeyText)))
    return this._jsonAtomicResult(true, "", Map("problems", []))
  }

  AddHotkey(hotKey, action, allowRiskyHotkeys := false, exclusions := "") {
    entries := this._hotkeyEntriesFromConfig()
    problems := this._validateHotkeyEntry(hotKey, action, entries, -1, allowRiskyHotkeys)
    if (problems.Length > 0)
      return this._hotkeyProblemsResult(problems, action)

    newExclusions := this._newExclusions(exclusions, "")
    if (newExclusions.problem != "")
      return this._hotkeyProblemsResult(["Window exclusions: " newExclusions.problem], action)

    runHotkeyActionFn := this._runHotkeyAction.bind(this)
    bindResult := this.BindHotkey(hotKey, runHotkeyActionFn, action, , newExclusions.text)
    if (bindResult != 0)
      return this._jsonAtomicResult(false, "Hotkey bind failed", Map("problems", ["" bindResult]))

    entries.Push(Map("hotKey", "" hotKey, "action", "" action, "exclusions", newExclusions.text))
    this._saveHotkeyEntries(entries)
    this.Config.Save()
    this.outputDebugLine(AKApp.LOG_DEBUG, "Config written to disk", Map("source", "core"))
    this.outputDebugLine(AKApp.LOG_DEBUG, "Hotkey added: " hotKey " -> " action, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys", "index", entries.Length - 1)))
    return this._hotkeySavedResult(hotKey)
  }

  ; Moves a hotkey from another action to this action in one step: the other entry loses the hotkey and this action gets it, or nothing changes.
  ; oldHotKey is the current hotkey of this action ("" for a new entry). takeFromHotKey is the entry that has the hotkey now.
  ; The window exclusions of this action move with it, the ones of the other entry go away.
  ReplaceHotkey(oldHotKey, hotKey, action, takeFromHotKey, allowRiskyHotkeys := false, exclusions := "") {
    entries := this._hotkeyEntriesFromConfig()
    oldHotKeyText := Trim("" oldHotKey)
    takeFromText := Trim("" takeFromHotKey)
    takeIdx := this._findHotkeyEntryIndex(entries, takeFromText)
    if (takeFromText = "" || takeIdx < 0 || takeIdx >= entries.Length)
      return this._jsonAtomicResult(false, takeFromText ? "Hotkey to take was not found: " takeFromText : "Missing hotkey to take")
    oldIdx := oldHotKeyText = "" ? -1 : this._findHotkeyEntryIndex(entries, oldHotKeyText)
    if (oldHotKeyText != "" && (oldIdx < 0 || oldIdx >= entries.Length))
      return this._jsonAtomicResult(false, "Hotkey to replace was not found: " oldHotKeyText)

    takenEntry := entries[takeIdx + 1]
    oldEntry := oldIdx >= 0 ? entries[oldIdx + 1] : 0
    candidate := []
    candidateOldIdx := -1
    for idx, entry in entries {
      if (idx - 1 = takeIdx)
        continue
      if (idx - 1 = oldIdx)
        candidateOldIdx := candidate.Length
      candidate.Push(entry)
    }
    problems := this._validateHotkeyEntry(hotKey, action, candidate, candidateOldIdx, allowRiskyHotkeys, oldHotKeyText "`n" takeFromText)
    if (problems.Length > 0)
      return this._hotkeyProblemsResult(problems, action)

    newExclusions := this._newExclusions(exclusions, IsObject(oldEntry) ? oldEntry["exclusions"] : "")
    if (newExclusions.problem != "")
      return this._hotkeyProblemsResult(["Window exclusions: " newExclusions.problem], action)

    runHotkeyActionFn := this._runHotkeyAction.bind(this)
    this._unbindAssignedHotkeyByRaw(takenEntry["hotKey"])
    if (IsObject(oldEntry))
      this._unbindAssignedHotkeyByRaw(oldEntry["hotKey"])
    bindResult := this.BindHotkey(hotKey, runHotkeyActionFn, action, , newExclusions.text)
    if (bindResult != 0) {
      ; Restore both previous bindings, so nothing changes.
      for restoreEntry in [takenEntry, oldEntry] {
        if (IsObject(restoreEntry) && restoreEntry.Has("hotKey") && restoreEntry.Has("action") && restoreEntry["hotKey"] != "" && restoreEntry["action"] != "")
          this.BindHotkey(restoreEntry["hotKey"], runHotkeyActionFn, restoreEntry["action"], , restoreEntry["exclusions"])
      }
      return this._jsonAtomicResult(false, "Hotkey bind failed", Map("problems", ["" bindResult]))
    }

    newEntry := Map("hotKey", "" hotKey, "action", "" action, "exclusions", newExclusions.text)
    if (candidateOldIdx >= 0)
      candidate[candidateOldIdx + 1] := newEntry
    else
      candidate.Push(newEntry)
    this._saveHotkeyEntries(candidate)
    this.Config.Save()
    this.outputDebugLine(AKApp.LOG_DEBUG, "Config written to disk", Map("source", "core"))
    this.outputDebugLine(AKApp.LOG_DEBUG, "Hotkey moved: " takeFromText " (" takenEntry["action"] ") -> " hotKey " -> " action, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys", "hotKey", hotKey)))
    return this._hotkeySavedResult(hotKey)
  }

  TogglePlugin(pluginId, enabled) {
    pluginIdText := Trim("" pluginId)
    if (pluginIdText = "")
      return this._jsonAtomicResult(false, "Missing pluginId")

    enabledText := Trim("" enabled)
    enabledBool := (enabled = true || enabledText = "1" || enabledText = "true")

    disabledPlugins := []
    seen := Map()
    for name in this._getDisabledPlugins() {
      nameText := Trim("" name)
      if (nameText = "" || seen.Has(nameText))
        continue
      seen[nameText] := true
      disabledPlugins.Push(nameText)
    }

    nextDisabled := []
    for name in disabledPlugins {
      if (enabledBool && name = pluginIdText)
        continue
      nextDisabled.Push(name)
    }

    if (!enabledBool && !ArrayContains(nextDisabled, pluginIdText))
      nextDisabled.Push(pluginIdText)

    this.Config.GENERAL.DisabledPlugins := Join(nextDisabled, ",")
    this.Config.Save()
    this.outputDebugLine(AKApp.LOG_DEBUG, "Config written to disk", Map("source", "core"))

    availablePlugins := this._getAvailablePlugins()
    requiredPlugins := []
    for pluginName in availablePlugins {
      if (!ArrayContains(nextDisabled, pluginName))
        requiredPlugins.Push(pluginName)
    }
    this._generateDynamicPlugins(requiredPlugins)
    this.outputDebugLine(AKApp.LOG_INFO, "Plugin " pluginIdText " set to " (enabledBool ? "enabled" : "disabled") " (reload required)", Map("source", pluginIdText, "settingRef", Map("page", "plugins")))

    return this._jsonAtomicResult(true, "", Map("requiresReload", true))
  }

  SetPluginDebugLevel(pluginId, valuePayload) {
    pluginIdText := Trim("" pluginId)
    if (pluginIdText = "")
      return this._jsonAtomicResult(false, "Missing pluginId")

    try {
      rawValue := this._parseAtomicValue(valuePayload)
      level := Integer(rawValue)
      if (level < -1 || level > AKApp.LOG_TRACE)
        return this._jsonAtomicResult(false, "Debug level must be -1 or between 0 and 5")

      if (level = -1) {
        if (this.Config.Has("PLUGIN_DEBUG") && this.Config.PLUGIN_DEBUG.Has(pluginIdText))
          this.Config.PLUGIN_DEBUG.Delete(pluginIdText)
      } else {
        if (!this.Config.Has("PLUGIN_DEBUG"))
          this.Config.PLUGIN_DEBUG := {}
        this.Config.PLUGIN_DEBUG[pluginIdText] := level
      }

      this.Config.Save()
      pluginInstance := this._findPluginInstanceById(pluginIdText)
      if (pluginInstance)
        pluginInstance.Debug(this._getPluginDebugLevel(pluginIdText))

      effectiveLevel := this._getPluginDebugLevel(pluginIdText)
      this.outputDebugLine(AKApp.LOG_INFO, "Plugin " pluginIdText " debug level set to " (level = -1 ? "global (" effectiveLevel ")" : effectiveLevel), Map("source", pluginIdText, "settingRef", Map("page", "plugins")))
      return this._jsonAtomicResult(true, "", Map("effectiveLevel", effectiveLevel))
    } catch as err {
      this.outputDebugLine(AKApp.LOG_WARNING, "Failed saving plugin debug level for " pluginIdText ": " err.Message, Map("source", pluginIdText, "settingRef", Map("page", "plugins")))
      return this._jsonAtomicResult(false, err.Message)
    }
  }

  _applyGeneralConfigObject(generalObj) {
    if (!IsObject(generalObj) || !(generalObj is Map))
      return

    cfg := this.Config
    if (!cfg.Has("GENERAL"))
      cfg.GENERAL := {}

    typeIndex := this._buildGeneralTypeIndex()
    for key, rawValue in generalObj {
      keyText := "" key
      if (!typeIndex.Has(keyText)) {
        this.outputDebugLine(AKApp.LOG_WARNING, "Unknown [GENERAL] config key: " . keyText)
        continue
      }
      valueType := typeIndex[keyText]
      cfg.GENERAL.%keyText% := this._coerceConfigValue(rawValue, valueType, true)
    }
  }

  _applyPluginConfigObject(pluginConfigs) {
    if (!IsObject(pluginConfigs) || !(pluginConfigs is Map))
      return

    typeIndex := this._buildPluginTypeIndex()
    for pluginId, cfgObj in pluginConfigs {
      pluginIdText := "" pluginId
      if (!pluginIdText || !IsObject(cfgObj) || !(cfgObj is Map))
        continue

      if (!this.Config.Has(pluginIdText))
        this.Config[pluginIdText] := {}

      pluginTypes := typeIndex.Has(pluginIdText) ? typeIndex[pluginIdText] : 0
      for key, rawValue in cfgObj {
        keyText := "" key
        valueType := (pluginTypes && pluginTypes.Has(keyText)) ? pluginTypes[keyText] : "string"
        this.Config[pluginIdText][keyText] := this._coerceConfigValue(rawValue, valueType, false)
      }
    }
  }

  _applyHotkeysObject(hotkeysArr) {
    if (!(hotkeysArr is Array))
      return

    parsed := Map()
    for entry in hotkeysArr {
      if (!IsObject(entry) || !(entry is Map))
        continue

      hk := entry.Has("hotKey") ? Trim("" entry["hotKey"]) : ""
      actionText := entry.Has("action") ? Trim("" entry["action"]) : ""
      if (!hk || !actionText)
        continue
      parsed[hk] := actionText
    }
    return this._replaceHotkeysConfig(parsed)
  }

  _replaceHotkeysConfig(parsed) {
    savedHotkeys := this.Config.Has("HOTKEYS") ? this.Config.HOTKEYS : Map()
    for hotkey, actionText in parsed {
      ; A saved hotkey that is already off must not stop the user from saving other settings.
      if (savedHotkeys.Has(hotkey) && "" savedHotkeys[hotkey] == actionText)
        continue
      actionInfo := this._parseActionInfo(actionText)
      if (argumentProblem := this._actionArgumentProblem(actionInfo.fnName, actionInfo.params, actionInfo.problems)) {
        this.outputDebugLine(AKApp.LOG_WARNING, "Hotkeys not saved: " argumentProblem, Map("source", "hotkeys", "settingRef", Map("page", "hotkeys", "hotKey", hotkey)))
        try this.ShowInfo(argumentProblem, "Settings not saved", 6000, "warning")
        return false
      }
    }
    exclusions := Map()
    for hotkey, actionText in parsed
      exclusions[hotkey] := this._savedExclusions(hotkey)
    this.Config.HOTKEYS := parsed
    this._saveExclusions(exclusions)
    return true
  }

  _buildGeneralTypeIndex() {
    if (this._generalTypeIndex && this._generalTypeIndex is Map)
      return this._generalTypeIndex

    typeIndex := Map()
    for fieldDesc in this.GetGeneralConfigSchema() {
      if (!fieldDesc.Has("key"))
        continue
      fieldType := fieldDesc.Has("type") ? fieldDesc["type"] : "string"
      typeIndex["" fieldDesc["key"]] := fieldType
    }
    this._generalTypeIndex := typeIndex
    return typeIndex
  }

  _buildPluginTypeIndex() {
    if (this._pluginTypeIndex && this._pluginTypeIndex is Map)
      return this._pluginTypeIndex

    typeIndex := Map()
    for className, libObj in this._addedLibs {
      descriptor := libObj.__GetPluginDescriptor()
      if (!descriptor || !descriptor.Has("plugin") || !descriptor["plugin"].Has("id"))
        continue

      pluginId := "" descriptor["plugin"]["id"]
      if (!typeIndex.Has(pluginId))
        typeIndex[pluginId] := Map()

      schema := libObj.__GetConfigSchema()
      for fieldDesc in schema {
        if (!fieldDesc.Has("key"))
          continue
        fieldType := fieldDesc.Has("type") ? fieldDesc["type"] : "string"
        typeIndex[pluginId]["" fieldDesc["key"]] := fieldType
      }
    }
    if (!typeIndex.Has("SyntheticWorkspaces")) {
      typeIndex["SyntheticWorkspaces"] := Map()
      for fieldDesc in SyntheticWorkspaceSettingsDescriptor.Describe()["config"]
        typeIndex["SyntheticWorkspaces"][fieldDesc["key"]] := fieldDesc.Get("type", "string")
    }
    this._pluginTypeIndex := typeIndex
    return typeIndex
  }

  _coerceConfigValue(rawValue, valueType := "string", booleansAsInt := true) {
    text := "" rawValue
    if (valueType = "boolean") {
      boolValue := (rawValue = true || text = "1" || text = "true")
      return booleansAsInt ? (boolValue ? 1 : 0) : boolValue
    }

    if (valueType = "integer") {
      try return Integer(rawValue)
      catch {
        try return Integer(text)
        catch {
          return text
        }
      }
    }

    if (valueType = "number") {
      try return Number(rawValue)
      catch {
        try return Number(text)
        catch {
          return text
        }
      }
    }

    return text
  }

  _encodeEscapedLinePart(value) {
    text := "" value
    text := StrReplace(text, "\\", "\\\\")
    text := StrReplace(text, "`r", "\\r")
    text := StrReplace(text, "`n", "\\n")
    text := StrReplace(text, "`t", "\\t")
    return text
  }

  _applyEncodedHotkeysConfig(encoded) {
    if (Trim(encoded) = "")
      return true

    parsed := Map()
    for line in StrSplit(encoded, "`n", "`r") {
      if (line = "")
        continue

      parts := StrSplit(line, "`t")
      if (parts.Length < 2)
        continue

      hk := this._decodeEscapedLinePart(parts[1])
      rawAction := ""
      for idx, part in parts {
        if (idx < 2)
          continue
        if (idx > 2)
          rawAction .= "`t"
        rawAction .= part
      }
      actionText := this._decodeEscapedLinePart(rawAction)

      hk := Trim(hk)
      actionText := Trim(actionText)
      if (!hk || !actionText)
        continue

      parsed[hk] := actionText
    }
    return this._replaceHotkeysConfig(parsed)
  }

  _applyEncodedGeneralConfig(encoded) {
    if (Trim(encoded) = "")
      return

    cfg := this.Config
    if (!cfg.Has("GENERAL"))
      cfg.GENERAL := {}

    typeIndex := Map()
    for fieldDesc in this.GetGeneralConfigSchema() {
      if (!fieldDesc.Has("key"))
        continue
      fieldType := fieldDesc.Has("type") ? fieldDesc["type"] : "string"
      typeIndex[fieldDesc["key"]] := fieldType
    }

    for line in StrSplit(encoded, "`n", "`r") {
      if (line = "")
        continue

      parts := StrSplit(line, "`t")
      if (parts.Length < 2)
        continue

      key := this._decodeEscapedLinePart(parts[1])
      rawValue := ""
      for idx, part in parts {
        if (idx < 2)
          continue
        if (idx > 2)
          rawValue .= "`t"
        rawValue .= part
      }
      value := this._decodeEscapedLinePart(rawValue)

      if (!typeIndex.Has(key)) {
        this.outputDebugLine(AKApp.LOG_WARNING, "Unknown [GENERAL] config key: " . key)
        continue
      }

      valueType := typeIndex[key]
      if (valueType = "boolean") {
        cfg.GENERAL.%key% := (value = "1" || value = "true") ? 1 : 0
      } else if (valueType = "integer") {
        try cfg.GENERAL.%key% := Integer(value)
        catch {
          cfg.GENERAL.%key% := value
        }
      } else if (valueType = "number") {
        try cfg.GENERAL.%key% := Number(value)
        catch {
          cfg.GENERAL.%key% := value
        }
      } else {
        cfg.GENERAL.%key% := value
      }
    }
  }

  ; Parse UI plugin settings payload lines: pluginId`tkey`tvalue
  _applyEncodedPluginConfig(encoded) {
    if (Trim(encoded) = "")
      return

    ; Build type index from loaded plugin descriptors: pluginId -> key -> type
    typeIndex := Map()
    for className, libObj in this._addedLibs {
      descriptor := libObj.__GetPluginDescriptor()
      if (!descriptor || !descriptor.Has("plugin") || !descriptor["plugin"].Has("id"))
        continue

      pluginId := descriptor["plugin"]["id"]
      if (!typeIndex.Has(pluginId))
        typeIndex[pluginId] := Map()

      schema := libObj.__GetConfigSchema()
      for fieldDesc in schema {
        if (fieldDesc.Has("key")) {
          fieldType := fieldDesc.Has("type") ? fieldDesc["type"] : "string"
          typeIndex[pluginId][fieldDesc["key"]] := fieldType
        }
      }
    }

    for line in StrSplit(encoded, "`n", "`r") {
      if (line = "")
        continue
      parts := StrSplit(line, "`t")
      if (parts.Length < 3)
        continue

      pluginId := this._decodeEscapedLinePart(parts[1])
      key := this._decodeEscapedLinePart(parts[2])
      rawValue := ""
      for idx, part in parts {
        if (idx < 3)
          continue
        if (idx > 3)
          rawValue .= "`t"
        rawValue .= part
      }
      value := this._decodeEscapedLinePart(rawValue)

      if (!this.Config.Has(pluginId))
        this.Config[pluginId] := {}

      valueType := "string"
      if (typeIndex.Has(pluginId) && typeIndex[pluginId].Has(key))
        valueType := typeIndex[pluginId][key]

      if (valueType = "boolean") {
        this.Config[pluginId][key] := (value = "1" || value = "true") ? true : false
      } else if (valueType = "integer") {
        try this.Config[pluginId][key] := Integer(value)
        catch {
          this.Config[pluginId][key] := value
        }
      } else if (valueType = "number") {
        try this.Config[pluginId][key] := Number(value)
        catch {
          this.Config[pluginId][key] := value
        }
      } else {
        this.Config[pluginId][key] := value
      }
    }
  }

  _decodeEscapedLinePart(value) {
    text := "" value
    out := ""
    i := 1
    len := StrLen(text)
    while (i <= len) {
      ch := SubStr(text, i, 1)
      if (ch = "\\" && i < len) {
        nxt := SubStr(text, i + 1, 1)
        if (nxt = "n") {
          out .= "`n"
          i += 2
          continue
        }
        if (nxt = "r") {
          out .= "`r"
          i += 2
          continue
        }
        if (nxt = "t") {
          out .= "`t"
          i += 2
          continue
        }
        if (nxt = "\\") {
          out .= "\\"
          i += 2
          continue
        }
      }

      out .= ch
      i += 1
    }
    return out
  }

  _registerAction(libObj, actionString, className, description) {
    this._warnIfActionNameIsNonConventional(actionString, className)

    if (this.AvailableActions.Has(actionString)) {
      existingOwner := this.AvailableActions[actionString]["className"]
      collisionKey := actionString "::" existingOwner "::" className
      if (!this._warnedActionCollisions.Has(collisionKey)) {
        this._warnedActionCollisions[collisionKey] := true
        this.outputDebugLine("Action collision: '" actionString "' from plugin '" className "' conflicts with plugin '" existingOwner "'. Keeping existing registration", 1, Map("source", className, "settingRef", Map("page", "plugins")))
      }
      return false
    }
    this.AvailableActions[actionString] := Map()
    this.AvailableActions[actionString]["handlerFn"] := ObjBindMethod(libObj, actionString) ; SAME AS libObj.%actionString%.bind(libObj)
    if (HasMethod(libObj, actionString))
      this.AvailableActions[actionString]["minArgs"] := Max(0, GetMethod(libObj, actionString).MinParams - 1)
    this.AvailableActions[actionString]["className"] := className
    this.AvailableActions[actionString]["description"] := description
    return true
  }

  ; TODO: Add temporary implicit LWin up:: handler to skip the Start menu when Win was pressed without other keyboard keys but with mouse buttons.
  ; Apply this only to actions that need this kind of hotkey behavior.
  ; LWin up::
  ; if (do_not_open_start_menu || dragging || resizing)
  ;   do_not_open_start_menu := false
  ; else
  ;   Send {LWin}
  ; return

  ; _maybeSuppressStartMenuForHotkey(hotkey) {
  ;   if (!this._isWinMouseButtonHotkey(hotkey))
  ;     return
  ;   for winKey in this._getPressedWinKeysForHotkey(hotkey)
  ;     this._enableStartMenuSuppressHotkey(winKey)
  ; }

  ; _isWinMouseButtonHotkey(hotkey) {
  ;   hk := StrUpper(RegExReplace("" hotkey, "\s+", ""))
  ;   return InStr(hk, "#") && RegExMatch(hk, "(LBUTTON|RBUTTON|MBUTTON|XBUTTON1|XBUTTON2)")
  ; }

  ; _getPressedWinKeysForHotkey(hotkey) {
  ;   hk := StrUpper(RegExReplace("" hotkey, "\s+", ""))
  ;   keys := []
  ;   if (InStr(hk, ">#")) {
  ;     if (GetKeyState("RWin", "P"))
  ;       keys.Push("RWin")
  ;   } else if (InStr(hk, "<#")) {
  ;     if (GetKeyState("LWin", "P"))
  ;       keys.Push("LWin")
  ;   } else {
  ;     if (GetKeyState("LWin", "P"))
  ;       keys.Push("LWin")
  ;     if (GetKeyState("RWin", "P"))
  ;       keys.Push("RWin")
  ;   }
  ;   return keys
  ; }

  ; _enableStartMenuSuppressHotkey(winKey) {
  ;   hotkeyName := "*" winKey " up"
  ;   if (this._startMenuSuppressHotkeys.Has(hotkeyName))
  ;     return
  ;   callback := this._handleStartMenuSuppressWinUp.Bind(this, hotkeyName)
  ;   this._startMenuSuppressHotkeys[hotkeyName] := callback
  ;   try Hotkey(hotkeyName, callback, "On")
  ; }

  ; _handleStartMenuSuppressWinUp(hotkeyName, *) {
  ;   this._disableStartMenuSuppressHotkey(hotkeyName)
  ; }

  ; _disableStartMenuSuppressHotkey(hotkeyName) {
  ;   if (!this._startMenuSuppressHotkeys.Has(hotkeyName))
  ;     return
  ;   try Hotkey(hotkeyName, "Off")
  ;   this._startMenuSuppressHotkeys.Delete(hotkeyName)
  ; }

  _runHotkeyAction(some*) {
    hotkeyName := this._translatedRuns.Get(A_ThisHotkey, A_ThisHotkey)
    if (!this._assignedHotkeys.Has(hotkeyName)) {
      this.outputDebugLine(AKApp.LOG_DEBUG, "Hotkey " A_ThisHotkey " was changed to some other, skipping") ; this is maybe implicit fail but since looks like ahk2 dont have yet proper way to unbind hotkey so
      return
    }
    ; this._maybeSuppressStartMenuForHotkey(A_ThisHotkey) ; buggy, dont work.
    hkDef := this._assignedHotkeys[hotkeyName]
    ; TODO: HotkeyThrottlingBlocklist?
    if (A_PriorHotkey = A_ThisHotkey && A_TimeSincePriorHotkey < this.HotkeyThrottlingTimeout) {
      this.outputDebugLine(AKApp.LOG_DEBUG, "Hotkey " hkDef['readable'] " throttled")
      return
    }
    return this._callActionHandler(hkDef['handler'], hkDef['params'], hkDef['action'], hkDef['readable'])
  }

  _callActionHandler(actionHandler, paramsArr, actionText, hotkeyLabel:="") {
    executionResult := this._callActionHandlerWithResult(actionHandler, paramsArr, actionText, hotkeyLabel, true)
    return executionResult["ok"] ? executionResult["value"] : false
  }

  _callActionHandlerWithResult(actionHandler, paramsArr, actionText, hotkeyLabel:="", notifyOnError:=true) {
    actionInfo := this._parseActionInfo(actionText)
    source := "core"
    if (this.AvailableActions.Has(actionInfo.fnName))
      source := this.AvailableActions[actionInfo.fnName]["className"]
    if (problem := this._actionArgumentProblem(actionInfo.fnName, paramsArr, actionInfo.problems)) {
      this.outputDebugLine(AKApp.LOG_WARNING, problem, Map("source", source, "settingRef", Map("page", "hotkeys")))
      if (notifyOnError)
        try this.ShowInfo(problem, "Check action settings", 6000, "warning")
      return Map("ok", false, "error", problem, "errorType", "ValueError")
    }
    ; The one place where window=cursor becomes a window handle. It runs right before the action, also for each nested action.
    resolved := ActionFormat.Resolve(this._actionRegistry.Get(actionInfo.fnName, 0), paramsArr, (*) => this._getWindowUnderCursor())
    if (resolved.noWindow) {
      this.outputDebugLine(AKApp.LOG_INFO, "Action skipped, no window is under the cursor: " actionText, Map("source", source))
      return Map("ok", true, "value", false)
    }
    paramsArr := resolved.values
    this.outputDebugLine(AKApp.LOG_DEBUG, "Action started: hotkey=" (hotkeyLabel != "" ? hotkeyLabel : "none") " action=" actionText " " this._getActionWindowContext(), Map("source", source))

    try {
      ; The handler is always an object from _getActionHandler. A function name as text is not called.
      actionResult := actionHandler.Call(paramsArr*)
      return Map("ok", true, "value", actionResult)
    } catch Error as err {
      this._handleActionError(err, actionText, source, notifyOnError)
      return Map("ok", false, "error", err.Message, "errorType", Type(err))
    }
  }

  ; The first problem of the values as text, or "".
  _actionArgumentProblem(actionName, params, textProblems := []) {
    problems := this._actionArgumentProblems(actionName, params, textProblems)
    return problems.Length ? problems[1]["message"] : ""
  }

  ; textProblems are problems that the parser already found in the action text.
  _actionArgumentProblems(actionName, params, textProblems := []) {
    registered := this.AvailableActions.Get(actionName, 0)
    if (!(registered is Map))
      return []
    definition := this._actionRegistry.Get(actionName, 0)
    choices := ActionFormat.FirstArgChoices(definition)
    if (choices.Length && (!params.Length || !params.Has(1) || Type(params[1]) != "String" || !ArrayContains(choices, StrLower(params[1])))) {
      name := definition["params"][1]["name"]
      return [Map("parameter", name, "path", name, "message", actionName ": choose a command: " Join(choices, ", ") ". " definition.Get("description", ""))]
    }
    problems := textProblems.Clone()
    problems.Push(ActionFormat.Problems(definition, params, (nestedText) => this.GetActionProblems(nestedText))*)
    minimum := registered.Get("minArgs", 0)
    if (!problems.Length && params.Length < minimum)
      problems.Push(Map("parameter", "", "path", "", "message", actionName " needs " minimum " argument(s); got " params.Length "."))
    return problems
  }

  _getWindowUnderCursor() {
    hwnd := 0
    MouseGetPos(,, &hwnd)
    return hwnd ? hwnd : 0
  }

  _handleActionError(err, actionText, source, notifyOnError:=true) {
    errorDetails := Type(err) ": " err.Message "`nAction: " actionText "`nFile: " err.File "`nLine: " err.Line "`nWhat: " err.What "`nExtra: " err.Extra "`nStack:`n" err.Stack
    try errorDetails .= "`nNumber: " err.Number
    this.outputDebugLine(AKApp.LOG_ERROR, errorDetails, Map("source", source))

    if (this._isAccessDeniedError(err)) {
      if (notifyOnError) {
        message := "Windows blocked running " actionText " because the other app is running as administrator.`nRun " this.ScriptName " as administrator and try again"
        try this.ShowInfo(message, , 7000, "warning")
      }
      return
    }

    if (notifyOnError)
      try this.ShowInfo("The action could not be completed. Open Logs for technical details.", "Action failed", 6000, "error")
  }

  ; The one handler for errors that no code catches. Each one goes to logs\errors.log with its place and stack, also when Log to file is off, and to the log. Instead of the error window of AutoHotkey a short notification comes, at most once a minute for the same error. A handler of a plugin can come first and return 0, for example to close a window above all others.
  ; Errors at load (syntax) come before any code and still show their window. An error that stops the script (mode ExitApp) still shows the window, so the reason is on the screen.
  _onUnhandledError(thrown, mode) {
    isError := thrown is Error
    message := isError ? thrown.Message : String(thrown)
    place := isError ? thrown.File ":" thrown.Line : ""
    path := A_ScriptDir "\logs\errors.log"
    try {
      ; One older file is kept.
      if (FileExist(path) && FileGetSize(path) > 1048576)
        FileMove(path, A_ScriptDir "\logs\errors.old.log", true)
      FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " " message (isError ? " | " thrown.What " | " thrown.Extra " | " place "`n" thrown.Stack : "") "`n", path, "UTF-8")
    }
    try this.outputDebugLine(AKApp.LOG_ERROR, "Unhandled error: " message " " place)
    showWindow := false
    try showWindow := this.Config.GENERAL.ShowErrorWindow
    if (mode = "ExitApp" || showWindow)
      return 0
    key := message place
    if (A_TickCount - this._errorShownAt.Get(key, -60000) >= 60000) {
      this._errorShownAt[key] := A_TickCount
      try this.ShowInfo(message "`n" place "`nDetails: logs\errors.log", "Haribol error", 6000, "error")
    }
    return 1
  }

  _isAccessDeniedError(err) {
    try {
      if (err is OSError && err.Number = 5)
        return true
    }
    return InStr(err.Message, "Access is denied", false) > 0
  }

  _getCurrentHotkeyLabel() {
    if (this._translatedRuns.Has(A_ThisHotkey) && this._assignedHotkeys.Has(this._translatedRuns[A_ThisHotkey]))
      return this._assignedHotkeys[this._translatedRuns[A_ThisHotkey]]["readable"]
    if (A_ThisHotkey = "")
      return ""
    if (this._assignedHotkeys.Has(A_ThisHotkey))
      return this._assignedHotkeys[A_ThisHotkey]["readable"]
    try return convertToReadableHotkey(A_ThisHotkey)
    return A_ThisHotkey
  }

  _getActionWindowContext() {
    activeHwnd := 0
    hoveredHwnd := 0
    try activeHwnd := WinGetID("A")
    try MouseGetPos(,, &hoveredHwnd)
    return "active={" this._formatActionWindow(activeHwnd) "} hovered={" this._formatActionWindow(hoveredHwnd) "}"
  }

  _formatActionWindow(hwnd) {
    if (!hwnd)
      return "none"

    processName := ""
    className := ""
    title := ""
    try processName := WinGetProcessName("ahk_id " hwnd)
    try className := WinGetClass("ahk_id " hwnd)
    try title := WinGetTitle("ahk_id " hwnd)
    title := StrReplace(StrReplace(title, "`r", " "), "`n", " ")
    return "hwnd=" hwnd " exe=" processName " class=" className " title=" title
  }

  _parseActionInfo(actionString) {
    call := ActionFormat.ParseCall(actionString)
    fnName := this._resolveDeprecatedActionName(call.name)
    bound := ActionFormat.Bind(call.arguments, this._actionRegistry.Get(fnName, 0))
    return { fnName: fnName, params: bound.values, problems: bound.problems }
  }

  _resolveDeprecatedActionName(actionName) {
    if (this.ActionDeprecationMap.Has(actionName)) {
      newName := this.ActionDeprecationMap[actionName]
      if (!this._warnedDeprecatedActions.Has(actionName)) {
        this._warnedDeprecatedActions[actionName] := true
        this.outputDebugLine(AKApp.LOG_WARNING, "Deprecated action alias used: '" actionName "' -> '" newName "'. Update config to the new action name")
      }
      return newName
    }
    return actionName
  }

  _warnIfActionNameIsNonConventional(actionName, className) {
    if (RegExMatch(actionName, "^[A-Z][A-Za-z0-9]*$"))
      return

    warningKey := className "::" actionName
    if (this._warnedActionNaming.Has(warningKey))
      return

    this._warnedActionNaming[warningKey] := true
    this.outputDebugLine(AKApp.LOG_WARNING, "Non-conventional action name '" actionName "' in plugin '" className "'. Use VerbNoun / VerbNounQualifier (PascalCase)")
  }

  ; Only a registered action exists. The name of an AutoHotkey function, such as FileDelete, is not an action.
  _actionExists(actionName) {
    return this.AvailableActions.Has(actionName)
  }

  _getActionHandler(actionName) {
    if (this.AvailableActions.Has(actionName))
      return this.AvailableActions[actionName]['handlerFn']
    return (*) => this._reportUnknownAction(actionName)
  }

  _unknownActionMessage(actionName) {
    return "Unknown action: " actionName ". Choose an action from the list in Settings > Hotkeys, for example ToggleWindowMaximized. If the action belongs to a plugin, turn on that plugin in Settings > Plugins."
  }

  ; Tells the user and the log about an action name that is not registered. Returns false, the result of an action that did not run.
  _reportUnknownAction(actionName, notify:=true) {
    message := this._unknownActionMessage(actionName)
    this.outputDebugLine(AKApp.LOG_WARNING, message, Map("source", "core", "settingRef", Map("page", "hotkeys")))
    if (notify)
      try this.ShowInfo(message, "Unknown action", 8000, "warning")
    return false
  }
}
