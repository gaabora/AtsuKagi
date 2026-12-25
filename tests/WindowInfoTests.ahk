#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\lib\WindowInfo.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(WindowInfoTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(WindowInfoTests)

; The tests read the real monitors and one window of their own that stays hidden. They show no window and send no input.
class WindowInfoTests {
   T01_MonitorsGivesEveryMonitorWithItsWorkArea() {
      monitors := WindowInfo.Monitors()
      Yunit.Assert(monitors.Length = MonitorGetCount(), "one entry for each monitor")
      for idx, monitor in monitors {
         MonitorGet(idx, &left, &top, &right, &bottom)
         MonitorGetWorkArea(idx, &workLeft, &workTop, &workRight, &workBottom)
         Yunit.Assert(monitor.index = idx && monitor.left = left && monitor.top = top && monitor.right = right && monitor.bottom = bottom, "monitor " idx " must have its whole area")
         area := monitor.workArea
         Yunit.Assert(area.left = workLeft && area.top = workTop && area.right = workRight && area.bottom = workBottom, "monitor " idx " must have its work area")
         Yunit.Assert(area.left >= left && area.top >= top && area.right <= right && area.bottom <= bottom, "the work area of monitor " idx " must be inside the monitor")
      }
   }

   T02_MonitorAtFindsTheMonitorOfAPoint() {
      for monitor in WindowInfo.Monitors() {
         Yunit.Assert(WindowInfo.MonitorAt((monitor.left + monitor.right) // 2, (monitor.top + monitor.bottom) // 2) = monitor.index, "the center of monitor " monitor.index)
         Yunit.Assert(WindowInfo.MonitorAt(monitor.left, monitor.top) = monitor.index, "the top left corner of monitor " monitor.index " is inside")
         Yunit.Assert(WindowInfo.MonitorAt(monitor.right - 1, monitor.bottom - 1) = monitor.index, "the last pixel of monitor " monitor.index " is inside")
      }
   }

   T03_APointOutsideEveryMonitorGivesZero() {
      Yunit.Assert(WindowInfo.MonitorAt(SysGet(76) - 1000, SysGet(77) - 1000) = 0, "a point left of and above all monitors")
      Yunit.Assert(WindowInfo.MonitorAt(SysGet(76) + SysGet(78) + 1000, SysGet(77) + SysGet(79) + 1000) = 0, "a point right of and below all monitors")
   }

   T04_AFailedReadIsNotCloakedAndHasNoFrame() {
      Yunit.Assert(WindowInfo.IsCloaked(0) = false, "no window is not cloaked")
      Yunit.Assert(WindowInfo.ReadDwmFrame(0) = 0, "no window has no frame")
   }

   T05_AnOwnHiddenWindowIsNotCloakedAndHasAFrame() {
      window := Gui("+ToolWindow", "Haribol WindowInfo test")
      try {
         window.Show("Hide x40 y40 w300 h200")
         Yunit.Assert(WindowInfo.IsCloaked(window.Hwnd) = false, "a hidden window has the hidden style, it is not cloaked")
         frame := WindowInfo.ReadDwmFrame(window.Hwnd)
         Yunit.Assert(IsObject(frame) && frame.right > frame.left && frame.bottom > frame.top, "the frame of an own window must have a size")
      } finally window.Destroy()
   }
}
