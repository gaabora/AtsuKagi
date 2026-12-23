#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ../includes/DeviceInputWindow.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(DeviceInputRoutingTests)
else
   Yunit.Use(YunitWindow).Test(DeviceInputRoutingTests)

class DeviceInputRoutingTests {
   T01_OldDiagnosticsPathDoesNotStopOtherSessions() {
      window := DeviceInputRoutingWindowFake(false)
      window._OnDevicesChanged(Map())
      Yunit.assert(window.pauseCount = 0)
      Yunit.assert(!window.entriesByPath["INPUT-A"].connected)
   }

   T02_ActiveDiagnosticsPathStillStopsCapture() {
      window := DeviceInputRoutingWindowFake(true)
      window._OnDevicesChanged(Map())
      Yunit.assert(window.pauseCount = 1)
   }

   T03_EditorKeepsItsSourceWhenOpened() {
      owner := DeviceInputRoutingOwnerFake()
      editor := DeviceInputRoutingEditorFake(owner)
      editor.Show("K20.Button01.press")
      Yunit.assert(editor.selectedPath = "INPUT-A")
      Yunit.assert(owner.actionsDisabled)
   }

   T04_SaveUsesLearnedSourceAfterAnotherSelection() {
      owner := DeviceInputRoutingOwnerFake()
      editor := DeviceInputRoutingEditorFake(owner)
      editor.actionChoice := {Value: 1}
      editor.inputLabel := {Text: ""}
      editor.saveButton := {Enabled: false}
      editor.status := {Text: ""}
      editor.definitions := [Map("action", "TestAction")]
      editor.pendingPath := "INPUT-A"
      editor.pendingKey := "K20.Button01.press"
      editor.Flush()
      owner.SelectInputPath("INPUT-B")
      editor._save()
      Yunit.assert(owner.bindings.savedPath = "INPUT-A")
      Yunit.assert(owner.assignmentsUsed)
   }

   T05_LostEditorSourceCannotSaveToAnotherInput() {
      owner := DeviceInputRoutingOwnerFake()
      editor := DeviceInputRoutingEditorFake(owner)
      editor.selectedPath := "INPUT-A"
      editor.selectedKey := "K20.Button01.press"
      editor.actionChoice := {Value: 1}
      editor.status := {Text: ""}
      editor.definitions := [Map("action", "TestAction")]
      owner.availablePaths.Delete("INPUT-A")
      owner.SelectInputPath("INPUT-B")
      editor._save()
      Yunit.assert(owner.bindings.savedPath = "")
      Yunit.assert(InStr(editor.status.Text, "Device input stopped"))
      Yunit.assert(!owner.assignmentsUsed)
   }

   T06_DisablingOneSourceKeepsTheOtherQueuedAction() {
      bindings := DeviceInputRoutingData.Bindings()
      sourceFirst := DeviceInputRoutingData.Source("INPUT-A")
      sourceSecond := DeviceInputRoutingData.Source("INPUT-B")
      bindings.Enable(sourceFirst)
      bindings.Enable(sourceSecond)
      bindings.Queue(DeviceInputRoutingData.Control("INPUT-A", 100), sourceFirst)
      bindings.Queue(DeviceInputRoutingData.Control("INPUT-B", 101), sourceSecond)
      bindings.Disable("First input stopped", "INPUT-A")
      request := bindings.TakeNext(Map("INPUT-B", sourceSecond), 102)
      Yunit.assert(bindings.enabled)
      Yunit.assert(request.source["path"] = "INPUT-B")
      Yunit.assert(bindings.pendingActions.Length = 0)
   }

   T07_ChangedIdentityDropsOnlyItsOwnQueue() {
      bindings := DeviceInputRoutingData.Bindings()
      sourceFirst := DeviceInputRoutingData.Source("INPUT-A")
      sourceSecond := DeviceInputRoutingData.Source("INPUT-B")
      bindings.Enable(sourceFirst)
      bindings.Enable(sourceSecond)
      bindings.Queue(DeviceInputRoutingData.Control("INPUT-A", 100), sourceFirst)
      bindings.Queue(DeviceInputRoutingData.Control("INPUT-B", 101), sourceSecond)
      changedSource := sourceFirst.Clone()
      changedSource["id"] := "OTHER-DEVICE"
      sources := Map("INPUT-A", changedSource, "INPUT-B", sourceSecond)
      Yunit.assert(!bindings.TakeNext(sources, 102))
      Yunit.assert(!bindings.enabledSources.Has("INPUT-A"))
      request := bindings.TakeNext(sources, 103)
      Yunit.assert(request.source["path"] = "INPUT-B")
   }

