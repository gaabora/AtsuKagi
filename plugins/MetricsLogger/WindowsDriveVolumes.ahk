#Requires AutoHotkey v2.0

; Physical disks and their volumes, read only, for the drive cards of the settings page. It uses only fast DeviceIoControl calls that need no
; administrator rights (no WMI): the volume list, the disks of each volume (IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS), and the model, serial diskNumber,
; bus and size of each disk (IOCTL_STORAGE_QUERY_PROPERTY, IOCTL_DISK_GET_DRIVE_GEOMETRY_EX). Network and CD drives are not read, so a slow
; network share cannot stop the app. Sizes are the current state; nothing is written to the metrics history.
class WindowsDriveVolumes {
  static MAX_DISKS := 32
  static BUS_NAMES := Map(1, "SCSI", 2, "ATAPI", 3, "ATA", 4, "FireWire", 5, "SSA", 6, "Fibre", 7, "USB", 8, "RAID", 9, "iSCSI", 10, "SAS", 11, "SATA", 12, "SD", 13, "MMC", 14, "Virtual", 15, "File-backed virtual", 16, "Storage Spaces", 17, "NVMe")

  ; Returns {disks, volumes}. disks: diskNumber, model, serial, bus, size, removable. volumes: path, letters (Array), label, fileSystem, size, free, disks (disk numbers).
  static Read() {
    volumes := this.ReadVolumes()
    numbers := Map()
    for volume in volumes
      for diskNumber in volume.disks
        numbers[diskNumber] := true
    disks := []
    loop this.MAX_DISKS {
      diskNumber := A_Index - 1
      if (disk := this.ReadDisk(diskNumber))
        disks.Push(disk)
      else if (!numbers.Has(diskNumber) && diskNumber > 15)
        break
    }
    return {disks: disks, volumes: volumes}
  }

  ; The reply of GetDriveVolumes for the settings page (ui/src/metrics/drives.ts reads it). Sizes are bytes.
  static ReplyMap(data, readAt := "") {
    disks := []
    for disk in data.disks
      disks.Push(Map("number", disk.number, "model", disk.model, "serial", disk.serial, "bus", disk.bus, "size", disk.size, "removable", disk.removable ? true : false))
    volumes := []
    for volume in data.volumes
      volumes.Push(Map("letters", volume.letters, "label", volume.label, "fileSystem", volume.fileSystem, "size", volume.size, "free", volume.free, "disks", volume.disks, "virtual", volume.virtual ? true : false))
    return Map("ok", true, "readAt", readAt, "disks", disks, "volumes", volumes)
  }

  static ReadVolumes() {
    volumes := []
    name := Buffer(1024, 0)
    handle := DllCall("FindFirstVolumeW", "Ptr", name, "UInt", 512, "Ptr")
    if (handle = -1 || handle = 0)
      return volumes
    try {
      loop {
        path := StrGet(name, "UTF-16")
        try {
          if (volume := this.ReadVolume(path))
            volumes.Push(volume)
        }
        if (!DllCall("FindNextVolumeW", "Ptr", handle, "Ptr", name, "UInt", 512))
          break
      }
    } finally {
      DllCall("FindVolumeClose", "Ptr", handle)
    }
    return volumes
  }

