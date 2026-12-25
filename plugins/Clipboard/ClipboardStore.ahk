; The entries of the clipboard history in memory and their text for the two files. No operating system call.
; An entry is a Map: "id", "kind" (text, link, color, code, file, image), "text", "source" (program name), "program" (path of the program file), "copiedAt" (seconds since 1970, UTC), "copyCount", "favorite", "pinned", "groups" (ids), "note", "secret" ("" or the kind of the secret). An entry of the kind image also has "image" (the hash of its file, see ClipboardImages.ahk), "width" and "height"; its text is only a caption.
; Clips has the newest entry first. A favorite or pinned entry is protected: the limit and the cleanup never remove it.
class ClipboardStore {
  ; The fields of an entry that the user can change.
  static CHANGEABLE := ["favorite", "pinned", "note", "text", "groups"]

  __New() {
    this.Clips := []
    this.Groups := []
    ; 0, or a Map with "salt" and "hash" of the password for secret entries.
    this.Password := 0
    this._nextId := 1
  }

  ; The kind of a copied text.
  static KindOf(text) {
    text := Trim(text, " `t`r`n")
    if (RegExMatch(text, "i)^(https?://|www\.)\S+$"))
      return "link"
    if (RegExMatch(text, "i)^(#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})|(rgb|hsl)a?\([\d\s.,%/]+\))$"))
      return "color"
    ; Code has more than one line, and lines that end as code does or start with a code word.
    if (InStr(text, "`n")) {
      RegExReplace(text, "m)([{};]|=>|\)|:)[ \t]*\r?$", "", &endCount)
      RegExReplace(text, "m)^[ \t]*(function|class|def|import|from|const|let|var|return|if|for|while|public|private|static|#include|using|package)\b", "", &wordCount)
      StrReplace(text, "`n", "", , &lineCount)
      if ((endCount + wordCount) * 2 >= lineCount + 1)
        return "code"
    }
    return "text"
  }

  ; Records a copy. The same text again moves the old entry to the top. secret is "" or the kind of the secret. picture is {Hash, Width, Height} for an image. Returns the entry.
  Add(kind, text, source, program, now, secret := "", picture := 0) {
    for index, clip in this.Clips {
      if (clip["kind"] = kind && (picture ? clip["image"] = picture.Hash : clip["text"] == text)) {
        this.Clips.RemoveAt(index)
        clip["copiedAt"] := now, clip["copyCount"] += 1, clip["source"] := source, clip["program"] := program
        this.Clips.InsertAt(1, clip)
        return clip
      }
    }
    clip := Map("id", this._newId(), "kind", kind, "text", text, "source", source, "program", program, "copiedAt", now, "copyCount", 1, "favorite", 0, "pinned", 0, "groups", [], "note", "", "secret", secret)
    if (picture)
      clip["image"] := picture.Hash, clip["width"] := picture.Width, clip["height"] := picture.Height
    this.Clips.InsertAt(1, clip)
    return clip
  }

  ; The entry, or 0.
  Find(id) {
    for clip in this.Clips {
      if (clip["id"] = id)
        return clip
    }
    return 0
  }

  Remove(id) {
    for index, clip in this.Clips {
      if (clip["id"] = id) {
        this.Clips.RemoveAt(index)
        return true
      }
    }
    return false
  }

  ; Sets the fields of CHANGEABLE that are in fields. Other names are ignored. Returns the entry, or 0.
  Change(id, fields) {
    clip := this.Find(id)
    if (!clip)
      return 0
    for name in ClipboardStore.CHANGEABLE {
      if (!fields.Has(name))
        continue
      value := fields[name]
      if (name = "favorite" || name = "pinned")
        value := value ? 1 : 0
      else if (name = "groups")
        value := value is Array ? value : []
      else
        value := "" value
      clip[name] := value
    }
    return clip
  }

  static IsProtected(clip) => clip["favorite"] || clip["pinned"]

  ; Removes the oldest entries that are not protected, until not more than limit of them stay. With a kind it counts and removes only entries of that kind. Returns the number of removed entries.
  Trim(limit, kind := "") {
    kept := 0, removed := 0, index := 1
    while (index <= this.Clips.Length) {
      clip := this.Clips[index]
      if (kind != "" && clip["kind"] != kind || ClipboardStore.IsProtected(clip) || ++kept <= limit) {
        index += 1
        continue
      }
      this.Clips.RemoveAt(index)
      removed += 1
    }
    return removed
  }

