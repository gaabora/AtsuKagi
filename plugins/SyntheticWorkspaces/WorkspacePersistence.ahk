#Include WorkspaceStateSchema.ahk
#Include WindowIdentityMatcher.ahk
#Include SettingsService.ahk

class SyntheticWorkspacePersistence {
  __New(stateStore) {
    this.Store := stateStore
    this._state := stateStore.Current
    this._matcher := SyntheticWorkspaceWindowIdentityMatcher()
    this._runtime := 0
    this._localError := ""
    this._savingSettings := false
    this._thumbnailModes := Map()
    this._readThumbnailModes()
    this._captureCallback := this._captureDeferredState.Bind(this)
  }

  LastError {
    get => this._localError != "" ? this._localError : this.Store.LastError
    set => this._localError := value
  }

  Attach(runtime) {
    this._runtime := runtime
    runtime.Model.OnSlotMapChanged := this._saveSlotMap.Bind(this)
  }

  Open() {
    if (HasMethod(this.Store, "Reopen") && !this.Store.Reopen())
      throw Error(this.Store.LastError)
    this._runtime.Model.OnSlotMapChanged := this._saveSlotMap.Bind(this)
  }

  ResolveWindows() {
    runtime := this._runtime
    records := runtime.Cache.GetAll()
    profiles := this._state["windowProfiles"]
    results := this._matcher.Evaluate(profiles, records, &roots)
    addedProfile := false
    for record in roots {
      result := results[record.RuntimeRecordId]
      if (result["profileId"] != "" || result["ambiguous"])
        continue
      profile := this._matcher.BuildAutomaticProfile(record, roots, this._nextProfileId())
      if (!(profile is Map))
        continue
      profile["workspaceId"] := record.WorkspaceId
      profiles.Push(profile)
      addedProfile := true
    }
    if (addedProfile)
      results := this._matcher.Evaluate(profiles, records)
    profilesById := this._profilesById()
    restored := false
    for record in records {
      result := results[record.RuntimeRecordId]
      priorProfileId := record.MatchedProfileId
      record.MatchedProfileId := result["saveEligible"] ? result["profileId"] : ""
      record.IdentityConfidence := result["confidence"]
      record.IdentityReason := result["reason"]
      record.IdentitySaveEligible := result["saveEligible"]
      record.NeedsIdentityRule := result["needsIdentityRule"]
      record.IdentitySessionLabel := result["sessionLabel"]
      record.IdentitySaveStatus := result["saveEligible"] ? "Stable identity" : "Not saved - define identity"
      record.DisplayTitle := record.DefaultDisplayTitle
      record.BaseColor := record.DefaultBaseColor
      if (!record.HasSessionOutlineColor)
        record.OutlineColorOverride := ""
      if (record.MatchedProfileId = "")
        continue
      profile := profilesById[record.MatchedProfileId]
      if (record.LastStableProfileId != "" && record.LastStableProfileId != record.MatchedProfileId) {
        record.HasSessionOutlineColor := false
        record.IdentitySessionChanged := false
        record.RestoredPlacementPending := false
        record.State.Desired := Map("workspaceId", record.WorkspaceId)
      }
      if (priorProfileId != record.MatchedProfileId && !record.IdentitySessionChanged) {
        restored := restored || record.WorkspaceId != profile["workspaceId"]
        record.AssignWorkspace(profile["workspaceId"])
        if (this._restorePlacement(record, profile))
          restored := true
      }
      record.LastStableProfileId := record.MatchedProfileId
      this._applyVisuals(record, profile["visuals"])
    }
    for record in records {
      if (record.Classification != "owned-dialog")
        continue
      rootRecord := runtime.Cache.GetByHwnd(record.RootOwnerHwnd)
      if (IsObject(rootRecord))
        record.AssignWorkspace(rootRecord.WorkspaceId)
    }
    this._restoreFocusHistories(profilesById)
    return restored
  }

  Save(immediate:=false) {
    if (this._savingSettings || !IsObject(this._runtime) || this._runtime.IsApplyingTransaction())
      return false
    try {
      if (immediate) {
        candidate := this._buildCandidate()
        saved := this.Store.SaveNow(candidate)
      } else
        saved := this.Store.ScheduleCapture(this._captureCallback)
      if (saved && immediate)
        this._state := candidate
      this._localError := ""
      return saved
    } catch Error as saveError {
      this.LastError := saveError.Message
      return false
    }
  }

  _captureDeferredState() {
    if (!this._runtime.IsSwitchingEnabled())
      return this._state
    if (this._runtime.IsApplyingTransaction() || (HasMethod(this._runtime, "IsBusy") && this._runtime.IsBusy()) || (HasMethod(this._runtime, "IsBackgroundWorkPaused") && this._runtime.IsBackgroundWorkPaused()))
      return 0
    this._state := this._buildCandidate()
    return this._state
  }

