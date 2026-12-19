#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceGeometry.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\MonitorBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesGeometryTests)
else
   Yunit.Use(YunitWindow).Test(SyntheticWorkspacesGeometryTests)

CreateSyntheticGeometryMonitor(key, left, top, width, height, primary:=false) {
   return Map("key", key, "workLeft", left, "workTop", top, "workRight", left + width, "workBottom", top + height, "primary", primary)
}

AssertSyntheticGeometryRect(actual, left, top, width, height, message) {
   global Yunit
   Yunit.assert(actual["left"] = left && actual["top"] = top && actual["width"] = width && actual["height"] = height, message)
}

class SyntheticWorkspacesGeometryTests {
   T01_CaptureUsesMonitorWorkAreaRatherThanScreenOrigin() {
      global Yunit
      monitor := CreateSyntheticGeometryMonitor("left-screen", -1920, 40, 1920, 1040)
      geometry := Map("left", -1440, "top", 300, "width", 960, "height", 520)
      placement := SyntheticWorkspaceGeometry.Capture(geometry, monitor)
      normalized := placement["normalized"]
      Yunit.assert(placement["monitorKey"] = "left-screen", "capture should retain the stable monitor key")
      Yunit.assert(normalized["left"] = 0.25 && normalized["top"] = 0.25 && normalized["width"] = 0.5 && normalized["height"] = 0.5, "capture should use work-area coordinates including negative screen origins")
   }

   T02_NormalizedPlacementScalesToChangedWorkArea() {
      monitor := CreateSyntheticGeometryMonitor("screen", 0, 0, 1000, 800)
      placement := SyntheticWorkspaceGeometry.Capture(Map("left", 100, "top", 200, "width", 500, "height", 400), monitor)
      resizedMonitor := CreateSyntheticGeometryMonitor("screen", 2000, -100, 2000, 1600)
      resolved := SyntheticWorkspaceGeometry.Resolve(placement, [resizedMonitor])
      AssertSyntheticGeometryRect(resolved["geometry"], 2200, 300, 1000, 800, "same stable monitor should restore scaled geometry after resolution or work-area changes")
   }

   ; The panel takes its space in steps at startup. Each step scaled every window, so the windows grew at each start.
   T02a_AWorkAreaChangeOfTheSameMonitorKeepsTheFrame() {
      screen := (workBottom, width := 3440, left := 0) => Map("key", "screen", "left", left, "top", 0, "right", left + width, "bottom", 1440, "workLeft", left, "workTop", 0, "workRight", left + width, "workBottom", workBottom, "primary", true)
      frame := Map("left", 129, "top", 204, "width", 1125, "height", 661)
      placement := SyntheticWorkspaceGeometry.Capture(frame, screen(1330))
      AssertSyntheticGeometryRect(SyntheticWorkspaceGeometry.Resolve(placement, [screen(1370)])["geometry"], 129, 204, 1125, 661, "a larger work area does not change the window")
      AssertSyntheticGeometryRect(SyntheticWorkspaceGeometry.Resolve(placement, [screen(1370, 3440, 1000)])["geometry"], 1129, 204, 1125, 661, "the frame follows the monitor")
      AssertSyntheticGeometryRect(SyntheticWorkspaceGeometry.Resolve(placement, [screen(1330, 1720)])["geometry"], 65, 204, 563, 661, "another monitor size still scales the window")
      placement.Delete("frame")
      AssertSyntheticGeometryRect(SyntheticWorkspaceGeometry.Resolve(placement, [screen(1370)])["geometry"], 129, 210, 1125, 681, "an old saved placement still loads")
   }

   T03_MissingMonitorUsesPointerFallbackWithoutEditingPlacement() {
      global Yunit
      missingMonitor := CreateSyntheticGeometryMonitor("missing", 2000, 0, 1000, 800)
      placement := SyntheticWorkspaceGeometry.Capture(Map("left", 2100, "top", 100, "width", 500, "height", 400), missingMonitor)
      primaryMonitor := CreateSyntheticGeometryMonitor("primary", 0, 0, 1000, 800, true)
      pointerMonitor := CreateSyntheticGeometryMonitor("pointer", -1600, 0, 1600, 1000)
      resolved := SyntheticWorkspaceGeometry.Resolve(placement, [primaryMonitor, pointerMonitor], "pointer")
      AssertSyntheticGeometryRect(resolved["geometry"], -1440, 125, 800, 500, "missing monitor should project normalized geometry onto the pointer monitor")
      Yunit.assert(resolved["isFallback"] && resolved["monitorKey"] = "pointer", "temporary placement should identify fallback use")
      Yunit.assert(placement["monitorKey"] = "missing" && placement["normalized"]["left"] = 0.1, "fallback must not overwrite the original placement")
   }

