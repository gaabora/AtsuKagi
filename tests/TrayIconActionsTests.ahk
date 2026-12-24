#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\includes\TrayIconActions.ahk

; Fakes for the app, timers, held keys, the pointer, windows and the wheel hotkeys. No tray icon, hotkey or hook is used.
class AKApp {
   static LOG_ERROR := 0
}

class FakeTrayGeneral extends Map {
   __Get(name, params) => this[name]
}

class FakeTrayApp {
   __New(settings*) {
      this.Config := {GENERAL: FakeTrayGeneral(settings*)}
      this.actions := Map("ToggleWorkspaceOverview", 0, "ToggleWindow", 0, "GoToDesktop", 1)
      this.calls := []
      this.GUI := {ShowSettings: (*) => this.calls.Push("settings")}
   }
   IsActionAvailable(action) => this.actions.Has(this._parseActionInfo(action).fnName)
   _parseActionInfo(action) => RegExMatch(action, "(\w+)\((.*)\)", &match) ? {fnName: match[1], params: [match[2]]} : {fnName: action, params: []}
   GetActionProblems(action) {
      actionInfo := this._parseActionInfo(action)
      if (!this.actions.Has(actionInfo.fnName))
         return [Map("parameter", "", "path", "", "message", "Unknown action: " actionInfo.fnName)]
      return actionInfo.params.Length < this.actions[actionInfo.fnName] ? [Map("parameter", "", "path", "", "message", actionInfo.fnName " needs arguments")] : []
   }
   RunActionWithResult(action) => this.calls.Push(action)
   ShowInfo(text, *) => this.calls.Push("info")
   outputDebugLine(*) {
   }
}