  Close() {
    if (IsObject(this._runtime))
      this._runtime.Model.OnSlotMapChanged := 0
    try {
      this.Store.Flush()
    } finally this.Store.Close()
  }

  GetAppearanceState() {
    candidate := SyntheticWorkspaceStateSchema.Validate(this._state)
    if (!IsObject(this._runtime))
      return candidate
    candidate["slotMap"] := this._runtime.Model.GetSlotMapSnapshot()
    for savedWorkspace in candidate["workspaces"] {
      workspace := this._runtime.Model.GetWorkspace(savedWorkspace["id"])
      savedWorkspace["customName"] := workspace.CustomName
      savedWorkspace["customColor"] := workspace.CustomColor
    }
    return candidate
  }

  SaveAppearance(request) {
    if (this._savingSettings)
      return Map("ok", false, "error", "Workspace settings are being saved. Try again.")
    this._savingSettings := true
    try {
      if (IsObject(this._runtime) && this._runtime.IsApplyingTransaction())
        throw Error("A workspace change is in progress. Try again.")
      candidate := IsObject(this._runtime) && this._runtime.IsSwitchingEnabled() ? this._buildCandidate() : SyntheticWorkspaceStateSchema.Validate(this._state)
      candidate := SyntheticWorkspaceSettingsService.ApplyAppearance(candidate, request)
      if (!this.Store.Reopen() || !this.Store.SaveNow(candidate, true))
        throw Error("Workspace settings could not be saved. The previous settings are still active.")
      this._state := candidate
      this._localError := ""
      if (IsObject(this._runtime)) {
        for savedWorkspace in candidate["workspaces"] {
          if (savedWorkspace["id"] != request["workspaceId"])
            continue
          workspace := this._runtime.Model.GetWorkspace(savedWorkspace["id"])
          workspace.CustomName := savedWorkspace["customName"]
          workspace.CustomColor := savedWorkspace["customColor"]
        }
        this._runtime.Model.PublishRevision()
        this._runtime._notifyStateChanged()
      }
      return Map("ok", true)
    } catch Error as appearanceError {
      this._localError := appearanceError.Message
      return Map("ok", false, "error", appearanceError.Message)
    } finally this._savingSettings := false
  }

  GetThumbnailAppKey(record) {
    return SyntheticWorkspaceStateSchema.ThumbnailAppKey(this._thumbnailMatch(record))
  }

  SaveOutlineColor(record, color) {
    if (this._savingSettings || !IsObject(this._runtime) || this._runtime.IsApplyingTransaction())
      throw Error("A workspace change is in progress. Try again.")
    if (this._runtime.Cache.GetByRuntimeId(record.RuntimeRecordId) != record)
      throw Error("This window is no longer available.")
    if (Type(color) != "String" || (color != "" && !RegExMatch(color, "\A#[0-9A-Fa-f]{6}\z")))
      throw ValueError("Select a six-digit RGB color or reset to automatic.")
    color := StrUpper(color)
    currentMatches := record.IdentitySaveEligible ? this._matcher.Evaluate(this._state["windowProfiles"], this._runtime.Cache.GetAll()) : 0
    if (!(currentMatches is Map) || !this._canSaveRecord(record, currentMatches)) {
      if (record.OutlineColorOverride == color && (color = "" || record.HasSessionOutlineColor))
        return false
      record.OutlineColorOverride := color
      record.HasSessionOutlineColor := true
      return true
    }
    if (record.OutlineColorOverride == color && !record.HasSessionOutlineColor)
      return false
    if (!this.Store.HasLoaded || this.Store.WriteBlocked)
      throw Error("Workspace settings could not be loaded. The saved file was not changed.")
    this._savingSettings := true
    try {
      candidate := this._runtime.IsSwitchingEnabled() ? this._buildCandidate(currentMatches) : SyntheticWorkspaceStateSchema.Validate(this._state)
      for profile in candidate["windowProfiles"] {
        if (profile["id"] != record.MatchedProfileId)
          continue
        if (color != "")
          profile["visuals"]["outlineColor"] := SubStr(color, 2)
        else if (profile["visuals"].Has("outlineColor"))
          profile["visuals"].Delete("outlineColor")
        break
      }
      if (!this.Store.Reopen() || !this.Store.SaveNow(candidate, true))
        throw Error("The outline color could not be saved. The previous color is still active.")
      this._state := candidate
      this._localError := ""
      record.OutlineColorOverride := color
      record.HasSessionOutlineColor := false
      return true
    } finally this._savingSettings := false
  }

