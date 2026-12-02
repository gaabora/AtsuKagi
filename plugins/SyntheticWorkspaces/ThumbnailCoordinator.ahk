#Include ThumbnailCache.ahk

class SyntheticWorkspaceThumbnailCoordinator {
  __New(runtime, worker, modeForRecord, onImage, clock:=0, schedule:=0, cancelTimer:=0) {
    this._runtime := runtime
    this._worker := worker
    this._modeForRecord := modeForRecord
    this._onImage := onImage
    this._clock := IsObject(clock) ? clock : (() => A_TickCount)
    this._schedule := IsObject(schedule) ? schedule : ((callback, delayMs) => SetTimer(callback, -delayMs))
    this._cancelTimer := IsObject(cancelTimer) ? cancelTimer : (callback => SetTimer(callback, 0))
    this._images := SyntheticWorkspaceThumbnailCache(this._clock)
    this._observed := Map()
    this._visible := Map()
    this._dirty := Map()
    this._replayPending := Map()
    this._flight := 0
    this._scheduledAt := -1
    this._started := false
    this._ticking := false
    this._tickCallback := this._tick.Bind(this)
    this._recordChangedCallback := this._onRecordChanged.Bind(this)
  }

  Available() {
    try return !!this._worker.Available()
    catch Any
      return false
  }

  Start() {
    if (this._started)
      return true
    if (!this.Available())
      return false
    this._started := true
    this._runtime.Cache.OnThumbnailRecordChanged := this._recordChangedCallback
    return true
  }

  Stop() {
    if (!this._started)
      return false
    this._started := false
    this._runtime.Cache.OnThumbnailRecordChanged := 0
    this._cancelScheduledTick()
    this._cancelFlight()
    for runtimeRecordId in this._observed {
      if (this._images.HasImage(runtimeRecordId))
        this._notifyImage(runtimeRecordId, this._images.NextClearGeneration(), "")
    }
    this._images.Clear()
    this._observed := Map()
    this._visible := Map()
    this._dirty := Map()
    this._replayPending := Map()
    return true
  }

  SetPreviewVisible(runtimeRecordIds) {
    if (!this._started)
      return false
    previous := this._visible
    this._visible := runtimeRecordIds.Clone()
    for runtimeRecordId in previous {
      if (!this._visible.Has(runtimeRecordId)) {
        this._dirty[runtimeRecordId] := true
        if (this._replayPending.Has(runtimeRecordId))
          this._replayPending.Delete(runtimeRecordId)
      }
    }
    for runtimeRecordId in this._visible {
      if (!previous.Has(runtimeRecordId)) {
        this._dirty[runtimeRecordId] := true
        if (this._images.HasImage(runtimeRecordId))
          this._replayPending[runtimeRecordId] := true
      }
    }
    if (this._dirty.Count)
      this._requestTick(1)
    return true
  }

  RefreshPolicies() {
    if (!this._started)
      return false
    for runtimeRecordId in this._observed
      this._dirty[runtimeRecordId] := true
    for runtimeRecordId in this._visible
      this._dirty[runtimeRecordId] := true
    if (this._dirty.Count)
      this._requestTick(1)
    return true
  }

  RefreshProtection() {
    if (!this._started)
      return
    for runtimeRecordId in this._observed {
      if (this._images.HasImage(runtimeRecordId))
        this._dirty[runtimeRecordId] := true
    }
    if (this._dirty.Count)
      this._requestTick(1)
  }

  GetImage(runtimeRecordId) {
    if (!this._started || !this._images.HasImage(runtimeRecordId))
      return 0
    record := this._runtime.Cache.GetByRuntimeId(runtimeRecordId)
    if (!this._isManagedRoot(record) || this._identity(record) !== this._observed.Get(runtimeRecordId, "") || this._mode(record) = "off")
      return 0
    if (!this._isCurrent(record) || this._isProtected(record)) {
      this._onRecordChanged(runtimeRecordId)
      return 0
    }
    return this._images.GetImageEntry(runtimeRecordId)
  }

