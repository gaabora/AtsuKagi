; The folder with the pictures of the history. A picture has the name of its hash: "<hash>.png", or "<hash>.bin" when it is encrypted.
; protection is an object with ProtectBytes(buffer) and UnprotectBytes(buffer), for example the class DataProtection.
class ClipboardImages {
  __New(folder, protection) {
    this._folder := folder
    this._protection := protection
    ; hash -> true. The pictures of this run. Only these can be deleted, so a history file that could not be read never costs its pictures.
    this._known := Map()
  }

  static IsHash(text) => RegExMatch(text, "^[0-9a-f]{64}$") > 0

  ; Remembers a picture of a loaded entry. False when there is no file.
  Know(hash) {
    if (!ClipboardImages.IsHash(hash) || !(FileExist(this._path(hash, false)) || FileExist(this._path(hash, true))))
      return false
    this._known[hash] := true
    return true
  }

  Save(hash, bytes, isProtected) {
    DirCreate(this._folder)
    path := this._path(hash, isProtected)
    if (!FileExist(path)) {
      data := isProtected ? this._protection.ProtectBytes(bytes) : bytes
      ; The full file or none after a crash.
      file := FileOpen(path ".tmp", "w-rwd")
      written := file.RawWrite(data)
      file.Close()
      if (written != data.Size)
        throw OSError(A_LastError, "RawWrite", path)
      FileMove(path ".tmp", path, true)
    }
    this._known[hash] := true
    ; The other form must not stay: a plain copy of an encrypted picture is a leak.
    if (FileExist(this._path(hash, !isProtected)))
      FileDelete(this._path(hash, !isProtected))
  }

  ; The PNG file as a Buffer. It throws when there is no file, or when it cannot be decrypted.
  Read(hash) {
    isProtected := !FileExist(this._path(hash, false))
    bytes := FileRead(this._path(hash, isProtected), "RAW")
    return isProtected ? this._protection.UnprotectBytes(bytes) : bytes
  }

  ; Brings the folder in line with the entries. wanted is a Map: hash -> true when the picture must be encrypted. Known pictures that are not in it are deleted.
  Sync(wanted) {
    for hash in this._known.Clone() {
      if (!wanted.Has(hash)) {
        for isProtected in [false, true] {
          if (FileExist(this._path(hash, isProtected)))
            FileDelete(this._path(hash, isProtected))
        }
        this._known.Delete(hash)
      } else if (!FileExist(this._path(hash, wanted[hash])) && FileExist(this._path(hash, !wanted[hash])))
        this.Save(hash, this.Read(hash), wanted[hash])
    }
  }

  _path(hash, isProtected) => this._folder "\" hash (isProtected ? ".bin" : ".png")
}
