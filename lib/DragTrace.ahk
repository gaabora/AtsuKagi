; A text log of one window drag with the time of each part. WinDrag uses it only when its DebugLog setting is on.
; The lines stay in memory and go to the file about once per second and at the end, so the log does not slow each step.
class DragTrace {
  static SLOW_MS := 30
  static FLUSH_MS := 1000
  static MAX_FILE_BYTES := 20 * 1024 * 1024

  __New(path, title) {
    this._path := path
    this._lines := ""
    this._startedAt := DragTrace.Now()
    this._flushedAt := this._startedAt
    this._markedAt := this._startedAt
    this._polledAt := 0
    this._phases := Map()
    this._totals := Map()
    this._steps := 0
    this._slowSteps := 0
    this._worstStep := 0
    this._inStep := false
    this._stepText := ""
    this.Add("START " title)
    this.Flush()
  }

  static Now() {
    static frequency := DllCall("QueryPerformanceFrequency", "Int64*", &ticks := 0) ? ticks : 1
    DllCall("QueryPerformanceCounter", "Int64*", &counter := 0)
    return counter * 1000 / frequency
  }

  Add(text) {
    this._lines .= Format("{}.{:03} +{:.0f} {}`n", FormatTime(A_NowUTC, "HH:mm:ss"), A_MSec, DragTrace.Now() - this._startedAt, text)
  }

  ; The time since the last mark belongs to this part.
  Mark(phase) {
    markedAt := DragTrace.Now()
    elapsed := markedAt - this._markedAt
    this._phases[phase] := this._phases.Get(phase, 0) + elapsed
    this._markedAt := markedAt
  }

  ; One read of the pointer. A long time between two reads means that something stopped the drag thread.
  Poll(heartbeat) {
    polledAt := DragTrace.Now()
    if (this._polledAt && polledAt - this._polledAt > DragTrace.SLOW_MS)
      this.Add(Format("STALL {:.0f} ms between two pointer reads", polledAt - this._polledAt))
    this._polledAt := polledAt
    if (polledAt - this._flushedAt >= DragTrace.FLUSH_MS) {
      this.Add("ALIVE " heartbeat.Call())
      this.Flush()
      this._polledAt := DragTrace.Now()
    }
  }

  BeginStep() {
    this._phases := Map()
    this._stepText := ""
    this._inStep := true
    this._stepAt := this._markedAt := DragTrace.Now()
  }

  Note(text) {
    this._stepText .= " " text
  }

  EndStep() {
    if (!this._inStep)
      return
    this._inStep := false
    this.Mark("other")
    elapsed := this._markedAt - this._stepAt
    this._steps += 1
    this._worstStep := Max(this._worstStep, elapsed)
    parts := ""
    for phase, phaseMs in this._phases {
      total := this._totals.Has(phase) ? this._totals[phase] : this._totals[phase] := {sum: 0, worst: 0}
      total.sum += phaseMs
      total.worst := Max(total.worst, phaseMs)
      parts .= Format(" {}={:.1f}", phase, phaseMs)
    }
    isSlow := elapsed > DragTrace.SLOW_MS
    this._slowSteps += isSlow
    this.Add(Format("{} {:.1f} ms{}{}", isSlow ? "SLOW" : "step", elapsed, parts, this._stepText))
    this._polledAt := DragTrace.Now()0
  }

  Finish(text) {
    this.EndStep()
    parts := ""
    for phase, total in this._totals
      parts .= Format(" {}={:.1f}/{:.1f}", phase, total.sum / Max(1, this._steps), total.worst)
    this.Add(Format("END {} steps={} slow={} worst={:.1f} ms, mean/worst ms:{}", text, this._steps, this._slowSteps, this._worstStep, parts))
    this.Flush()
  }

  Flush() {
    this._flushedAt := DragTrace.Now()
    DragTrace.Write(this._path, this._lines)
    this._lines := ""
  }

  ; A log that cannot be written must not stop the drag.
  static Write(path, text) {
    if (text = "")
      return
    try {
      if (FileExist(path) && FileGetSize(path) > this.MAX_FILE_BYTES)
        return
      SplitPath(path, , &directory)
      DirCreate(directory)
      FileAppend(text, path, "UTF-8-RAW")
    }
  }
}
