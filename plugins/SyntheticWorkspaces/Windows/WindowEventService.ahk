class WindowsSyntheticWorkspaceWindowEventService {
  static EVENT_SYSTEM_FOREGROUND := 0x0003
  static EVENT_SYSTEM_MINIMIZESTART := 0x0016
  static EVENT_SYSTEM_MINIMIZEEND := 0x0017
  static EVENT_OBJECT_CREATE := 0x8000
  static EVENT_OBJECT_DESTROY := 0x8001
  static EVENT_OBJECT_SHOW := 0x8002
  static EVENT_OBJECT_HIDE := 0x8003
  static EVENT_OBJECT_REORDER := 0x8004
  static EVENT_OBJECT_STATECHANGE := 0x800A
  static EVENT_OBJECT_LOCATIONCHANGE := 0x800B
  static EVENT_OBJECT_NAMECHANGE := 0x800C
  static OBJID_WINDOW := 0
  static CHILDID_SELF := 0
  static WINEVENT_OUTOFCONTEXT := 0x0000
  static WINEVENT_SKIPOWNPROCESS := 0x0002
  static WS_CHILD := 0x40000000
  static MAX_PENDING_EVENTS := 2048

  __New(reconciliationIntervalMs:=1500) {
    if (!IsNumber(reconciliationIntervalMs) || reconciliationIntervalMs < 1)
      throw ValueError("Reconciliation interval must be a positive number", -1, reconciliationIntervalMs)
    this.ReconciliationIntervalMs := reconciliationIntervalMs
    this._eventCallback := 0
    this._reconciliationCallback := 0
    this._winEventHandler := 0
    this._winEventCallback := 0
    this._winEventHooks := []
    this._reconciliationTimer := this._onReconciliationTimer.Bind(this)
    this._requestedReconciliationTimer := this._onRequestedReconciliation.Bind(this)
    this._eventDrainTimer := this._onEventDrainTimer.Bind(this)
    this._pendingEvents := []
    this._coalescibleByHwnd := Map()
    this._eventDrainScheduled := false
    this._drainingEvents := false
    this._eventDeliveryError := ""
    this._reconciliationRequested := false
    this._timerStarted := false
    this._reconciliationPaused := false
    this._isRunning := false
    this.LastCallbackError := ""
    this.OnBatchCompleted := 0
    ; Called with (description, eventData) when the event handler throws. See DrainPending.
    this.OnHandlerError := 0
    this.HandlerErrorCount := 0
  }

  ; Describe an error with its place in the code, for the log.
  static DescribeError(caughtError) {
    description := caughtError.Message
    if (caughtError.HasProp("Extra") && caughtError.Extra != "")
      description .= " (" caughtError.Extra ")"
    if (caughtError.HasProp("File") && caughtError.File != "") {
      SplitPath(caughtError.File, &fileName)
      description .= " at " fileName ":" caughtError.Line
    }
    if (caughtError.HasProp("Stack") && caughtError.Stack != "")
      description .= " stack: " SubStr(RegExReplace(caughtError.Stack, "\s*\R\s*", " | "), 1, 900)
    return description
  }

  Start(eventCallback, reconciliationCallback) {
    if (this._isRunning)
      return false
    this._requireCallback(eventCallback, "window event")
    this._requireCallback(reconciliationCallback, "window reconciliation")
    this._eventCallback := eventCallback
    this._reconciliationCallback := reconciliationCallback
    this.LastCallbackError := ""
    this._isRunning := true
    try {
      this._winEventHandler := this._onWinEvent.Bind(this)
      this._winEventCallback := CallbackCreate(this._winEventHandler,, 7)
      this._registerHook(WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_FOREGROUND, WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_FOREGROUND)
      this._registerHook(WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_MINIMIZESTART, WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_MINIMIZEEND)
      this._registerHook(WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_REORDER)
      this._registerHook(WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_STATECHANGE, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_NAMECHANGE)
      SetTimer(this._reconciliationTimer, this.ReconciliationIntervalMs)
      this._timerStarted := true
      return true
    } catch Error as startError {
      this._cleanup()
      throw startError
    }
  }

  Stop() {
    hadResources := this._isRunning || this._timerStarted || this._winEventHooks.Length || this._winEventCallback
    if (!hadResources)
      return false
    this._cleanup()
    return true
  }

  IsRunning() {
    return this._isRunning
  }

  IsDeliveringEvent() {
    return this._drainingEvents
  }

  IsQueueSettled() => !this._drainingEvents && !this._pendingEvents.Length && this._eventDeliveryError = ""

  DrainPending(maxEvents:=64, maxDurationMs:=8) {
    if (this._eventDeliveryError != "")
      return this._eventDrainResult("failed")
    if (this._drainingEvents)
      return this._eventDrainResult("busy")
    this._drainingEvents := true
    startedAt := A_TickCount
    delivered := 0
    try {
      while (this._isRunning && this._pendingEvents.Length && delivered < maxEvents) {
        eventData := this._pendingEvents.RemoveAt(1)
        windowHwnd := eventData["hwnd"]
        eventType := eventData["type"]
        if (this._coalescibleByHwnd.Has(windowHwnd)) {
          byType := this._coalescibleByHwnd[windowHwnd]
          if (byType.Has(eventType) && byType[eventType] = eventData)
            byType.Delete(eventType)
          if (!byType.Count)
            this._coalescibleByHwnd.Delete(windowHwnd)
        }
        ; A handler error is a bug in the handling of one event, not a lost event. Skip the event, report it, and refresh the cache from the real windows. Before, it stopped switching and restored every window.
        try this._eventCallback.Call(eventData)
        catch Error as handlerError {
          this.HandlerErrorCount += 1
          this.LastCallbackError := WindowsSyntheticWorkspaceWindowEventService.DescribeError(handlerError)
          if (IsObject(this.OnHandlerError))
            try this.OnHandlerError.Call(this.LastCallbackError, eventData)
          try this.RequestReconciliation()
        }
        delivered += 1
        if (this._eventDeliveryError != "" || A_TickCount - startedAt >= maxDurationMs)
          break
      }
      if (delivered && this._eventDeliveryError = "" && IsObject(this.OnBatchCompleted)) {
        try this.OnBatchCompleted.Call()
        catch Error as batchError {
          this.HandlerErrorCount += 1
          this.LastCallbackError := WindowsSyntheticWorkspaceWindowEventService.DescribeError(batchError)
          if (IsObject(this.OnHandlerError))
            try this.OnHandlerError.Call(this.LastCallbackError, 0)
          try this.RequestReconciliation()
        }
      }
    } finally {
      this._drainingEvents := false
      this._scheduleEventDrain()
    }
    return this._eventDrainResult(this._eventDeliveryError != "" ? "failed" : this._pendingEvents.Length ? "busy" : "settled")
  }

  _eventDrainResult(status) {
    return Map("status", status, "pending", this._pendingEvents.Length, "reason", this._eventDeliveryError)
  }

  _queueWindowEvent(eventData) {
    if (this._eventDeliveryError != "")
      return
    windowHwnd := eventData["hwnd"]
    eventType := eventData["type"]
    coalescible := eventType = "geometry" || eventType = "state" || eventType = "stack" || eventType = "title"
    if (eventType = "create" || eventType = "destroy") {
      if (this._coalescibleByHwnd.Has(windowHwnd))
        this._coalescibleByHwnd.Delete(windowHwnd)
    } else if (coalescible && this._coalescibleByHwnd.Has(windowHwnd) && this._coalescibleByHwnd[windowHwnd].Has(eventType)) {
      queued := this._coalescibleByHwnd[windowHwnd][eventType]
      queued["nativeEvent"] := eventData["nativeEvent"]
      queued["eventTime"] := eventData["eventTime"]
      return
    }
    if (this._pendingEvents.Length >= WindowsSyntheticWorkspaceWindowEventService.MAX_PENDING_EVENTS) {
      this._eventDeliveryError := "Native window event queue overflow"
      this.LastCallbackError := this._eventDeliveryError
      return
    }
    this._pendingEvents.Push(eventData)
    if (coalescible) {
      if (!this._coalescibleByHwnd.Has(windowHwnd))
        this._coalescibleByHwnd[windowHwnd] := Map()
      this._coalescibleByHwnd[windowHwnd][eventType] := eventData
    }
    this._scheduleEventDrain()
  }

  _scheduleEventDrain() {
    if (!this._isRunning || this._drainingEvents || this._eventDrainScheduled || !this._pendingEvents.Length || this._eventDeliveryError != "")
      return
    this._eventDrainScheduled := true
    SetTimer(this._eventDrainTimer, -1)
  }

  _onEventDrainTimer() {
    this._eventDrainScheduled := false
    this.DrainPending()
  }

  SetReconciliationPaused(paused) {
    this._reconciliationPaused := !!paused
  }

  RequestReconciliation() {
    if (!this._isRunning || this._reconciliationRequested)
      return false
    this._reconciliationRequested := true
    SetTimer(this._requestedReconciliationTimer, -50)
    return true
  }

  __Delete() {
    try this.Stop()
  }

  _registerHook(eventMinimum, eventMaximum) {
    hookHandle := DllCall("SetWinEventHook",
      "UInt", eventMinimum,
      "UInt", eventMaximum,
      "Ptr", 0,
      "Ptr", this._winEventCallback,
      "UInt", 0,
      "UInt", 0,
      "UInt", WindowsSyntheticWorkspaceWindowEventService.WINEVENT_OUTOFCONTEXT | WindowsSyntheticWorkspaceWindowEventService.WINEVENT_SKIPOWNPROCESS,
      "Ptr"
    )
    if (!hookHandle)
      throw OSError(A_LastError, "SetWinEventHook")
    this._winEventHooks.Push(hookHandle)
  }

  _cleanup() {
    this._isRunning := false
    try SetTimer(this._eventDrainTimer, 0)
    this._eventDrainScheduled := false
    this._pendingEvents := []
    this._coalescibleByHwnd := Map()
    this._eventDeliveryError := ""
    try SetTimer(this._requestedReconciliationTimer, 0)
    this._reconciliationRequested := false
    if (this._timerStarted) {
      try SetTimer(this._reconciliationTimer, 0)
      this._timerStarted := false
    }
    for hookHandle in this._winEventHooks {
      try DllCall("UnhookWinEvent", "Ptr", hookHandle)
    }
    this._winEventHooks := []
    if (this._winEventCallback) {
      try CallbackFree(this._winEventCallback)
      this._winEventCallback := 0
    }
    this._winEventHandler := 0
    this._eventCallback := 0
    this._reconciliationCallback := 0
    this._reconciliationPaused := false
    this.OnBatchCompleted := 0
  }

  _onWinEvent(hookHandle, nativeEvent, windowHwnd, objectId, childId, eventThreadId, eventTime) {
    if (!this._isRunning || !windowHwnd)
      return
    isChildObjectEvent := nativeEvent >= WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE && (objectId != WindowsSyntheticWorkspaceWindowEventService.OBJID_WINDOW || childId != WindowsSyntheticWorkspaceWindowEventService.CHILDID_SELF)
    if (isChildObjectEvent)
      return
    if (this._isChildWindow(windowHwnd))
      return
    eventType := this._getEventType(nativeEvent)
    if (eventType = "")
      return
    eventData := Map("type", eventType, "hwnd", windowHwnd, "nativeEvent", nativeEvent, "eventTime", eventTime)
    this._queueWindowEvent(eventData)
  }

  _onReconciliationTimer() {
    if (!this._isRunning || this._reconciliationPaused || this._drainingEvents)
      return
    try this._reconciliationCallback.Call()
    catch Error as callbackError
      this.LastCallbackError := callbackError.Message
  }

  _onRequestedReconciliation() {
    this._reconciliationRequested := false
    this._onReconciliationTimer()
  }

  _getEventType(nativeEvent) {
    switch nativeEvent {
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_FOREGROUND:
        return "activate"
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE:
        return "create"
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW:
        return "show"
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_DESTROY:
        return "destroy"
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_NAMECHANGE:
        return "title"
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE:
        return "geometry"
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_REORDER:
        return "stack"
      case WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_MINIMIZESTART, WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_MINIMIZEEND, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_HIDE, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_STATECHANGE:
        return "state"
    }
    return ""
  }

  _isChildWindow(windowHwnd) {
    styleCall := A_PtrSize = 8 ? "GetWindowLongPtrW" : "GetWindowLongW"
    return !!(DllCall(styleCall, "Ptr", windowHwnd, "Int", -16, "Ptr") & WindowsSyntheticWorkspaceWindowEventService.WS_CHILD)
  }

  _requireCallback(callback, callbackName) {
    if (!IsObject(callback) || !HasMethod(callback, "Call"))
      throw TypeError("Synthetic workspace " callbackName " callback must be callable")
  }
}
