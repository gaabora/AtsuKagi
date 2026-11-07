class MetricsSmartData {
  static ReadDrive(data) {
    serial := Trim(data.Get("serial_number", ""))
    if (serial = "")
      return false
    model := Trim(data.Get("model_name", data.Get("product", "Drive")))
    drive := {name: model " [" serial "]", metrics: Map(), written: ""}
    metrics := drive.metrics
    this._copy(metrics, "Temperature", data.Get("temperature", Map()), "current")
    this._copy(metrics, "Endurance used", data.Get("endurance_used", Map()), "current_percent")
    this._copy(metrics, "Spare available", data.Get("spare_available", Map()), "current_percent")
    health := data.Get("smart_status", Map())
    if health.Has("passed")
      metrics["SMART failed"] := health["passed"] ? 0 : 1

    if data.Has("nvme_smart_health_information_log") {
      nvme := data["nvme_smart_health_information_log"]
      this._copy(metrics, "Endurance used", nvme, "percentage_used")
      this._copy(metrics, "Spare available", nvme, "available_spare")
      this._copy(metrics, "Media errors", nvme, "media_errors")
      this._copy(metrics, "Critical warning code", nvme, "critical_warning")
      if metrics.Has("Critical warning code")
        metrics["Critical warning"] := metrics["Critical warning code"] != 0
      units := nvme.Get("data_units_written", 0)
      if (units is Integer && units > 0 && units <= 18014398509481)
        drive.written := units * 512000
    } else {
      sectorBytes := data.Get("logical_block_size", 0)
      for page in data.Get("ata_device_statistics", Map()).Get("pages", []) {
        for item in page.Get("table", []) {
          value := item.Get("value", "")
          if !(value is Integer)
            continue
          switch item.Get("name", "") {
            case "Logical Sectors Written":
              if (value >= 0 && sectorBytes > 0 && value <= 0x7FFFFFFFFFFFFFFF // sectorBytes)
                drive.written := value * sectorBytes
            case "Number of Reported Uncorrectable Errors": metrics["Uncorrectable errors"] := value
            case "Pending Error Count": metrics["Pending errors"] := value
            case "Percentage Used Endurance Indicator": metrics["Endurance used"] := value
          }
        }
      }
    }
    if (drive.written != "")
      metrics["Lifetime host writes"] := drive.written
    return drive
  }

  static _copy(metrics, label, data, key) {
    value := data.Get(key, "")
    if (value is Integer)
      metrics[label] := value
  }
}
