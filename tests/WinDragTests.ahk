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
   T07_OnlyVisibleAndNearEdgesAttract() {
      drag := {base: WinDrag.Prototype}
      front := {left: 100, top: 100, right: 900, bottom: 700}
      hidden := {left: 300, top: 200, right: 800, bottom: 600}
      partial := {left: 500, top: 400, right: 1000, bottom: 900}
      axes := WindowEdgeSnap.VisibleEdges([front, hidden, partial], {left: 0, top: 0, right: 2000, bottom: 1000})
      found := ""
      for edge in axes["x"]
        found .= edge.position ":" edge.start "-" edge.end " "
      Yunit.Assert(found = "100:100-700 900:100-700 500:700-900 1000:400-900 ", found)
      Yunit.Assert(WindowEdgeSnap.NearEdges(axes["x"], 720, 850, 20).Length = 4, "the edges of both windows are near")
      near := WindowEdgeSnap.NearEdges(axes["x"], 750, 850, 20)
      Yunit.Assert(near.Length = 2 && near[1] = 500 && near[2] = 1000, "the front window ends 50 px above")
   }

   T08_GuideLineCoversOnlyTheTwoWindows() {
      drag := {base: WinDrag.Prototype}
      work := {left: 0, top: 0, right: 2000, bottom: 1000}
      moving := {left: 1010, top: 500, right: 1400, bottom: 800}
      edges := [{position: 1000, start: 400, end: 700}, {position: 1000, start: 0, end: 100}]
      area := WindowEdgeSnap.GuideArea("x", {offset: -10, guide: 1000, screen: false}, moving, edges, 20, work)
      Yunit.Assert(area.top = 400 && area.bottom = 800, area.top "-" area.bottom)
      screen := WindowEdgeSnap.GuideArea("y", {offset: 5, guide: 1000, screen: true}, moving, [], 20, work)
      Yunit.Assert(screen.left = 1010 && screen.right = 1400)
   }

   T09_SnappingStopsWhenAllDragModifiersAreReleased() {
      down := Map("!", true, "+", true)
      drag := {base: WinDrag.Prototype}
      drag.DefineProp("_isModifierDown", {call: (owner, modifier) => down[modifier]})
      ctx := {dragModifiers: ExtractHotkeyInfo("!+LButton").modifiers}
      Yunit.Assert(ctx.dragModifiers.Length = 2 && drag._isSnapHeld(ctx))
      down["!"] := false
      Yunit.Assert(drag._isSnapHeld(ctx), "one modifier is still down")
      down["+"] := false
      Yunit.Assert(!drag._isSnapHeld(ctx))
      Yunit.Assert(drag._isSnapHeld({dragModifiers: []}), "a hotkey without modifiers")
   }

   T10_DragLogHasTheTimeOfEachPartAndTheStalls() {
      path := A_Temp "\haribol-drag-trace-" A_TickCount ".log"
      trace := DragTrace(path, "test")
      trace.Poll(() => "state")
      trace.BeginStep()
      DllCall("Sleep", "UInt", 45)
      trace.Mark("move")
      trace.Note("pointer=1,2")
      trace.EndStep()
      trace.Poll(() => "state")
      DllCall("Sleep", "UInt", 45)
      trace.Poll(() => "state")
      trace._flushedAt -= 2000
      trace.Poll(() => "button down")
      text := FileRead(path)
      Yunit.Assert(InStr(text, "START test") && RegExMatch(text, "SLOW [\d.]+ ms move=[\d.]+ other=[\d.]+ pointer=1,2"), text)
      Yunit.Assert(InStr(text, "STALL") && InStr(text, "ALIVE button down"), "the file has the state before the drag ends: " text)
      trace.Finish("done")
      text := FileRead(path)
      FileDelete(path)
      Yunit.Assert(InStr(text, "END done steps=1 slow=1"), text)
   }

   T11_OneFrameIsOnItsWayAndTheNewestWaits() {
      drag := {base: WinDrag.Prototype, _trace: 0, _dragTarget: 0, _dragSent: 0, Config: {UseSetWindowPos: 1}}
      drag.DefineProp("_frameText", {call: (owner, hwnd) => owner.frame})
      drag.frame := "0,0,10,10"
      drag._sendDragFrame(0, 5, 0, 10, 10)
      drag._sendDragFrame(0, 6, 0, 10, 10)
      drag._sendDragFrame(0, 7, 0, 10, 10)
      Yunit.Assert(drag._dragSent.wanted = "5,0,10,10" && drag._dragTarget.x = 7, "the window did not take the first frame, so only the newest waits")
      drag.frame := "5,0,10,10"
      drag._flushDragFrame()
      Yunit.Assert(drag._dragSent.wanted = "7,0,10,10" && !IsObject(drag._dragTarget))
      drag._sendDragFrame(0, 9, 0, 10, 10)
      drag.frame := "7,0,10,10"
      drag._finishDragFrames(false)
      Yunit.Assert(!IsObject(drag._dragTarget) && !IsObject(drag._dragSent), "a cancelled drag drops the waiting frame")
   }

   T06_TimersWaitUntilTheDragEnds() {
      runs := Map("count", 0)
      timer := () => runs["count"] += 1
      drag := {base: WinDrag.Prototype, _trace: 0}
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
         "UseSetWindowPos",
         "DebugLog"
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