  _onRecordChanged(runtimeRecordId) {
    if (!this._started || (!this._visible.Has(runtimeRecordId) && !this._observed.Has(runtimeRecordId)))
      return
    this._dirty[runtimeRecordId] := true
    this._requestTick(1)
  }

  _requestTick(delayMs) {
    delayMs := Max(1, delayMs)
    due := this._clock.Call() + delayMs
    if (!this._started || (this._scheduledAt >= 0 && this._scheduledAt <= due))
      return
    this._schedule.Call(this._tickCallback, delayMs)
    this._scheduledAt := due
  }

  _cancelScheduledTick() {
    this._scheduledAt := -1
    try this._cancelTimer.Call(this._tickCallback)
  }

  _tick() {
    this._scheduledAt := -1
    if (!this._started || this._ticking || !this._runtime.IsSwitchingEnabled())
      return
    if (!this._runtime.CanStartThumbnailWork()) {
      this._requestTick(50)
      return
    }
    this._ticking := true
    try {
      changed := this._dirty
      this._dirty := Map()
      for runtimeRecordId in changed
        this._observe(runtimeRecordId)
      this._replayVisibleImages()
      if (IsObject(this._flight) && this._flight.finished)
        this._finishFlight()
      if (!IsObject(this._flight) && !this._workerBusy() && this._started && this._runtime.CanStartThumbnailWork())
        this._startNext()
    } finally {
      this._ticking := false
      if (this._dirty.Count || (IsObject(this._flight) && this._flight.finished))
        this._requestTick(1)
      else if (this._replayPending.Count)
        this._requestTick(15)
      else if ((nextDelay := this._images.NextDelayMs()) >= 0)
        this._requestTick(this._workerBusy() ? Max(20, nextDelay) : nextDelay)
    }
  }

  _replayVisibleImages() {
    batch := []
    for runtimeRecordId in this._replayPending {
      batch.Push(runtimeRecordId)
      if (batch.Length = 2)
        break
    }
    for runtimeRecordId in batch {
      if (!this._started || !this._replayPending.Has(runtimeRecordId))
        continue
      this._replayPending.Delete(runtimeRecordId)
      image := this.GetImage(runtimeRecordId)
      if (image is Map)
        this._notifyImage(runtimeRecordId, image["generation"], image["dataUri"])
    }
  }

  _observe(runtimeRecordId) {
    record := this._runtime.Cache.GetByRuntimeId(runtimeRecordId)
    if (!this._isManagedRoot(record) || !this._isCurrent(record) || this._isProtected(record) || (mode := this._mode(record)) = "off") {
      this._forget(runtimeRecordId)
      return
    }
    identity := this._identity(record)
    if (this._observed.Has(runtimeRecordId) && this._observed[runtimeRecordId] !== identity)
      this._forget(runtimeRecordId)
    visible := this._visible.Has(runtimeRecordId)
    if (!visible && !this._images.Has(runtimeRecordId))
      return
    geometry := record.State.Observed.Get("geometry", Map())
    width := geometry.Get("width", 0)
    height := geometry.Get("height", 0)
    if (width < 1 || height < 1) {
      this._forget(runtimeRecordId)
      return
    }
    eligible := this._isEligible(record)
    this._images.Observe(runtimeRecordId, width, height, eligible, mode, visible)
    if (this._images.Has(runtimeRecordId))
      this._observed[runtimeRecordId] := identity
    if (IsObject(this._flight) && this._flight.job["id"] = runtimeRecordId) {
      job := this._flight.job
      if (!eligible || width != job["width"] || height != job["height"] || (!job["required"] && (mode != "slow" || !visible)))
        this._cancelFlight()
    }
  }

  _startNext() {
    job := this._images.TakeReady()
    if (!IsObject(job))
      return
    runtimeRecordId := job["id"]
    record := this._runtime.Cache.GetByRuntimeId(runtimeRecordId)
    if (!this._matchesJob(record, job)) {
      this._observe(runtimeRecordId)
      this._images.Complete(job)
      return
    }
    this._flight := {job: job, finished: false, dataUri: ""}
    accepted := false
    try accepted := this._worker.Start(record.Hwnd, record.Pid, this._workerFinished.Bind(this, job["generation"]))
    if (!accepted)
      this._workerFinished(job["generation"], "")
  }

