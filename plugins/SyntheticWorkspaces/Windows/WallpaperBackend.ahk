; Shows the desktop picture of the active synthetic workspace through the Windows wallpaper (IDesktopWallpaper).
; A workspace with no picture shows the wallpaper that Windows had before Haribol changed it. The file at OriginalsPath keeps that wallpaper for each monitor, so a restart after a crash can still put it back.
; Windows Spotlight and slide shows stop when a picture is set, and Windows can then delete the Spotlight picture. So the backend keeps a copy of each original picture in CopiesDirectory and restores the copy as a still wallpaper.
#Include ..\..\..\lib\AtomicFile.ahk

class WindowsSyntheticWorkspaceWallpaperBackend {
  static CLSID := "{C2CF3110-460E-4FC1-B9D0-8A1C0C9CC4BD}"
  static IID := "{B92B56A9-8B55-4E14-9A89-0199BBB6F93B}"

  __New(originalsPath, copiesDirectory:="") {
    this.OriginalsPath := originalsPath
    this.CopiesDirectory := copiesDirectory
    this.LastError := ""
    this._desktop := 0
    this._originals := 0
    this._applied := Chr(0)
    ; Pictures this backend set. They are never taken as the wallpaper of the user, also after a workspace drops its picture.
    this._setPictures := Map()
    ; Desktop colors before the last change, and when it started. WaitDrawn compares them with the desktop now.
    this._beforeGrid := 0
    this._changedAt := 0
  }

  ; Windows draws a new wallpaper some time after the call, also below the overview cover (0.7 to 2 seconds here).
  ; Waits until the desktop window shows other colors than before the change, or until maxMs after the change. Returns true when it saw the change.
  WaitDrawn(maxMs:=1500) {
    if (!IsObject(this._beforeGrid))
      return true
    before := this._beforeGrid
    try {
      while (A_TickCount - this._changedAt < maxMs) {
        grid := this._readDesktopGrid()
        if (!IsObject(grid))
          break
        changed := 0
        for index, color in grid
          changed += Abs((color & 0xFF) - (before[index] & 0xFF)) + Abs(((color >> 8) & 0xFF) - ((before[index] >> 8) & 0xFF)) + Abs(((color >> 16) & 0xFF) - ((before[index] >> 16) & 0xFF)) > 24
        if (changed * 4 >= grid.Length) {
          this._beforeGrid := 0
          return true
        }
        Sleep(60)
      }
    }
    this._beforeGrid := 0
    return false
  }

  ; Shows the picture at path on all monitors, or the original wallpapers when path is empty.
  ; knownPictures holds the pictures of all workspaces (lower-case path => true). A monitor that shows none of them shows the wallpaper of the user.
  Apply(path, knownPictures) {
    if (path == this._applied)
      return true
    this.LastError := ""
    try {
      if (path != "" && !FileExist(path))
        throw Error("The workspace picture was not found")
      current := this._readMonitors()
      this._takeOriginals(current, knownPictures)
      if (path != "")
        this._setPictures[StrLower(path)] := true
      this._beforeGrid := 0
      ; One monitor that refuses the picture does not stop the others.
      for monitorId, shown in current {
        wanted := path != "" ? path : this._original(monitorId, shown)
        if (!IsObject(this._beforeGrid) && shown != wanted && (wanted = "" || FileExist(wanted))) {
          try this._beforeGrid := this._readDesktopGrid()
          this._changedAt := A_TickCount
        }
        try this._show(monitorId, shown, wanted)
        catch Error as monitorError
          this.LastError := monitorError.Message
      }
    } catch Error as wallpaperError {
      this.LastError := wallpaperError.Message
    }
    ; A failure is not tried again for the same picture: the next change of the workspace or of its picture tries again.
    this._applied := path
    return this.LastError = ""
  }

  ; The original wallpaper of a monitor: the source picture while it is there, else the copy of it.
  _original(monitorId, shown) {
    if (!(this._originals is Map) || !this._originals.Has(monitorId))
      return shown
    original := this._originals[monitorId]
    return original.Source != "" && FileExist(original.Source) ? original.Source : original.Copy
  }

  ; Puts the original wallpapers back. Call it when Haribol stops.
  Close() {
    if (this._applied == Chr(0) || this._applied = "")
      return false
    try {
      for monitorId, shown in this._readMonitors()
        try this._show(monitorId, shown, this._original(monitorId, shown))
    }
    this._applied := Chr(0)
    return true
  }

  ; A missing original picture leaves the monitor as it is. An empty picture is a solid color.
  _show(monitorId, shown, wanted) {
    if (shown != wanted && (wanted = "" || FileExist(wanted)))
      ComCall(3, this._desktop, "WStr", monitorId, "WStr", wanted)
  }

