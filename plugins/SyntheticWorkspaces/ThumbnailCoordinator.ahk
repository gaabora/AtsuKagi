#Include ThumbnailCache.ahk
#Include ..\..\lib\AtomicFile.ahk

class SyntheticWorkspaceThumbnailCoordinator {
  static ObserveBatchSize := 8
  ; Background capture: one window per interval. A window of the active workspace gets a new image after the refresh time. A hidden window gets one only when it has none, because its content on a monitor is the better picture.
  static BackgroundIntervalMs := 3000
  static BackgroundRefreshMs := 45000
  ; The image file is written at most this often while Haribol runs, and at stop.
  static StoreWriteMs := 900000
  static StoreHeader := "HaribolThumbnails1"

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
    ; Windows that a switch is about to hide. Each gets one capture, then leaves this map.
    this._prehide := Map()
    this._flight := 0
    this._scheduledAt := -1
    ; Time when the preview set became non-empty, for the first-image trace. -1 when nothing is visible or the first image was already traced.
    this._visibleSince := -1
    this._started := false
    this._ticking := false
    this._tickCallback := this._tick.Bind(this)
    this._recordChangedCallback := this._onRecordChanged.Bind(this)
    ; Path of the file that keeps the images between runs of Haribol. "" turns the file off.
    this.StorePath := ""
    ; True: capture windows of the active workspace in the background, so a window has an image before a switch hides it.
    this.BackgroundCapture := false
    this._backgroundCallback := this._captureActiveInBackground.Bind(this)
    ; Images read from the file, by window key, until a window takes its image.
    this._stored := Map()
    ; Time of the last good image of each window.
    this._capturedAt := Map()
    ; Time of the last background try of each window, so a window that gives no image does not block the others.
    this._backgroundTriedAt := Map()
    this._storeDirty := false
    this._lastStoreWrite := 0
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
    this._readStore()
    this._lastStoreWrite := this._clock.Call()
    if (this.BackgroundCapture)
      SetTimer(this._backgroundCallback, SyntheticWorkspaceThumbnailCoordinator.BackgroundIntervalMs)
    return true
  }

  Stop() {
    if (!this._started)
      return false
    this._started := false
    SetTimer(this._backgroundCallback, 0)
    try this._writeStore()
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
    this._prehide := Map()
    this._dirty := Map()
    this._replayPending := Map()
    this._stored := Map()
    this._capturedAt := Map()
    this._backgroundTriedAt := Map()
    return true
  }

  ; Capture windows that a switch is about to hide, best effort. The first request starts now, so the helper can read the window while the switch runs. A window that is minimized or protected by then keeps its last image.
  CaptureBeforeHide(runtimeRecordIds) {
    if (!this._started)
      return false
    for runtimeRecordId in runtimeRecordIds {
      if (this._prehide.Has(runtimeRecordId))
        continue
      this._prehide[runtimeRecordId] := true
      this._dirty[runtimeRecordId] := true
    }
    if (!this._dirty.Count)
      return false
    if (!IsObject(this._flight) && !this._workerBusy() && !this._ticking) {
      this._ticking := true
      try {
        for runtimeRecordId in runtimeRecordIds {
          if (A_Index > SyntheticWorkspaceThumbnailCoordinator.ObserveBatchSize)
            break
          if (this._dirty.Has(runtimeRecordId)) {
            this._dirty.Delete(runtimeRecordId)
            this._observe(runtimeRecordId)
          }
        }
        this._startNext()
      } finally this._ticking := false
    }
    this._requestTick(1)
    return true
  }

  SetPreviewVisible(runtimeRecordIds) {
    if (!this._started)
      return false
    previous := this._visible
    this._visible := runtimeRecordIds.Clone()
    if (!previous.Count && this._visible.Count)
      this._visibleSince := this._clock.Call()
    else if (!this._visible.Count)
      this._visibleSince := -1
    for runtimeRecordId in previous {
      if (!this._visible.Has(runtimeRecordId) && !this._prehide.Has(runtimeRecordId)) {
        this._images.Hide(runtimeRecordId)
        if (this._replayPending.Has(runtimeRecordId))
          this._replayPending.Delete(runtimeRecordId)
      }
    }
    if (IsObject(this._flight) && !this._wants(this._flight.job["id"]))
      this._cancelFlight()
    for runtimeRecordId in this._visible {
      if (!previous.Has(runtimeRecordId)) {
        this._dirty[runtimeRecordId] := true
        if (this._images.HasImage(runtimeRecordId))
          this._replayPending[runtimeRecordId] := true
      }
    }
    if (this._dirty.Count)
      this._requestTick(1)
    else if (!this._visible.Count && this._scheduledAt >= 0)
      this._cancelScheduledTick()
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
      this._queueObservation(runtimeRecordId)
      return 0
    }
    return this._images.GetImageEntry(runtimeRecordId)
  }

  _onRecordChanged(runtimeRecordId) {
    if (!this._started || (!this._visible.Has(runtimeRecordId) && !this._observed.Has(runtimeRecordId)))
      return
    if (!this._visible.Has(runtimeRecordId)) {
      record := this._runtime.Cache.GetByRuntimeId(runtimeRecordId)
      if (this._isManagedRoot(record) && !record.CaptureProtected && this._identity(record) == this._observed[runtimeRecordId])
        return
    }
    this._queueObservation(runtimeRecordId)
  }

  _queueObservation(runtimeRecordId) {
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
    ; Capture does not depend on workspace switching. A stopped engine still shows images in the overview.
    if (!this._started || this._ticking)
      return
    if (!this._canCapture()) {
      this._requestTick(50)
      return
    }
    this._ticking := true
    try {
      changed := this._dirty
      this._dirty := Map()
      for runtimeRecordId in changed {
        if (A_Index <= SyntheticWorkspaceThumbnailCoordinator.ObserveBatchSize)
          this._observe(runtimeRecordId)
        else
          this._dirty[runtimeRecordId] := true
      }
      this._replayVisibleImages()
      if (IsObject(this._flight) && this._flight.finished)
        this._finishFlight()
      if (!IsObject(this._flight) && !this._workerBusy() && this._started && this._canCapture())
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
    if (!this._wants(runtimeRecordId))
      return
    geometry := record.State.Observed.Get("geometry", Map())
    width := geometry.Get("width", 0)
    height := geometry.Get("height", 0)
    if (width < 1 || height < 1) {
      this._forget(runtimeRecordId)
      return
    }
    eligible := this._isEligible(record)
    this._images.Observe(runtimeRecordId, width, height, eligible, mode, true)
    this._seedStoredImage(runtimeRecordId, record, width, height)
    if (this._prehide.Has(runtimeRecordId)) {
      if (!eligible || !this._images.Has(runtimeRecordId)) {
        this._endPrehide(runtimeRecordId)
        return
      }
      this._images.Require(runtimeRecordId)
    }
    if (this._images.Has(runtimeRecordId))
      this._observed[runtimeRecordId] := identity
    if (IsObject(this._flight) && this._flight.job["id"] = runtimeRecordId) {
      job := this._flight.job
      if (!eligible || width != job["width"] || height != job["height"] || (!job["required"] && mode != "slow"))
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
    ; Many programs stop drawing outside the monitors. Keep the image from the time the window was on a monitor.
    if (this._images.HasImage(runtimeRecordId) && this._isOffMonitors(record)) {
      this._images.Complete(job)
      if (this._prehide.Has(runtimeRecordId))
        this._endPrehide(runtimeRecordId)
      this._requestTick(1)
      return
    }
    flight := {job: job, finished: false, dataUri: "", startedAt: this._clock.Call()}
    this._flight := flight
    accepted := false
    if (this._wants(runtimeRecordId) && this._flight = flight)
      try accepted := this._worker.Start(record.Hwnd, record.Pid, this._workerFinished.Bind(this, job["generation"]))
    if (this._flight != flight) {
      if (accepted)
        try this._worker.Cancel()
      return
    }
    if (!accepted) {
      this._traceCapture(runtimeRecordId, "start-refused", flight.startedAt)
      this._workerFinished(job["generation"], "")
    }
  }

  _workerFinished(generation, dataUri) {
    if (!this._started || !IsObject(this._flight) || this._flight.job["generation"] != generation || this._flight.finished || !this._wants(this._flight.job["id"]))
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
    matched := this._matchesJob(record, job)
    if (this._flight != flight)
      return
    if (!matched) {
      this._traceCapture(runtimeRecordId, "stale", flight.startedAt)
      if (this._prehide.Has(runtimeRecordId))
        this._endPrehide(runtimeRecordId)
      this._observe(runtimeRecordId)
      this._flight := 0
      this._images.Complete(job)
      return
    }
    this._flight := 0
    this._traceCapture(runtimeRecordId, flight.dataUri != "" ? "image" : "empty", flight.startedAt)
    evicted := []
    completed := this._images.Complete(job, flight.dataUri, evicted)
    if (this._prehide.Has(runtimeRecordId))
      this._endPrehide(runtimeRecordId)
    if (completed) {
      this._capturedAt[runtimeRecordId] := this._clock.Call()
      this._storeDirty := true
      for evictedId in evicted
        this._notifyImage(evictedId, this._images.NextClearGeneration(), "")
      if (this._visible.Has(runtimeRecordId))
        this._notifyImage(runtimeRecordId, job["generation"], flight.dataUri)
    } else if ((flight.dataUri != "" || !this._isOffMonitors(record)) && this._visible.Has(runtimeRecordId) && this._images.ClearImage(runtimeRecordId))
      this._notifyImage(runtimeRecordId, this._images.NextClearGeneration(), "")
    ; The capture of a window outside the monitors can be empty. It keeps the image that it has.
  }

  ; One background capture, when nothing else uses the helper and the overview is closed: the window of the active workspace with the oldest image, then a hidden window without an image.
  _captureActiveInBackground() {
    if (!this._started || !this.BackgroundCapture)
      return
    now := this._clock.Call()
    if (this._storeDirty && now - this._lastStoreWrite >= SyntheticWorkspaceThumbnailCoordinator.StoreWriteMs)
      try this._writeStore()
    if (IsObject(this._flight) || this._workerBusy() || this._visible.Count || this._prehide.Count || !this._canCapture())
      return
    activeWorkspaceId := this._runtime.Model.GetActiveWorkspaceId()
    bestId := ""
    bestAge := -1
    for record in this._runtime.Cache.GetAll() {
      if (!this._isManagedRoot(record) || !this._isEligible(record))
        continue
      isHidden := this._isOffMonitors(record)
      if (isHidden ? this._images.HasImage(record.RuntimeRecordId) : record.WorkspaceId != activeWorkspaceId)
        continue
      lastAt := Max(this._capturedAt.Get(record.RuntimeRecordId, -1), this._backgroundTriedAt.Get(record.RuntimeRecordId, -1))
      age := lastAt >= 0 ? now - lastAt : 0x7FFFFFFF - isHidden
      if (age >= SyntheticWorkspaceThumbnailCoordinator.BackgroundRefreshMs && age > bestAge && this._mode(record) != "off") {
        bestId := record.RuntimeRecordId
        bestAge := age
      }
    }
    if (bestId != "") {
      this._backgroundTriedAt[bestId] := now
      this.CaptureBeforeHide([bestId])
    }
  }

  _isOffMonitors(record) {
    if (!HasMethod(this._runtime, "_isOutsideMonitors"))
      return false
    try return !!this._runtime._isOutsideMonitors(record.State.Observed.Get("geometry", Map()))
    catch Any
      return false
  }

  _storeKey(record) => record.Hwnd ":" record.Pid ":" StrLower(record.ExecutablePath)

  ; A window that Haribol saw in an earlier run (same HWND, PID and program) gets its saved image until a new capture replaces it.
  _seedStoredImage(runtimeRecordId, record, width, height) {
    if (!this._stored.Count || this._images.HasImage(runtimeRecordId) || !this._images.Has(runtimeRecordId))
      return
    key := this._storeKey(record)
    if (!this._stored.Has(key))
      return
    entry := this._stored[key]
    this._stored.Delete(key)
    if (entry["width"] != width || entry["height"] != height || !this._images.Seed(runtimeRecordId, entry["dataUri"]))
      return
    this._capturedAt[runtimeRecordId] := this._clock.Call() - SyntheticWorkspaceThumbnailCoordinator.BackgroundRefreshMs
    if (this._visible.Has(runtimeRecordId))
      this._replayPending[runtimeRecordId] := true
  }

  _readStore() {
    this._stored := Map()
    if (this.StorePath = "" || !FileExist(this.StorePath))
      return
    try text := FileRead(this.StorePath, "UTF-8")
    catch Any
      return
    lines := StrSplit(text, "`n", "`r")
    if (!lines.Length || lines[1] != SyntheticWorkspaceThumbnailCoordinator.StoreHeader)
      return
    for line in lines {
      fields := StrSplit(line, "`t")
      if (A_Index = 1 || fields.Length != 4 || !IsInteger(fields[2]) || !IsInteger(fields[3]))
        continue
      if (RegExMatch(fields[1], "^(\d+):\d+:", &keyMatch) && DllCall("IsWindow", "Ptr", Integer(keyMatch[1])))
        this._stored[fields[1]] := Map("width", Integer(fields[2]), "height", Integer(fields[3]), "dataUri", fields[4])
    }
  }

  ; One file for all images. It is written only when an image changed, at most every StoreWriteMs and at stop, to keep SSD writes low.
  _writeStore() {
    if (this.StorePath = "" || !this._storeDirty)
      return false
    text := SyntheticWorkspaceThumbnailCoordinator.StoreHeader "`n"
    for runtimeRecordId in this._observed {
      record := this._runtime.Cache.GetByRuntimeId(runtimeRecordId)
      image := this._images.GetImageEntry(runtimeRecordId)
      size := this._images.GetSize(runtimeRecordId)
      if (IsObject(record) && image is Map && IsObject(size))
        text .= this._storeKey(record) "`t" size[1] "`t" size[2] "`t" image["dataUri"] "`n"
    }
    ; Saved images of windows that this run did not observe yet stay in the file while the window exists.
    for key, entry in this._stored {
      if (RegExMatch(key, "^(\d+):", &keyMatch) && DllCall("IsWindow", "Ptr", Integer(keyMatch[1])))
        text .= key "`t" entry["width"] "`t" entry["height"] "`t" entry["dataUri"] "`n"
    }
    AtomicFile.WriteText(this.StorePath, text, "UTF-8-RAW")
    this._storeDirty := false
    this._lastStoreWrite := this._clock.Call()
    return true
  }

  _matchesJob(record, job) {
    if (!this._wants(job["id"]) || !this._isManagedRoot(record) || !this._isEligible(record) || this._identity(record) !== this._observed.Get(job["id"], "") || !this._isCurrent(record) || this._isProtected(record))
      return false
    mode := this._mode(record)
    if (mode = "off" || (!job["required"] && mode != "slow"))
      return false
    geometry := record.State.Observed.Get("geometry", Map())
    return geometry.Get("width", 0) = job["width"] && geometry.Get("height", 0) = job["height"]
  }

  _wants(runtimeRecordId) => this._visible.Has(runtimeRecordId) || this._prehide.Has(runtimeRecordId)

  ; A pre-hide capture is done. A card that is not on screen goes back to hidden and keeps its image.
  _endPrehide(runtimeRecordId) {
    this._prehide.Delete(runtimeRecordId)
    if (!this._visible.Has(runtimeRecordId))
      this._images.Hide(runtimeRecordId)
  }

  _forget(runtimeRecordId) {
    if (this._prehide.Has(runtimeRecordId))
      this._prehide.Delete(runtimeRecordId)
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
    if (!flight.finished) {
      try this._worker.Cancel()
      this._traceCapture(flight.job["id"], "cancelled", flight.startedAt)
    }
    this._images.Complete(flight.job)
  }

  _canCapture() {
    if (HasMethod(this._runtime, "CanCaptureThumbnails"))
      return !!this._runtime.CanCaptureThumbnails()
    return !!this._runtime.CanStartThumbnailWork()
  }

  ; Write one capture result to the diagnostic journal. Contains only the runtime ID, result and times, never image data.
  _traceCapture(runtimeRecordId, result, startedAt) {
    now := this._clock.Call()
    details := Map("runtimeRecordId", runtimeRecordId, "result", result, "durationMs", now - startedAt, "visibleCount", this._visible.Count)
    this._trace("thumbnail.capture", details, result = "image" || result = "cancelled" ? "debug" : "warning")
    if (result = "image" && this._visibleSince >= 0) {
      this._trace("thumbnail.first-image", Map("runtimeRecordId", runtimeRecordId, "sinceVisibleMs", now - this._visibleSince, "visibleCount", this._visible.Count), "debug")
      this._visibleSince := -1
    }
  }

  _trace(stage, details, level) {
    if (!HasProp(this._runtime, "Diagnostics") || !IsObject(this._runtime.Diagnostics))
      return
    try this._runtime.Diagnostics.Write(stage, details, -1, level)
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
