#Include ..\..\lib\AtomicFile.ahk
; Reads and writes one file of the clipboard history. The file is JSON: {"version": 1, "content": {...}} as plain text, or {"version": 1, "protected": "..."} with the same content encrypted.
; protection is an object with Protect(text) and Unprotect(text), for example the class DataProtection.
class ClipboardFiles {
  static VERSION := 1

  __New(protection) {
    this._protection := protection
  }

  ; The content of the file as a Map, or 0 when there is no file. It throws for a file that cannot be read, so the caller never replaces it with an empty one.
  Read(path) {
    if (!FileExist(path))
      return 0
    file := jsongo.Parse(FileRead(path, "UTF-8"))
    if (!(file is Map))
      throw ValueError("The file has no JSON object", , path)
    if (file.Has("protected"))
      content := jsongo.Parse(this._protection.Unprotect(file["protected"]))
    else
      content := file.Get("content", 0)
    if (!(content is Map))
      throw ValueError("The file has no content", , path)
    return content
  }

  Write(path, content, isProtected) {
    file := Map("version", ClipboardFiles.VERSION)
    if (isProtected)
      file["protected"] := this._protection.Protect(jsongo.Stringify(content))
    else
      file["content"] := content
    AtomicFile.WriteText(path, jsongo.Stringify(file), "UTF-8-RAW")
  }

  ; Gives a file that cannot be read another name, so the next save does not destroy it. Returns the new path.
  static SetAside(path) {
    asidePath := path ".unreadable-" A_Now
    FileMove(path, asidePath, true)
    return asidePath
  }
}
