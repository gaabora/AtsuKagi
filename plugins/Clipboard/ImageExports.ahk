; Copies of pictures for other programs. An editor gets a copy in the temp folder, so the history keeps the original. When the editor saves the copy, the changed picture comes back.
class ImageExports {
  ; How long a copy is watched, and how long it stays on the disk.
  static WATCH_MS := 4 * 3600000
  static KEEP_DAYS := 2

  __New(folder) {
    this._folder := folder
    this._watched := []
  }

  ; "Paint=mspaint.exe; GIMP=C:\GIMP\gimp.exe" as an array of {Name, Program}. A part without a name gets the name of its program file.
  static Editors(setting) {
    editors := []
    for part in StrSplit(setting, ";", " `t") {
      if (part = "")
        continue
      split := InStr(part, "=")
      program := Trim(split ? SubStr(part, split + 1) : part, " `t`"")
      name := split ? Trim(SubStr(part, 1, split - 1)) : ""
      if (program = "")
        continue
      if (name = "")
        SplitPath(program, , , , &name)
      editors.Push({Name: name, Program: program})
    }
    return editors
  }

  ; Writes the copy and returns its path. isSecret comes back with the changed picture. name has no ".png".
  Add(bytes, name, isSecret) {
    DirCreate(this._folder)
    path := this._folder "\" name ".png", number := 1
    while (FileExist(path)) {
      number += 1
      path := this._folder "\" name " (" number ").png"
    }
    ImageExports.Write(path, bytes)
    this._watched.Push({Path: path, Time: FileGetTime(path), Size: bytes.Size, IsSecret: isSecret, Until: A_TickCount + ImageExports.WATCH_MS})
    return path
  }

  static Write(path, bytes) {
    file := FileOpen(path, "w-rwd")
    written := file.RawWrite(bytes)
    file.Close()
    if (written != bytes.Size)
      throw OSError(A_LastError, "RawWrite", path)
  }

  HasWatched => this._watched.Length > 0

  ; The copies that a program saved since the last call, as {Bytes, IsSecret}. A file that is still open for writing waits for the next call.
  TakeChanged() {
    changed := [], kept := []
    for entry in this._watched {
      if (A_TickCount > entry.Until || !FileExist(entry.Path))
        continue
      kept.Push(entry)
      time := FileGetTime(entry.Path), size := FileGetSize(entry.Path)
      if (time = entry.Time && size = entry.Size)
        continue
      try bytes := FileRead(entry.Path, "RAW")
      catch
        continue
      entry.Time := time, entry.Size := size
      changed.Push({Bytes: bytes, IsSecret: entry.IsSecret})
    }
    this._watched := kept
    return changed
  }

  ; Deletes the old copies of earlier runs.
  Clean() {
    loop files this._folder "\*.png" {
      if (DateDiff(A_Now, A_LoopFileTimeModified, "Days") >= ImageExports.KEEP_DAYS)
        try FileDelete(A_LoopFileFullPath)
    }
  }
}
