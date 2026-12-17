#Include WorkspaceModel.ahk
#Include WorkspaceTiles.ahk

class SyntheticWorkspaceStateSchema {
  static CreateDefault() {
    workspaces := []
    slotMap := Map()
    for idx, slotId in SyntheticWorkspaceModel.GetSlotIds() {
      workspaceId := "workspace-" idx
      workspaces.Push(Map("id", workspaceId, "customName", "", "customColor", "", "layoutsByMonitor", Map(), "focusHistory", []))
      slotMap[slotId] := workspaceId
    }
    return Map("schemaVersion", 1, "activeWorkspaceId", "workspace-1", "slotMap", slotMap, "workspaces", workspaces,
      "windowProfiles", [], "appVisualRules", [], "quickLaunchEntries", [], "controlCenter", Map("providers", [], "pins", []))
  }

  static Validate(candidate, actionIds:=0) {
    topKeys := ["schemaVersion", "activeWorkspaceId", "slotMap", "workspaces", "windowProfiles", "appVisualRules", "quickLaunchEntries", "controlCenter"]
    this._keys(candidate, topKeys, topKeys, "state")
    if (Type(candidate["schemaVersion"]) != "Integer" || candidate["schemaVersion"] != 1)
      throw ValueError("Unsupported workspace schema version")
    state := this.CreateDefault()
    state["workspaces"] := []
    workspaceIds := Map()
    for idx, workspace in this._array(candidate["workspaces"], "workspaces") {
      path := "workspaces[" idx "]"
      keys := ["id", "customName", "customColor", "layoutsByMonitor", "focusHistory"]
      this._keys(workspace, ["id", "customName", "customColor", "layoutsByMonitor", "focusHistory", "wallpaper"], keys, path)
      workspaceId := this._id(workspace["id"], path ".id")
      this._unique(workspaceIds, workspaceId, path ".id")
      state["workspaces"].Push(Map("id", workspaceId, "customName", this._text(workspace["customName"], path ".customName", true),
        "customColor", this._color(workspace["customColor"], path ".customColor"), "layoutsByMonitor", Map(), "focusHistory", []))
      ; The desktop picture of the workspace. The key is left out when the workspace has none.
      wallpaper := this.Wallpaper(workspace.Get("wallpaper", ""), path ".wallpaper")
      if (wallpaper != "")
        state["workspaces"][idx]["wallpaper"] := wallpaper
    }
    if (state["workspaces"].Length != 8)
      throw ValueError("State requires exactly eight workspaces")
    slotIds := SyntheticWorkspaceModel.GetSlotIds()
    this._keys(candidate["slotMap"], slotIds, slotIds, "slotMap")
    mappedIds := Map()
    state["slotMap"] := Map()
    for slotId in slotIds {
      workspaceId := this._reference(candidate["slotMap"][slotId], workspaceIds, "slotMap." slotId)
      this._unique(mappedIds, workspaceId, "slotMap")
      state["slotMap"][slotId] := workspaceId
    }
    state["activeWorkspaceId"] := this._reference(candidate["activeWorkspaceId"], mappedIds, "activeWorkspaceId")
    profileIds := Map()
    state["windowProfiles"] := []
    for idx, profile in this._array(candidate["windowProfiles"], "windowProfiles") {
      path := "windowProfiles[" idx "]"
      keys := ["id", "source", "priority", "identityConfirmed", "match", "workspaceId", "placementsByMonitor", "preferredMonitorKey", "visuals"]
      this._keys(profile, keys, ["id", "source", "priority", "match", "workspaceId", "placementsByMonitor", "visuals"], path)
      profileId := this._id(profile["id"], path ".id")
      this._unique(profileIds, profileId, path ".id")
      source := this._choice(profile["source"], ["auto", "user"], path ".source")
      workspaceId := this._reference(profile["workspaceId"], workspaceIds, path ".workspaceId")
      profileIds[profileId] := workspaceId
      placements := this._placements(profile["placementsByMonitor"], path ".placementsByMonitor")
      preferredMonitorKey := this._text(profile.Get("preferredMonitorKey", ""), path ".preferredMonitorKey", true)
      if (preferredMonitorKey != "" && !placements.Has(preferredMonitorKey))
        throw ValueError(path ".preferredMonitorKey must refer to a saved placement")
      state["windowProfiles"].Push(Map("id", profileId, "source", source, "priority", this._priority(profile["priority"], path),
        "identityConfirmed", this._boolean(profile.Get("identityConfirmed", false), path ".identityConfirmed"),
        "match", this._match(profile["match"], path ".match"), "workspaceId", workspaceId,
        "placementsByMonitor", placements, "preferredMonitorKey", preferredMonitorKey, "visuals", this._visuals(profile["visuals"], path ".visuals", false)))
    }
    orderedProfiles := Map()
    for idx, workspace in candidate["workspaces"] {
      workspaceId := workspace["id"]
      path := "workspaces[" idx "]"
      state["workspaces"][idx]["focusHistory"] := this._profileList(workspace["focusHistory"], profileIds, workspaceId, path ".focusHistory")
      layouts := workspace["layoutsByMonitor"]
      this._map(layouts, path ".layoutsByMonitor")
      for monitorKey, layout in layouts {
        this._monitorKey(monitorKey, path)
        layoutPath := path ".layoutsByMonitor[" monitorKey "]"
        this._keys(layout, ["templateId", "gaps", "profileOrder", "tileTree", "tileMode"], ["templateId", "gaps", "profileOrder"], layoutPath)
        templateId := this._choice(layout["templateId"], ["freeform", "full", "two-columns", "two-rows", "four-grid", "split"], layoutPath ".templateId")
        gaps := layout["gaps"]
        this._keys(gaps, ["outer", "inner"], ["outer", "inner"], layoutPath ".gaps")
        normalizedGaps := Map("outer", this._number(gaps["outer"], 0, 1, layoutPath ".gaps.outer"), "inner", this._number(gaps["inner"], 0, 1, layoutPath ".gaps.inner"))
        order := this._profileList(layout["profileOrder"], profileIds, workspaceId, layoutPath ".profileOrder")
        for profileId in order
          this._unique(orderedProfiles, profileId, layoutPath ".profileOrder (conflicting monitor order)")
        savedLayout := Map("templateId", templateId, "gaps", normalizedGaps, "profileOrder", order)
        if (templateId = "split") {
          if (!layout.Has("tileTree") || order.Length || normalizedGaps["outer"] || normalizedGaps["inner"])
            throw ValueError(layoutPath " requires one tile tree, zero gaps and no separate order")
          treeIds := Map()
          savedLayout["tileTree"] := SyntheticWorkspaceTiles.Validate(layout["tileTree"], treeIds)
          ; "overlap" lets windows float over the tiles. "strict" keeps every window in a tile.
          if (layout.Has("tileMode"))
            savedLayout["tileMode"] := this._choice(layout["tileMode"], ["overlap", "strict"], layoutPath ".tileMode")
          for profileId in treeIds {
            this._reference(profileId, profileIds, layoutPath ".tileTree")
            if (profileIds[profileId] !== workspaceId)
              throw ValueError(layoutPath ".tileTree contains a profile from another workspace")
            this._unique(orderedProfiles, profileId, layoutPath ".tileTree (conflicting monitor order)")
          }
        } else if (layout.Has("tileTree") || layout.Has("tileMode"))
          throw ValueError(layoutPath " must not contain a tile tree for this template")
        state["workspaces"][idx]["layoutsByMonitor"][monitorKey] := savedLayout
      }
    }
    state["appVisualRules"] := this._appRules(candidate["appVisualRules"], workspaceIds)
    state["quickLaunchEntries"] := this._quickLaunchEntries(candidate["quickLaunchEntries"])
    launchIds := Map()
    for entry in state["quickLaunchEntries"]
      launchIds[entry["id"]] := true
    controlCenter := candidate["controlCenter"]
    this._keys(controlCenter, ["providers", "pins"], ["providers", "pins"], "controlCenter")
    enabledProviders := Map()
    for providerId in this._array(controlCenter["providers"], "controlCenter.providers") {
      this._choice(providerId, ["actions", "workspaces", "windows", "quickLaunch"], "controlCenter.providers")
      this._unique(enabledProviders, providerId, "controlCenter.providers")
      state["controlCenter"]["providers"].Push(providerId)
    }
    seenPins := Map()
    for idx, pin in this._array(controlCenter["pins"], "controlCenter.pins") {
      path := "controlCenter.pins[" idx "]"
      this._keys(pin, ["type", "id"], ["type", "id"], path)
      pinType := this._choice(pin["type"], ["action", "quickLaunch"], path ".type")
      if (pinType = "action" && !(actionIds is Map))
        throw ValueError(path " requires the host action ID namespace")
      pinId := this._reference(pin["id"], pinType = "action" ? actionIds : launchIds, path ".id")
      this._unique(seenPins, pinType ":" pinId, path)
      state["controlCenter"]["pins"].Push(Map("type", pinType, "id", pinId))
    }
    return state
  }

