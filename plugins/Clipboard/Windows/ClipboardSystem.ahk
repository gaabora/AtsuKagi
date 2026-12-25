; The Windows part of the clipboard: read, write, the program that copied, and paste into a window. Another system needs a class with the same methods.
class ClipboardSystem {
  static CF_HDROP := 15
  ; A longer text is not recorded.
  static MAX_TEXT := 200000

  ; The copied content as {Kind: "text" or "file", Text}, or 0 for content that is not recorded: empty, too long, not text or files, or marked as private by its program. Text of files is one path in each line.
  static Read() {
    if (ClipboardSystem.IsPrivate())
      return 0
    isFiles := DllCall("IsClipboardFormatAvailable", "UInt", ClipboardSystem.CF_HDROP, "Int")
    try text := A_Clipboard
    catch
      return 0
    if (Trim(text, " `t`r`n") = "" || StrLen(text) > ClipboardSystem.MAX_TEXT)
      return 0
    return {Kind: isFiles ? "file" : "text", Text: isFiles ? StrReplace(text, "`r`n", "`n") : text}
  }

  ; Password managers mark their copies: the format "ExcludeClipboardContentFromMonitorProcessing", or "CanIncludeInClipboardHistory" with the value 0.
  static IsPrivate() {
    if (DllCall("IsClipboardFormatAvailable", "UInt", DllCall("RegisterClipboardFormatW", "WStr", "ExcludeClipboardContentFromMonitorProcessing", "UInt"), "Int"))
      return true
    historyFormat := DllCall("RegisterClipboardFormatW", "WStr", "CanIncludeInClipboardHistory", "UInt")
    if (!DllCall("IsClipboardFormatAvailable", "UInt", historyFormat, "Int"))
      return false
    isPrivate := false
    if (DllCall("OpenClipboard", "Ptr", A_ScriptHwnd, "Int")) {
      try {
        data := DllCall("GetClipboardData", "UInt", historyFormat, "Ptr")
        if (data && (address := DllCall("GlobalLock", "Ptr", data, "Ptr"))) {
          isPrivate := DllCall("GlobalSize", "Ptr", data, "UPtr") >= 4 && NumGet(address, 0, "UInt") = 0
          DllCall("GlobalUnlock", "Ptr", data)
        }
      } finally
        DllCall("CloseClipboard")
    }
    return isPrivate
  }

  ; The program that copied, as {Name, Path}: the owner of the clipboard, else the active window. Name has no ".exe". Both are "" when Windows does not tell.
  static Source() {
    owner := ClipboardSystem._programOf(DllCall("GetClipboardOwner", "Ptr"))
    return owner.Name != "" ? owner : ClipboardSystem.Active()
  }

  ; The program of the active window, in the same form.
  static Active() => ClipboardSystem._programOf(WinExist("A"))

  static _programOf(windowHwnd) {
    try {
      path := WinGetProcessPath(windowHwnd)
      SplitPath(path, , , , &name)
      return {Name: name, Path: path}
    }
    return {Name: "", Path: ""}
  }

  ; Starts the region selection of Windows. The picture comes to the clipboard when the user is done.
  static StartRegionSelection() => Run("ms-screenclip:")

  ; Puts a text or a list of files (one path in each line) on the clipboard.
  static Write(kind, text) {
    if (kind = "file" && ClipboardSystem._writeFiles(StrSplit(Trim(text, "`r`n"), "`n", "`r")))
      return
    A_Clipboard := text
  }

  ; Activates the window and sends the paste key. False when the window is gone or does not become active.
  static PasteInto(windowHwnd) {
    if (!windowHwnd || !WinExist(windowHwnd))
      return false
    try WinActivate(windowHwnd)
    if (!WinWaitActive(windowHwnd, , 0.5))
      return false
    Send("^v")
    return true
  }

  ; DROPFILES: the offset of the list, a point, two flags (the second: wide characters), then the paths with a zero after each one and one more zero.
  static _writeFiles(paths) {
    characters := 1
    for path in paths
      characters += StrLen(path) + 1
    if (characters = 1)
      return false
    ; GMEM_MOVEABLE | GMEM_ZEROINIT.
    memory := DllCall("GlobalAlloc", "UInt", 0x42, "UPtr", 20 + characters * 2, "Ptr")
    if (!memory)
      return false
    address := DllCall("GlobalLock", "Ptr", memory, "Ptr")
    NumPut("UInt", 20, address, 0), NumPut("Int", 1, address, 16)
    offset := 20
    for path in paths
      offset += StrPut(path, address + offset, "UTF-16") * 2
    DllCall("GlobalUnlock", "Ptr", memory)
    if (!DllCall("OpenClipboard", "Ptr", A_ScriptHwnd, "Int")) {
      DllCall("GlobalFree", "Ptr", memory)
      return false
    }
    DllCall("EmptyClipboard")
    wasPlaced := DllCall("SetClipboardData", "UInt", ClipboardSystem.CF_HDROP, "Ptr", memory, "Ptr") != 0
    DllCall("CloseClipboard")
    ; After a good call the memory belongs to Windows.
    if (!wasPlaced)
      DllCall("GlobalFree", "Ptr", memory)
    return wasPlaced
  }
}
