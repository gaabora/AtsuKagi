#Include WindowEdgeSnap.ahk

; The new shape of a window that the user drags: move, resize, quick position, and the neighbors that share an edge. A rectangle is {left, top, right, bottom} of the visible window. No OS call belongs here.
; The workspace overview uses it first. WinDrag has older copies of this logic and takes it when it is finished.
class WindowShape {
  static QUICK_SIZES := [1/4, 1/3, 0.382, 1/2, 0.618, 2/3, 3/4, 1]
  ; Edges this near to each other are one line.
  static LINE_TOLERANCE := 5

  ; magnet is {screen, windows}: how near an edge must be, in pixels. edges comes from WindowEdgeSnap.VisibleEdges.
  static Move(rect, area, edges, magnet) {
    snapX := WindowEdgeSnap.FindAxis(rect.left, rect.right, area.left, area.right, magnet.screen, WindowEdgeSnap.NearEdges(edges["x"], rect.top, rect.bottom, magnet.windows), magnet.windows)
    snapY := WindowEdgeSnap.FindAxis(rect.top, rect.bottom, area.top, area.bottom, magnet.screen, WindowEdgeSnap.NearEdges(edges["y"], rect.left, rect.right, magnet.windows), magnet.windows)
    return {Rect: this.Shift(rect, snapX ? snapX.offset : 0, snapY ? snapY.offset : 0), SnapX: snapX, SnapY: snapY}
  }

  static Shift(rect, deltaX, deltaY) => {left: rect.left + deltaX, top: rect.top + deltaY, right: rect.right + deltaX, bottom: rect.bottom + deltaY}

  ; The two edges nearest to the pointer follow it. Give the result to each Resize call of one drag.
  static Grab(rect, pointerX, pointerY, area, edges) {
    grab := {X: pointerX < (rect.left + rect.right) / 2 ? "left" : "right", Y: pointerY < (rect.top + rect.bottom) / 2 ? "top" : "bottom", OpenX: false, OpenY: false}
    grab.DockedX := !!WindowEdgeSnap.FindEdge(rect.%grab.X%, area.%grab.X%, 3, WindowEdgeSnap.NearEdges(edges["x"], rect.top, rect.bottom, 3), 3)
    grab.DockedY := !!WindowEdgeSnap.FindEdge(rect.%grab.Y%, area.%grab.Y%, 3, WindowEdgeSnap.NearEdges(edges["y"], rect.left, rect.right, 3), 3)
    return grab
  }

  ; limits is {X: {from, to}, Y: {from, to}} from Limits.
  static Resize(rect, grab, deltaX, deltaY, resistance, area, edges, magnet, limits) {
    this._unlock(grab, &deltaX, &deltaY, resistance)
    result := {Rect: rect.Clone(), SnapX: 0, SnapY: 0}
    if (deltaX)
      result.Rect.%grab.X% := this._dragEdge(rect.%grab.X% + deltaX, area.%grab.X%, WindowEdgeSnap.NearEdges(edges["x"], rect.top, rect.bottom, magnet.windows), magnet, limits.X, &snapX), result.SnapX := snapX
    if (deltaY)
      result.Rect.%grab.Y% := this._dragEdge(rect.%grab.Y% + deltaY, area.%grab.Y%, WindowEdgeSnap.NearEdges(edges["y"], rect.left, rect.right, magnet.windows), magnet, limits.Y, &snapY), result.SnapY := snapY
    return result
  }

  ; Only the direction that the pointer went further in is open. The other one opens after `resistance` pixels, twice as far when its edge touches the screen edge or a window. An open direction stays open, so an edge never jumps back.
  static _unlock(grab, &deltaX, &deltaY, resistance) {
    grab.OpenX := grab.OpenX || Abs(deltaX) >= resistance * (grab.DockedX ? 2 : 1)
    grab.OpenY := grab.OpenY || Abs(deltaY) >= resistance * (grab.DockedY ? 2 : 1)
    mainIsX := Abs(deltaX) >= Abs(deltaY)
    if (!grab.OpenX && (grab.OpenY || !mainIsX))
      deltaX := 0
    if (!grab.OpenY && (grab.OpenX || mainIsX))
      deltaY := 0
  }

  static _dragEdge(position, screenEdge, edges, magnet, limit, &snap) {
    position := Max(limit.from, Min(position, limit.to))
    snap := WindowEdgeSnap.FindEdge(position, screenEdge, magnet.screen, edges, magnet.windows)
    if (snap && (snap.guide < limit.from || snap.guide > limit.to))
      snap := 0
    return snap ? snap.guide : position
  }

  ; How far an edge can go: the window and its linked neighbors keep their minimum size and stay in the area. links comes from Links.
  static Limits(rect, edge, minimum, area, links) {
    horizontal := edge = "left" || edge = "right"
    limit := {from: Min(horizontal ? area.left : area.top, rect.%edge%), to: Max(horizontal ? area.right : area.bottom, rect.%edge%)}
    for link in [{Rect: rect, Edge: edge, Minimum: minimum}, links*] {
      size := horizontal ? link.Minimum.width : link.Minimum.height
      ; The offset keeps the small difference between edges that are nearly on one line.
      offset := rect.%edge% - link.Rect.%link.Edge%
      switch link.Edge {
        case "left", "top": limit.to := Min(limit.to, Max(rect.%edge%, link.Rect.%horizontal ? "right" : "bottom"% - size + offset))
        default: limit.from := Max(limit.from, Min(rect.%edge%, link.Rect.%horizontal ? "left" : "top"% + size + offset))
      }
    }
    return limit
  }

