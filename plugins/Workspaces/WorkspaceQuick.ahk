; The quick panel of the overview: shortcuts, Haribol actions, switches of boolean settings and a clock, in the setting QuickItems (a JSON list).
; An item: {kind, label} and for app, folder, file, link a target (environment variables are expanded), for action an action string as in [HOTKEYS], for toggle a plugin and a key, and an icon name for the page.
; The page sends only the number of an item. What runs comes from this list. Programs start through Explorer, so they never get the rights of an elevated Haribol.
class WorkspaceQuick {
  static DEFAULT := '[{"kind":"app","label":"Explorer","target":"%WINDIR%\\explorer.exe"},{"kind":"app","label":"Terminal","target":"%WINDIR%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"},{"kind":"separator"},{"kind":"settings","label":"Haribol settings"},{"kind":"separator"},{"kind":"toggle","label":"Outline the active window","plugin":"Workspaces","key":"OutlineActiveWindow","icon":"outline"},{"kind":"toggle","label":"Hide the dock","plugin":"Workspaces","key":"DockAutoHide","icon":"dock"},{"kind":"separator"},{"kind":"clock","label":"Clock"}]'
  static PATH_KINDS := ["app", "folder", "file", "link"]

  ; (text) saves the list. RunAction(actionString). ReadSetting(plugin, key) and SaveSetting(plugin, key, value) for switches. ShowSettings() opens the settings window.
  OnSave := 0
  RunAction := 0
  ReadSetting := 0
  SaveSetting := 0
  ShowSettings := 0

  __New() {
    this._items := []
  }

  Load(text) {
    try items := jsongo.Parse(text)
    catch
      items := jsongo.Parse(WorkspaceQuick.DEFAULT)
    this._items := items is Array ? items : []
  }

  Count => this._items.Length

  ; What the page shows. A switch also says if it is on.
  ForPage() {
    list := []
    for item in this._items {
      entry := Map("kind", item.Get("kind", "action"), "label", item.Get("label", ""))
      if (item.Has("icon"))
        entry["icon"] := item["icon"]
      if (entry["kind"] = "toggle")
        entry["on"] := this._isOn(item) ? 1 : 0
      list.Push(entry)
    }
    return list
  }

  ; The icon that Explorer shows for the target, or 0: the page then draws a sign of the kind.
  IconOf(idx) {
    item := this._items[idx]
    if (!ArrayContains(WorkspaceQuick.PATH_KINDS, item.Get("kind", "")) || item["kind"] = "link")
      return 0
    path := this._target(item)
    return FileExist(path) ? WindowIcons.OfProgram(path) : 0
  }

  ; A switch changes and the overview stays. Everything else needs the overview closed first.
  Stays(idx) => idx >= 1 && idx <= this._items.Length && this._items[idx].Get("kind", "") = "toggle"

  Run(idx) {
    if (idx < 1 || idx > this._items.Length)
      return
    item := this._items[idx]
    switch item.Get("kind", "") {
      case "app", "folder", "file", "link": Run('explorer.exe "' this._target(item) '"')
      case "action": this.RunAction.Call(item.Get("action", ""))
      case "settings": this.ShowSettings.Call()
      case "toggle": this.SaveSetting.Call(item["plugin"], item["key"], !this._isOn(item))
    }
  }

  ; kind: app, folder or file. The user picks the target in the dialog of Windows, which is the confirmation. ownerHwnd keeps the dialog above the overview.
  Add(kind, ownerHwnd) {
    owner := Gui("+Owner" ownerHwnd " +AlwaysOnTop -Caption +ToolWindow")
    owner.Opt("+OwnDialogs")
    try path := kind = "folder" ? DirSelect("*" A_MyDocuments, 0, "Add a folder to the quick panel") : FileSelect(1, A_MyDocuments, "Add " (kind = "app" ? "a program" : "a file or a script") " to the quick panel", kind = "app" ? "Programs (*.exe; *.lnk)" : "")
    finally owner.Destroy()
    if (path = "")
      return false
    SplitPath(path, &name, , , &bare)
    item := Map("kind", kind, "label", kind = "folder" ? name : bare, "target", path)
    ; Before the clock and the last separator, so the clock stays at the bottom.
    at := this._items.Length + 1
    while (at > 1 && ArrayContains(["clock", "separator"], this._items[at - 1].Get("kind", "")))
      at--
    this._items.InsertAt(at, item)
    this._save()
    return true
  }

  Remove(idx) {
    if (idx >= 1 && idx <= this._items.Length)
      this._items.RemoveAt(idx), this._save()
  }

  Move(idx, step) {
    other := idx + step
    if (idx < 1 || idx > this._items.Length || other < 1 || other > this._items.Length)
      return
    item := this._items.RemoveAt(idx)
    this._items.InsertAt(other, item)
    this._save()
  }

  _isOn(item) {
    try return !!this.ReadSetting.Call(item["plugin"], item["key"])
    return false
  }

  _target(item) {
    text := item.Get("target", "")
    size := DllCall("ExpandEnvironmentStringsW", "Str", text, "Ptr", 0, "UInt", 0, "UInt")
    expanded := Buffer(size * 2)
    DllCall("ExpandEnvironmentStringsW", "Str", text, "Ptr", expanded, "UInt", size, "UInt")
    return StrGet(expanded)
  }

  _save() {
    if (this.OnSave)
      this.OnSave.Call(jsongo.Stringify(this._items))
  }
}
