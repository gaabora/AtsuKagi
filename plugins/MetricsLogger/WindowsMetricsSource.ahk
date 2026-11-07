class WindowsMetricsSource {
  Collect() {
    system := Map()
    memory := Buffer(64, 0)
    NumPut("UInt", memory.Size, memory)
    if DllCall("GlobalMemoryStatusEx", "Ptr", memory)
      system["RAM"] := NumGet(memory, 8, "UInt64") - NumGet(memory, 16, "UInt64")
    try {
      usedMiB := 0
      for pageFile in ComObjGet("winmgmts:\\.\root\cimv2").ExecQuery("SELECT CurrentUsage FROM Win32_PageFileUsage")
        usedMiB += Integer(pageFile.CurrentUsage)
      system["Page file"] := usedMiB * 1048576
    }

    capacity := 1024
    Loop {
      ids := Buffer(capacity * 4)
      bytesWritten := 0
      if !DllCall("K32EnumProcesses", "Ptr", ids, "UInt", ids.Size, "UInt*", &bytesWritten)
        throw OSError()
      if (bytesWritten < ids.Size)
        break
      capacity *= 2
    }

    processes := Map()
    times := Buffer(32)
    counters := Buffer(48)
    memoryInfo := Buffer(A_PtrSize = 8 ? 96 : 56)
    imagePath := Buffer(65536)
    Loop bytesWritten // 4 {
      pid := NumGet(ids, (A_Index - 1) * 4, "UInt")
      handle := DllCall("OpenProcess", "UInt", 0x1000, "Int", false, "UInt", pid, "Ptr")
      if !handle
        continue
      try {
        nameLength := imagePath.Size // 2
        if !DllCall("QueryFullProcessImageNameW", "Ptr", handle, "UInt", 0, "Ptr", imagePath, "UInt*", &nameLength)
          continue
        if !DllCall("GetProcessTimes", "Ptr", handle, "Ptr", times, "Ptr", times.Ptr + 8, "Ptr", times.Ptr + 16, "Ptr", times.Ptr + 24)
          continue

        fullPath := StrGet(imagePath, nameLength, "UTF-16")
        metrics := Map("app", StrLower(fullPath))
        NumPut("UInt", memoryInfo.Size, memoryInfo)
        if DllCall("K32GetProcessMemoryInfo", "Ptr", handle, "Ptr", memoryInfo, "UInt", memoryInfo.Size) {
          metrics["Private RAM"] := NumGet(memoryInfo, 8 + 9 * A_PtrSize, "UPtr")
          metrics["Commit"] := NumGet(memoryInfo, 8 + 8 * A_PtrSize, "UPtr")
        } else {
          basicSize := 8 + 9 * A_PtrSize
          NumPut("UInt", basicSize, memoryInfo)
          if DllCall("K32GetProcessMemoryInfo", "Ptr", handle, "Ptr", memoryInfo, "UInt", basicSize)
            metrics["Commit"] := NumGet(memoryInfo, 8 + 8 * A_PtrSize, "UPtr")
        }
        if DllCall("GetProcessIoCounters", "Ptr", handle, "Ptr", counters)
          metrics["Write I/O"] := NumGet(counters, 32, "Int64")
        processes[pid ":" NumGet(times, 0, "Int64")] := metrics
      } finally DllCall("CloseHandle", "Ptr", handle)
    }
    return {system: system, processes: processes}
  }
}