  ; The edges of other windows on the same line as the moving edge, as {Item, Rect, Edge}. They touch each other along the line, so in a grid the whole line moves. items are {Rect, ...}. A window behind the moving one is not a neighbor.
  static Links(rect, edge, items) {
    horizontal := edge = "left" || edge = "right"
    sideStart := horizontal ? "top" : "left", sideEnd := horizontal ? "bottom" : "right"
    lineStart := rect.%sideStart%, lineEnd := rect.%sideEnd%
    tolerance := this.LINE_TOLERANCE
    links := [], found := Map()
    loop {
      before := links.Length
      for item in items {
        other := item.Rect
        if (found.Has(item) || other.%sideStart% > lineEnd + tolerance || other.%sideEnd% < lineStart - tolerance)
          continue
        if (Min(rect.right, other.right) - Max(rect.left, other.left) > tolerance && Min(rect.bottom, other.bottom) - Max(rect.top, other.top) > tolerance)
          continue
        for name in horizontal ? ["left", "right"] : ["top", "bottom"] {
          if (Abs(other.%name% - rect.%edge%) <= tolerance) {
            links.Push({Item: item, Rect: other, Edge: name})
            found[item] := true
            lineStart := Min(lineStart, other.%sideStart%), lineEnd := Max(lineEnd, other.%sideEnd%)
            break
          }
        }
      }
    } until links.Length = before
    return links
  }

  ; The other windows give their place to `rect`. Each one keeps the largest part that `rect` leaves free. When nothing is left, one window goes to `home`, the old place of the dragged window (0 for none).
  ; items are {Rect, Minimum, ...}. Returns a Map of the items that change: item -> new rectangle. A window that has no place stays where it is, behind.
  static MakeRoom(rect, items, home:=0) {
    moved := Map()
    overlaps(first, second) => Min(first.right, second.right) > Max(first.left, second.left) && Min(first.bottom, second.bottom) > Max(first.top, second.top)
    if (home && overlaps(home, rect))
      home := 0
    for item in items {
      old := item.Rect, best := 0, bestArea := 0
      if (!overlaps(old, rect))
        continue
      for part in [{right: rect.left}, {left: rect.right}, {bottom: rect.top}, {top: rect.bottom}] {
        free := old.Clone()
        for edge, position in part.OwnProps()
          free.%edge% := position
        width := free.right - free.left, height := free.bottom - free.top
        if (width >= item.Minimum.width && height >= item.Minimum.height && width * height > bestArea)
          best := free, bestArea := width * height
      }
      if (!best && home)
        best := home, home := 0
      if (best)
        moved[item] := best
    }
    return moved
  }

  ; The part of `rect` on the screen is wholly behind `other`, which is larger. With nearly the same size (90 %) the two would only change places.
  static IsBehind(rect, other, screen) {
    return (rect.right - rect.left) * (rect.bottom - rect.top) < 0.9 * (other.right - other.left) * (other.bottom - other.top) && Max(rect.left, screen.left) >= other.left && Max(rect.top, screen.top) >= other.top && Min(rect.right, screen.right) <= other.right && Min(rect.bottom, screen.bottom) <= other.bottom
  }

  ; A part of the area: {left, top, right, bottom} from 0 to 1.
  static Part(area, left, top, right, bottom) {
    width := area.right - area.left, height := area.bottom - area.top
    return {left: area.left + Round(left * width), top: area.top + Round(top * height), right: area.left + Round(right * width), bottom: area.top + Round(bottom * height)}
  }

  ; Equal columns, at most as many as fit the shape of the screen. The last columns have one window more when the count does not divide.
  static Tile(count, area) {
    rects := []
    columns := Min(count, Max(1, Round(Sqrt(count * (area.right - area.left) / (area.bottom - area.top) / 1.6))))
    loop columns {
      column := A_Index - 1
      rows := count // columns + (A_Index > columns - Mod(count, columns))
      loop rows
        rects.Push(this.Part(area, column / columns, (A_Index - 1) / rows, (column + 1) / columns, A_Index / rows))
    }
    return rects
  }

  ; The pointer alone gives the place and the size. The area is a 16x16 grid: the nearer the pointer is to the middle, the larger the window. Near the exact middle there are three centered sizes.
  static QuickPosition(pointerX, pointerY, area) {
    width := area.right - area.left, height := area.bottom - area.top
    localX := Max(0, Min(pointerX - area.left, width - 1)), localY := Max(0, Min(pointerY - area.top, height - 1))
    fromMiddle := 16 * Max(Abs(localX - width / 2) / width, Abs(localY - height / 2) / height)
    if (fromMiddle < 1) {
      margin := fromMiddle < 0.33 ? 0.33 : fromMiddle < 0.66 ? 0.25 : 0.382 * 0.382
      return {left: area.left + Round(margin * width), top: area.top + Round(margin * height), right: area.right - Round(margin * width), bottom: area.bottom - Round(margin * height)}
    }
    cellX := Floor(16 * localX / width), cellY := Floor(16 * localY / height)
    quickWidth := Round(width * this.QUICK_SIZES[cellX < 8 ? cellX + 1 : 16 - cellX]), quickHeight := Round(height * this.QUICK_SIZES[cellY < 8 ? cellY + 1 : 16 - cellY])
    left := cellX < 8 ? area.left : area.right - quickWidth, top := cellY < 8 ? area.top : area.bottom - quickHeight
    return {left: left, top: top, right: left + quickWidth, bottom: top + quickHeight}
  }
}
