#Requires AutoHotkey v2.0
#NoTrayIcon
; For the browser preview (scripts/dev.ts, /__dev/drives): prints the same disks and volumes as the GetDriveVolumes host call, read only.
OnError((failure, *) => (FileAppend('{"ok":false,"error":"The disks could not be read."}', "*", "UTF-8"), ExitApp(1)))
#Include ..\..\lib\jsongo.ahk
#Include ..\..\plugins\MetricsLogger\WindowsDriveVolumes.ahk
FileAppend(jsongo.Stringify(WindowsDriveVolumes.ReplyMap(WindowsDriveVolumes.Read(), FormatTime(A_NowUTC, "yyyy-MM-ddTHH:mm:ssZ"))), "*", "UTF-8")
ExitApp(0)
