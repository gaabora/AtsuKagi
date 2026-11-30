#Include CapsLockSession.ahk

class SyntheticWorkspaceInputBindings {
  static Build(hotkeys, switchMode:="while-held") {
    options := Map("switchMode", switchMode, "tapAction", "SwitchKeyboardLayout()", "altAction", "SwitchSelectedTextCase()", "ctrlAction", "SwitchSelectedTextLayout()", "overviewAction", "ToggleSyntheticWorkspaceOverview()", "legacyActions", Map(), "workspaceActions", Map())
    for directionMask, slotId in SyntheticWorkspaceCapsLockSession.DIRECTION_SLOTS
      options["workspaceActions"][slotId] := "SwitchSyntheticWorkspace(" slotId ")"
    if (!IsObject(hotkeys) || !HasMethod(hotkeys, "__Enum"))
      return options
    options["tapAction"] := ""
    options["altAction"] := ""
    options["ctrlAction"] := ""
    for hotkeyText, actionText in hotkeys {
      bindingId := this.GetOwnedBindingId(hotkeyText)
      if (bindingId = "")
        continue
      if (bindingId = "tap" || bindingId = "alt" || bindingId = "ctrl" || bindingId = "overview")
        options[bindingId "Action"] := actionText
      else if (SubStr(bindingId, 1, 7) = "legacy:")
        options["legacyActions"][SubStr(bindingId, 8)] := actionText
      else
        options["workspaceActions"][bindingId] := actionText
    }
    return options
  }

  static GetOwnedBindingId(hotkeyText) {
    normalized := StrLower(RegExReplace(Trim(hotkeyText), "\s+", ""))
    normalized := RegExReplace(normalized, "^[*$]+", "")
    normalized := StrReplace(normalized, "vk14", "capslock")
    normalized := StrReplace(normalized, "sc03a", "capslock")
    directBindings := Map("capslock", "tap", "!capslock", "alt", "^capslock", "ctrl", "<!capslock", "legacy:lalt", ">!capslock", "legacy:ralt", "<^capslock", "legacy:lctrl", ">^capslock", "legacy:rctrl")
    if (directBindings.Has(normalized))
      return directBindings[normalized]
    suffixes := StrSplit(normalized, "&")
    if (suffixes.Length < 2 || suffixes.Length > 3 || suffixes[1] != "capslock")
      return ""
    if (suffixes.Length = 2 && (suffixes[2] = "space" || suffixes[2] = "sc039" || suffixes[2] = "vk20"))
      return "overview"
    aliases := Map("sc011", "w", "sc020", "d", "sc01f", "s", "sc01e", "a", "vk57", "w", "vk44", "d", "vk53", "s", "vk41", "a")
    directionMask := 0
    for idx, suffix in suffixes {
      if (idx = 1)
        continue
      keyId := aliases.Get(suffix, suffix)
      if (!SyntheticWorkspaceCapsLockSession.DIRECTION_BITS.Has(keyId))
        return ""
      directionBit := SyntheticWorkspaceCapsLockSession.DIRECTION_BITS[keyId]
      if (directionMask & directionBit)
        return ""
      directionMask |= directionBit
    }
    return SyntheticWorkspaceCapsLockSession.DIRECTION_SLOTS.Get(directionMask, "")
  }
}
