class WindowEdgeSnap {
  static FindAxis(leading, trailing, areaLeading, areaTrailing, screenDistance:=0, neighborEdges:=0, neighborDistance:=0, keepInArea:=false) {
    if (trailing <= leading || areaTrailing <= areaLeading)
      return 0
    best := 0
    minOffset := keepInArea ? areaLeading - leading : -0x7FFFFFFF
    maxOffset := keepInArea ? areaTrailing - trailing : 0x7FFFFFFF
    if (screenDistance > 0) {
      best := this._prefer(best, areaLeading - leading, areaLeading, true, screenDistance, minOffset, maxOffset)
      best := this._prefer(best, areaTrailing - trailing, areaTrailing, true, screenDistance, minOffset, maxOffset)
    }
    if (neighborDistance > 0 && IsObject(neighborEdges)) {
      for edge in neighborEdges {
        best := this._prefer(best, edge - leading, edge, false, neighborDistance, minOffset, maxOffset)
        best := this._prefer(best, edge - trailing, edge, false, neighborDistance, minOffset, maxOffset)
      }
    }
    return best
  }

  ; The same choice for one edge, for a resize.
  static FindEdge(position, screenEdge, screenDistance, neighborEdges, neighborDistance) {
    best := 0
    if (screenDistance > 0)
      best := this._prefer(best, screenEdge - position, screenEdge, true, screenDistance, -0x7FFFFFFF, 0x7FFFFFFF)
    if (neighborDistance > 0) {
      for edge in neighborEdges
        best := this._prefer(best, edge - position, edge, false, neighborDistance, -0x7FFFFFFF, 0x7FFFFFFF)
    }
    return best
  }

  ; The positions of the edges next to the moving window. An edge far above, below or beside it does not attract it.
  static NearEdges(edges, spanStart, spanEnd, distance) {
    positions := []
    for edge in edges {
      if (edge.start <= spanEnd + distance && edge.end >= spanStart - distance)
        positions.Push(edge.position)
    }
    return positions
  }

  ; The guide line is as long as the moving window together with the edge that attracts it, not as the screen.
  static GuideArea(axis, snap, visible, edges, distance, workArea) {
    if (!IsObject(snap))
      return workArea
    spanStart := axis = "x" ? visible.top : visible.left
    spanEnd := axis = "x" ? visible.bottom : visible.right
    lineStart := spanStart
    lineEnd := spanEnd
    if (!snap.screen) {
      for edge in edges {
        if (edge.position = snap.guide && edge.start <= spanEnd + distance && edge.end >= spanStart - distance) {
          lineStart := Min(lineStart, edge.start)
          lineEnd := Max(lineEnd, edge.end)
        }
      }
    }
    if (axis = "x")
      return {left: workArea.left, right: workArea.right, top: Max(workArea.top, lineStart), bottom: Min(workArea.bottom, lineEnd)}
    return {left: Max(workArea.left, lineStart), right: Min(workArea.right, lineEnd), top: workArea.top, bottom: workArea.bottom}
  }

  ; The parts of an edge that no window above covers. The frames are in z-order, the top window first. A part shorter than 24 px is left out.
  static _visibleEdgeParts(frames, frameIndex, axis, position) {
    frame := frames[frameIndex]
    parts := [axis = "x" ? {start: frame.top, end: frame.bottom} : {start: frame.left, end: frame.right}]
    Loop frameIndex - 1 {
      above := frames[A_Index]
      if (axis = "x" ? (above.left >= position || above.right <= position) : (above.top >= position || above.bottom <= position))
        continue
      coverStart := axis = "x" ? above.top : above.left
      coverEnd := axis = "x" ? above.bottom : above.right
      remaining := []
      for part in parts {
        if (part.end <= coverStart || part.start >= coverEnd) {
          remaining.Push(part)
          continue
        }
        if (coverStart - part.start >= 24)
          remaining.Push({start: part.start, end: coverStart})
        if (part.end - coverEnd >= 24)
          remaining.Push({start: coverEnd, end: part.end})
      }
      parts := remaining
      if (!parts.Length)
        break
    }
    return parts
  }

  ; The visible edges of the frames as {position, start, end}. With an area: only the edges in it.
  static VisibleEdges(frames, area:=0) {
    xEdges := []
    yEdges := []
    for frameIndex, frame in frames {
      if (IsObject(area) && (frame.left >= area.right || frame.right <= area.left || frame.top >= area.bottom || frame.bottom <= area.top))
        continue
      for edge in [frame.left, frame.right] {
        if (!IsObject(area) || (edge >= area.left && edge <= area.right)) {
          for part in this._visibleEdgeParts(frames, frameIndex, "x", edge)
            xEdges.Push({position: edge, start: part.start, end: part.end})
        }
      }
      for edge in [frame.top, frame.bottom] {
        if (!IsObject(area) || (edge >= area.top && edge <= area.bottom)) {
          for part in this._visibleEdgeParts(frames, frameIndex, "y", edge)
            yEdges.Push({position: edge, start: part.start, end: part.end})
        }
      }
    }
    return Map("x", xEdges, "y", yEdges)
  }

  static _prefer(best, offset, guide, screen, distance, minOffset, maxOffset) {
    if (Abs(offset) > distance || offset < minOffset || offset > maxOffset)
      return best
    if (!IsObject(best) || Abs(offset) < Abs(best.offset) || (Abs(offset) = Abs(best.offset) && (screen > best.screen || (screen = best.screen && guide < best.guide))))
      return {offset: offset, guide: guide, screen: screen}
    return best
  }
}