   T08_SyntheticReleaseAndExpiredActionsStayOff() {
      bindings := DeviceInputRoutingData.Bindings()
      source := DeviceInputRoutingData.Source("INPUT-A")
      bindings.Enable(source)
      control := DeviceInputRoutingData.Control("INPUT-A", 100)
      control.synthetic := true
      bindings.Queue(control, source)
      Yunit.assert(bindings.pendingActions.Length = 0)
      control.synthetic := false
      bindings.Queue(control, source)
      Yunit.assert(!bindings.TakeNext(Map("INPUT-A", source), 1101))
      Yunit.assert(!bindings.enabled)
      Yunit.assert(bindings.pendingActions.Length = 0)
   }

   T09_FailedSaveKeepsStoredAndLiveAssignments() {
      bindings := DeviceInputRoutingData.Bindings()
      source := DeviceInputRoutingData.Source("INPUT-A")
      bindings.SelectPath("INPUT-A")
      bindings.Enable(source)
      bindings.Queue(DeviceInputRoutingData.Control("INPUT-A", 100), source)
      priorDevices := bindings.devices
      priorBindings := bindings.bindings
      bindings.store.failSave := true
      errorText := ""
      try bindings.SaveBinding(source, "K20.Button01.press", Map("name", "ChangedAction", "params", []))
      catch Error as err
         errorText := err.Message
      Yunit.assert(errorText = "Test save failed")
      Yunit.assert(bindings.devices = priorDevices)
      Yunit.assert(bindings.bindings = priorBindings)
      Yunit.assert(bindings.store.devices = priorDevices)
      Yunit.assert(bindings.bindings["K20.Button01.press"]["name"] = "TestAction")
      Yunit.assert(!bindings.enabled && bindings.pendingActions.Length = 0)
   }

}

class DeviceInputRoutingData {
   static Bindings() {
      devices := Map()
      for path in ["INPUT-A", "INPUT-B"]
         devices[path] := Map("target", this.Source(path), "bindings", Map("K20.Button01.press", Map("name", "TestAction", "params", [])))
      return DeviceInputBindings(DeviceInputRoutingStoreFake(devices), (*) => true)
   }

   static Source(path) {
      return Map("path", path, "id", path "-ID", "profile", "k20", "layout", "TEST")
   }

   static Control(path, tick) {
      return {path: path, tick: tick, controlId: "K20.Button01", state: "press", synthetic: false}
   }
}

class DeviceInputRoutingWindowFake extends DeviceInputWindow {
   __New(captureActive) {
      this.sessions := {Refresh: DeviceInputRoutingIgnore}
      this.protection := {Refresh: DeviceInputRoutingIgnore}
      this.k20Mode := {ObserveDevices: DeviceInputRoutingIgnore}
      this.k20Profile := 0
      session := {remote: false, sessionId: 1, consoleId: 1}
      this.backend := {sessionInfo: session, devices: Map(), hidBackend: {devices: Map(), reader: 0}}
      this.entries := [{row: 1, connected: true, state: "Connected", match: "", hits: 0}]
      this.entriesByPath := Map("INPUT-A", this.entries[1])
      this.findMode := ""
      this.filterPath := "INPUT-A"
      this.captureActive := captureActive
      this.captureRoute := "raw"
      this.inventoryStatus := {Text: ""}
      this.sessionStatus := {Text: ""}
      this.status := {Text: ""}
      this.pauseCount := 0
   }

   _PauseCapture(*) {
      this.pauseCount += 1
      this.captureActive := false
   }

   _RenderEntry(*) {
   }

   _ShowDetails(*) {
   }

   _updateHome(*) {
   }
}

class DeviceInputRoutingEditorFake extends DeviceInputBindingsWindow {
   _draw(*) {
   }
}

class DeviceInputRoutingOwnerFake {
   __New() {
      this.availablePaths := Map("INPUT-A", true, "INPUT-B", true)
      this.currentHomePath := "INPUT-A"
      this.source := Map("path", "INPUT-A")
      this.bindings := DeviceInputRoutingEditorBindingsFake()
      this.app := {GetAvailableActionDefinitions: (*) => [], GetActionProblems: (*) => []}
      this.actionsDisabled := false
      this.assignmentsUsed := false
   }

   DisableActions(*) {
      this.actionsDisabled := true
   }

   SelectInputPath(path) {
      this.currentHomePath := path
      this.source := Map("path", path)
   }

   HasInputSource() {
      return this.availablePaths.Has(this.currentHomePath)
   }

   GetControlLabel(key) {
      return key
   }

   RefreshAssignments(*) {
   }

   UseAssignments(*) {
      this.assignmentsUsed := true
   }
}

class DeviceInputRoutingEditorBindingsFake {
   __New() {
      this.bindings := Map()
      this.savedPath := ""
   }

   SaveBinding(source, *) {
      this.savedPath := source["path"]
   }
}

class DeviceInputRoutingStoreFake {
   __New(devices) {
      this.devices := devices
      this.failSave := false
   }

   Load() {
      return Map("schemaVersion", 2, "devices", this.devices)
   }

   Save(devices) {
      if (this.failSave)
         throw Error("Test save failed")
      this.devices := devices
   }
}

DeviceInputRoutingIgnore(*) {
}