   T04_ReconnectingMonitorReturnsToItsSavedPlacement() {
      global Yunit
      originalMonitor := CreateSyntheticGeometryMonitor("original", -1800, 0, 1800, 1000)
      temporaryMonitor := CreateSyntheticGeometryMonitor("temporary", 0, 0, 1200, 800, true)
      placement := SyntheticWorkspaceGeometry.Capture(Map("left", -1500, "top", 200, "width", 900, "height", 500), originalMonitor)
      SyntheticWorkspaceGeometry.Resolve(placement, [temporaryMonitor])
      restored := SyntheticWorkspaceGeometry.Resolve(placement, [temporaryMonitor, originalMonitor], "temporary")
      AssertSyntheticGeometryRect(restored["geometry"], -1500, 200, 900, 500, "reconnected original monitor should recover its saved geometry")
      Yunit.assert(!restored["isFallback"] && restored["monitorKey"] = "original", "original monitor should win over a fallback preference")
   }

   T05_UnavailablePointerFallbackUsesPrimaryMonitor() {
      global Yunit
      placement := Map("monitorKey", "absent", "normalized", Map("left", 0.1, "top", 0.1, "width", 0.5, "height", 0.5))
      monitors := [CreateSyntheticGeometryMonitor("secondary", -1200, 0, 1200, 800), CreateSyntheticGeometryMonitor("primary", 0, 0, 2000, 1200, true)]
      restored := SyntheticWorkspaceGeometry.Resolve(placement, monitors, "also-absent")
      Yunit.assert(restored["monitorKey"] = "primary", "missing pointer-monitor key should use the primary monitor")
   }

   T06_ClampKeepsOversizedWindowAndTitlebarInsideWorkArea() {
      monitor := CreateSyntheticGeometryMonitor("screen", 100, 40, 1200, 800)
      clamped := SyntheticWorkspaceGeometry.Clamp(Map("left", -5000, "top", -1000, "width", 3000, "height", 2000), monitor)
      AssertSyntheticGeometryRect(clamped, 100, 40, 1200, 800, "oversized unreachable geometry should be limited to the available work area")
   }

   T06b_AWindowCanHangPartlyOutsideTheWorkAreaIfItStaysReachable() {
      monitor := CreateSyntheticGeometryMonitor("screen", 100, 40, 1200, 800)
      Yunit.assert(SyntheticWorkspaceGeometry.IsReachable(Map("left", -300, "top", 600, "width", 500, "height", 400), monitor), "a window with 100 px inside on the left and its top edge inside is reachable")
      Yunit.assert(!SyntheticWorkspaceGeometry.IsReachable(Map("left", -370, "top", 100, "width", 500, "height", 400), monitor), "less than 64 px inside is not reachable")
      Yunit.assert(!SyntheticWorkspaceGeometry.IsReachable(Map("left", 200, "top", 20, "width", 500, "height", 400), monitor), "the title bar must not go above the work area")
      Yunit.assert(!SyntheticWorkspaceGeometry.IsReachable(Map("left", 200, "top", 810, "width", 500, "height", 400), monitor), "at least 40 px must stay above the work area bottom")
      Yunit.assert(!SyntheticWorkspaceGeometry.IsReachable(Map("left", 100, "top", 40, "width", 1300, "height", 400), monitor), "a window wider than the work area is not reachable")
      kept := SyntheticWorkspaceGeometry.ClampReachable(Map("left", 1200, "top", 500, "width", 500, "height", 400), monitor)
      AssertSyntheticGeometryRect(kept, 1200, 500, 500, 400, "a reachable frame keeps its position")
      clamped := SyntheticWorkspaceGeometry.ClampReachable(Map("left", 1290, "top", 500, "width", 500, "height", 400), monitor)
      AssertSyntheticGeometryRect(clamped, 800, 440, 500, 400, "an unreachable frame is clamped inside")
   }

   T06c_AMoveCanShrinkOnlyAResizableWindowThatIsLargerThanTheWorkArea() {
      monitor := CreateSyntheticGeometryMonitor("screen", 0, 0, 1920, 1040)
      prior := Map("left", 0, "top", 0, "width", 3440, "height", 900)
      Yunit.assert(SyntheticWorkspaceGeometry.IsFitToWorkArea(prior, Map("width", 1920, "height", 900), monitor, true))
      Yunit.assert(!SyntheticWorkspaceGeometry.IsFitToWorkArea(prior, Map("width", 1920, "height", 900), monitor, false), "a window that cannot resize keeps its size")
      Yunit.assert(!SyntheticWorkspaceGeometry.IsFitToWorkArea(prior, Map("width", 1000, "height", 900), monitor, true), "the size becomes exactly the work area size")
      Yunit.assert(!SyntheticWorkspaceGeometry.IsFitToWorkArea(Map("width", 800, "height", 600), Map("width", 700, "height", 600), monitor, true), "a window that fits keeps its size")
   }

