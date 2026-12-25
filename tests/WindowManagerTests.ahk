#Requires AutoHotKey v2.0
#SingleInstance Force
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\helpers.ahk
#Include ..\lib\Notify.ahk
#Include ..\includes\WindowsConstants.ahk
#Include ..\includes\AKBase.ahk
#Include ..\includes\AKPlugin.ahk
#Include ..\plugins\WindowManager.ahk


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(WindowManagerTests)
else
   Yunit.Use(YunitWindow).Test(WindowManagerTests)


class WindowManagerTests {
   T01_PluginDescriptorContract() {
      AssertPluginSourceContract("WindowManager", [
         "ShowWindowList",
         "ShowWindowInfo",
         "MinimizeWindow",
         "CloseWindow",
         "ToggleWindowMaximized",
         "ToggleWindowOnTop",
         "ToggleWindowFullScreen",
         "ToggleWindowFrame",
         "ToggleWindowTransparency",
         "IncreaseWindowTransparency",
         "DecreaseWindowTransparency",
         "SetWindowBorderColor",
         "ToggleTaskView",
         "IsMouseOverTaskbar",
         "IsMouseOverWindowTitlebar",
         "IsMouseOverWindowAnyBorder",
         "IsMouseOverWindowResizableBorder"
      ], [
         "WindowTransparencyValue",
         "WindowOnTopBorderColor",
         "ActiveWindowBorderEnabled",
         "ActiveWindowBorderUseAccent",
         "ActiveWindowBorderColor",
         "HideBorderWhileMoving",
         "WindowBorderThickness",
         "WindowBorderOpacity",
         "WindowBorderRadius",
         "WindowTitlebarAreaHeight"
      ])
   }

   T02_ColorFormats() {
      manager := WindowManagerTestDouble()
      for color in ["#60CDFF", "0x60CDFF", "60CDFF", 0x60CDFF]
         Yunit.assert(manager._parseBorderColor(color) = 0x60CDFF, "RGB color formats must agree")
      Yunit.assert(manager._parseBorderColor(-1) = -1, "Reset must keep its sentinel")
   }

   T03_FocusRestoresOnTopColor() {
      manager := WindowManagerTestDouble()
      manager._windowBorderColors[101] := 0xAACCFF
      manager.target := 101
      manager._updateActiveWindowBorder()
      Yunit.assert(manager.applied[101] = 0x60CDFF, "Active color must take priority")
      manager.target := 102
      manager._updateActiveWindowBorder()
      Yunit.assert(manager.applied[101] = 0xAACCFF, "Focus loss must restore the on-top color")
      Yunit.assert(manager.applied[102] = 0x60CDFF, "The new active window must get its color")
      manager.target := 101
      manager._updateActiveWindowBorder()
      manager.SetWindowBorderColor(-1, 101)
      manager.target := 0
      manager._updateActiveWindowBorder()
      Yunit.assert(manager.restored[101] = WindowFlags.DWM_COLOR_DEFAULT, "Clearing on-top while active must not restore its old color later")
   }

   T04_DisableRestoresNativeBorder() {
      manager := WindowManagerTestDouble()
      manager.target := 101
      manager._updateActiveWindowBorder()
      manager.Config.ActiveWindowBorderEnabled := false
      manager._updateActiveWindowBorder()
      Yunit.assert(manager.restored[101] = 0x112233, "Disabling must restore the original native border")
      Yunit.assert(manager._activeBorderHwnd = 0, "Disabling must release the active window")
   }

   T05_CustomColorAndInvalidInput() {
      manager := WindowManagerTestDouble()
      manager.target := 101
      manager.Config.ActiveWindowBorderUseAccent := false
      manager.Config.ActiveWindowBorderColor := "#FF9900"
      manager._updateActiveWindowBorder()
      Yunit.assert(manager.applied[101] = 0xFF9900, "Custom color must apply without changing focus")
      manager.Config.ActiveWindowBorderColor := "invalid"
      manager._updateActiveWindowBorder()
      Yunit.assert(manager.applied[101] = 0x60CDFF, "Invalid input must fall back to the accent without a timer error")
   }

   T06_BorderFollowsWithoutTimers() {
      manager := WindowManagerTestDouble()
      manager._fallbackBorders[101] := {}
      previousCritical := A_IsCritical
      ; WinDrag holds all timers back like this during a drag.
      Critical("On")
      try {
         manager._onFallbackBorderWinEvent(0, WinEventConstants.EVENT_OBJECT_LOCATIONCHANGE, 101, 0, 0, 0, 0)
         manager._onFallbackBorderWinEvent(0, WinEventConstants.EVENT_OBJECT_LOCATIONCHANGE, 102, 0, 0, 0, 0)
         Yunit.assert(manager.updates = 1, "A moved window must take its border along at once, and only its own")
      } finally Critical(previousCritical)
   }

