#Include WorkspaceModel.ahk

class SyntheticWorkspaceRuntimeWindowRecord {
  __New(runtimeRecordId, snapshot, workspaceId:="", workspaceIndex:=0) {
    if (Type(runtimeRecordId) != "String" || Trim(runtimeRecordId) = "")
      throw ValueError("Runtime record ID must be a non-empty string", -1, runtimeRecordId)
    this._runtimeRecordId := runtimeRecordId
    this.State := SyntheticWorkspaceRuntimeWindowState()
    this._workspaceId := ""
    this._workspaceIndex := workspaceIndex
    this.LastFocusTime := 0
    this.MatchedProfileId := ""
    this.IdentityConfidence := "none"
    this.IdentityReason := "Identity has not been checked"
    this.IdentitySaveEligible := false
    this.NeedsIdentityRule := true
    this.IdentitySessionLabel := ""
    this.IdentitySaveStatus := "Not saved - define identity"
    this.IdentitySessionChanged := false
    this.OutlineColorOverride := ""
    this.HasSessionOutlineColor := false
    this.LastStableProfileId := ""
    this.RestoredPlacementPending := false
    this.HandoffRestored := false
    ; The title profile of the latest unique title key of this window. See SyntheticWorkspaceWindowTitleKey.
    this.TitleProfileId := ""
    this.UpdateSnapshot(snapshot)
    this.AssignWorkspace(workspaceId)
  }

  RuntimeRecordId {
    get => this._runtimeRecordId
  }

  WorkspaceId {
    get => this._workspaceId
  }

  UpdateSnapshot(snapshot) {
    if (!(snapshot is Map))
      throw TypeError("Runtime window snapshot must be a Map")
    windowHwnd := snapshot.Get("hwnd", 0)
    if (!windowHwnd)
      throw ValueError("Runtime window snapshot must contain a valid HWND", -1, windowHwnd)
    if (this.HasOwnProp("Hwnd") && this.Hwnd != windowHwnd)
      throw ValueError("Runtime window record HWND cannot change", -1, windowHwnd)
    this.Hwnd := windowHwnd
    this.Pid := snapshot.Get("pid", 0)
    this.IsHaribolShell := !!snapshot.Get("isHaribolShell", false)
    this.ExecutablePath := snapshot.Get("executablePath", "")
    this.ExecutableName := snapshot.Get("executableName", "")
    this.WindowClass := snapshot.Get("windowClass", "")
    this.AppUserModelId := snapshot.Get("appUserModelId", "")
    this.AppUserModelIdAvailable := !!snapshot.Get("appUserModelIdAvailable", false)
    this.AppUserModelIdReason := snapshot.Get("appUserModelIdReason", "")
    this.Title := snapshot.Get("title", "")
    this.NormalizedTitle := snapshot.Has("normalizedTitle") ? snapshot["normalizedTitle"] : this._normalizeTitle(this.Title)
    this.OwnerHwnd := snapshot.Get("ownerHwnd", 0)
    this.RootOwnerHwnd := snapshot.Get("rootOwnerHwnd", this.Hwnd)
    this.PopupHwnd := snapshot.Get("popupHwnd", 0)
    this.Classification := snapshot.Get("classification", "")
    this.ClassificationReason := snapshot.Get("classificationReason", "")
    this._validateClassification(this.Classification, this.ClassificationReason)
    this.Responsive := !!snapshot.Get("responsive", true)
    this.CaptureProtected := !!snapshot.Get("captureProtected", false)
    this.MetadataReadable := !!snapshot.Get("metadataReadable", true)
    this.SnapshotFailed := !!snapshot.Get("snapshotFailed", false)
    this.OwnerDecoration := !!snapshot.Get("ownerDecoration", false)
    observedState := Map(
      "geometry", this._cloneMap(snapshot.Get("geometry", 0)),
      "normalGeometry", this._cloneMap(snapshot.Get("normalGeometry", 0)),
      "monitor", this._cloneMap(snapshot.Get("monitor", 0)),
      "resizable", !!snapshot.Get("resizable", false),
      "visible", !!snapshot.Get("visible", false),
      "minimized", !!snapshot.Get("minimized", false),
      "maximized", !!snapshot.Get("maximized", false),
      "fullscreen", !!snapshot.Get("fullscreen", false),
      "topmost", !!snapshot.Get("topmost", false),
      "cloaked", !!snapshot.Get("cloaked", false),
      "stackIndex", snapshot.Get("stackIndex", 0)
    )
    this.State.Observed := observedState
    this.DefaultDisplayTitle := snapshot.Get("displayTitle", this.Title)
    this.DisplayTitle := this.DefaultDisplayTitle
    this.Icon := snapshot.Get("icon", 0)
    this.DefaultBaseColor := snapshot.Get("baseColor", "")
    this.BaseColor := this.DefaultBaseColor
    this.ColorPreset := snapshot.Get("colorPreset", "")
  }

  AssignWorkspace(workspaceId) {
    if (Type(workspaceId) != "String")
      throw TypeError("Runtime workspace ID must be a string")
    if (this._workspaceId !== workspaceId) {
      this._removeWorkspaceIndexEntry()
      this._workspaceId := workspaceId
      if (IsObject(this._workspaceIndex) && workspaceId != "") {
        if (!this._workspaceIndex.Has(workspaceId))
          this._workspaceIndex[workspaceId] := Map()
        this._workspaceIndex[workspaceId][this.RuntimeRecordId] := true
      }
    }
    this.State.Desired["workspaceId"] := workspaceId
  }

  DetachWorkspaceIndex() {
    this._removeWorkspaceIndexEntry()
    this._workspaceIndex := 0
  }

