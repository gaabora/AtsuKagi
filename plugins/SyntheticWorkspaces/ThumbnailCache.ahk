class SyntheticWorkspaceThumbnailCache {
  static ResizeSettleMs := 350
  static SlowRefreshMs := 30000

  __New(clock, byteLimit:=8388608, windowLimit:=256) {
    this._clock := clock
    this._byteLimit := byteLimit
    this._windowLimit := windowLimit
    this._rows := Map()
    this._cachedBytes := 0
    this._lastGeneration := 0
    this._running := 0
  }

  Observe(runtimeRecordId, width, height, eligible, mode:="resize", previewVisible:=false) {
    if (mode = "off")
      return this.Forget(runtimeRecordId)
    if (!previewVisible)
      return this.Hide(runtimeRecordId)
    if (runtimeRecordId = "" || width < 1 || height < 1)
      return false
    row := this._rows.Get(runtimeRecordId, 0)
    now := this._clock.Call()
    if (!IsObject(row)) {
      if (!eligible || this._rows.Count >= this._windowLimit)
        return false
      this._rows[runtimeRecordId] := {width: width, height: height, eligible: true, mode: mode, previewVisible: previewVisible, requiredAt: now,
        slowAt: now + SyntheticWorkspaceThumbnailCache.SlowRefreshMs, generation: 0, image: "", imageGeneration: 0}
      return true
    }

    resized := row.width != width || row.height != height
    if (!resized && row.eligible = !!eligible && row.mode = mode && row.previewVisible = !!previewVisible)
      return false
    if (resized) {
      row.generation := 0
      row.requiredAt := now + SyntheticWorkspaceThumbnailCache.ResizeSettleMs
      row.width := width
      row.height := height
    } else if (IsObject(this._running) && row.generation = this._running["generation"]) {
      if (!eligible || (!this._running["required"] && mode != "slow")) {
        row.generation := 0
        if (this._running["required"])
          row.requiredAt := now
      }
    }
    if (row.mode != mode || row.previewVisible != !!previewVisible || row.eligible != !!eligible)
      row.slowAt := now + SyntheticWorkspaceThumbnailCache.SlowRefreshMs
    row.eligible := !!eligible
    row.mode := mode
    row.previewVisible := !!previewVisible
    return true
  }

  ; Ask for a new image of a row now, also when its size did not change.
  Require(runtimeRecordId) {
    row := this._rows.Get(runtimeRecordId, 0)
    if (!IsObject(row) || (IsObject(this._running) && this._running["id"] = runtimeRecordId))
      return false
    row.requiredAt := this._clock.Call()
    return true
  }

  Hide(runtimeRecordId) {
    row := this._rows.Get(runtimeRecordId, 0)
    if (!IsObject(row) || !row.previewVisible)
      return false
    row.previewVisible := false
    if (IsObject(this._running) && row.generation = this._running["generation"]) {
      row.generation := 0
      if (this._running["required"])
        row.requiredAt := this._clock.Call()
    }
    return true
  }

  NextDelayMs() {
    candidate := this._nextCandidate()
    return IsObject(candidate) ? Max(0, candidate.due - this._clock.Call()) : -1
  }

  TakeReady() {
    candidate := this._nextCandidate()
    if (!IsObject(candidate))
      return 0
    now := this._clock.Call()
    if (candidate.due > now)
      return 0
    row := this._rows[candidate.id]
    required := row.requiredAt >= 0
    row.requiredAt := -1
    row.slowAt := now + SyntheticWorkspaceThumbnailCache.SlowRefreshMs
    row.generation := ++this._lastGeneration
    this._running := Map("id", candidate.id, "generation", row.generation, "width", row.width, "height", row.height,
      "maxWidth", Max(1, Floor(row.width / 3)), "maxHeight", Max(1, Floor(row.height / 3)), "required", required)
    return this._running.Clone()
  }

  Complete(job, dataUri:="", evicted:=0) {
    if (!IsObject(this._running) || !(job is Map) || job.Get("id", "") != this._running["id"] || job.Get("generation", 0) != this._running["generation"])
      return false
    finished := this._running
    this._running := 0
    row := this._rows.Get(finished["id"], 0)
    if (!IsObject(row) || !row.previewVisible || row.generation != finished["generation"])
      return false
    if (Type(dataUri) != "String" || 2 * StrLen(dataUri) > this._byteLimit || !RegExMatch(dataUri, "^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}\z"))
      return false
    this._cachedBytes += 2 * (StrLen(dataUri) - StrLen(row.image))
    row.image := dataUri
    row.imageGeneration := finished["generation"]
    this._trimImages(evicted)
    return true
  }

  ; Put a saved image (from the file of an earlier run) in a row that has no image yet.
  Seed(runtimeRecordId, dataUri) {
    row := this._rows.Get(runtimeRecordId, 0)
    if (!IsObject(row) || row.image != "" || Type(dataUri) != "String" || 2 * StrLen(dataUri) > this._byteLimit || !RegExMatch(dataUri, "^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}\z"))
      return false
    this._cachedBytes += 2 * StrLen(dataUri)
    row.image := dataUri
    row.imageGeneration := ++this._lastGeneration
    this._trimImages(0)
    return true
  }

  ; Width and height of the window when its row was last observed.
  GetSize(runtimeRecordId) {
    row := this._rows.Get(runtimeRecordId, 0)
    return IsObject(row) ? [row.width, row.height] : 0
  }

  GetImage(runtimeRecordId) {
    row := this._rows.Get(runtimeRecordId, 0)
    return IsObject(row) ? row.image : ""
  }

  GetImageEntry(runtimeRecordId) {
    row := this._rows.Get(runtimeRecordId, 0)
    return IsObject(row) && row.image != "" ? Map("generation", row.imageGeneration, "dataUri", row.image) : 0
  }

  Has(runtimeRecordId) => this._rows.Has(runtimeRecordId)

  HasImage(runtimeRecordId) => this._rows.Has(runtimeRecordId) && this._rows[runtimeRecordId].imageGeneration > 0

  NextClearGeneration() => ++this._lastGeneration

  ClearImage(runtimeRecordId) {
    if (!this.HasImage(runtimeRecordId))
      return false
    row := this._rows[runtimeRecordId]
    this._cachedBytes -= 2 * StrLen(row.image)
    row.image := ""
    row.imageGeneration := 0
    return true
  }

  Forget(runtimeRecordId) {
    if (!this._rows.Has(runtimeRecordId))
      return false
    this._cachedBytes -= 2 * StrLen(this._rows[runtimeRecordId].image)
    this._rows.Delete(runtimeRecordId)
    return true
  }

  Clear() {
    this._rows.Clear()
    this._cachedBytes := 0
    this._running := 0
  }

  _nextCandidate() {
    if (IsObject(this._running))
      return 0
    candidate := 0
    for runtimeRecordId, row in this._rows {
      if (!row.eligible || !row.previewVisible)
        continue
      due := row.requiredAt
      if (due < 0 && row.mode = "slow")
        due := row.slowAt
      if (due >= 0 && (!IsObject(candidate) || due < candidate.due))
        candidate := {id: runtimeRecordId, due: due}
    }
    return candidate
  }

  _trimImages(evicted) {
    while (this._cachedBytes > this._byteLimit) {
      oldest := 0
      oldestId := ""
      for runtimeRecordId, row in this._rows {
        if (row.image != "" && (!IsObject(oldest) || row.imageGeneration < oldest.imageGeneration)) {
          oldest := row
          oldestId := runtimeRecordId
        }
      }
      this.ClearImage(oldestId)
      if (evicted is Array)
        evicted.Push(oldestId)
    }
  }
}
