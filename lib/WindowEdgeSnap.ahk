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

  static _prefer(best, offset, guide, screen, distance, minOffset, maxOffset) {
    if (Abs(offset) > distance || offset < minOffset || offset > maxOffset)
      return best
    if (!IsObject(best) || Abs(offset) < Abs(best.offset) || (Abs(offset) = Abs(best.offset) && (screen > best.screen || (screen = best.screen && guide < best.guide))))
      return {offset: offset, guide: guide, screen: screen}
    return best
  }
}
