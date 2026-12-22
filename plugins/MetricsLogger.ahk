#Include MetricsLogger\WindowsMetricsSource.ahk
#Include MetricsLogger\WindowsMetricsCommand.ahk
#Include MetricsLogger\WindowsMetricsHistory.ahk
#Include MetricsLogger\MetricsSmartData.ahk
#Include MetricsLogger\WindowsDriveVolumes.ahk

class MetricsLogger extends AKPlugin {
  __DescribePlugin() {
    return Map(
      "plugin", Map("id", "MetricsLogger", "title", "Metrics Logger", "description", "Keep local history of system, app, and drive metrics", "category", "System Events"),
      "page", Map("description", "Record Windows metrics and optional SMART data", "icon", "icons10-clock"),
      "config", [
        Map("key", "CollectMetrics", "label", "Collect metrics", "description", "Record Windows metrics every minute while Haribol runs", "type", "boolean", "control", "switch", "default", false, "section", "Collection"),
        Map("key", "SmartctlPath", "label", "Path to smartctl.exe", "description", "Full path to smartctl.exe. Leave empty to skip SMART collection.", "type", "string", "control", "text", "default", "", "section", "Collection")
      ],
      "actions", [Map("action", "ShowMetricsReport", "label", "Show metrics report", "description", "Show local metrics by hour, day, or month", "params", [], "trayLabel", "Metrics Report")]
    )
  }

  _processPluginConfig() => this.__ApplyDefaultConfig()

  _init() {
    SplitPath(this.App.GetConfigFilePath(), , &directory)
    this._historyPath := (directory = "" ? A_ScriptDir : directory) "\metrics-history.sqlite3"
    this._history := 0
    this._source := WindowsMetricsSource()
    this._sampleWindowsFn := this._sampleWindows.Bind(this)
    this._startSmartFn := this._startSmart.Bind(this)
    this._pollSmartFn := this._pollSmart.Bind(this)
    this._generation := 0
    this._samplingWindows := false
    this._smartCommand := 0
    this._report := 0
    this._smartStatus := "Waiting for SMART collection."
    this._resetSamples()
    OnExit(this._shutdown.Bind(this))
  }

  OnPluginsReady() => this._setCollection()

  OnConfigChanged(key, value) {
    if (key = "CollectMetrics" || key = "SmartctlPath")
      this._setCollection()
  }

  ; Read-only history for the settings page (ui/src/metrics). The request is JSON {kind, startHour, endHour, name}.
  ; Keep these queries equal to METRICS_SQL in ui/src/metrics/history.ts; the browser preview runs that copy.
  static HISTORY_SQL := Map(
    "system", "SELECT hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'System' AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000",
    "apps", "SELECT name, metric, sum(samples), sum(total), max(peak), count(*) FROM metrics_hourly WHERE source = 'App' AND hour >= ?1 AND hour < ?2 GROUP BY name, metric LIMIT 20000",
    "app", "SELECT hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'App' AND name = ?3 AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000",
    "drives", "SELECT name, hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'Drive' AND metric IN ('Temperature', 'Host writes') AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000",
    "driveState", "SELECT name, metric, latest, hour FROM (SELECT name, metric, latest, hour, row_number() OVER (PARTITION BY name, metric ORDER BY hour DESC) AS recent FROM metrics_hourly WHERE source = 'Drive' AND hour < ?2) WHERE recent = 1 LIMIT 20000"
  )
  static HISTORY_MAX_HOURS := 32 * 24
  static HISTORY_MAX_ROWS := 20000

  GetHistoryJson(requestText) {
    try request := jsongo.Parse(requestText)
    catch
      return MetricsLogger._historyReply("The request is not valid JSON.")
    if !(request is Map)
      return MetricsLogger._historyReply("The request is not valid JSON.")
    kind := "" request.Get("kind", "")
    startHour := request.Get("startHour", "")
    endHour := request.Get("endHour", "")
    name := "" request.Get("name", "")
    if !MetricsLogger.HISTORY_SQL.Has(kind)
      return MetricsLogger._historyReply("Unknown metrics request.")
    if (!IsInteger(startHour) || !IsInteger(endHour) || startHour < 0 || endHour <= startHour)
      return MetricsLogger._historyReply("The period is not valid.")
    if (endHour - startHour > MetricsLogger.HISTORY_MAX_HOURS)
      return MetricsLogger._historyReply("The period is longer than 32 days.")
    if (kind = "app" && Trim(name) = "")
      return MetricsLogger._historyReply("No app is chosen.")
    if !FileExist(this._historyPath)
      return jsongo.Stringify(Map("ok", true, "rows", []))
    values := [Integer(startHour), Integer(endHour)]
    if (kind = "app")
      values.Push(name)
    try rows := WindowsMetricsHistory.ReadRows(this._historyPath, MetricsLogger.HISTORY_SQL[kind], values, MetricsLogger.HISTORY_MAX_ROWS)
    catch Error as failure
      return MetricsLogger._historyReply(failure.Message)
    return jsongo.Stringify(Map("ok", true, "rows", rows))
  }

