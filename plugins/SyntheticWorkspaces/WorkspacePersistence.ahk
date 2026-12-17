#Include WorkspaceStateStore.ahk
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
    this._noticeOffApps := Map()
    this._appPins := Map()
    ; New windows that a user profile placed on a workspace that is not active. The runtime takes them after each resolve.
    this._arrivedElsewhere := []
    this._readThumbnailModes()
    this._captureCallback := this._captureDeferredState.Bind(this)
    ; The restart hand-off. See WriteHandoff.
    this.HandoffBackend := 0
    this._handoffRead := false
    this._handoffEntries := Map()
  }

  static HandoffMaxAgeSeconds := 600
  ; Title profiles of closed windows are kept up to this count per app. The oldest go first.
  static MaxTitleProfilesPerApp := 12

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
    this._handoffRead := false
    this._handoffEntries := Map()
  }

  ; Write the one-shot restart hand-off. It is the only file that holds HWND and PID. A window with several copies (VS Code, browsers) has no stable profile, so without it a restart of Haribol loses its workspace. The next start reads the file once, deletes it, and accepts an entry only for the same live window: same HWND, PID, process start time, window class and executable. The file is never part of synthetic-workspaces.json.
  WriteHandoff() {
    backend := this.HandoffBackend
    if (!IsObject(backend) || !IsObject(this._runtime))
      return false
    windows := []
    try {
      for record in this._runtime.Cache.GetAll() {
        if (record.Classification != "managed" || record.WorkspaceId = "" || !record.Pid || record.OwnerHwnd)
          continue
        processStart := backend.ReadProcessStartTime(record.Pid)
        if (processStart = "")
          continue
        entry := Map("hwnd", record.Hwnd, "pid", record.Pid, "processStart", processStart, "windowClass", record.WindowClass,
          "executableName", record.ExecutableName, "workspaceId", record.WorkspaceId)
        placement := record.State.Desired.Get("placement", 0)
        ; A frame staged in the overview for a closed workspace is newer than the desired placement.
        if (HasMethod(this._runtime, "GetDeferredPlacementForSave") && (deferred := this._runtime.GetDeferredPlacementForSave(record.RuntimeRecordId)) is Map)
          placement := deferred
        if (placement is Map && placement.Has("monitorKey") && placement.Has("normalized"))
          entry["placement"] := this._clone(placement)
        windows.Push(entry)
      }
      return backend.WriteText(SyntheticWorkspaceStateJsonCodec().Stringify(Map("version", 1, "writtenAt", A_NowUTC, "windows", windows)))
    } catch Error as handoffError {
      this.LastError := handoffError.Message
      return false
    }
  }

  ; Read the hand-off once per start and delete it. An old, invalid or missing file gives no entries.
  _takeHandoff() {
    if (this._handoffRead)
      return this._handoffEntries
    this._handoffRead := true
    this._handoffEntries := Map()
    backend := this.HandoffBackend
    if (!IsObject(backend))
      return this._handoffEntries
    try {
      sourceText := backend.ReadText()
      try backend.Delete()
      if (Type(sourceText) != "String" || sourceText = "")
        return this._handoffEntries
      handoff := SyntheticWorkspaceStateJsonCodec().Parse(sourceText)
      writtenAt := handoff.Get("writtenAt", "")
      if (handoff.Get("version", 0) != 1 || !RegExMatch(writtenAt, "^\d{14}$"))
        return this._handoffEntries
      age := DateDiff(A_NowUTC, writtenAt, "Seconds")
      if (age < 0 || age > SyntheticWorkspacePersistence.HandoffMaxAgeSeconds)
        return this._handoffEntries
      for entry in handoff.Get("windows", []) {
        if (this._isHandoffEntry(entry))
          this._handoffEntries[entry["hwnd"]] := entry
      }
    } catch Error as handoffError {
      this._handoffEntries := Map()
      this.LastError := handoffError.Message
    }
    return this._handoffEntries
  }

  _isHandoffEntry(entry) {
    if (!(entry is Map))
      return false
    for fieldName in ["hwnd", "pid"] {
      if (!(entry.Get(fieldName, "") is Integer) || entry[fieldName] <= 0)
        return false
    }
    for fieldName in ["processStart", "windowClass", "executableName", "workspaceId"] {
      if (Type(entry.Get(fieldName, 0)) != "String")
        return false
    }
    if (entry["processStart"] = "" || entry["workspaceId"] = "")
      return false
    if (entry.Has("placement")) {
      placement := entry["placement"]
      if (!(placement is Map) || Type(placement.Get("monitorKey", 0)) != "String" || !(placement.Get("normalized", 0) is Map))
        return false
      for fieldName in ["left", "top", "width", "height"] {
        fieldValue := placement["normalized"].Get(fieldName, "")
        if (!IsNumber(fieldValue) || fieldValue < -10 || fieldValue > 10)
          return false
      }
    }
    return true
  }

  _applyHandoff(record, entry) {
    backend := this.HandoffBackend
    if (record.Classification != "managed" || record.Pid != entry["pid"] || !(record.WindowClass == entry["windowClass"])
      || StrCompare(record.ExecutableName, entry["executableName"], false) != 0)
      return false
    try {
      if (backend.ReadProcessStartTime(record.Pid) !== entry["processStart"])
        return false
      this._runtime.Model.GetWorkspace(entry["workspaceId"])
    } catch
      return false
    record.AssignWorkspace(entry["workspaceId"])
    ; The hand-off was written at the last exit, so its frame is newer than any frame this start found before. An older desired frame must not win.
    if (entry.Has("placement")) {
      record.State.Desired["placement"] := this._clone(entry["placement"])
      if (record.State.Desired.Has("geometry"))
        record.State.Desired.Delete("geometry")
      record.RestoredPlacementPending := true
    }
    record.HandoffRestored := true
    return true
  }

  ResolveWindows() {
    runtime := this._runtime
    records := runtime.Cache.GetAll()
    handoffRestored := false
    handoff := this._takeHandoff()
    if (handoff.Count) {
      for record in records {
        if (!record.HandoffRestored && handoff.Has(record.Hwnd) && this._applyHandoff(record, handoff[record.Hwnd]))
          handoffRestored := true
        ; A window that opened after the last exit has no entry. Map.Delete throws for a missing key, and that stopped the startup.
        if (handoff.Has(record.Hwnd))
          handoff.Delete(record.Hwnd)
      }
    }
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
    if (this._updateTitleProfiles(roots))
      addedProfile := true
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
      ; A window that opened while Haribol runs stays on the workspace where it opened (the active one). A pin of its app, or a user profile of the window, sends it to its workspace; then the runtime tells the user where it went. Checked once per window.
      if (!record.HasOwnProp("OpenedWhileRunning")) {
        record.OpenedWhileRunning := priorProfileId = "" && record.LastStableProfileId = "" && !record.HandoffRestored && !record.IdentitySessionChanged
          && HasMethod(runtime, "IsStarting") && !runtime.IsStarting()
        record.PinChecked := false
      }
      ; A new window is often not a managed window on the first pass (it is still hidden). Wait for it; do not let the normal path mark its profile as stable before.
      if (record.OpenedWhileRunning && record.LastStableProfileId = "" && record.Classification != "managed")
        continue
      if (record.OpenedWhileRunning && !record.PinChecked) {
        record.PinChecked := true
        if (this._sendToWorkspace(record, this.GetAppPin(record), 0))
          restored := true
      }
      if (record.MatchedProfileId = "")
        continue
      profile := profilesById[record.MatchedProfileId]
      ; The first profile of such a window: an automatic profile follows the window; a user profile sends it to its workspace (when no app pin did).
      if (record.OpenedWhileRunning && record.LastStableProfileId = "" && !record.IdentitySessionChanged) {
        if (profile["source"] = "user" && this.GetAppPin(record) = "" && this._sendToWorkspace(record, profile["workspaceId"], profile))
          restored := true
        record.LastStableProfileId := record.MatchedProfileId
        this._applyVisuals(record, profile["visuals"])
        continue
      }
      ; A window that had a stable identity in this session keeps its workspace when a title profile takes part in the change. A title change must not move it.
      if (record.LastStableProfileId != "" && record.LastStableProfileId != record.MatchedProfileId
        && (this._isTitleProfileId(record.LastStableProfileId, profilesById) || this._matcher.IsTitleProfile(profile))) {
        record.LastStableProfileId := record.MatchedProfileId
        this._applyVisuals(record, profile["visuals"])
        continue
      }
      if (record.LastStableProfileId != "" && record.LastStableProfileId != record.MatchedProfileId) {
        record.HasSessionOutlineColor := false
        record.IdentitySessionChanged := false
        record.RestoredPlacementPending := false
        record.State.Desired := Map("workspaceId", record.WorkspaceId)
      }
      ; The hand-off is newer than the saved profile, so it wins for the same live window.
      if (priorProfileId != record.MatchedProfileId && !record.IdentitySessionChanged && !record.HandoffRestored) {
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
    return restored || handoffRestored
  }

  ; Give each managed root with a unique title key the title profile of that key. A new key gets a new profile with the current workspace of the window.
  _updateTitleProfiles(roots) {
    profiles := this._state["windowProfiles"]
    added := false
    for record in roots {
      if (record.WorkspaceId = "")
        continue
      match := this._matcher.BuildTitleMatch(record, roots)
      if (!(match is Map))
        continue
      found := 0
      for profile in profiles {
        if (this._matcher.IsTitleProfile(profile) && this._matcher.SameTitleMatch(profile["match"], match)) {
          found := profile
          break
        }
      }
      if (!IsObject(found)) {
        found := Map("id", this._nextProfileId(), "source", "auto", "priority", 0, "identityConfirmed", false,
          "match", match, "workspaceId", record.WorkspaceId, "placementsByMonitor", Map(), "visuals", Map())
        profiles.Push(found)
        added := true
        record.TitleProfileId := found["id"]
        this._trimTitleProfiles(found)
      }
      record.TitleProfileId := found["id"]
    }
    return added
  }

  _trimTitleProfiles(newProfile) {
    liveIds := Map()
    for record in this._runtime.Cache.GetAll() {
      for profileId in [record.TitleProfileId, record.MatchedProfileId, record.LastStableProfileId] {
        if (profileId != "")
          liveIds[profileId] := true
      }
    }
    sameApp := []
    for profile in this._state["windowProfiles"] {
      if (this._matcher.IsTitleProfile(profile) && StrCompare(profile["match"].Get("executablePath", "") profile["match"].Get("executableName", ""), newProfile["match"].Get("executablePath", "") newProfile["match"].Get("executableName", ""), false) = 0)
        sameApp.Push(profile)
    }
    removeIds := Map()
    extra := sameApp.Length - SyntheticWorkspacePersistence.MaxTitleProfilesPerApp
    for profile in sameApp {
      if (extra <= 0)
        break
      if (liveIds.Has(profile["id"]))
        continue
      removeIds[profile["id"]] := true
      extra -= 1
    }
    if (removeIds.Count)
      this._removeProfiles(removeIds)
  }

  ; Remove profiles and every saved reference to them.
  _removeProfiles(removeIds) {
    profiles := this._state["windowProfiles"]
    loop profiles.Length {
      profileIndex := profiles.Length - A_Index + 1
      if (removeIds.Has(profiles[profileIndex]["id"]))
        profiles.RemoveAt(profileIndex)
    }
    keepIds := Map()
    for profile in profiles
      keepIds[profile["id"]] := profile["id"]
    for savedWorkspace in this._state["workspaces"] {
      focusIds := []
      for profileId in savedWorkspace["focusHistory"] {
        if (keepIds.Has(profileId))
          focusIds.Push(profileId)
      }
      savedWorkspace["focusHistory"] := focusIds
      for monitorKey, layout in savedWorkspace["layoutsByMonitor"] {
        if (layout.Has("tileTree") && layout["tileTree"] is Map)
          layout["tileTree"] := SyntheticWorkspaceTiles.MapIds(layout["tileTree"], keepIds)
        orderIds := []
        for profileId in layout.Get("profileOrder", []) {
          if (keepIds.Has(profileId))
            orderIds.Push(profileId)
        }
        layout["profileOrder"] := orderIds
      }
    }
  }

  _isTitleProfileId(profileId, profilesById) {
    return profilesById.Has(profileId) && this._matcher.IsTitleProfile(profilesById[profileId])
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
      SyntheticWorkspacePersistence._putWallpaper(savedWorkspace, workspace.Wallpaper)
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
          workspace.Wallpaper := savedWorkspace.Get("wallpaper", "")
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

  static _putWallpaper(savedWorkspace, wallpaper) {
    if (wallpaper != "")
      savedWorkspace["wallpaper"] := wallpaper
    else if (savedWorkspace.Has("wallpaper"))
      savedWorkspace.Delete("wallpaper")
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
      if (rule.Get("newWindowNotice", "") = "off")
        this._noticeOffApps[SyntheticWorkspaceStateSchema.ThumbnailAppKey(rule["match"])] := true
      if (rule.Get("pinnedWorkspaceId", "") != "")
        this._appPins[SyntheticWorkspaceStateSchema.ThumbnailAppKey(rule["match"])] := rule["pinnedWorkspaceId"]
    }
  }

  ; The app keys of a window: its app id, else its program path. The same keys as the thumbnail rules.
  IsNewWindowNoticeOff(record) {
    appKey := this.GetThumbnailAppKey(record)
    return (appKey != "" && this._noticeOffApps.Has(appKey)) || this._noticeOffApps.Has("path:" StrLower(record.ExecutablePath))
  }

  SaveNewWindowNoticeOff(record) {
    if (this.IsNewWindowNoticeOff(record))
      return false
    appKey := this._saveAppRule(record, "notice-app-", (rule) => rule["newWindowNotice"] := "off")
    this._noticeOffApps[appKey] := true
    return true
  }

  ; Show the notice for new windows of this app again.
  ClearNewWindowNoticeOff(record) {
    if (!this.IsNewWindowNoticeOff(record))
      return false
    appKey := this._saveAppRule(record, "notice-app-", (rule) => rule.Has("newWindowNotice") && rule.Delete("newWindowNotice"))
    this._noticeOffApps.Delete(appKey)
    if (this._noticeOffApps.Has("path:" StrLower(record.ExecutablePath)))
      this._noticeOffApps.Delete("path:" StrLower(record.ExecutablePath))
    return true
  }

  ; The workspace that the app of this window is pinned to, or "".
  GetAppPin(record) {
    appKey := this.GetThumbnailAppKey(record)
    if (appKey != "" && this._appPins.Has(appKey))
      return this._appPins[appKey]
    return this._appPins.Get("path:" StrLower(record.ExecutablePath), "")
  }

  ; Pin the app of this window to a workspace, or unpin it with "". Windows that are open now do not move.
  SetAppPin(record, workspaceId) {
    if (workspaceId != "")
      this._runtime.Model.GetWorkspace(workspaceId)
    if (this.GetAppPin(record) = workspaceId)
      return false
    appKey := this._saveAppRule(record, "pin-app-", (rule) => workspaceId != "" ? rule["pinnedWorkspaceId"] := workspaceId : rule.Has("pinnedWorkspaceId") && rule.Delete("pinnedWorkspaceId"))
    if (workspaceId != "")
      this._appPins[appKey] := workspaceId
    else {
      this._appPins.Delete(appKey)
      if (this._appPins.Has("path:" StrLower(record.ExecutablePath)))
        this._appPins.Delete("path:" StrLower(record.ExecutablePath))
    }
    return true
  }

  ; Change the app rule of this window (one rule per app) and save at once. Returns the app key.
  _saveAppRule(record, idPrefix, change) {
    if (this._savingSettings || !IsObject(this._runtime) || this._runtime.IsApplyingTransaction())
      throw Error("A workspace change is in progress. Try again.")
    if (!this.Store.HasLoaded || this.Store.WriteBlocked)
      throw Error("Workspace settings could not be loaded. The saved file was not changed.")
    match := this._thumbnailMatch(record)
    appKey := SyntheticWorkspaceStateSchema.ThumbnailAppKey(match)
    if (appKey = "")
      throw ValueError("This window has no app identity for a rule.")
    this._savingSettings := true
    try {
      candidate := this._runtime.IsSwitchingEnabled() ? this._buildCandidate() : SyntheticWorkspaceStateSchema.Validate(this._state)
      matchRule := 0
      usedIds := Map()
      for rule in candidate["appVisualRules"] {
        usedIds[rule["id"]] := true
        if (SyntheticWorkspaceStateSchema.ThumbnailAppKey(rule["match"]) == appKey && !IsObject(matchRule))
          matchRule := rule
      }
      if (!IsObject(matchRule)) {
        ruleNumber := 1
        while (usedIds.Has(idPrefix ruleNumber))
          ruleNumber += 1
        matchRule := Map("id", idPrefix ruleNumber, "priority", 0, "match", match, "visuals", Map())
        candidate["appVisualRules"].Push(matchRule)
      }
      change.Call(matchRule)
      if (!this.Store.Reopen() || !this.Store.SaveNow(candidate, true))
        throw Error("The app rule could not be saved.")
      this._state := candidate
      this._localError := ""
      return appKey
    } finally this._savingSettings := false
  }

  _sendToWorkspace(record, workspaceId, profile) {
    if (workspaceId = "" || workspaceId = record.WorkspaceId)
      return false
    record.AssignWorkspace(workspaceId)
    if (IsObject(profile))
      this._restorePlacement(record, profile)
    if (workspaceId != this._runtime.Model.GetActiveWorkspaceId())
      this._arrivedElsewhere.Push(record)
    return true
  }

  TakeArrivedElsewhere() {
    arrived := this._arrivedElsewhere
    this._arrivedElsewhere := []
    return arrived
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
    records := runtime.Cache.GetAll()
    for record in records {
      ; The title profile keeps the latest workspace of its key even while a stronger profile matches the window.
      titleProfile := record.TitleProfileId != "" && record.TitleProfileId != record.MatchedProfileId ? profilesById.Get(record.TitleProfileId, 0) : 0
      if (IsObject(titleProfile) && record.WorkspaceId != "" && this._ownsTitleProfile(record, titleProfile, records))
        this._saveRecordToProfile(record, titleProfile)
      if (!this._canSaveRecord(record, currentMatches) || !profilesById.Has(record.MatchedProfileId))
        continue
      this._saveRecordToProfile(record, profilesById[record.MatchedProfileId])
    }
    workspaces := []
    for savedWorkspace in candidate["workspaces"] {
      workspace := runtime.Model.GetWorkspace(savedWorkspace["id"])
      savedWorkspace["customName"] := workspace.CustomName
      savedWorkspace["customColor"] := workspace.CustomColor
      SyntheticWorkspacePersistence._putWallpaper(savedWorkspace, workspace.Wallpaper)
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

  _saveRecordToProfile(record, profile) {
    profile["workspaceId"] := record.WorkspaceId
    placement := record.State.Desired.Get("placement", 0)
    if (placement is Map && placement.Has("monitorKey") && placement.Has("normalized")) {
      profile["placementsByMonitor"][placement["monitorKey"]] := this._clone(placement["normalized"])
      profile["preferredMonitorKey"] := placement["monitorKey"]
    }
  }

  ; The window still has the key of the title profile, and no other live window has it.
  _ownsTitleProfile(record, profile, records) {
    if (!this._matcher._matches(profile["match"], record, Map()))
      return false
    for otherRecord in records {
      if (otherRecord != record && otherRecord.Classification = "managed" && !otherRecord.OwnerHwnd && this._matcher._matches(profile["match"], otherRecord, Map()))
        return false
    }
    return true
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
