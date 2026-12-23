; The own themes of the settings page. Each theme is one file themes\<name>.ini beside the active app config, and theme.ini has the colors in use.
; The page writes and reads the text of these files. This class only keeps them, so it does not know the color names.
class ThemeFiles {
  static MAX_LENGTH := 65536

  __New(directory) {
    this.directory := directory
    this.activePath := directory "\theme.ini"
    this.folder := directory "\themes"
  }

  ActiveText() => FileExist(this.activePath) ? this._read(this.activePath) : ""

  SaveActive(text) => this._write(this.activePath, text)

  List() {
    files := []
    loop files this.folder "\*.ini" {
      if (A_LoopFileExt = "ini")
        files.Push(Map("name", SubStr(A_LoopFileName, 1, -4), "text", this._read(A_LoopFileFullPath)))
    }
    return files
  }

  Save(name, text) {
    path := this._path(name)
    DirCreate(this.folder)
    this._write(path, text)
  }

  Delete(name) {
    path := this._path(name)
    if (FileExist(path))
      FileDelete(path)
  }

  ; The same rules as themeNameProblem of karatala-ts, so a name never leaves the themes folder.
  _path(name) {
    if (name = "" || StrLen(name) > 60 || Trim(name) != name || RegExMatch(name, '[\\/:*?"<>|\x00-\x1F\x7F]|^\.|\.$') || RegExMatch(name, "i)^(con|prn|aux|nul|com\d|lpt\d)(\.|$)"))
      throw ValueError('Cannot use the theme name "' name '". Use 1-60 characters without \ / : * ? " < > |, for example "My theme".')
    return this.folder "\" name ".ini"
  }

  ; A file above the limit gives one character more than the limit, so the page reports it.
  _read(path) => FileRead(path, "UTF-8 m" (ThemeFiles.MAX_LENGTH + 1))

  _write(path, text) {
    if (StrLen(text) > ThemeFiles.MAX_LENGTH)
      throw ValueError("Cannot save the theme: the file is larger than 64 KB. Use an ini file that the theme editor saved.")
    pendingPath := path ".pending"
    pendingFile := FileOpen(pendingPath, "w", "UTF-8-RAW")
    if (!pendingFile)
      throw Error("Cannot write the theme file " path ". Allow writing to this folder and try again.")
    try pendingFile.Write(text)
    finally pendingFile.Close()
    if (!DllCall("Kernel32\MoveFileExW", "WStr", pendingPath, "WStr", path, "UInt", 0x9, "Int"))
      throw OSError(A_LastError, "MoveFileExW", path)
  }
}