  static ToModel(candidate, actionIds:=0) {
    state := this.Validate(candidate, actionIds)
    workspaces := []
    for savedWorkspace in state["workspaces"] {
      workspace := SyntheticWorkspaceRecord(savedWorkspace["id"])
      workspace.CustomName := savedWorkspace["customName"]
      workspace.CustomColor := savedWorkspace["customColor"]
      workspace.Wallpaper := savedWorkspace.Get("wallpaper", "")
      workspace.LayoutsByMonitor := savedWorkspace["layoutsByMonitor"]
      ; Saved profile IDs must be resolved to live runtime IDs before focus restore.
      workspaces.Push(workspace)
    }
    return SyntheticWorkspaceModel(workspaces, state["slotMap"], state["activeWorkspaceId"])
  }

  static _match(matchRule, path, allowRootOwner:=true) {
    keys := ["executablePath", "executableName", "windowClass", "appUserModelId", "title"]
    if (allowRootOwner)
      keys.Push("rootOwner")
    this._keys(matchRule, keys, [], path)
    if (!matchRule.Count)
      throw ValueError(path " must contain at least one match condition")
    result := Map()
    for fieldName, fieldValue in matchRule {
      fieldPath := path "." fieldName
      if (fieldName = "rootOwner")
        result[fieldName] := this._match(fieldValue, fieldPath, false)
      else if (fieldName = "title") {
        this._keys(fieldValue, ["mode", "value"], ["mode", "value"], fieldPath)
        mode := this._choice(fieldValue["mode"], ["exact", "contains", "wildcard", "regex", "key"], fieldPath ".mode")
        titleValue := this._text(fieldValue["value"], fieldPath ".value")
        if (mode = "regex") {
          try RegExMatch("", titleValue)
          catch Error
            throw ValueError(fieldPath " has an invalid regular expression")
        }
        result[fieldName] := Map("mode", mode, "value", titleValue)
      } else
        result[fieldName] := this._text(fieldValue, fieldPath)
    }
    return result
  }

