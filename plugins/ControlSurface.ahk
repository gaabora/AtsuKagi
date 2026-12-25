#Include ControlSurface\ControlSurfaceFiles.ahk
#Include ControlSurface\ControlSurfaceView.ahk

; An on-screen picture of a hardware control surface (for example PreSonus FaderPort). A press on the picture runs the Haribol action of its Zone file.
; The page (ControlSurface\ui) owns the Surface and Zone rules: Zones, modifiers, hold and double press. This plugin only runs the actions that the page sends.
class ControlSurface extends AKPlugin {
  _view := 0

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "ControlSurface",
        "title", "Control Surface",
        "description", "A picture of a hardware control surface. Its buttons run Haribol actions from a Zone file, with or without the device",
        "category", "Input"
      ),
      "page", Map(
        "description", "Device description and button actions of the on-screen control surface",
        "icon", "icons10-puzzle"
      ),
      "config", [
        Map(
          "key", "SurfaceFile",
          "label", "Surface file",
          "description", "The device description in format 2 of ReaControlSurface. Leave empty for the built-in PreSonus FaderPort",
          "type", "path", "control", "path", "default", ""
        ),
        Map(
          "key", "ZoneFile",
          "label", "Zone file or folder",
          "description", "One .zon file, or a folder of .zon files. A button line is: widget, the word Haribol, then the action, for example: Play Haribol RachanaCommand(play). Leave empty for the built-in Zone",
          "type", "path", "control", "path", "default", ""
        )
      ],
      "actions", [
        Map("action", "ToggleControlSurface", "label", "Show or hide the control surface", "description", "Open the on-screen control surface window, or close it when it is open", "params", [])
      ],
      "hooks", []
    )
  }

  OnPluginsReady() {
    this.App.RegisterTrayMenuExtension("ControlSurface", "Control surface", this._getTrayItems.Bind(this))
  }

  ; A changed file setting goes to the open page at once.
  OnConfigChanged(key, value) {
    if (this._view)
      this._postFiles()
  }

  BeforeAppSuspend() {
    this._close()
  }

  _getTrayItems() {
    return [Map("label", "Show or hide the control surface", "callback", (*) => this.App.RunActionWithResult("ToggleControlSurface"))]
  }

  ToggleControlSurface() {
    if (this._view)
      return this._close()
    this._view := ControlSurfaceView(this._onPageMessage.Bind(this), this._close.Bind(this))
    this._postFiles()
    this._view.Show()
  }

  _close(*) {
    view := this._view
    this._view := 0
    if (view)
      view.Destroy()
  }

  _postFiles() {
    surfacePath := "", zonePath := ""
    try surfacePath := Trim(this.Config.SurfaceFile)
    try zonePath := Trim(this.Config.ZoneFile)
    files := ControlSurfaceFiles.Read(surfacePath, zonePath)
    this._view.Post("files", "surface", files["surface"], "zones", files["zones"], "errors", files["errors"])
  }

  ; The page sends {type: "action", text} for each command of a Zone line. The reply tells the page about a failed action.
  _onPageMessage(message) {
    if (message.Get("type", "") != "action" || !this._view)
      return
    text := String(message.Get("text", ""))
    result := this.App.RunActionWithResult(text, false)
    if (!result["ok"] && this._view)
      this._view.Post("actionError", "text", text, "error", String(result.Get("error", "The action failed.")))
  }
}
