#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\helpers.ahk
#Include ..\includes\WindowsConstants.ahk
#Include ..\plugins\TouchGesturesSimulator.ahk

; The plugin base of the real program. The gesture code needs nothing from it here.
class AKPlugin {
   __New(app) {
      this.App := app
   }
}

class AKApp {
   static LOG_TRACE := 5
}

class AKBase {
}


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(TouchGesturesSimulatorTests)
else
   Yunit.Use(YunitWindow).Test(TouchGesturesSimulatorTests)


class TouchGesturesSimulatorTests {
   T01_PluginDescriptorContract() {
      AssertPluginSourceContract("TouchGesturesSimulator", [
         "EnterGestureMode",
         "SetPrecisionTouchpadRegistryConfig"
      ], [
         "TouchRadiusInPixels",
         "MaxTouchPoints"
      ])
   }

   T02_ActionForAClickWithoutAMoveReplacesTheGesture() {
      plugin := TouchGesturesFake(true)
      plugin.EnterGestureMode(3, 4, "ShowWindowInfo")
      Yunit.Assert(plugin.Calls.Length = 1 && plugin.Calls[1] = "run ShowWindowInfo")
      plugin := TouchGesturesFake(false)
      plugin.EnterGestureMode(3, 4, "ShowWindowInfo")
      Yunit.Assert(plugin.Calls.Length = 1 && plugin.Calls[1] = "gesture 3")
   }

   T03_SettingsLimitFingersAndSetTheRadius() {
      plugin := TouchGesturesFake(false)
      Yunit.Assert(plugin.__DescribePlugin()["config"][1]["default"] = 50, "the size that gestures always had")
      plugin.Config := {TouchRadiusInPixels: 7, MaxTouchPoints: 4}
      Yunit.Assert(plugin._limitFingers(2) = 2 && plugin._limitFingers(9) = 4 && plugin._limitFingers(0) = 1)
      plugin.Config.MaxTouchPoints := 50
      Yunit.Assert(plugin._limitFingers(20) = TouchGesturesSimulator.TOUCH_POINT_LIMIT)
      points := Buffer(plugin.pointerTouchInfoSize * 2, 0)
      plugin.modifyTouchPointsBuffer(points, 1, 0, 100, 200)
      edge := (name) => NumGet(points, plugin.pointerTouchInfoSize + plugin.rcContact.%name%, "Int")
      Yunit.Assert(edge("leftInt") = 93 && edge("rightInt") = 107 && edge("topInt") = 193 && edge("bottomInt") = 207)
   }
}

; Records what a hotkey starts. It reads no button and sends no touch.
class TouchGesturesFake extends TouchGesturesSimulator {
   Calls := []

   __New(clickOnly) {
      super.__New(0)
      this.ClickOnly := clickOnly
   }

   outputDebugLine(*) {
   }

   shouldBypassMouseButton(*) => this.ClickOnly
   RunAction(action) => this.Calls.Push("run " action)
   runGesture(button, fingers, *) => this.Calls.Push("gesture " fingers)
}