  _removeWorkspaceIndexEntry() {
    if (!IsObject(this._workspaceIndex) || this._workspaceId = "")
      return
    members := this._workspaceIndex[this._workspaceId]
    members.Delete(this.RuntimeRecordId)
    if (!members.Count)
      this._workspaceIndex.Delete(this._workspaceId)
  }

  SetClassification(classification, reason) {
    this._validateClassification(classification, reason)
    this.Classification := classification
    this.ClassificationReason := reason
  }

  UpdateObservedStackIndex(stackIndex) {
    this.State.Observed["stackIndex"] := stackIndex
  }

  _validateClassification(classification, reason) {
    validClasses := Map("managed", true, "owned-dialog", true, "global", true, "shell", true, "ignored", true, "unsupported", true)
    if (!validClasses.Has(classification))
      throw ValueError("Unknown runtime window classification", -1, classification)
    if (Type(reason) != "String" || Trim(reason) = "")
      throw ValueError("Runtime window classification requires a diagnostic reason", -1, reason)
  }

  _normalizeTitle(title) {
    return Trim(RegExReplace("" title, "\s+", " "))
  }

  _cloneMap(sourceMap) {
    if (!(sourceMap is Map))
      return Map()
    clonedMap := Map()
    for propertyName, propertyValue in sourceMap
      clonedMap[propertyName] := propertyValue
    return clonedMap
  }
}

class SyntheticWorkspaceRuntimeWindowCache {
  __New() {
    this._recordsByHwnd := Map()
    this._recordsByRuntimeId := Map()
    this._runtimeIdsByWorkspace := Map()
    this._nextRuntimeNumber := 1
    this.OnThumbnailRecordChanged := 0
  }

  Upsert(snapshot, workspaceId:="") {
    if (!(snapshot is Map))
      throw TypeError("Runtime window snapshot must be a Map")
    windowHwnd := snapshot.Get("hwnd", 0)
    if (!windowHwnd)
      throw ValueError("Runtime window snapshot must contain a valid HWND", -1, windowHwnd)
    if (this._recordsByHwnd.Has(windowHwnd)) {
      record := this._recordsByHwnd[windowHwnd]
      snapshotPid := snapshot.Get("pid", 0)
      if (!record.Pid || !snapshotPid || record.Pid = snapshotPid) {
        record.UpdateSnapshot(snapshot)
        record.AssignWorkspace(workspaceId)
        this._notifyThumbnailRecordChanged(record.RuntimeRecordId)
        return record
      }
      this.RemoveByHwnd(windowHwnd)
    }
    runtimeRecordId := "runtime-" this._nextRuntimeNumber
    this._nextRuntimeNumber += 1
    record := SyntheticWorkspaceRuntimeWindowRecord(runtimeRecordId, snapshot, workspaceId, this._runtimeIdsByWorkspace)
    this._recordsByHwnd[windowHwnd] := record
    this._recordsByRuntimeId[runtimeRecordId] := record
    this._notifyThumbnailRecordChanged(runtimeRecordId)
    return record
  }

  RemoveByHwnd(windowHwnd) {
    if (!this._recordsByHwnd.Has(windowHwnd))
      return false
    record := this._recordsByHwnd[windowHwnd]
    record.DetachWorkspaceIndex()
    this._recordsByHwnd.Delete(windowHwnd)
    this._recordsByRuntimeId.Delete(record.RuntimeRecordId)
    this._notifyThumbnailRecordChanged(record.RuntimeRecordId)
    return true
  }

  UpdateObservedGeometry(record, geometry) {
    prior := record.State.Observed["geometry"]
    record.State.Observed["geometry"] := geometry.Clone()
    if (prior.Get("width", 0) != geometry["width"] || prior.Get("height", 0) != geometry["height"])
      this._notifyThumbnailRecordChanged(record.RuntimeRecordId)
  }

  HasHwnd(windowHwnd) {
    return this._recordsByHwnd.Has(windowHwnd)
  }

  GetByHwnd(windowHwnd) {
    return this._recordsByHwnd.Has(windowHwnd) ? this._recordsByHwnd[windowHwnd] : 0
  }

  GetByRuntimeId(runtimeRecordId) {
    return this._recordsByRuntimeId.Has(runtimeRecordId) ? this._recordsByRuntimeId[runtimeRecordId] : 0
  }

  GetAll() {
    records := []
    for runtimeRecordId, record in this._recordsByRuntimeId
      records.Push(record)
    return records
  }

  GetByWorkspaceId(workspaceId) {
    records := []
    if (this._runtimeIdsByWorkspace.Has(workspaceId)) {
      for runtimeRecordId, member in this._runtimeIdsByWorkspace[workspaceId] {
        record := this._recordsByRuntimeId.Get(runtimeRecordId, 0)
        if (IsObject(record) && record.WorkspaceId == workspaceId)
          records.Push(record)
      }
    }
    return records
  }

  GetByClassification(classification) {
    records := []
    for runtimeRecordId, record in this._recordsByRuntimeId {
      if (record.Classification = classification)
        records.Push(record)
    }
    return records
  }

  GetHwnds() {
    windowHwnds := []
    for windowHwnd, record in this._recordsByHwnd
      windowHwnds.Push(windowHwnd)
    return windowHwnds
  }

  Count() {
    return this._recordsByHwnd.Count
  }

  _notifyThumbnailRecordChanged(runtimeRecordId) {
    if (IsObject(this.OnThumbnailRecordChanged))
      try this.OnThumbnailRecordChanged.Call(runtimeRecordId)
  }

  Clear() {
    for runtimeRecordId, record in this._recordsByRuntimeId
      record.DetachWorkspaceIndex()
    this._recordsByHwnd := Map()
    this._recordsByRuntimeId := Map()
  }
}
