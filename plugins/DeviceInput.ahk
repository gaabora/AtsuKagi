#Include ../includes/DeviceInputWindow.ahk

class DeviceInput extends AKPlugin {
  __New(app) {
    super.__New(app)
    this._window := 0
  }

  __DescribePlugin() {
    return Map(
      "plugin", Map("id", "DeviceInput", "title", "Device Input", "description", "Map checked K20 buttons and wheel steps to Haribol actions", "category", "Input"),
      "actions", [
        Map("action", "ShowDeviceInput", "label", "Open device input", "description", "Open K20 controls and action assignments", "params", []),
        Map("action", "PauseDeviceInput", "label", "Pause device input", "description", "Stop device recording and disable device actions", "params", [])
      ]
    )
  }

  OnPluginsReady() {
    this.App.RegisterTrayMenuExtension("DeviceInput", "Device input", this._getTrayItems.Bind(this))
  }

  _getTrayItems() {
    return [
      Map("label", "Open K20 controls", "callback", this._runTrayAction.Bind(this, "ShowDeviceInput")),
      Map("label", "Stop device input", "callback", this._runTrayAction.Bind(this, "PauseDeviceInput"))
    ]
  }

  _runTrayAction(action, *) {
    this.App.RunActionWithResult(action)
  }

  ShowDeviceInput() {
    if (!this._window)
      this._window := DeviceInputWindow(this.App)
    this._window.Show()
  }

  PauseDeviceInput() {
    if (this._window)
      this._window.Pause()
  }

  BeforeAppSuspend() {
    this.PauseDeviceInput()
  }
}