  ; Reads 7 x 5 colors of the desktop window through PrintWindow. It works below other windows. One read takes about 30 ms on 1920 x 1080.
  _readDesktopGrid() {
    desktopHwnd := DllCall("FindWindow", "Str", "Progman", "Ptr", 0, "Ptr")
    rect := Buffer(16, 0)
    if (!desktopHwnd || !DllCall("GetClientRect", "Ptr", desktopHwnd, "Ptr", rect))
      return 0
    width := NumGet(rect, 8, "Int"), height := NumGet(rect, 12, "Int")
    if (width < 16 || height < 16)
      return 0
    screen := DllCall("GetDC", "Ptr", 0, "Ptr")
    memory := DllCall("CreateCompatibleDC", "Ptr", screen, "Ptr")
    bitmap := DllCall("CreateCompatibleBitmap", "Ptr", screen, "Int", width, "Int", height, "Ptr")
    previous := DllCall("SelectObject", "Ptr", memory, "Ptr", bitmap, "Ptr")
    grid := []
    try {
      ; PW_RENDERFULLCONTENT (2) reads the composed content of the window.
      if (DllCall("PrintWindow", "Ptr", desktopHwnd, "Ptr", memory, "UInt", 2)) {
        loop 5 {
          row := A_Index
          loop 7
            grid.Push(DllCall("GetPixel", "Ptr", memory, "Int", width * A_Index // 8, "Int", height * row // 6, "UInt"))
        }
      }
    } finally {
      DllCall("SelectObject", "Ptr", memory, "Ptr", previous, "Ptr")
      DllCall("DeleteObject", "Ptr", bitmap)
      DllCall("DeleteDC", "Ptr", memory)
      DllCall("ReleaseDC", "Ptr", 0, "Ptr", screen)
    }
    return grid.Length ? grid : 0
  }

  _readMonitors() {
    if (!this._desktop)
      this._desktop := ComObject(WindowsSyntheticWorkspaceWallpaperBackend.CLSID, WindowsSyntheticWorkspaceWallpaperBackend.IID)
    monitors := Map()
    ComCall(6, this._desktop, "UInt*", &count := 0)
    loop count {
      ComCall(5, this._desktop, "UInt", A_Index - 1, "Ptr*", &idPointer := 0)
      monitorId := StrGet(idPointer)
      DllCall("ole32\CoTaskMemFree", "Ptr", idPointer)
      pathPointer := 0
      ; A monitor that is attached but not shown has no wallpaper, or an empty rectangle. SetWallpaper fails on it.
      monitorRect := Buffer(16, 0)
      try ComCall(7, this._desktop, "WStr", monitorId, "Ptr", monitorRect)
      catch
        continue
      if (NumGet(monitorRect, 8, "Int") <= NumGet(monitorRect, 0, "Int") || NumGet(monitorRect, 12, "Int") <= NumGet(monitorRect, 4, "Int"))
        continue
      try ComCall(4, this._desktop, "WStr", monitorId, "Ptr*", &pathPointer)
      catch
        continue
      monitors[monitorId] := pathPointer ? StrGet(pathPointer) : ""
      if (pathPointer)
        DllCall("ole32\CoTaskMemFree", "Ptr", pathPointer)
    }
    return monitors
  }

  _takeOriginals(current, knownPictures) {
    if (!(this._originals is Map))
      this._originals := this._readOriginals()
    changed := false
    for monitorId, shown in current {
      if (knownPictures.Has(StrLower(shown)) || this._setPictures.Has(StrLower(shown)))
        continue
      original := this._originals.Get(monitorId, 0)
      if (IsObject(original) && (shown = original.Source || shown = original.Copy))
        continue
      this._originals[monitorId] := {Source: shown, Copy: this._keepCopy(monitorId, shown)}
      changed := true
    }
    if (changed)
      this._writeOriginals()
  }

  ; Copies the original picture of a monitor, so the restore does not depend on a file that Windows may delete.
  _keepCopy(monitorId, shown) {
    if (shown = "" || this.CopiesDirectory = "" || !FileExist(shown))
      return shown
    ; A picture that is already a copy stays as it is.
    if (InStr(shown, this.CopiesDirectory "\") = 1)
      return shown
    try {
      SplitPath(shown, , , &extension)
      ; One copy for each source picture. Monitors with the same picture share it.
      text := Buffer(StrPut(StrLower(shown), "UTF-16"))
      StrPut(StrLower(shown), text, "UTF-16")
      copyPath := this.CopiesDirectory "\original-" Format("{:08x}", DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Ptr", text, "UInt", text.Size, "UInt")) "." (extension != "" ? extension : "jpg")
      DirCreate(this.CopiesDirectory)
      FileCopy(shown, copyPath, true)
      return copyPath
    }
    return shown
  }

  _readOriginals() {
    originals := Map()
    if (this.OriginalsPath = "" || !FileExist(this.OriginalsPath))
      return originals
    try {
      for line in StrSplit(FileRead(this.OriginalsPath, "UTF-8"), "`n", "`r") {
        ; monitorId, source picture, copy of it. An older file has no copy column.
        parts := StrSplit(line, "`t")
        if (parts.Length >= 2 && parts[1] != "")
          originals[parts[1]] := {Source: parts[2], Copy: parts.Length >= 3 ? parts[3] : parts[2]}
      }
    }
    return originals
  }

  _writeOriginals() {
    if (this.OriginalsPath = "")
      return
    text := ""
    for monitorId, original in this._originals
      text .= monitorId "`t" original.Source "`t" original.Copy "`n"
    try AtomicFile.WriteText(this.OriginalsPath, text, "UTF-8-RAW")
  }
}
