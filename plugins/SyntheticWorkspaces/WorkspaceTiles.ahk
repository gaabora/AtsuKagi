class SyntheticWorkspaceTiles {
  static Validate(root, seen:=0) {
    return this._validate(root, seen is Map ? seen : Map(), 0)
  }

  static GetFrames(root, monitor) {
    frames := Map()
    root := this.Validate(root)
    for field in ["workLeft", "workTop", "workRight", "workBottom"] {
      if (Type(monitor.Get(field, "")) != "Integer" || Abs(monitor[field]) > 1000000)
        throw ValueError("The tile work area is invalid")
    }
    this._frames(root, frames, monitor["workLeft"], monitor["workTop"], monitor["workRight"] - monitor["workLeft"], monitor["workBottom"] - monitor["workTop"])
    return frames
  }

  static MapIds(root, mappedIds) {
    if (!(root is Map))
      return ""
    if (root.Has("windowId")) {
      windowId := mappedIds.Get(root["windowId"], "")
      return windowId = "" ? "" : Map("windowId", windowId)
    }
    first := this.MapIds(root["first"], mappedIds)
    second := this.MapIds(root["second"], mappedIds)
    if (!(first is Map))
      return second
    if (!(second is Map))
      return first
    return Map("axis", root["axis"], "share", root["share"], "first", first, "second", second)
  }

  ; Strict tiles give a new window a tile: it splits the largest tile. The split is side by side when the window is narrower than that tile in proportion, else one above the other.
  ; The new tile takes about the window's own size along the split, at most 2/3 of the tile, and at least the minimum tile size. Return the same root when no tile can be split.
  static MinWidth := 160
  static MinHeight := 64

  static AddWindow(root, windowId, monitor, preferredWidth, preferredHeight) {
    leaf := Map("windowId", windowId)
    if (!(root is Map))
      return leaf
    frames := this.GetFrames(root, monitor)
    if (frames.Has(windowId))
      return root
    largestId := ""
    largestArea := -1
    for runtimeRecordId, frame in frames {
      if (frame["width"] * frame["height"] > largestArea) {
        largestArea := frame["width"] * frame["height"]
        largestId := runtimeRecordId
      }
    }
    target := frames[largestId]
    if (preferredWidth > 0 && preferredHeight > 0)
      sideBySide := preferredWidth / target["width"] <= preferredHeight / target["height"]
    else
      sideBySide := target["width"] >= target["height"]
    extent := sideBySide ? target["width"] : target["height"]
    minimum := sideBySide ? this.MinWidth : this.MinHeight
    if (extent < 2 * minimum)
      return root
    wanted := sideBySide ? preferredWidth : preferredHeight
    size := Max(minimum, Min(wanted > 0 ? wanted : extent // 2, Floor(extent * 2 / 3), extent - minimum))
    share := Max(1, Min(999, Ceil(1000 * (extent - size) / extent)))
    return this._replaceLeaf(root, largestId, Map("axis", sideBySide ? "x" : "y", "share", share, "first", Map("windowId", largestId), "second", leaf))
  }

  static _replaceLeaf(root, windowId, replacement) {
    if (root.Has("windowId"))
      return root["windowId"] = windowId ? replacement : root
    return Map("axis", root["axis"], "share", root["share"], "first", this._replaceLeaf(root["first"], windowId, replacement), "second", this._replaceLeaf(root["second"], windowId, replacement))
  }

  static _validate(root, seen, depth) {
    if (depth = 0 && Type(root) = "String" && root = "")
      return ""
    if (!(root is Map) || depth > 16)
      throw ValueError("The tile tree is invalid or too deep")
    if (root.Count = 1 && root.Has("windowId")) {
      windowId := root["windowId"]
      if (Type(windowId) != "String" || StrLen(windowId) > 128 || !RegExMatch(windowId, "^[A-Za-z0-9][A-Za-z0-9_.:-]*$") || seen.Has(windowId) || seen.Count >= 32)
        throw ValueError("The tile tree has an invalid or repeated window")
      seen[windowId] := true
      return Map("windowId", windowId)
    }
    if (root.Count != 4 || !root.Has("first") || !root.Has("second"))
      throw ValueError("The tile split is invalid")
    axis := root.Get("axis", 0)
    share := root.Get("share", 0)
    if (Type(axis) != "String" || (axis !== "x" && axis !== "y") || Type(share) != "Integer" || share < 1 || share > 999)
      throw ValueError("The tile split is invalid")
    return Map("axis", axis, "share", share, "first", this._validate(root["first"], seen, depth + 1), "second", this._validate(root["second"], seen, depth + 1))
  }

  static _frames(root, frames, left, top, width, height) {
    if (width <= 0 || height <= 0)
      throw ValueError("A tile is too small for the monitor work area")
    if (!(root is Map))
      return
    if (root.Has("windowId")) {
      frames[root["windowId"]] := Map("left", left, "top", top, "width", width, "height", height)
      return
    }
    if (root["axis"] = "x") {
      size := Floor(width * root["share"] / 1000)
      this._frames(root["first"], frames, left, top, size, height)
      this._frames(root["second"], frames, left + size, top, width - size, height)
    } else {
      size := Floor(height * root["share"] / 1000)
      this._frames(root["first"], frames, left, top, width, size)
      this._frames(root["second"], frames, left, top + size, width, height - size)
    }
  }
}