  _workerFinished(generation, dataUri) {
    if (!this._started || !IsObject(this._flight) || this._flight.job["generation"] != generation || this._flight.finished)
      return
    this._flight.finished := true
    this._flight.dataUri := dataUri
    this._requestTick(1)
  }

  _finishFlight() {
    flight := this._flight
    job := flight.job
    runtimeRecordId := job["id"]
    record := this._runtime.Cache.GetByRuntimeId(runtimeRecordId)
    if (!this._matchesJob(record, job)) {
      this._observe(runtimeRecordId)
      this._flight := 0
      this._images.Complete(job)
      return
    }
    this._flight := 0
    evicted := []
    if (this._images.Complete(job, flight.dataUri, evicted)) {
      for evictedId in evicted
        this._notifyImage(evictedId, this._images.NextClearGeneration(), "")
      this._notifyImage(runtimeRecordId, job["generation"], flight.dataUri)
    } else if (this._images.ClearImage(runtimeRecordId))
      this._notifyImage(runtimeRecordId, this._images.NextClearGeneration(), "")
  }

  _matchesJob(record, job) {
    if (!this._isManagedRoot(record) || !this._isEligible(record) || this._identity(record) !== this._observed.Get(job["id"], "") || !this._isCurrent(record) || this._isProtected(record))
      return false
    mode := this._mode(record)
    if (mode = "off" || (!job["required"] && (mode != "slow" || !this._visible.Has(job["id"]))))
      return false
    geometry := record.State.Observed.Get("geometry", Map())
    return geometry.Get("width", 0) = job["width"] && geometry.Get("height", 0) = job["height"]
  }

  _forget(runtimeRecordId) {
    hadImage := this._images.HasImage(runtimeRecordId)
    this._images.Forget(runtimeRecordId)
    if (this._observed.Has(runtimeRecordId))
      this._observed.Delete(runtimeRecordId)
    if (IsObject(this._flight) && this._flight.job["id"] = runtimeRecordId)
      this._cancelFlight()
    if (hadImage)
      this._notifyImage(runtimeRecordId, this._images.NextClearGeneration(), "")
  }

  _cancelFlight() {
    if (!IsObject(this._flight))
      return
    flight := this._flight
    this._flight := 0
    if (!flight.finished)
      try this._worker.Cancel()
    this._images.Complete(flight.job)
  }

  _workerBusy() {
    if (HasMethod(this._worker, "Busy"))
      try return !!this._worker.Busy()
    return false
  }

  _notifyImage(runtimeRecordId, generation, dataUri) {
    try this._onImage.Call(runtimeRecordId, generation, dataUri)
  }

  _isManagedRoot(record) {
    return IsObject(record) && record.Classification = "managed" && record.Pid > 0 && !record.OwnerHwnd && (!record.RootOwnerHwnd || record.RootOwnerHwnd = record.Hwnd)
  }

  _isEligible(record) {
    state := record.State.Observed
    return record.Responsive && record.MetadataReadable && !record.SnapshotFailed && state.Get("visible", false) && !state.Get("minimized", false) && !state.Get("cloaked", false)
  }

  _isProtected(record) {
    if (record.CaptureProtected)
      return true
    if (HasProp(this._runtime, "WindowBackend") && HasMethod(this._runtime.WindowBackend, "IsCaptureProtected")) {
      try return !!this._runtime.WindowBackend.IsCaptureProtected(record.Hwnd)
    }
    return false
  }

  _isCurrent(record) {
    if (HasProp(this._runtime, "WindowBackend") && HasMethod(this._runtime.WindowBackend, "IsThumbnailTargetCurrent")) {
      try return !!this._runtime.WindowBackend.IsThumbnailTargetCurrent(record.Hwnd, record.Pid)
      catch Any
        return false
    }
    return true
  }

  _identity(record) => record.Hwnd ":" record.Pid ":" StrLower(record.ExecutablePath) "`n" record.AppUserModelId

  _mode(record) {
    try {
      mode := this._modeForRecord.Call(record)
      if (mode = "resize" || mode = "slow" || mode = "off")
        return mode
    }
    return "off"
  }
}