  static _placements(placements, path) {
    this._map(placements, path)
    result := Map()
    for monitorKey, geometry in placements {
      this._monitorKey(monitorKey, path)
      geometryPath := path "[" monitorKey "]"
      this._keys(geometry, ["left", "top", "width", "height"], ["left", "top", "width", "height"], geometryPath)
      normalized := Map()
      for fieldName in ["left", "top", "width", "height"] {
        minimum := (fieldName = "left" || fieldName = "top") ? -10 : 0
        fieldValue := this._number(geometry[fieldName], minimum, 10, geometryPath "." fieldName)
        if ((fieldName = "width" || fieldName = "height") && fieldValue <= 0)
          throw ValueError(geometryPath "." fieldName " must be positive")
        normalized[fieldName] := fieldValue
      }
      result[monitorKey] := normalized
    }
    return result
  }

  static _visuals(visuals, path, broad) {
    keys := broad ? ["icon", "baseColor", "sameAppColorPreset"] : ["customTitle", "titleFormat", "icon", "color", "outlineColor"]
    this._keys(visuals, keys, [], path)
    result := Map()
    for fieldName, fieldValue in visuals {
      fieldPath := path "." fieldName
      if (fieldName = "color" || fieldName = "baseColor" || fieldName = "outlineColor")
        result[fieldName] := this._color(fieldValue, fieldPath)
      else if (fieldName = "titleFormat") {
        format := this._text(fieldValue, fieldPath, true)
        remaining := RegExReplace(format, "\{(title|appName|executableName|workspaceName)\}", "")
        if (InStr(remaining, "{") || InStr(remaining, "}"))
          throw ValueError(fieldPath " uses an unknown title field")
        result[fieldName] := format
      } else
        result[fieldName] := this._text(fieldValue, fieldPath, true)
    }
    return result
  }