   T11_BorderHidesWhileMoving() {
      manager := WindowManagerOverlayTest()
      manager.Config.HideBorderWhileMoving := true
      owner := Gui("-Caption +ToolWindow")
      previousCritical := A_IsCritical
      Critical("On")
      try {
         owner.Show("NoActivate x20 y20 w240 h140")
         manager._setFallbackBorder(owner.Hwnd, 0x60CDFF)
         manager._stopFallbackBorderTracking()
         state := manager._fallbackBorders[owner.Hwnd]
         isShown() => !!DllCall("IsWindowVisible", "Ptr", state.gui.Hwnd)
         notify() => manager._onFallbackBorderWinEvent(0, WinEventConstants.EVENT_OBJECT_LOCATIONCHANGE, owner.Hwnd, 0, 0, 0, 0)
         notify()
         Yunit.assert(isShown(), "An event without a move must not hide the border")
         owner.Move(60, 50)
         notify()
         manager._updateFallbackBorders()
         Yunit.assert(!isShown(), "The border must stay hidden while the window moves")
         manager.isButtonDown := true
         manager._showMovedBorders()
         Yunit.assert(!isShown(), "A still pointer with the button down must keep the border hidden")
         manager.isButtonDown := false
         manager._showMovedBorders()
         WinGetPos(&left, &top,,, state.gui.Hwnd)
         Yunit.assert(isShown() && left = 60 && top = 50, "The border must come back at the new place")
      } finally {
         manager._disposeWindowBorders()
         owner.Destroy()
         Critical(previousCritical)
      }
   }

   T12_BorderDestroyedWithItsOwner() {
      manager := WindowManagerOverlayTest()
      owner := Gui("-Caption +ToolWindow")
      previousCritical := A_IsCritical
      Critical("On")
      try {
         owner.Show("NoActivate x20 y20 w240 h140")
         manager._setFallbackBorder(owner.Hwnd, 0x60CDFF)
         manager._stopFallbackBorderTracking()
         state := manager._fallbackBorders[owner.Hwnd]
         ; Windows destroys an owned window with its owner. Here the owner stays, as when its handle is valid again for a new window.
         state.gui.Destroy()
         state.isMoving := true
         manager._showMovedBorders()
         Yunit.assert(!manager._fallbackBorders.Has(owner.Hwnd), "A border without its window must go away without an error")
      } finally {
         manager._disposeWindowBorders()
         owner.Destroy()
         Critical(previousCritical)
      }
   }

   T13_TimerCannotInterruptBorderWork() {
      manager := WindowManagerInterruptTest()
      manager.target := 101
      manager._updateActiveWindowBorder()
      ; The focus goes to 102. While the border of 101 goes away, a timer sees the same focus.
      manager.target := 102
      manager.interrupt := () => manager._updateActiveWindowBorder()
      previousCritical := A_IsCritical
      Critical("Off")
      try {
         manager._activeBorderDirty := true
         manager._flushBorderUpdates()
      } finally Critical(previousCritical)
      manager.target := 0
      manager._updateActiveWindowBorder()
      Yunit.assert(manager.restored[102] = 0x112233, "A window must get its own color back, not the accent color: " Format("0x{:X}", manager.restored[102]))
   }