  ; Disks and volumes now, for the drive cards (WindowsDriveVolumes). The read takes a few milliseconds; a reply is kept 30 seconds, so a
  ; page that asks again does not read the devices again. It works when collection is off too: it reads no history and writes nothing.
  static DRIVE_CACHE_MS := 30000
  _driveReply := 0
  GetDriveVolumesJson() {
    if (IsObject(this._driveReply) && A_TickCount - this._driveReply.at < MetricsLogger.DRIVE_CACHE_MS)
      return this._driveReply.text
    try text := jsongo.Stringify(WindowsDriveVolumes.ReplyMap(WindowsDriveVolumes.Read(), FormatTime(A_NowUTC, "yyyy-MM-ddTHH:mm:ssZ")))
    catch Error as failure
      return MetricsLogger._historyReply("The disks could not be read: " failure.Message)
    this._driveReply := {at: A_TickCount, text: text}
    return text
  }
  static _historyReply(error) => jsongo.Stringify(Map("ok", false, "error", error))

  ShowMetricsReport() {
    if !this._report {
      report := Gui(, "Metrics Report")
      this._report := report
      this._period := report.AddDropDownList("w90 Choose2", ["Hour", "Day", "Month"])
      this._period.OnEvent("Change", this._showCurrentPeriod.Bind(this))
      this._filter := report.AddDropDownList("x+m w90 Choose1", ["All", "System", "App", "Drive"])
      this._filter.OnEvent("Change", this._refreshReport.Bind(this))
      report.AddButton("x+m", "Previous").OnEvent("Click", this._movePeriod.Bind(this, -1))
      report.AddButton("x+m", "Next").OnEvent("Click", this._movePeriod.Bind(this, 1))
      report.AddButton("x+m", "Refresh").OnEvent("Click", this._refreshReport.Bind(this))
      this._periodLabel := report.AddText("x+m yp+5 w470")
      this._reportStatus := report.AddText("xm w930 r2")
      this._rows := report.AddListView("xm w930 r24", ["Source", "Name or path", "Metric", "Unit", "Average", "Peak", "Total", "Last", "Samples"])
      for idx, width in [60, 305, 150, 38, 70, 70, 70, 70, 60] {
        this._rows.ModifyCol(idx, width)
        if (idx >= 5)
          this._rows.ModifyCol(idx, "Float")
      }
      report.OnEvent("Close", this._closeReport.Bind(this))
      this._showCurrentPeriod()
    } else this._refreshReport()
    this._report.Show()
  }

  _closeReport(gui) {
    gui.Destroy()
    this._report := 0
  }

  _showCurrentPeriod(*) {
    this._reportStart := this._periodStart(A_NowUTC)
    this._refreshReport()
  }

  _periodStart(stamp) {
    switch this._period.Text {
      case "Hour": return SubStr(stamp, 1, 10) "0000"
      case "Day": return SubStr(stamp, 1, 8) "000000"
      case "Month": return SubStr(stamp, 1, 6) "01000000"
    }
  }

  _shiftPeriod(stamp, direction) {
    switch this._period.Text {
      case "Hour": return DateAdd(stamp, direction, "Hours")
      case "Day": return DateAdd(stamp, direction, "Days")
      case "Month": return this._periodStart(DateAdd(stamp, direction = 1 ? 32 : -1, "Days"))
    }
  }

  _movePeriod(direction, *) {
    target := this._shiftPeriod(this._reportStart, direction)
    if (target <= this._periodStart(A_NowUTC)) {
      this._reportStart := target
      this._refreshReport()
    }
  }

