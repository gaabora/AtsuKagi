#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\WindowEdgeSnap.ahk
#Include ..\lib\helpers.ahk
#Include ..\includes\WindowsConstants.ahk
#Include ..\plugins\WinDrag.ahk

; The plugin base of the real program. The drag code needs nothing from it here.
class AKPlugin {
}


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(WinDragTests)
else
   Yunit.Use(YunitWindow).Test(WinDragTests)


class WinDragTests {
   T06_TimersWaitUntilTheDragEnds() {
      runs := Map("count", 0)
      timer := () => runs["count"] += 1
      drag := {base: WinDrag.Prototype}
      during := -1
      SetTimer(timer, 10)
      try {
         loopBody() {
            startedAt := A_TickCount
            while (A_TickCount - startedAt < 200)
               drag._pauseDragPoll()
            during := runs["count"]
         }
         runs["count"] := 0
         drag._runDrag(loopBody)
         Yunit.Assert(during = 0, "a timer ran during the drag: " during)
         Yunit.Assert(!A_IsCritical, "the thread is as before after the drag")
         Sleep(60)
         Yunit.Assert(runs["count"] > 0, "the timers run again after the drag")
         try drag._runDrag((*) => Integer("failed drag"))
         Yunit.Assert(!A_IsCritical, "also after an error")
      } finally SetTimer(timer, 0)
   }

   T01_PluginDescriptorContract() {
      AssertPluginSourceContract("WinDrag", [
         "EnterWindowMovingMode",
         "EnterWindowResizingMode",
         "EnterWindowQuickPositioningMode"
      ], [
         "QuickPositionHotkey",
         "EnableSnapping",
         "SnappingDistance",
         "CompensateInvisibleBorders",
         "SnapOnRelease",
         "SnapEdgeThreshold",
         "SnapHalfScreen",
         "SnapMaximizeOnTop",
         "SnapMinimizeOnBottom",
         "SnapLeftRightTiles",
         "SnapQuarterCorners",
         "SnapToWindows",
         "SnapToWindowsDistance",
         "ResizeAxisThreshold",
         "StickyResizeModifier",
         "ShowWindowContentOnMove",
         "ShowWindowContentOnResize",
         "ShowWindowContentOnQuickPosition",
         "BringToFront",
         "ShowGeometryTooltip",
         "OverlayColor",
         "OverlayOpacity",
         "UseSetWindowPos"
      ])
   }

   T02_ClosestVisibleEdgeWinsRegardlessOfWindowOrder() {
      forward := WindowEdgeSnap.FindAxis(100, 300, 0, 900, 10, [118, 294, 302], 20)
      reverse := WindowEdgeSnap.FindAxis(100, 300, 0, 900, 10, [302, 294, 118], 20)
      Yunit.Assert(forward.offset = 2 && forward.guide = 302 && reverse.offset = forward.offset && !forward.screen)
   }

   T03_TiesFavorScreenThenLowerGuideThenLeadingWindowEdge() {
      edge := WindowEdgeSnap.FindAxis(5, 205, 0, 900, 10, [10, 210], 20)
      Yunit.Assert(edge.screen && edge.offset = -5 && edge.guide = 0)
      neighbor := WindowEdgeSnap.FindAxis(100, 300, 0, 900, 10, [306, 94], 20)
      Yunit.Assert(!neighbor.screen && neighbor.offset = -6 && neighbor.guide = 94)
      midline := WindowEdgeSnap.FindAxis(-20, 20, -900, 900, 0, [0], 20)
      Yunit.Assert(midline.offset = 20 && midline.guide = 0)
   }

   T04_AllowSpanningNativeWindowsButRejectUnreachableOverviewSnap() {
      native := WindowEdgeSnap.FindAxis(-497, -297, -500, 0, 0, [-310], 20)
      Yunit.Assert(native.offset = -13 && native.guide = -310)
      overview := WindowEdgeSnap.FindAxis(-497, -297, -500, 0, 0, [-310, -282], 20, true)
      Yunit.Assert(overview.offset = 15 && overview.guide = -282)
   }

   T05_ZeroThresholdDisablesGuideButExactAlignedEdgesRemainGuides() {
      Yunit.Assert(!WindowEdgeSnap.FindAxis(0, 200, 0, 900, 0, [200], 0))
      guide := WindowEdgeSnap.FindAxis(0, 200, 0, 900, 10, [200], 20)
      Yunit.Assert(guide.screen && guide.offset = 0)
      Yunit.Assert(!WindowEdgeSnap.FindAxis(10, 25, 30, 30, 10))
   }
}
