#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\DesktopTint.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesDesktopTintTests)
else
   Yunit.Use(YunitWindow).Test(SyntheticWorkspacesDesktopTintTests)

; The test windows are outside every monitor.
class SyntheticWorkspacesDesktopTintTests {
   T01_LayerIsBelowOtherWindowsAndTakesNoInput() {
      areas := [{left: -20000, top: -20000, right: -19700, bottom: -19800}]
      tint := WindowsSyntheticWorkspaceDesktopTint(60, () => areas)
      other := Gui("-Caption +ToolWindow")
      other.Show("NA x-20000 y-20000 w300 h200")
      try {
         tint.Show("D48A33")
         layerHwnd := tint._layers[1].Hwnd
         Yunit.Assert(tint.IsInternalWindow(layerHwnd) && !tint.IsInternalWindow(other.Hwnd))
         Yunit.Assert(DllCall("IsWindowVisible", "Ptr", layerHwnd))
         Yunit.Assert((WinGetExStyle(layerHwnd) & 0x080800A0) = 0x080800A0, Format("{:08X}", WinGetExStyle(layerHwnd)))
         WinGetPos(&left, &top, &width, &height, layerHwnd)
         Yunit.Assert(left = -20000 && top = -20000 && width = 300 && height = 200, left "," top " " width "x" height)
         below := other.Hwnd
         found := false
         while (below := DllCall("GetWindow", "Ptr", below, "UInt", 2, "Ptr"))
            found := found || below = layerHwnd
         Yunit.Assert(found, "the color is below the program window")
         Yunit.Assert(WinGetTransparent(layerHwnd) = 153)
      } finally {
         tint.Close()
         other.Destroy()
      }
      Yunit.Assert(!WinExist("ahk_id " layerHwnd))
   }

   T02_ColorChangesInPlaceAndAMonitorChangeMakesNewLayers() {
      areas := [{left: -20000, top: -20000, right: -19700, bottom: -19800}]
      tint := WindowsSyntheticWorkspaceDesktopTint(60, () => areas)
      try {
         tint.Show("D48A33")
         first := tint._layers[1].Hwnd
         tint.Show("3D70C4")
         Yunit.Assert(tint._layers[1].Hwnd = first && tint._layers[1].BackColor = "3D70C4")
         areas.Push({left: -19000, top: -20000, right: -18900, bottom: -19900})
         tint.Show("3D70C4")
         Yunit.Assert(tint._layers.Length = 2 && tint._layers[1].Hwnd != first)
         tint.Show("")
         Yunit.Assert(tint._layers.Length = 0)
      } finally tint.Close()
   }

   T04_TheDefaultReaderGivesEveryMonitor() {
      areas := WindowsSyntheticWorkspaceDesktopTint(60)._readMonitorAreas.Call()
      Yunit.Assert(areas.Length = MonitorGetCount() && areas[1].right > areas[1].left)
   }

   T03_OpacitySettingIsLimited() {
      parse := (value) => WindowsSyntheticWorkspaceDesktopTint.ParseOpacity(value)
      Yunit.Assert(parse("60") = 60 && parse("") = 0 && parse("off") = 0 && parse(-5) = 0 && parse(400) = 100)
   }
}