  _refreshReport(*) {
    savedCritical := A_IsCritical
    Critical("On")
    start := this._reportStart
    finish := this._shiftPeriod(start, 1)
    this._periodLabel.Text := FormatTime(start, "yyyy-MM-dd HH:mm") " to " FormatTime(finish, "yyyy-MM-dd HH:mm") " UTC"
    this._rows.Delete()
    try {
      rows := FileExist(this._historyPath) ? this._getHistory().Report(this._hourKey(start), this._hourKey(finish)) : []
      summary := rows.Length ? "I/O includes network and device writes. Commit measures private committed memory." : "No data for this period."
      this._reportStatus.Text := summary "`n" (this.Config.CollectMetrics ? this._smartStatus : "Collection is off. Enable it in Metrics Logger settings.")
      filter := this._filter.Text
      for row in rows {
        if (filter = "All" || filter = row[1])
          this._addReportRow(row)
      }
    } catch Error as failure {
      this._reportStatus.Text := failure.Message
    } finally Critical(savedCritical)
  }

  _addReportRow(row) {
    metric := row[3]
    isDelta := metric = "Write I/O" || metric = "Host writes"
    isMemory := metric = "RAM" || metric = "Private RAM" || metric = "Page file" || metric = "Commit"
    unit := ""
    scale := 1
    if (isDelta || isMemory || metric = "Lifetime host writes") {
      unit := "GB"
      scale := 1000000000
    } else if (metric = "Temperature")
      unit := "C"
    else if (metric = "Endurance used" || metric = "Spare available")
      unit := "%"
    average := isMemory ? Round(Number(row[5]) / Number(row[4]) / scale, 3) : ""
    peak := (isMemory || metric = "Temperature" || metric = "SMART failed" || metric = "Critical warning") ? Round(Number(row[6]) / scale, 3) : ""
    total := isDelta ? Round(Number(row[5]) / scale, 6) : ""
    last := isDelta ? "" : Round(Number(row[7]) / scale, 3)
    this._rows.Add(, row[1], row[2], metric, unit, average, peak, total, last, row[4])
  }

  _setCollection() {
    this._stopCollection()
    if !this.Config.CollectMetrics
      return
    SetTimer(this._sampleWindowsFn, -1)
    this._smartStatus := "Set the path to smartctl.exe to collect SMART data."
    if Trim(this.Config.SmartctlPath) {
      this._smartStatus := "Waiting for SMART collection."
      SetTimer(this._startSmartFn, -1)
    }
  }

  _stopCollection() {
    this._generation += 1
    SetTimer(this._sampleWindowsFn, 0)
    SetTimer(this._startSmartFn, 0)
    SetTimer(this._pollSmartFn, 0)
    this._closeSmartCommand()
    this._resetSamples()
  }

  _resetSamples() {
    this._lastProcesses := Map()
    this._lastWindowsTick := 0
    this._lastDrives := Map()
    this._lastSmartTick := 0
  }

  _sampleWindows() {
    if !this.Config.CollectMetrics
      return
    SetTimer(this._sampleWindowsFn, 60000)
    if this._samplingWindows
      return
    this._samplingWindows := true
    generation := this._generation
    try {
      sample := this._source.Collect()
      tick := A_TickCount
      hour := this._hourKey(A_NowUTC)
      groups := Map()
      for identity, process in sample.processes {
        app := process["app"]
        if !groups.Has(app)
          groups[app] := Map()
        metrics := groups[app]
        for metric in ["Private RAM", "Commit"] {
          if process.Has(metric)
            metrics[metric] := metrics.Get(metric, 0) + process[metric]
        }
        if (this._lastWindowsTick && tick >= this._lastWindowsTick && tick - this._lastWindowsTick <= 120000 && process.Has("Write I/O") && this._lastProcesses.Has(identity)) {
          previous := this._lastProcesses[identity].Get("Write I/O", "")
          current := process["Write I/O"]
          if (previous != "" && current >= previous)
            metrics["Write I/O"] := metrics.Get("Write I/O", 0) + current - previous
        }
      }
      savedCritical := A_IsCritical
      Critical("On")
      try {
        if (generation != this._generation)
          return
        this._getHistory().Save(hour, Map("System", Map("Windows", sample.system), "App", groups))
        this._lastProcesses := sample.processes
        this._lastWindowsTick := tick
      } finally Critical(savedCritical)
    } catch Error as failure {
      this._logWarning(failure.Message)
    } finally this._samplingWindows := false
  }

