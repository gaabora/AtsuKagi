class SyntheticWorkspaceOverviewInputBindings {

  static Build(confirmText:="e", backText:="q") {
    confirmKeys := this._parse(confirmText, "enter")
    backKeys := this._parse(backText, "escape")
    usedKeys := Map("w", true, "a", true, "s", true, "d", true)
    bindings := []
    keyIds := ["w", "a", "s", "d"]
    ; WASD selects a window, Alt+WASD a workspace, Shift+WASD moves the window in its workspace, Shift+Alt+WASD sends it to the next workspace.
    for keyId, action in Map("w", "north", "a", "west", "s", "south", "d", "east") {
      bindings.Push(Map("key", keyId, "withoutModifiers", true, "action", "NavigateSyntheticWorkspaceOverview(" action "," keyId ")"))
      bindings.Push(Map("key", keyId, "exactModifiers", ["alt"], "action", "NavigateSyntheticWorkspaceOverview(space-" action "," keyId ")"))
      bindings.Push(Map("key", keyId, "exactModifiers", ["shift"], "action", "NavigateSyntheticWorkspaceOverview(move-" action "," keyId ")"))
      bindings.Push(Map("key", keyId, "exactModifiers", ["alt", "shift"], "action", "NavigateSyntheticWorkspaceOverview(send-" action "," keyId ")"))
    }
    for action, keys in Map("confirm", confirmKeys, "back", backKeys) {
      for keyId in keys {
        if (usedKeys.Has(keyId))
          throw ValueError("Overview keys must not overlap navigation or another command", -1, keyId)
        usedKeys[keyId] := true
        keyIds.Push(keyId)
        bindings.Push(Map("key", keyId, "withoutModifiers", true, "action", "NavigateSyntheticWorkspaceOverview(" action "," keyId ")"))
      }
    }
    ownedCodes := []
    for keyId in keyIds
      ownedCodes.Push(this.GetCode(keyId))
    return Map("bindings", bindings, "keyIds", keyIds, "settings", Map("confirmKeys", this._labels(confirmKeys), "backKeys", this._labels(backKeys), "ownedCodes", ownedCodes))
  }

  static GetCode(keyId) {
    if (RegExMatch(keyId, "^[a-z]$"))
      return "Key" StrUpper(keyId)
    if (RegExMatch(keyId, "^[0-9]$"))
      return "Digit" keyId
    codes := Map("enter", "Enter", "escape", "Escape", "space", "Space", "tab", "Tab", "backspace", "Backspace", "delete", "Delete", "insert", "Insert", "home", "Home", "end", "End", "pgup", "PageUp", "pgdn", "PageDown", "up", "ArrowUp", "down", "ArrowDown", "left", "ArrowLeft", "right", "ArrowRight")
    if (codes.Has(keyId))
      return codes[keyId]
    if (RegExMatch(keyId, "^f([1-9]|1[0-9]|2[0-4])$"))
      return StrUpper(keyId)
    throw ValueError("Use a single letter, digit, F1-F24, or a named navigation key", -1, keyId)
  }

  static _parse(text, primaryKey) {
    if (Type(text) != "String")
      throw TypeError("Overview extra keys must be comma-separated text")
    keys := [primaryKey]
    seen := Map(primaryKey, true)
    for token in StrSplit(text, ",") {
      keyId := StrLower(Trim(token))
      if (keyId = "")
        continue
      keyId := Map("return", "enter", "esc", "escape", "pageup", "pgup", "pagedown", "pgdn").Get(keyId, keyId)
      this.GetCode(keyId)
      if (!seen.Has(keyId)) {
        keys.Push(keyId)
        seen[keyId] := true
      }
    }
    return keys
  }

  static _labels(keys) {
    labels := []
    for keyId in keys {
      code := this.GetCode(keyId)
      labels.Push(RegExMatch(keyId, "^[a-z0-9]$") ? StrUpper(keyId) : code)
    }
    return labels
  }
}