   T07_ClampRepairsBottomRightAndTooSmallWindow() {
      monitor := CreateSyntheticGeometryMonitor("screen", 0, 20, 1000, 780)
      clamped := SyntheticWorkspaceGeometry.Clamp(Map("left", 4000, "top", 5000, "width", 1, "height", 1), monitor)
      AssertSyntheticGeometryRect(clamped, 840, 736, 160, 64, "small window should keep a usable titlebar inside the work area")
   }

   T08_FindMonitorUsesLargestOverlapAndNearestFallback() {
      global Yunit
      monitors := [CreateSyntheticGeometryMonitor("left", -1000, 0, 1000, 800), CreateSyntheticGeometryMonitor("right", 0, 0, 1000, 800)]
      overlapping := SyntheticWorkspaceGeometry.FindMonitorForRect(Map("left", -100, "top", 50, "width", 700, "height", 500), monitors)
      outside := SyntheticWorkspaceGeometry.FindMonitorForRect(Map("left", -3000, "top", 50, "width", 700, "height", 500), monitors)
      Yunit.assert(overlapping["key"] = "right" && outside["key"] = "left", "monitor lookup should use overlap before nearest distance")
   }

   T09_InvalidGeometryAndWorkAreasAreRejected() {
      global Yunit
      monitor := CreateSyntheticGeometryMonitor("screen", 0, 0, 1000, 800)
      rejectedCount := 0
      for geometry in [Map("left", 0, "top", 0, "width", 0, "height", 500), Map("left", "bad", "top", 0, "width", 500, "height", 500), Map("left", 0, "top", 0, "width", 2000000, "height", 500)] {
         try SyntheticWorkspaceGeometry.Capture(geometry, monitor)
         catch
            rejectedCount += 1
      }
      try SyntheticWorkspaceGeometry.Capture(Map("left", 0, "top", 0, "width", 500, "height", 500), CreateSyntheticGeometryMonitor("invalid", 0, 0, 0, 800))
      catch
         rejectedCount += 1
      Yunit.assert(rejectedCount = 4, "invalid numeric geometry, nonpositive size, and invalid work areas must be rejected")
   }

   T10_InvalidSavedPlacementAndNoMonitorsFailClearly() {
      global Yunit
      rejectedCount := 0
      monitor := CreateSyntheticGeometryMonitor("screen", 0, 0, 1000, 800)
      try SyntheticWorkspaceGeometry.Resolve(Map("monitorKey", "screen"), [monitor])
      catch
         rejectedCount += 1
      try SyntheticWorkspaceGeometry.Resolve(Map("monitorKey", "screen", "normalized", Map("left", 0, "top", 0, "width", 0.5, "height", 0.5)), [])
      catch
         rejectedCount += 1
      Yunit.assert(rejectedCount = 2, "invalid saved placement and empty monitor inventory should fail explicitly")
   }

   T11_StableKeySurvivesInventoryOrderChanges() {
      global Yunit
      leftMonitor := CreateSyntheticGeometryMonitor("left", -1200, 0, 1200, 800)
      rightMonitor := CreateSyntheticGeometryMonitor("right", 0, 0, 1000, 800, true)
      placement := SyntheticWorkspaceGeometry.Capture(Map("left", -1100, "top", 100, "width", 600, "height", 400), leftMonitor)
      restored := SyntheticWorkspaceGeometry.Resolve(placement, [rightMonitor, leftMonitor])
      Yunit.assert(restored["monitorKey"] = "left", "monitor numbers and enumeration order must not select the wrong saved monitor")
   }

   T12_WindowsInventoryHasStableKeysAndValidFallback() {
      global Yunit
      backend := WindowsSyntheticWorkspaceMonitorBackend()
      monitors := backend.ReadMonitors()
      Yunit.assert(monitors is Array && monitors.Length > 0, "Windows monitor inventory should return at least one current monitor")
      keys := Map()
      for monitor in monitors {
         Yunit.assert(monitor["key"] != "" && !keys.Has(monitor["key"]), "Windows monitor keys should be non-empty and unique")
         Yunit.assert(monitor["workRight"] > monitor["workLeft"] && monitor["workBottom"] > monitor["workTop"], "Windows work areas should be valid")
         Yunit.assert(monitor["identitySource"] = "display-device-path" || monitor["identitySource"] = "device-name-and-geometry", "monitor identity should have a clear source")
         keys[monitor["key"]] := true
      }
      Yunit.assert(keys.Has(backend.GetFallbackMonitorKey(monitors)), "pointer or primary fallback must name a current monitor")
   }
}
