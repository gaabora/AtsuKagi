#Include ../includes/DeviceInputWindow.ahk

class DeviceInput extends AKPlugin {
  __New(app) {
    super.__New(app)
    this._window := 0
  }

  __DescribePlugin() {
    return Map(
      "plugin", Map("id", "DeviceInput", "title", "Device Input", "description", "Map device keys, buttons, and wheel steps to Haribol actions", "category", "Input"),
      "actions", [
        Map("action", "ShowDeviceInput", "label", "Open device input", "description", "Open device controls, HID profiles, and assignments", "params", []),
        Map("action", "PauseDeviceInput", "label", "Stop all device input", "description", "Stop input and actions for all devices", "params", [])
      ]
    )
  }

  OnPluginsReady() {
    this.App.RegisterTrayMenuExtension("DeviceInput", "Device input", this._getTrayItems.Bind(this))
  }

  _getTrayItems() {
    return [
      Map("label", "Open device controls", "callback", this._runTrayAction.Bind(this, "ShowDeviceInput")),
      Map("label", "Stop all device input", "callback", this._runTrayAction.Bind(this, "PauseDeviceInput"))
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