  ; path is a volume GUID path with the trailing backslash, for example \\?\Volume{...}\.
  static ReadVolume(path) {
    driveType := DllCall("GetDriveTypeW", "Str", path, "UInt")
    ; 2 removable, 3 fixed, 6 RAM disk. 4 network and 5 CD are skipped.
    if (driveType != 2 && driveType != 3 && driveType != 6)
      return 0
    letters := []
    names := Buffer(2048, 0)
    length := 0
    if (DllCall("GetVolumePathNamesForVolumeNameW", "Str", path, "Ptr", names, "UInt", 1024, "UInt*", &length)) {
      offset := 0
      while (offset < 2046 && (text := StrGet(names.Ptr + offset, "UTF-16")) != "") {
        letters.Push(text)
        offset += (StrLen(text) + 1) * 2
      }
    }
    label := Buffer(522, 0), fileSystem := Buffer(522, 0)
    if (!DllCall("GetVolumeInformationW", "Str", path, "Ptr", label, "UInt", 261, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", fileSystem, "UInt", 261))
      return 0
    free := 0, size := 0
    DllCall("GetDiskFreeSpaceExW", "Str", path, "Int64*", &free, "Int64*", &size, "Ptr", 0)
    ; A volume of a program (for example Google Drive) is not a \Device\HarddiskVolumeN. Windows may name a disk for it anyway, so it gets none.
    device := Buffer(1024, 0)
    DllCall("QueryDosDeviceW", "Str", SubStr(RTrim(path, "\"), 5), "Ptr", device, "UInt", 512)
    onDisk := RegExMatch(StrGet(device, "UTF-16"), "i)^\\Device\\HarddiskVolume\d+$")
    return {path: path, letters: letters, label: StrGet(label, "UTF-16"), fileSystem: StrGet(fileSystem, "UTF-16"), size: size, free: free, disks: onDisk ? this.VolumeDisks(path) : [], virtual: !onDisk}
  }

  ; The disk numbers that hold a volume. A spanned or striped volume has more than one.
  static VolumeDisks(path) {
    disks := []
    file := this._open(RTrim(path, "\"))
    if (!file)
      return disks
    try {
      size := 8 + 24 * 32
      out := Buffer(size, 0)
      returned := 0
      if (!DllCall("DeviceIoControl", "Ptr", file, "UInt", 0x560000, "Ptr", 0, "UInt", 0, "Ptr", out, "UInt", size, "UInt*", &returned, "Ptr", 0))
        return disks
      count := NumGet(out, 0, "UInt")
      seen := Map()
      loop Min(count, 32) {
        diskNumber := NumGet(out, 8 + (A_Index - 1) * 24, "UInt")
        if (!seen.Has(diskNumber))
          seen[diskNumber] := true, disks.Push(diskNumber)
      }
    } finally {
      DllCall("CloseHandle", "Ptr", file)
    }
    return disks
  }

  static ReadDisk(diskNumber) {
    file := this._open("\\.\PhysicalDrive" diskNumber)
    if (!file)
      return 0
    try {
      query := Buffer(12, 0)
      out := Buffer(4096, 0)
      returned := 0
      if (!DllCall("DeviceIoControl", "Ptr", file, "UInt", 0x2D1400, "Ptr", query, "UInt", 12, "Ptr", out, "UInt", out.Size, "UInt*", &returned, "Ptr", 0))
        return 0
      vendor := this._ansiAt(out, NumGet(out, 12, "UInt"), returned)
      model := this._ansiAt(out, NumGet(out, 16, "UInt"), returned)
      serial := this._ansiAt(out, NumGet(out, 24, "UInt"), returned)
      bus := NumGet(out, 28, "UInt")
      removable := NumGet(out, 10, "UChar") != 0
      geometry := Buffer(256, 0)
      size := 0
      if (DllCall("DeviceIoControl", "Ptr", file, "UInt", 0x700A0, "Ptr", 0, "UInt", 0, "Ptr", geometry, "UInt", geometry.Size, "UInt*", &returned, "Ptr", 0))
        size := NumGet(geometry, 24, "Int64")
      model := Trim(vendor != "" && !InStr(model, vendor) ? vendor " " model : model)
      ; For NVMe Windows gives an IEEE identifier as the serial number. The controller data has the serial number that SMART tools show.
      if (bus = 17 && (identify := this._nvmeIdentify(file)))
        serial := identify.serial, model := identify.model != "" ? identify.model : model
      return {number: diskNumber, model: model, serial: serial, bus: this.BUS_NAMES.Get(bus, ""), size: size, removable: removable}
    } finally {
      DllCall("CloseHandle", "Ptr", file)
    }
  }

  ; Opens a device for queries only (no read or write access), so no administrator rights are needed and nothing can change.
  static _open(path) {
    file := DllCall("CreateFileW", "Str", path, "UInt", 0, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
    return file = -1 ? 0 : file
  }

  ; NVMe Identify Controller through IOCTL_STORAGE_QUERY_PROPERTY (StorageAdapterProtocolSpecificProperty). Returns {serial, model} or 0.
  static _nvmeIdentify(file) {
    dataLength := 4096
    size := 8 + 40 + dataLength
    query := Buffer(size, 0)
    NumPut("UInt", 49, query, 0)          ; StorageAdapterProtocolSpecificProperty: the device property gives no data without administrator rights
    NumPut("UInt", 0, query, 4)           ; PropertyStandardQuery
    NumPut("UInt", 3, query, 8)           ; ProtocolTypeNvme
    NumPut("UInt", 1, query, 12)          ; NVMeDataTypeIdentify
    NumPut("UInt", 1, query, 16)          ; CNS 1: controller
    NumPut("UInt", 40, query, 24)         ; ProtocolDataOffset, from the start of the protocol data
    NumPut("UInt", dataLength, query, 28) ; ProtocolDataLength
    returned := 0
    if (!DllCall("DeviceIoControl", "Ptr", file, "UInt", 0x2D1400, "Ptr", query, "UInt", size, "Ptr", query, "UInt", size, "UInt*", &returned, "Ptr", 0))
      return 0
    start := 8 + NumGet(query, 8 + 16, "UInt")
    if (start + 64 > size)
      return 0
    return {serial: Trim(StrGet(query.Ptr + start + 4, 20, "CP0")), model: Trim(StrGet(query.Ptr + start + 24, 40, "CP0"))}
  }

  static _ansiAt(buffer, offset, limit) {
    if (!offset || offset >= limit)
      return ""
    return Trim(StrGet(buffer.Ptr + offset, limit - offset, "CP0"), " `t`r`n.")
  }
}