  static _appRules(rules, workspaceIds:=0) {
    result := []
    ruleIds := Map()
    thumbnailApps := Map()
    for idx, rule in this._array(rules, "appVisualRules") {
      path := "appVisualRules[" idx "]"
      keys := ["id", "priority", "match", "visuals"]
      this._keys(rule, ["id", "priority", "match", "visuals", "thumbnailMode", "newWindowNotice", "pinnedWorkspaceId"], keys, path)
      ruleId := this._id(rule["id"], path ".id")
      this._unique(ruleIds, ruleId, path ".id")
      matchRule := rule["match"]
      this._keys(matchRule, ["groupingKey", "executablePath", "executableName", "appUserModelId"], [], path ".match")
      if (!matchRule.Count)
        throw ValueError(path ".match must contain at least one condition")
      normalizedMatch := Map()
      for fieldName, fieldValue in matchRule
        normalizedMatch[fieldName] := this._text(fieldValue, path ".match." fieldName)
      normalizedRule := Map("id", ruleId, "priority", this._priority(rule["priority"], path), "match", normalizedMatch, "visuals", this._visuals(rule["visuals"], path ".visuals", true))
      if (rule.Has("thumbnailMode")) {
        appKey := this.ThumbnailAppKey(normalizedMatch)
        if (appKey = "" || !this.IsThumbnailMode(rule["thumbnailMode"]))
          throw ValueError(path " requires an exact app identity and a valid thumbnail mode")
        this._unique(thumbnailApps, appKey, path ".thumbnailMode")
        normalizedRule["thumbnailMode"] := rule["thumbnailMode"]
      }
      ; "off": a new window of this app that opens on another workspace shows no notice.
      if (rule.Has("newWindowNotice")) {
        if (this.ThumbnailAppKey(normalizedMatch) = "" || rule["newWindowNotice"] !== "off")
          throw ValueError(path " requires an exact app identity and newWindowNotice off")
        normalizedRule["newWindowNotice"] := "off"
      }
      ; A new window of a pinned app opens on this workspace.
      if (rule.Has("pinnedWorkspaceId")) {
        if (this.ThumbnailAppKey(normalizedMatch) = "" || !(workspaceIds is Map))
          throw ValueError(path " requires an exact app identity for a pin")
        normalizedRule["pinnedWorkspaceId"] := this._reference(rule["pinnedWorkspaceId"], workspaceIds, path ".pinnedWorkspaceId")
      }
      result.Push(normalizedRule)
    }
    return result
  }

  static IsThumbnailMode(mode) {
    return Type(mode) = "String" && (mode == "resize" || mode == "slow" || mode == "off")
  }

  static ThumbnailAppKey(match) {
    if (match.Count != 1)
      return ""
    if (match.Has("appUserModelId"))
      return "app:" match["appUserModelId"]
    if (match.Has("executablePath"))
      return "path:" StrLower(match["executablePath"])
    return ""
  }

  static _quickLaunchEntries(entries) {
    result := []
    entryIds := Map()
    for idx, entry in this._array(entries, "quickLaunchEntries") {
      path := "quickLaunchEntries[" idx "]"
      this._keys(entry, ["id", "displayName", "executablePath", "arguments", "workingDirectory", "icon"], ["id", "displayName", "executablePath", "arguments"], path)
      entryId := this._id(entry["id"], path ".id")
      this._unique(entryIds, entryId, path ".id")
      arguments := []
      for argument in this._array(entry["arguments"], path ".arguments")
        arguments.Push(this._text(argument, path ".arguments", true))
      executablePath := this._launchPath(entry["executablePath"], path ".executablePath")
      workingDirectory := entry.Get("workingDirectory", "")
      if (workingDirectory != "")
        workingDirectory := this._launchPath(workingDirectory, path ".workingDirectory")
      else
        this._text(workingDirectory, path ".workingDirectory", true)
      result.Push(Map("id", entryId, "displayName", this._text(entry["displayName"], path ".displayName"),
        "executablePath", executablePath, "arguments", arguments, "workingDirectory", workingDirectory, "icon", this._text(entry.Get("icon", ""), path ".icon", true)))
    }
    return result
  }