   T10_RoundBorderGoesAround() {
      manager := WindowManagerOverlayTest()
      manager.Config.WindowBorderRadius := 8
      MonitorGet(1, &left, &top)
      ring := manager._ringOf({x: left + 100, y: top + 100, w: 300, h: 200})
      Yunit.assert(ring.x = left + 97 && ring.y = top + 97 && ring.w = 306 && ring.h = 206 && !ring.squareSides, "A round border goes around the window")
      manager.Config.WindowBorderThickness := 2
      Yunit.assert(manager._borderRadius() = 6, "A thin border must still cover the corners of the window")
      manager.Config.WindowBorderThickness := 3
      ring := manager._ringOf({x: left, y: top, w: 300, h: 200})
      Yunit.assert(ring.x = left && ring.y = top && ring.w = 303 && ring.h = 203 && ring.squareSides = 3, "At the edge of the monitor the border stays visible inside")
      rings := manager._ringsOf(ring)
      Yunit.assert(rings[1].radii[1] = 0 && rings[1].radii[3] = 8 && rings[1].holeRadii[3] = 5, "Corners at the edge stay square, the others are round inside too")
      manager.Config.WindowBorderStyle := "glow"
      ring := manager._ringOf({x: left, y: top, w: 300, h: 200})
      rings := manager._ringsOf(ring)
      Yunit.assert(ring.x = left - 15 && ring.margin = 15 && rings.Length = 15 && rings[1].alpha > rings[8].alpha && rings[8].alpha > rings[15].alpha, "A glow fades out on all sides")
   }
   T07_OverlayMoveDoesNotRebuildRegion() {
      manager := WindowManagerOverlayTest()
      owner := Gui("-Caption +ToolWindow")
      previousCritical := A_IsCritical
      Critical("On")
      try {
         owner.Show("NoActivate x20 y20 w240 h140")
         manager._setFallbackBorder(owner.Hwnd, 0x60CDFF)
         manager._stopFallbackBorderTracking()
         SetTimer(manager._fallbackBorderTimer, 0)
         overlayHwnd := manager._fallbackBorders[owner.Hwnd].gui.Hwnd
         started := A_TickCount
         Loop 40 {
            DllCall("SetWindowPos", "Ptr", owner.Hwnd, "Ptr", 0, "Int", 20 + A_Index * 2, "Int", 30, "Int", 240, "Int", 140, "UInt", WindowFlags.SWP_NOZORDER | WindowFlags.SWP_NOACTIVATE)
            manager._updateFallbackBorder(owner.Hwnd, manager._fallbackBorders[owner.Hwnd])
         }
         elapsed := A_TickCount - started
         Yunit.assert(manager.regionUpdates = 1, "Moving must keep the painted border")
         Yunit.assert(elapsed < 1000, "Moving overlays must not add a window delay for each frame")
         manager._setFallbackBorder(owner.Hwnd, 0xFF9900)
         Yunit.assert(manager._fallbackBorders[owner.Hwnd].gui.Hwnd = overlayHwnd && manager.regionUpdates = 2, "A new color paints the same overlay again")
         DllCall("SetWindowPos", "Ptr", owner.Hwnd, "Ptr", 0, "Int", 100, "Int", 30, "Int", 260, "Int", 160, "UInt", WindowFlags.SWP_NOZORDER | WindowFlags.SWP_NOACTIVATE)
         manager._updateFallbackBorder(owner.Hwnd, manager._fallbackBorders[owner.Hwnd])
         Yunit.assert(manager.regionUpdates = 3, "Resizing must paint the border again")
         manager._disposeWindowBorders()
         Yunit.assert(!DllCall("IsWindow", "Ptr", overlayHwnd), "Cleanup must destroy the overlay")
         if (A_Args.Length && A_Args[1] = "--cli")
            FileAppend("Border geometry: 40 moves in " elapsed " ms; one region until resize.`n", "*")
      } finally {
         manager._disposeWindowBorders()
         owner.Destroy()
         Critical(previousCritical)
      }
   }

   T08_OverlayOwnerAccessDenied() {
      manager := WindowManagerDeniedOwnerTest()
      owner := Gui("-Caption +ToolWindow")
      previousCritical := A_IsCritical
      Critical("On")
      try {
         owner.Show("NoActivate x20 y20 w240 h140")
         manager.target := owner.Hwnd
         manager._windowBorderColors[owner.Hwnd] := 0xFF9900
         manager._updateActiveWindowBorder()
         state := manager._fallbackBorders[owner.Hwnd]
         overlayHwnd := state.gui.Hwnd
         Yunit.assert(state.foregroundOnly && DllCall("IsWindowVisible", "Ptr", overlayHwnd, "Int"), "Access denied must show the separate overlay")
         Yunit.assert(!DllCall("GetWindow", "Ptr", overlayHwnd, "UInt", 4, "Ptr"), "The separate overlay must have no owner")
         exStyle := DllCall("GetWindowLongW", "Ptr", overlayHwnd, "Int", -20, "UInt")
         Yunit.assert((exStyle & 0x8080020) = 0x8080020, "The separate overlay must pass clicks and keep focus on the target")

         manager.target := 0
         manager._updateFallbackBorder(owner.Hwnd, state)
         Yunit.assert(!DllCall("IsWindowVisible", "Ptr", overlayHwnd, "Int"), "The separate overlay must hide as soon as it sees focus loss")
         manager._updateActiveWindowBorder()
         Yunit.assert(!DllCall("IsWindow", "Ptr", overlayHwnd, "Int"), "Focus loss must remove the separate overlay even with a requested color")

         manager.target := owner.Hwnd
         manager.denySeparateOverlay := true
         manager._updateActiveWindowBorder()
         Yunit.assert(manager._fallbackBorders.Count = 0, "A second denial must leave no overlay")
         Yunit.assert(!manager._applyWindowBorderColor(0x60CDFF, owner.Hwnd), "A second denial must report failure")
      } finally {
         manager._disposeWindowBorders()
         owner.Destroy()
         Critical(previousCritical)
      }
   }

