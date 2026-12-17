; Replaces a whole text file. After a crash or a failed write the path has the complete old text or the complete new text.
class AtomicFile {
  ; encoding is a FileOpen encoding. "UTF-8" and "UTF-16" add a byte order mark, "UTF-8-RAW" and "CP0" do not. Line ends stay as they are in the text.
  ; Pass &failedPath to keep the unsaved file after a failed write. failedPath then has its path. It is "" after a good write.
  static WriteText(path, text, encoding, failedPath := 0) {
    temporaryPath := path "." ProcessExist() "." A_TickCount "." Random(1, 0x7FFFFFFF) ".tmp"
    backupPath := temporaryPath ".previous"
    keepFailed := failedPath is VarRef
    temporaryFile := 0
    succeeded := false
    if (keepFailed)
      %failedPath% := ""
    try {
      temporaryFile := FileOpen(temporaryPath, "w-rwd", encoding)
      this._writeAll(temporaryFile, text, RegExReplace(encoding, "i)-RAW$"), temporaryPath)
      temporaryFile.Close()
      if (FileExist(path)) {
        if (!DllCall("Kernel32\ReplaceFileW", "WStr", path, "WStr", temporaryPath, "WStr", backupPath, "UInt", 0, "Ptr", 0, "Ptr", 0, "Int"))
          throw OSError(A_LastError, "ReplaceFileW", path)
      } else if (!DllCall("Kernel32\MoveFileExW", "WStr", temporaryPath, "WStr", path, "UInt", 0x8, "Int"))
        throw OSError(A_LastError, "MoveFileExW", path)
      succeeded := true
    } finally {
      if (IsObject(temporaryFile))
        temporaryFile.Close()
      ; ReplaceFileW can fail after it moved the old file to the backup name. Put the old file back.
      if (FileExist(backupPath) && !FileExist(path))
        DllCall("Kernel32\MoveFileExW", "WStr", backupPath, "WStr", path, "UInt", 0x8, "Int")
      if (!succeeded && keepFailed)
        %failedPath% := FileExist(backupPath) ? backupPath : FileExist(temporaryPath) ? temporaryPath : ""
      ; If the old file could not go back, keep both copies.
      else if (FileExist(path) || !FileExist(backupPath)) {
        for leftoverPath in [temporaryPath, backupPath] {
          if (FileExist(leftoverPath))
            try FileDelete(leftoverPath)
        }
      }
    }
  }

  static _writeAll(temporaryFile, text, textEncoding, temporaryPath) {
    byteCount := StrPut(text, textEncoding) - StrPut("", textEncoding)
    expectedLength := temporaryFile.Pos + byteCount
    if (byteCount) {
      textBuffer := Buffer(byteCount + 2, 0)
      StrPut(text, textBuffer, textEncoding)
      temporaryFile.RawWrite(textBuffer, byteCount)
    }
    ; Read(0) writes the AutoHotkey file buffer to Windows.
    temporaryFile.Read(0)
    if (temporaryFile.Length != expectedLength)
      throw Error("The temporary file is not complete.", -1, temporaryPath)
    if (!DllCall("Kernel32\FlushFileBuffers", "Ptr", temporaryFile.Handle, "Int"))
      throw OSError(A_LastError, "FlushFileBuffers", temporaryPath)
  }
}