  GetThumbnailMode(record) {
    appKey := this.GetThumbnailAppKey(record)
    if (appKey = "")
      return "off"
    if (this._thumbnailModes.Has(appKey))
      return this._thumbnailModes[appKey]
    return this._thumbnailModes.Get("path:" StrLower(record.ExecutablePath), "resize")
  }

  SaveThumbnailMode(record, mode) {
    if (this._savingSettings || !IsObject(this._runtime) || this._runtime.IsApplyingTransaction())
      throw Error("A workspace change is in progress. Try again.")
    if (!this.Store.HasLoaded || this.Store.WriteBlocked)
      throw Error("Workspace settings could not be loaded. The saved file was not changed.")
    match := this._thumbnailMatch(record)
    appKey := SyntheticWorkspaceStateSchema.ThumbnailAppKey(match)
    if (appKey = "" || !SyntheticWorkspaceStateSchema.IsThumbnailMode(mode))
      throw ValueError("Select an application and a valid thumbnail mode.")
    if (this.GetThumbnailMode(record) == mode)
      return false
    this._savingSettings := true
    try {
      candidate := this._runtime.IsSwitchingEnabled() ? this._buildCandidate() : SyntheticWorkspaceStateSchema.Validate(this._state)
      matchRule := 0
      usedIds := Map()
      for rule in candidate["appVisualRules"] {
        usedIds[rule["id"]] := true
        if (SyntheticWorkspaceStateSchema.ThumbnailAppKey(rule["match"]) == appKey && (!IsObject(matchRule) || rule.Has("thumbnailMode")))
          matchRule := rule
      }
      if (!IsObject(matchRule)) {
        ruleNumber := 1
        while (usedIds.Has("thumbnail-app-" ruleNumber))
          ruleNumber += 1
        matchRule := Map("id", "thumbnail-app-" ruleNumber, "priority", 0, "match", match, "visuals", Map())
        candidate["appVisualRules"].Push(matchRule)
      }
      matchRule["thumbnailMode"] := mode
      if (!this.Store.Reopen() || !this.Store.SaveNow(candidate, true))
        throw Error("Thumbnail settings could not be saved. The previous mode is still active.")
      this._state := candidate
      this._thumbnailModes[appKey] := mode
      this._localError := ""
      return true
    } finally this._savingSettings := false
  }

  _thumbnailMatch(record) {
    if (Trim(record.AppUserModelId) != "")
      return Map("appUserModelId", record.AppUserModelId)
    if (Trim(record.ExecutablePath) != "")
      return Map("executablePath", StrLower(record.ExecutablePath))
    return Map()
  }

  _readThumbnailModes() {
    for rule in this._state["appVisualRules"] {
      if (rule.Has("thumbnailMode"))
        this._thumbnailModes[SyntheticWorkspaceStateSchema.ThumbnailAppKey(rule["match"])] := rule["thumbnailMode"]
    }
  }

  _saveSlotMap() {
    return this.Save(true)
  }

  _buildCandidate(currentMatches:=0) {
    candidate := SyntheticWorkspaceStateSchema.Validate(this._state)
    runtime := this._runtime
    candidate["activeWorkspaceId"] := runtime.Model.GetActiveWorkspaceId()
    candidate["slotMap"] := runtime.Model.GetSlotMapSnapshot()
    profilesById := Map()
    for profile in candidate["windowProfiles"]
      profilesById[profile["id"]] := profile
    if (!(currentMatches is Map))
      currentMatches := this._matcher.Evaluate(candidate["windowProfiles"], runtime.Cache.GetAll())
    for record in runtime.Cache.GetAll() {
      if (!this._canSaveRecord(record, currentMatches) || !profilesById.Has(record.MatchedProfileId))
        continue
      profile := profilesById[record.MatchedProfileId]
      profile["workspaceId"] := record.WorkspaceId
      placement := record.State.Desired.Get("placement", 0)
      if (placement is Map && placement.Has("monitorKey") && placement.Has("normalized")) {
        profile["placementsByMonitor"][placement["monitorKey"]] := this._clone(placement["normalized"])
        profile["preferredMonitorKey"] := placement["monitorKey"]
      }
    }
    workspaces := []
    for savedWorkspace in candidate["workspaces"] {
      workspace := runtime.Model.GetWorkspace(savedWorkspace["id"])
      savedWorkspace["customName"] := workspace.CustomName
      savedWorkspace["customColor"] := workspace.CustomColor
      savedWorkspace["layoutsByMonitor"] := this._clone(workspace.LayoutsByMonitor)
      for monitorKey, layout in savedWorkspace["layoutsByMonitor"] {
        if (layout["templateId"] = "split") {
          treeIds := Map()
          SyntheticWorkspaceTiles.Validate(layout["tileTree"], treeIds)
          keepIds := Map()
          for profileId in this._filterProfileIds(treeIds, workspace.Id, profilesById)
            keepIds[profileId] := profileId
          layout["tileTree"] := SyntheticWorkspaceTiles.MapIds(layout["tileTree"], keepIds)
        } else layout["profileOrder"] := this._filterProfileIds(layout["profileOrder"], workspace.Id, profilesById)
      }
      focusIds := []
      for runtimeRecordId in workspace.FocusHistory {
        record := runtime.Cache.GetByRuntimeId(runtimeRecordId)
        if (IsObject(record) && this._canSaveRecord(record, currentMatches) && record.WorkspaceId = workspace.Id)
          this._appendUnique(focusIds, record.MatchedProfileId)
      }
      for profileId in this._filterProfileIds(savedWorkspace["focusHistory"], workspace.Id, profilesById)
        this._appendUnique(focusIds, profileId)
      savedWorkspace["focusHistory"] := focusIds
      workspaces.Push(savedWorkspace)
    }
    candidate["workspaces"] := workspaces
    return SyntheticWorkspaceStateSchema.Validate(candidate)
  }