   T09_PinnedByAnotherProgram() {
      manager := WindowManagerTestDouble()
      owner := Gui("-Caption +ToolWindow")
      try {
         manager.pinned := [owner.Hwnd]
         manager._syncPinnedBorders()
         Yunit.assert(manager.applied[owner.Hwnd] = 0xAACCFF, "A window that another program pinned must get the border")
         manager._windowBorderColors[owner.Hwnd] := 0xFF9900, manager.applied[owner.Hwnd] := 0
         manager._syncPinnedBorders()
         Yunit.assert(manager.applied[owner.Hwnd] = 0, "The next look must keep the border as it is")
         manager.pinned := []
         manager._syncPinnedBorders()
         Yunit.assert(manager.applied[owner.Hwnd] = -1 && !manager._windowBorderColors.Has(owner.Hwnd), "A window that is not on top any more must lose the border")
      } finally owner.Destroy()
   }
}

class WindowManagerTestDouble extends WindowManager {
   __New() {
      this.Config := {ActiveWindowBorderEnabled: true, ActiveWindowBorderUseAccent: true, ActiveWindowBorderColor: "0x0078D7", WindowOnTopBorderColor: "0xAACCFF", HideBorderWhileMoving: false}
      this.pinned := []
      this.target := 0
      this.applied := Map()
      this.restored := Map()
      this.updates := 0
   }
   _getActiveBorderTarget() => this.Config.ActiveWindowBorderEnabled ? this.target : 0
   _checkHwnd(&hwnd, fnName) => true
   _findPinnedWindows() => this.pinned
   _getThemeAccentColor() => 0x60CDFF
   _getNativeBorderColor(hwnd) => 0x112233
   _setNativeBorderColor(hwnd, colorRef) => this.restored[hwnd] := colorRef
   _applyWindowBorderColor(color, hwnd) => this.applied[hwnd] := color
   _removeFallbackBorder(hwnd) {
   }
   _refreshBorderMaintenance() {
   }
   _updateFallbackBorder(hwnd, state) => this.updates += 1
}

; Destroy lets a timer run, as AutoHotkey does, only when the thread can be interrupted. The native color of a window is the last color that was put on it.
class WindowManagerInterruptTest extends WindowManagerTestDouble {
   interrupt := ""
   _getNativeBorderColor(hwnd) => this.applied.Has(hwnd) ? this.applied[hwnd] : 0x112233
   _removeFallbackBorder(hwnd) {
      if (IsObject(this.interrupt) && !A_IsCritical) {
         interrupt := this.interrupt, this.interrupt := ""
         interrupt()
      }
   }
}

class WindowManagerOverlayTest extends WindowManager {
   __New() {
      this.Config := {ActiveWindowBorderEnabled: false, WindowBorderRadius: 0, WindowBorderThickness: 3, WindowBorderOpacity: 60, WindowBorderStyle: "outline", HideBorderWhileMoving: false}
      this.regionUpdates := 0
      this.isButtonDown := false
   }
   _isMouseButtonDown() => this.isButtonDown
   _getVisibleWindowFrame(hwnd) {
      WinGetPos(&posX, &posY, &width, &height, "ahk_id " hwnd)
      return {x: posX, y: posY, w: width, h: height}
   }
   _paintBorder(state, ring) {
      this.regionUpdates += 1
      super._paintBorder(state, ring)
   }
}

class WindowManagerDeniedOwnerTest extends WindowManagerOverlayTest {
   target := 0
   denySeparateOverlay := false

   __New() {
      super.__New()
      this.Config.ActiveWindowBorderUseAccent := true
   }

   _getActiveBorderTarget() => this._getForegroundWindow()
   _getForegroundWindow() => this.target
   _getThemeAccentColor() => 0x60CDFF
   _setNativeBorderColor(hwnd, colorRef) => -1

   _createFallbackBorderGui(ownerHwnd := 0) {
      if (ownerHwnd || this.denySeparateOverlay)
         throw OSError(5)
      return super._createFallbackBorderGui()
   }
}