  ; Removes the secret entries that are older than keepSeconds and not protected. Returns the number of removed entries.
  Expire(now, keepSeconds) => this._removeWhere((clip) => clip["secret"] != "" && !ClipboardStore.IsProtected(clip) && now - clip["copiedAt"] >= keepSeconds)

  ; Removes all entries that are not protected.
  ClearUnprotected() => this._removeWhere((clip) => !ClipboardStore.IsProtected(clip))

  ; The pictures of all entries as a Map: hash -> true when the entry is a secret.
  Images() {
    images := Map()
    for clip in this.Clips {
      if (clip["kind"] = "image")
        images[clip["image"]] := clip["secret"] != ""
    }
    return images
  }

  HasSecrets() {
    for clip in this.Clips {
      if (clip["secret"] != "")
        return true
    }
    return false
  }

  ; The content for the history file (isSecret false) or for the file of the secret entries (isSecret true), as a Map for JSON. Ids are not saved.
  Content(isSecret) {
    clips := []
    for clip in this.Clips {
      if ((clip["secret"] != "") = isSecret) {
        saved := clip.Clone()
        saved.Delete("id")
        clips.Push(saved)
      }
    }
    content := Map("clips", clips)
    if (isSecret)
      content["password"] := this.Password ? this.Password : ""
    else
      content["groups"] := this.Groups
    return content
  }

  ; Adds the content of one file. An entry with a missing or wrong field is left out. Returns the number of loaded entries.
  Load(content, isSecret) {
    loaded := 0
    if (!(content is Map))
      return 0
    if (isSecret) {
      password := content.Get("password", "")
      this.Password := (password is Map && password.Has("salt") && password.Has("hash")) ? password : 0
    } else if (content.Get("groups", 0) is Array)
      this.Groups := content["groups"]
    clips := content.Get("clips", 0)
    if (!(clips is Array))
      return 0
    for saved in clips {
      if (!(saved is Map) || !saved.Has("text") || !saved.Has("kind") || IsObject(saved["text"]))
        continue
      isImage := saved["kind"] = "image"
      if (isImage && !(saved.Has("image") && !IsObject(saved["image"]) && IsInteger(saved.Get("width", "")) && IsInteger(saved.Get("height", ""))))
        continue
      secret := saved.Get("secret", "")
      ; An entry in the wrong file keeps the protection of the file it came from.
      if (isSecret && secret = "")
        secret := "manual"
      else if (!isSecret)
        secret := ""
      copiedAt := saved.Get("copiedAt", 0), copyCount := saved.Get("copyCount", 1), groups := saved.Get("groups", 0)
      this.Clips.Push(Map("id", this._newId(), "kind", "" saved["kind"], "text", "" saved["text"], "source", "" saved.Get("source", ""), "program", "" saved.Get("program", ""), "copiedAt", IsInteger(copiedAt) ? Integer(copiedAt) : 0, "copyCount", IsInteger(copyCount) ? Integer(copyCount) : 1, "favorite", saved.Get("favorite", 0) ? 1 : 0, "pinned", saved.Get("pinned", 0) ? 1 : 0, "groups", groups is Array ? groups : [], "note", "" saved.Get("note", ""), "secret", "" secret))
      if (isImage)
        clip := this.Clips[this.Clips.Length], clip["image"] := "" saved["image"], clip["width"] := Integer(saved["width"]), clip["height"] := Integer(saved["height"])
      loaded += 1
    }
    this._sort()
    return loaded
  }

  _newId() => "c" this._nextId++

  _removeWhere(matches) {
    removed := 0, index := 1
    while (index <= this.Clips.Length) {
      if (matches(this.Clips[index])) {
        this.Clips.RemoveAt(index)
        removed += 1
      } else
        index += 1
    }
    return removed
  }

  ; Newest first. The two files load one after the other, so their entries mix here. Insertion sort: the parts are sorted already.
  _sort() {
    loop this.Clips.Length - 1 {
      index := A_Index + 1, clip := this.Clips[index]
      while (index > 1 && this.Clips[index - 1]["copiedAt"] < clip["copiedAt"]) {
        this.Clips[index] := this.Clips[index - 1]
        index -= 1
      }
      this.Clips[index] := clip
    }
  }
}
