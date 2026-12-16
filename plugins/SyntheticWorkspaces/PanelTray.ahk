; The notification icons that programs add with Shell_NotifyIcon. This class keeps them in order and has no platform calls.
; The Windows host reads each message and gives a Map with the NOTIFYICONDATA fields.
class SyntheticWorkspacePanelTray {
  static NIM_ADD := 0
  static NIM_MODIFY := 1
  static NIM_DELETE := 2
  static NIM_SETFOCUS := 3
  static NIM_SETVERSION := 4
  static NIF_MESSAGE := 0x1
  static NIF_ICON := 0x2
  static NIF_TIP := 0x4
  static NIF_STATE := 0x8
  static NIF_INFO := 0x10
  static NIF_GUID := 0x20
  static NIS_HIDDEN := 0x1
  static LIMIT := 256

  __New() {
    this._icons := []
    this._nextNumber := 1
    this.OnChanged := 0
    this.OnBalloon := 0
  }

  Count() => this._icons.Length

  ; Apply one Shell_NotifyIcon message. Return true when Windows would report success.
  Apply(message, data) {
    if (!(data is Map))
      return false
    index := this._find(data)
    switch message {
      case SyntheticWorkspacePanelTray.NIM_ADD:
        if (index || this._icons.Length >= SyntheticWorkspacePanelTray.LIMIT || !data.Get("hwnd", 0))
          return false
        icon := Map("id", "tray-" this._nextNumber, "hwnd", data["hwnd"], "uid", data.Get("uid", 0), "guid", (data.Get("flags", 0) & SyntheticWorkspacePanelTray.NIF_GUID) ? data.Get("guid", "") : "",
          "callback", 0, "iconHandle", 0, "tip", "", "hidden", false, "version", 0, "pid", data.Get("pid", 0))
        this._nextNumber += 1
        this._update(icon, data)
        this._icons.Push(icon)
      case SyntheticWorkspacePanelTray.NIM_MODIFY:
        if (!index)
          return false
        this._update(this._icons[index], data)
      case SyntheticWorkspacePanelTray.NIM_DELETE:
        if (!index)
          return false
        this._icons.RemoveAt(index)
      case SyntheticWorkspacePanelTray.NIM_SETVERSION:
        if (!index)
          return false
        version := data.Get("version", 0)
        if (version > 4)
          return false
        this._icons[index]["version"] := version
        return true
      case SyntheticWorkspacePanelTray.NIM_SETFOCUS:
        return !!index
      default:
        return false
    }
    if (IsObject(this.OnChanged))
      try this.OnChanged.Call()
    return true
  }

  ; A program window that is gone takes its icons with it.
  RemoveWindow(hwnd) {
    removed := false
    loop this._icons.Length {
      index := this._icons.Length - A_Index + 1
      if (this._icons[index]["hwnd"] = hwnd) {
        this._icons.RemoveAt(index)
        removed := true
      }
    }
    if (removed && IsObject(this.OnChanged))
      try this.OnChanged.Call()
    return removed
  }

  Get(id) {
    for icon in this._icons {
      if (icon["id"] = id)
        return icon
    }
    return 0
  }

  ; The visible icons, oldest first, as the Windows taskbar shows them.
  Visible() {
    visible := []
    for icon in this._icons {
      if (!icon["hidden"])
        visible.Push(icon)
    }
    return visible
  }

  All() => this._icons.Clone()

  _find(data) {
    guid := (data.Get("flags", 0) & SyntheticWorkspacePanelTray.NIF_GUID) ? data.Get("guid", "") : ""
    for index, icon in this._icons {
      if (guid != "" ? icon["guid"] = guid : (icon["hwnd"] = data.Get("hwnd", 0) && icon["uid"] = data.Get("uid", 0)))
        return index
    }
    return 0
  }

  _update(icon, data) {
    flags := data.Get("flags", 0)
    if (flags & SyntheticWorkspacePanelTray.NIF_MESSAGE)
      icon["callback"] := data.Get("callback", 0)
    if (flags & SyntheticWorkspacePanelTray.NIF_ICON)
      icon["iconHandle"] := data.Get("iconHandle", 0)
    if (flags & SyntheticWorkspacePanelTray.NIF_TIP)
      icon["tip"] := SubStr(data.Get("tip", ""), 1, 128)
    if (flags & SyntheticWorkspacePanelTray.NIF_STATE) {
      mask := data.Get("stateMask", 0)
      if (mask & SyntheticWorkspacePanelTray.NIS_HIDDEN)
        icon["hidden"] := !!(data.Get("state", 0) & SyntheticWorkspacePanelTray.NIS_HIDDEN)
    }
    if ((flags & SyntheticWorkspacePanelTray.NIF_INFO) && data.Get("info", "") != "" && IsObject(this.OnBalloon))
      try this.OnBalloon.Call(icon, data.Get("infoTitle", ""), data["info"])
  }

  ; The callback message that Windows sends for a click, in the form that the program asked for with NIM_SETVERSION.
  ; Version 4: wParam has the point, lParam has the event and the icon id. Older versions: wParam is the icon id, lParam is the event.
  static CallbackMessages(icon, button, x, y) {
    static WM_CONTEXTMENU := 0x7B, NIN_SELECT := 0x400
    switch button {
      case "left": events := [0x201, 0x202]
      case "right": events := [0x204, 0x205]
      case "double": events := [0x203, 0x202]
      case "middle": events := [0x207, 0x208]
      default: throw ValueError("Unknown tray button")
    }
    if (icon["version"] >= 4) {
      if (button = "left")
        events.Push(NIN_SELECT)
      else if (button = "right")
        events.Push(WM_CONTEXTMENU)
    }
    messages := []
    for eventCode in events {
      if (icon["version"] >= 4)
        messages.Push(Map("wParam", (x & 0xFFFF) | ((y & 0xFFFF) << 16), "lParam", eventCode | ((icon["uid"] & 0xFFFF) << 16)))
      else
        messages.Push(Map("wParam", icon["uid"], "lParam", eventCode))
    }
    return messages
  }
}