class TestTrayIconActions extends TrayIconActions {
   held := []
   timers := []
   hotkeys := Map()
   pointer := {x: 5, y: 5}
   active := 10
   classes := Map(1, "Shell_TrayWnd", 10, "Notepad", 20, "Chrome")
   hidden := Map()
   activated := []
   _activeWindow() => this.active
   _classOf(hwnd) => this.classes.Get(hwnd, "")
   _isShown(hwnd) => this.classes.Has(hwnd) && !this.hidden.Has(hwnd)
   _activateWindow(hwnd) {
      this.active := hwnd
      this.activated.Push(hwnd)
   }
   _setTimer(callback, period) {
      if (period = 0) {
         for idx, timer in this.timers {
            if (timer.callback = callback) {
               this.timers.RemoveAt(idx)
               break
            }
         }
      } else this.timers.Push({callback: callback, period: period})
   }
   _doubleClickMs() => 500
   _heldModifiers() => this.held
   _setWheelHotkey(name, callback) {
      if (callback = "Off")
         this.hotkeys.Delete(name)
      else this.hotkeys[name] := callback
   }
   _readPointer() => this.pointer
   _readIconRect(iconId) => {left: 0, top: 0, right: 16, bottom: 16}
   Send(messages*) {
      for message in messages
         this._onTrayMessage(0x404, message)
   }
   ; Runs every timer that is due after this many milliseconds.
   Wait(milliseconds) {
      due := []
      for timer in this.timers.Clone() {
         if (timer.period < 0 && -timer.period <= milliseconds) {
            due.Push(timer.callback)
            this._setTimer(timer.callback, 0)
         }
      }
      for callback in due
         callback()
   }
}

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(TrayIconActionsTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(TrayIconActionsTests)

class TrayIconActionsTests {
   static DOWN := 0x201, UP := 0x202, DOUBLE := 0x203, MIDDLE_UP := 0x208, MOVE := 0x200, RIGHT_UP := 0x205

   _make(settings*) {
      this.app := FakeTrayApp(settings*)
      return TestTrayIconActions(this.app)
   }

   T01_DefaultsOpenTheOverviewAndSettings() {
      tray := this._make()
      tray.Send(TrayIconActionsTests.DOWN, TrayIconActionsTests.UP)
      tray.Wait(10)
      Yunit.assert(this.app.calls.Length = 0, "a single click waits for a possible double click")
      tray.Wait(500)
      Yunit.assert(this.app.calls.Length = 1 && this.app.calls[1] = "ToggleWorkspaceOverview")
      tray.Send(TrayIconActionsTests.DOWN, TrayIconActionsTests.UP, TrayIconActionsTests.DOUBLE)
      Yunit.assert(tray.timers.Length = 0, "a double click cancels the single click")
      tray.Send(TrayIconActionsTests.UP)
      tray.Wait(500)
      Yunit.assert(this.app.calls.Length = 2 && this.app.calls[2] = "settings")
   }

   T02_SingleClickDoesNotWaitWithoutADoubleClickAction() {
      tray := this._make("TrayDoubleClick", "none")
      tray.Send(TrayIconActionsTests.DOWN, TrayIconActionsTests.UP)
      tray.Wait(10)
      Yunit.assert(this.app.calls.Length = 1)
      tray.Send(TrayIconActionsTests.DOUBLE, TrayIconActionsTests.UP)
      tray.Wait(10)
      Yunit.assert(this.app.calls.Length = 2, "the second click counts as a click")
   }

   T03_ModifiersHaveTheirOwnActions() {
      tray := this._make("TrayCtrlClick", "ToggleWindow", "TrayMiddleClick", "GoToDesktop(2)")
      tray.held := ["Ctrl"]
      tray.Send(TrayIconActionsTests.DOWN, TrayIconActionsTests.UP, TrayIconActionsTests.MIDDLE_UP)
      tray.Wait(10)
      Yunit.assert(this.app.calls.Length = 1 && this.app.calls[1] = "ToggleWindow")
      tray.held := ["Ctrl", "Shift"]
      tray.Send(TrayIconActionsTests.DOWN, TrayIconActionsTests.UP)
      tray.held := []
      tray.Send(TrayIconActionsTests.MIDDLE_UP)
      tray.Wait(500)
      Yunit.assert(this.app.calls.Length = 2 && this.app.calls[2] = "GoToDesktop(2)", "two held modifiers do nothing")
   }

   T04_WheelHotkeysLiveOnlyOverTheIcon() {
      tray := this._make("TrayWheelUp", "ToggleWindow", "TrayShiftWheelDown", "settings")
      tray.Send(TrayIconActionsTests.MOVE, TrayIconActionsTests.MOVE)
      Yunit.assert(tray.hotkeys.Count = 2 && tray.hotkeys.Has("WheelUp") && tray.hotkeys.Has("+WheelDown") && tray.timers.Length = 1)
      tray.hotkeys["WheelUp"].Call("WheelUp")
      tray.hotkeys["WheelUp"].Call("WheelUp")
      Yunit.assert(this.app.calls.Length = 1 && this.app.calls[1] = "ToggleWindow", "a fast wheel is limited")
      tray._checkHover()
      Yunit.assert(tray.hotkeys.Count = 2)
      tray.pointer := {x: 16, y: 5}
      tray._checkHover()
      Yunit.assert(tray.hotkeys.Count = 0 && tray.timers.Length = 0)
      quiet := this._make()
      quiet.Send(TrayIconActionsTests.MOVE)
      Yunit.assert(quiet.hotkeys.Count = 0 && quiet.timers.Length = 0, "no wheel action, no hotkeys")
   }

   T05_RightButtonStaysWithTheMenu() {
      tray := this._make()
      Yunit.assert(tray._onTrayMessage(0x404, TrayIconActionsTests.RIGHT_UP) = "" && tray.timers.Length = 0)
   }

   T06_FieldsAndValidation() {
      fields := TrayIconActions.DescribeFields()
      Yunit.assert(fields.Length = 25)
      for field in fields
         Yunit.assert(TrayIconActions.IsKey(field["key"]), field["key"])
      Yunit.assert(!TrayIconActions.IsKey("DarkTheme"))
      tray := this._make()
      for value in ["", "none", "settings", "overview", "ToggleWindow", "GoToDesktop(2)"]
         Yunit.assert(tray.Problem(value) = "", value)
      Yunit.assert(tray.Problem("Missing") != "" && tray.Problem("GoToDesktop") != "")
   }

   T07_OverviewWithoutAPluginTellsTheUser() {
      tray := this._make()
      this.app.actions.Delete("ToggleWorkspaceOverview")
      tray.Run("overview")
      Yunit.assert(this.app.calls.Length = 1 && this.app.calls[1] = "info")
   }

   ; Reads the pointer and the hotkey condition for real. It changes nothing on the desktop.
   T08_NativeReadsWork() {
      tray := TrayIconActions(FakeTrayApp())
      point := tray._readPointer()
      Yunit.assert(point.x is Integer && point.y is Integer)
      Yunit.assert(tray._readIconRect(0x404) = 0, "this test has no tray icon")
      Yunit.assert(!tray._isPointerOverIcon() && tray._doubleClickMs() > 0)
      Yunit.assert(tray._activeWindow() is Integer && tray._classOf(0) = "" && !tray._isShown(0))
   }

   T09_ActionsGetTheWindowFromBeforeTheClick() {
      tray := this._make("TrayClick", "ToggleWindow", "TrayDoubleClick", "none", "TrayMiddleClick", "settings")
      tray.Send(TrayIconActionsTests.MOVE)
      tray.active := 1
      tray.Send(TrayIconActionsTests.MOVE, TrayIconActionsTests.DOWN, TrayIconActionsTests.UP)
      tray.Wait(10)
      Yunit.assert(tray.activated.Length = 1 && tray.activated[1] = 10 && this.app.calls.Length = 1, "the taskbar is active after the click")
      tray.active := 20
      tray.Send(TrayIconActionsTests.DOWN, TrayIconActionsTests.UP)
      tray.Wait(10)
      Yunit.assert(tray.activated.Length = 1 && this.app.calls.Length = 2, "another real window stays active")
      tray.active := 1
      tray.Send(TrayIconActionsTests.MIDDLE_UP)
      tray.Wait(10)
      Yunit.assert(tray.activated.Length = 1 && this.app.calls[3] = "settings", "Settings opens its own window")
   }

   T10_AnUnknownOrHiddenWindowIsNotActivated() {
      tray := this._make("TrayClick", "ToggleWindow", "TrayDoubleClick", "none")
      tray.active := 1
      tray.Send(TrayIconActionsTests.MOVE, TrayIconActionsTests.DOWN, TrayIconActionsTests.UP)
      tray.Wait(10)
      Yunit.assert(!tray.activated.Length && this.app.calls.Length = 1, "no window is known")
      tray.active := 10
      tray.Send(TrayIconActionsTests.MOVE)
      tray.active := 1
      tray.hidden[10] := true
      tray.Run("ToggleWindow")
      Yunit.assert(!tray.activated.Length, "a minimized window stays minimized")
      tray.hidden.Delete(10)
      tray._lastHoverAt := A_TickCount - 10000
      tray.Send(TrayIconActionsTests.MOVE)
      tray.Run("ToggleWindow")
      Yunit.assert(!tray.activated.Length, "a window from an earlier visit is forgotten")
   }
}