  _restorePlacement(record, profile) {
    placements := profile["placementsByMonitor"]
    if (!placements.Count || record.State.Desired.Has("placement"))
      return false
    monitorKey := profile.Get("preferredMonitorKey", "")
    if (!placements.Has(monitorKey))
      monitorKey := record.State.Observed.Get("monitor", Map()).Get("key", "")
    if (!placements.Has(monitorKey)) {
      monitorKey := ""
      for savedMonitorKey, normalized in placements {
        monitorKey := savedMonitorKey
        break
      }
    }
    record.State.Desired["placement"] := Map("monitorKey", monitorKey, "normalized", this._clone(placements[monitorKey]))
    record.RestoredPlacementPending := true
    return true
  }

  _restoreFocusHistories(profilesById) {
    runtime := this._runtime
    runtimeIdsByProfile := Map()
    for record in runtime.Cache.GetAll() {
      if (record.IdentitySaveEligible && record.MatchedProfileId != "")
        runtimeIdsByProfile[record.MatchedProfileId] := record.RuntimeRecordId
    }
    for savedWorkspace in this._state["workspaces"] {
      workspace := runtime.Model.GetWorkspace(savedWorkspace["id"])
      for profileId in savedWorkspace["focusHistory"] {
        if (!runtimeIdsByProfile.Has(profileId) || profilesById[profileId]["workspaceId"] != workspace.Id)
          continue
        runtimeRecordId := runtimeIdsByProfile[profileId]
        record := runtime.Cache.GetByRuntimeId(runtimeRecordId)
        if (record.WorkspaceId = workspace.Id)
          this._appendUnique(workspace.FocusHistory, runtimeRecordId)
      }
    }
  }

  _applyVisuals(record, visuals) {
    if (!record.HasSessionOutlineColor) {
      outlineColor := visuals.Get("outlineColor", "")
      record.OutlineColorOverride := outlineColor = "" ? "" : "#" outlineColor
    }
    if (visuals.Has("customTitle") && visuals["customTitle"] != "")
      record.DisplayTitle := visuals["customTitle"]
    if (visuals.Has("color") && visuals["color"] != "")
      record.BaseColor := visuals["color"]
  }

  _profilesById() {
    profilesById := Map()
    for profile in this._state["windowProfiles"]
      profilesById[profile["id"]] := profile
    return profilesById
  }

  _canSaveRecord(record, currentMatches) {
    result := currentMatches[record.RuntimeRecordId]
    return record.IdentitySaveEligible && record.MatchedProfileId != "" && result["saveEligible"] && result["profileId"] = record.MatchedProfileId
  }

  _nextProfileId() {
    profilesById := this._profilesById()
    profileNumber := 1
    while (profilesById.Has("window-profile-" profileNumber))
      profileNumber += 1
    return "window-profile-" profileNumber
  }

  _filterProfileIds(profileIds, workspaceId, profilesById) {
    filteredIds := []
    for profileId in profileIds {
      if (profilesById.Has(profileId) && profilesById[profileId]["workspaceId"] = workspaceId)
        this._appendUnique(filteredIds, profileId)
    }
    return filteredIds
  }

  _appendUnique(values, value) {
    for existingValue in values {
      if (existingValue = value)
        return
    }
    values.Push(value)
  }

  _clone(value) {
    if (value is Map) {
      result := Map()
      for propertyName, propertyValue in value
        result[propertyName] := this._clone(propertyValue)
      return result
    }
    if (value is Array) {
      result := []
      for item in value
        result.Push(this._clone(item))
      return result
    }
    return value
  }
}