  _startSmart() {
    Critical("On")
    if !this.Config.CollectMetrics
      return
    SetTimer(this._startSmartFn, 300000)
    if this._smartCommand
      return
    try {
      this._smartPath := Trim(this.Config.SmartctlPath, ' `t"')
      if (!RegExMatch(this._smartPath, "i)^(?:[a-z]:\\|\\\\)(?:.*\\)?smartctl\.exe$") || !FileExist(this._smartPath))
        throw Error("Set a valid full path to smartctl.exe.")
      this._smartCommand := WindowsMetricsCommand(this._smartPath, "-j --scan-open")
      this._smartScanning := true
      this._smartDevices := []
      this._smartDrives := Map()
      this._smartFailures := 0
      this._smartTick := A_TickCount
      this._smartHour := this._hourKey(A_NowUTC)
      SetTimer(this._pollSmartFn, 100)
    } catch Error as failure {
      this._smartStatus := failure.Message
      this._logWarning(failure.Message)
    }
  }

  _pollSmart() {
    savedCritical := A_IsCritical
    Critical("On")
    try {
      if !this._smartCommand
        return
      try {
        result := this._smartCommand.Poll()
        if !result
          return
        if (result.exitCode & 3)
          throw Error("smartctl could not open a drive (exit " result.exitCode ").")
        data := jsongo.Parse(result.output)
        if this._smartScanning
          this._smartDevices := data.Get("devices", [])
        else {
          drive := MetricsSmartData.ReadDrive(data)
          if (drive && drive.metrics.Count)
            this._smartDrives[drive.name] := drive
          else this._smartFailures += 1
        }
      } catch Error as failure {
        if this._smartScanning
          throw failure
        this._smartFailures += 1
      }
      this._closeSmartCommand()
      this._smartScanning := false
      while this._smartDevices.Length {
        device := this._smartDevices.RemoveAt(1)
        name := device.Get("name", "")
        kind := device.Get("type", "")
        if !RegExMatch(name, '^[^\s"-][^\s"]*$') || !RegExMatch(kind, "^[a-zA-Z0-9_,+.-]+$") {
          this._smartFailures += 1
          continue
        }
        args := "-j -i -H -A" (device.Get("protocol", "") = "ATA" ? " -n standby -l devstat" : "")
        this._smartCommand := WindowsMetricsCommand(this._smartPath, args ' -d "' kind '" "' name '"')
        return
      }
      this._saveSmart()
      SetTimer(this._pollSmartFn, 0)
    } catch Error as failure {
      this._closeSmartCommand()
      SetTimer(this._pollSmartFn, 0)
      this._smartStatus := failure.Message
      this._logWarning(failure.Message)
    } finally Critical(savedCritical)
  }

  _saveSmart() {
    groups := Map()
    counters := Map()
    for name, drive in this._smartDrives {
      groups[name] := drive.metrics
      if (drive.written = "")
        continue
      counters[name] := drive.written
      if (this._lastSmartTick && this._smartTick >= this._lastSmartTick && this._smartTick - this._lastSmartTick <= 600000 && this._lastDrives.Has(name) && drive.written >= this._lastDrives[name])
        drive.metrics["Host writes"] := drive.written - this._lastDrives[name]
    }
    this._getHistory().Save(this._smartHour, Map("Drive", groups))
    this._lastDrives := counters
    this._lastSmartTick := this._smartTick
    this._smartStatus := groups.Count ? "SMART drives read: " groups.Count ". Drives skipped: " this._smartFailures "." : "No SMART data. Check disk support and smartctl access."
  }

  _closeSmartCommand() {
    if this._smartCommand {
      this._smartCommand.Close()
      this._smartCommand := 0
    }
  }

  _hourKey(stamp) => DateDiff(stamp, "19700101000000", "Hours")

  _getHistory() {
    if !this._history
      this._history := WindowsMetricsHistory(this._historyPath)
    return this._history
  }

  _logWarning(message) => this.outputDebugLine(AKBase.LOG_WARNING, message, Map("source", "MetricsLogger", "settingRef", Map("page", "plugin-MetricsLogger")))

  _shutdown(*) {
    this._stopCollection()
    if this._history
      this._history.Close()
  }
}