  static _launchPath(value, path) {
    this._text(value, path)
    if (InStr(value, '"') || !RegExMatch(value, "^(?:[A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+|/)"))
      throw ValueError(path " must be an absolute path without quotes")
    return value
  }

  static _profileList(profileList, profileIds, workspaceId, path) {
    result := []
    seen := Map()
    for profileId in this._array(profileList, path) {
      this._reference(profileId, profileIds, path)
      if (profileIds[profileId] !== workspaceId)
        throw ValueError(path " contains a profile from another workspace")
      this._unique(seen, profileId, path)
      result.Push(profileId)
    }
    return result
  }

  static _keys(value, allowed, required, path) {
    this._map(value, path)
    for fieldName, fieldValue in value {
      known := false
      for allowedName in allowed {
        if (Type(fieldName) = "String" && fieldName == allowedName) {
          known := true
          break
        }
      }
      if (!known)
        throw ValueError(path " has an unknown or runtime-only field: " (IsObject(fieldName) ? "[object]" : fieldName))
    }
    for fieldName in required {
      if (!value.Has(fieldName))
        throw ValueError(path " is missing field: " fieldName)
    }
  }

  static _map(value, path) {
    if (!(value is Map))
      throw TypeError(path " must be a Map")
  }

  static _array(value, path) {
    if (!(value is Array))
      throw TypeError(path " must be an Array")
    loop value.Length {
      if (!value.Has(A_Index))
        throw ValueError(path " must not contain empty array entries")
    }
    return value
  }

  static _text(value, path, allowEmpty:=false) {
    if (Type(value) != "String" || StrLen(value) > 4096 || RegExMatch(value, "[\x00-\x1F\x7F]") || (!allowEmpty && Trim(value) = ""))
      throw ValueError(path " must be valid text")
    return value
  }

  static _id(value, path) {
    this._text(value, path)
    if (StrLen(value) > 128 || !RegExMatch(value, "^[A-Za-z0-9][A-Za-z0-9_.:-]*$"))
      throw ValueError(path " must be a stable ID")
    if (RegExMatch(value, "i)^(runtime-\d+|\d+|0x[0-9a-f]+)$"))
      throw ValueError(path " must not use a runtime ID or native handle")
    return value
  }

  static _monitorKey(value, path) {
    this._text(value, path ".monitorKey")
    if (StrLen(value) > 1024 || RegExMatch(value, "^\d+$"))
      throw ValueError(path " requires a stable monitor key, not an index")
  }

  ; A wallpaper is empty or the full path of a picture file. The file can be missing later: the desktop then keeps the Windows wallpaper.
  static Wallpaper(value, path:="wallpaper") {
    this._text(value, path, true)
    if (value != "" && (StrLen(value) > 1024 || !RegExMatch(value, "i)^(?:[A-Z]:\\|\\\\[^\\/]+\\)[^<>`"|?*]+\.(?:jpe?g|png|bmp|gif|tiff?|webp|jxr)$")))
      throw ValueError(path " must be empty or the full path of a picture file")
    return value
  }

  static _color(value, path) {
    this._text(value, path, true)
    if (value != "" && !RegExMatch(value, "^[A-Fa-f0-9]{6}$"))
      throw ValueError(path " must be empty or a six-digit RGB color")
    return StrUpper(value)
  }

  static _priority(value, path) {
    if (Type(value) != "Integer" || value < -1000000 || value > 1000000)
      throw ValueError(path ".priority must be an integer from -1000000 to 1000000")
    return value
  }

  static _boolean(value, path) {
    if (Type(value) != "Integer" || (value != 0 && value != 1))
      throw ValueError(path " must be a boolean")
    return value
  }

  static _number(value, minimum, maximum, path) {
    if ((Type(value) != "Integer" && Type(value) != "Float") || value != value || value < minimum || value > maximum)
      throw ValueError(path " requires a finite number from " minimum " to " maximum)
    return value
  }

  static _choice(value, choices, path) {
    for choice in choices {
      if (Type(value) = "String" && value == choice)
        return value
    }
    throw ValueError(path " has an unsupported value")
  }

  static _reference(value, validIds, path) {
    this._id(value, path)
    if (!validIds.Has(value))
      throw ValueError(path " refers to an unknown ID")
    return value
  }

  static _unique(seen, value, path) {
    if (seen.Has(value))
      throw ValueError(path " contains a duplicate ID")
    seen[value] := true
  }
}
