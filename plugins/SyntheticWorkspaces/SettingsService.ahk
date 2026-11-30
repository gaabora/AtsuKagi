#Include WorkspaceStateStore.ahk
#Include SettingsDescriptor.ahk

class SyntheticWorkspaceSettingsService {
  __New(stateStore) {
    this._store := stateStore
    this._persistence := 0
  }

  Store {
    get => this._store
  }

  AttachPersistence(persistence) {
    if (persistence.Store != this.Store)
      throw ValueError("Workspace settings and runtime must use the same state store.")
    this._persistence := persistence
  }

  GetSnapshot() {
    state := IsObject(this._persistence) ? this._persistence.GetAppearanceState() : this.Store.Current
    workspacesById := Map()
    for workspace in state["workspaces"]
      workspacesById[workspace["id"]] := workspace
    slotInfo := SyntheticWorkspaceSettingsDescriptor.GetSlotInfo()
    rows := []
    for slotId in SyntheticWorkspaceModel.GetSlotIds() {
      workspace := workspacesById[state["slotMap"][slotId]]
      defaults := slotInfo[slotId]
      rows.Push(Map("id", workspace["id"], "slot", slotId, "badge", defaults["badge"], "directionLabel", defaults["label"],
        "customName", workspace["customName"], "customColor", workspace["customColor"], "defaultColor", defaults["color"],
        "label", workspace["customName"] != "" ? workspace["customName"] : defaults["badge"], "color", workspace["customColor"] != "" ? "#" workspace["customColor"] : defaults["color"]))
    }
    canEdit := this.Store.HasLoaded && !this.Store.WriteBlocked
    return Map("canEdit", canEdit, "error", canEdit ? "" : "Workspace settings could not be loaded. The saved file was not changed.", "workspaces", rows)
  }

  SaveAppearance(request) {
    try {
      if (!this.Store.HasLoaded || this.Store.WriteBlocked)
        throw Error("Workspace settings could not be loaded. The saved file was not changed.")
      if (!this.Store.Reopen())
        throw Error("Workspace settings cannot be saved now. Try again.")
      if (IsObject(this._persistence))
        return this._persistence.SaveAppearance(request)
      candidate := SyntheticWorkspaceSettingsService.ApplyAppearance(this.Store.Current, request)
      if (!this.Store.SaveNow(candidate, true))
        throw Error("Workspace settings could not be saved. The previous settings are still active.")
      return Map("ok", true)
    } catch Error as settingsError {
      return Map("ok", false, "error", settingsError.Message)
    }
  }

  ResetAppearance(workspaceId) {
    return this.SaveAppearance(Map("workspaceId", workspaceId, "customName", "", "customColor", ""))
  }

  static ApplyAppearance(state, request) {
    if (!(request is Map) || request.Count != 3 || !request.Has("workspaceId") || !request.Has("customName") || !request.Has("customColor"))
      throw ValueError("Workspace appearance requires a workspace ID, name, and color only.")
    if (Type(request["workspaceId"]) != "String")
      throw ValueError("Select a saved workspace.")
    candidate := SyntheticWorkspaceStateSchema.Validate(state)
    for workspace in candidate["workspaces"] {
      if (workspace["id"] != request["workspaceId"])
        continue
      workspace["customName"] := request["customName"]
      workspace["customColor"] := request["customColor"]
      return SyntheticWorkspaceStateSchema.Validate(candidate)
    }
    throw ValueError("Select a saved workspace.")
  }
}
