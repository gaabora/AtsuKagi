#Include Clipboard\SensitiveText.ahk
#Include Clipboard\ClipboardStore.ahk
#Include Clipboard\ClipboardFiles.ahk
#Include Clipboard\ClipboardPanel.ahk
#Include Clipboard\Windows\ClipboardSystem.ahk
#Include Clipboard\Windows\DataProtection.ahk

; The clipboard history: records each copied text and file list, keeps probable secrets in an encrypted file of their own, and pastes an entry from a side panel.
class Clipboard extends AKPlugin {
  static SAVE_DELAY_MS := 1500
  static CLEANUP_MS := 60000
  ; A copy of Haribol itself comes back as a clipboard event within this time.
  static OWN_WRITE_MS := 2000
  ; After a paste the panel that stays open takes the focus again.
  static REFOCUS_MS := 120
  ; How long a secret entry stays, in seconds, for each value of SecretKeep.
  static KEEP_SECONDS := Map("10m", 600, "1h", 3600, "1d", 86400, "7d", 604800, "30d", 2592000)
  ; The settings that the buttons of the panel change.
  static PANEL_SETTINGS := ["OpenAt", "TwoPanes", "Paused"]
  ; These messages of the page read or change a secret, so they need the password when one is set.
  static SECRET_MESSAGES := ["paste", "copy", "reveal"]

  __DescribePlugin() {
    return Map(
      "plugin", Map("id", "Clipboard", "title", "Clipboard", "description", "A history of copied texts and files in a side panel, with an encrypted place for passwords", "category", "Utility"),
      "page", Map("description", "Clipboard history, secrets and the panel", "icon", "icons10-copy"),
      "config", [
        Map("key", "Paused", "label", "Pause recording", "description", "New copies are not recorded. The panel still pastes the old entries", "type", "boolean", "control", "checkbox", "default", false, "section", "History"),
        Map("key", "HistoryLimit", "label", "Entries to keep", "description", "Older entries go away. Favorite and pinned entries always stay and do not count", "type", "integer", "control", "range", "default", 500, "validation", Map("min", 50, "max", 2000, "step", 50), "section", "History"),
        Map("key", "ExcludedPrograms", "label", "Programs without recording", "description", "Program file names with commas between them. A copy from these programs is not recorded. Copies that a program marks as private are never recorded", "type", "string", "default", "KeePass.exe, KeePassXC.exe, 1Password.exe, Bitwarden.exe", "section", "History"),
        Map("key", "EncryptHistory", "label", "Encrypt the history file", "description", "Windows encrypts clipboard-history.json for your account: only you on this computer can read it. Without this the file is plain text", "type", "boolean", "control", "checkbox", "default", false, "section", "History"),
        Map("key", "DetectSecrets", "label", "Find passwords and keys", "description", "A copy that looks like a password, an access key or a card number becomes a secret entry. The file of the secret entries (clipboard-secrets.json) is always encrypted, and the panel shows such an entry with a lock. You can also mark an entry by hand", "type", "boolean", "control", "checkbox", "default", true, "section", "Secrets"),
        Map("key", "SecretKeep", "label", "Remove secret entries after", "description", "Favorite and pinned entries stay", "type", "string", "control", "select", "options", [Map("value", "10m", "label", "10 minutes"), Map("value", "1h", "label", "1 hour"), Map("value", "1d", "label", "1 day"), Map("value", "7d", "label", "7 days"), Map("value", "30d", "label", "30 days"), Map("value", "never", "label", "Never")], "default", "1d", "section", "Secrets"),
        Map("key", "SecretUnlockMinutes", "label", "Ask for the password again after (minutes)", "description", "Only with a password for the secret entries. Set the password with the lock button of the panel", "type", "integer", "control", "range", "default", 5, "validation", Map("min", 1, "max", 60, "step", 1), "section", "Secrets"),
        Map("key", "OpenAt", "label", "Panel place", "description", "At the right edge of the monitor with the pointer, or next to the pointer", "type", "string", "control", "select", "options", [Map("value", "edge", "label", "Screen edge"), Map("value", "mouse", "label", "Next to the pointer")], "default", "edge", "section", "Panel"),
        Map("key", "TwoPanes", "label", "Two panes", "description", "The list and the details of the selected entry side by side. Ctrl+E in the panel", "type", "boolean", "control", "checkbox", "default", false, "section", "Panel")
      ],
      "actions", [
        Map("action", "ToggleClipboardPanel", "label", "Open or close the clipboard panel", "description", "Enter pastes the selected entry into the window that was active. Ctrl+1 to Ctrl+9 paste by number, Escape closes", "params", []),
        Map("action", "ToggleClipboardRecording", "label", "Pause or continue clipboard recording", "description", "While paused, new copies are not recorded", "params", [])
      ]
    )
  }

  _init() {
    this.__ApplyDefaultConfig()
    this._historyPath := A_ScriptDir "\clipboard-history.json"
    this._secretsPath := A_ScriptDir "\clipboard-secrets.json"
    this._files := ClipboardFiles(DataProtection)
    this._store := ClipboardStore()
    this._panel := 0
    this._isPreparing := false
    this._ownText := "", this._ownUntil := 0
    this._unlockedUntil := 0, this._wrongCount := 0, this._retryAt := 0
    ; Which file has changes that are not saved: 1 the history, 2 the secrets.
    this._unsaved := Map()
    ; A file that could not be read is not replaced in this run.
    this._blocked := Map()
    this._saveTimer := ObjBindMethod(this, "_save")
    this._load(this._historyPath, false)
    this._load(this._secretsPath, true)
    if (this._store.Trim(this.Config["HistoryLimit"]) + this._expire())
      this._saveSoon(false), this._saveSoon(true)
    OnClipboardChange(ObjBindMethod(this, "_onClipboardChange"))
    SetTimer(ObjBindMethod(this, "_cleanup"), Clipboard.CLEANUP_MS)
    OnExit((*) => (this._save(), 0))
  }

  OnConfigChanged(key, value) {
    if (key = "HistoryLimit" && this._store.Trim(value))
      this._saveSoon(false), this._saveSoon(true)
    else if (key = "EncryptHistory") {
      this._unsaved[false] := true
      this._save()
    } else if (key = "SecretKeep")
      this._cleanup()
    else if ((key = "OpenAt" || key = "TwoPanes") && this._panel)
      this._panel.Place(this.Config["OpenAt"] = "mouse", this.Config["TwoPanes"])
    this._postState()
  }

  ToggleClipboardPanel() {
    if (this._isPreparing)
      return
    if (!this._panel) {
      this._isPreparing := true
      try this._panel := ClipboardPanel(ObjBindMethod(this, "_onMessage"), () => this._panel.Close(false))
      finally this._isPreparing := false
    }
    if (this._panel.IsOpen) {
      this._panel.Close()
      return
    }
    this._panel.IsOpen := true
    this._postState()
    this._panel.Open(this.Config["OpenAt"] = "mouse", this.Config["TwoPanes"])
  }

  ToggleClipboardRecording() {
    this.App.SavePluginSetting("Clipboard", "Paused", jsongo.Stringify(this.Config["Paused"] ? 0 : 1))
    this.ShowInfo(this.Config["Paused"] ? "Clipboard recording is paused" : "Clipboard recording is on", "Clipboard", 2000)
  }

  static Now() => DateDiff(A_NowUTC, "19700101000000", "Seconds")

  ; The names in the setting ExcludedPrograms, in lower case and without ".exe".
  static ProgramNames(setting) {
    names := []
    for name in StrSplit(setting, ",", " `t") {
      if (name != "")
        names.Push(StrLower(RegExReplace(name, "i)\.exe$")))
    }
    return names
  }

  _onClipboardChange(dataType) {
    ; 1: the clipboard has text or files.
    if (dataType != 1 || this.Config["Paused"])
      return
    captured := ClipboardSystem.Read()
    if (!captured)
      return
    ; A paste or a copy from the panel.
    if (this._ownText != "" && captured.Text == this._ownText && A_TickCount < this._ownUntil) {
      this._ownText := ""
      return
    }
    source := ClipboardSystem.Source()
    if (ArrayContains(Clipboard.ProgramNames(this.Config["ExcludedPrograms"]), StrLower(source.Name)))
      return
    kind := captured.Kind = "file" ? "file" : ClipboardStore.KindOf(captured.Text)
    secret := (kind != "file" && this.Config["DetectSecrets"]) ? SensitiveText.KindOf(captured.Text) : ""
    clip := this._store.Add(kind, captured.Text, source.Name, source.Path, Clipboard.Now(), secret)
    this._store.Trim(this.Config["HistoryLimit"])
    ; The limit can remove an entry of the other file.
    this._saveSoon(false), this._saveSoon(true)
    this._postState()
  }

  ; Runs each minute: removes old secret entries.
  _cleanup() {
    if (this._expire()) {
      this._saveSoon(true)
      this._postState()
    }
  }

  _expire() => Clipboard.KEEP_SECONDS.Has(this.Config["SecretKeep"]) ? this._store.Expire(Clipboard.Now(), Clipboard.KEEP_SECONDS[this.Config["SecretKeep"]]) : 0

  _load(path, isSecret) {
    try {
      content := this._files.Read(path)
      if (content)
        this._store.Load(content, isSecret)
    } catch Error as readError {
      asidePath := ""
      try asidePath := ClipboardFiles.SetAside(path)
      catch
        this._blocked[isSecret] := true
      this.App.outputDebugLine(AKApp.LOG_ERROR, "The clipboard file " path " could not be read: " readError.Message (asidePath ? ". It has the name " asidePath " now" : ". It is not replaced in this run"), Map("source", "Clipboard"))
      try this.ShowWarning("A clipboard history file could not be read. Open Logs for details.", "Clipboard")
    }
  }

  _saveSoon(isSecret) {
    this._unsaved[isSecret] := true
    SetTimer(this._saveTimer, -Clipboard.SAVE_DELAY_MS)
  }

  _save() {
    SetTimer(this._saveTimer, 0)
    for isSecret, path in Map(false, this._historyPath, true, this._secretsPath) {
      if (!this._unsaved.Has(isSecret) || this._blocked.Has(isSecret))
        continue
      this._unsaved.Delete(isSecret)
      ; The first secret makes the file of the secrets.
      if (isSecret && !FileExist(path) && !this._store.HasSecrets() && !this._store.Password)
        continue
      try this._files.Write(path, this._store.Content(isSecret), isSecret || this.Config["EncryptHistory"])
      catch Error as writeError
        this.App.outputDebugLine(AKApp.LOG_ERROR, "The clipboard file " path " could not be saved: " writeError.Message, Map("source", "Clipboard"))
    }
  }

  ; The entries for the page. A secret entry goes without its text.
  _postState() {
    if (!this._panel || !this._panel.IsOpen)
      return
    clips := [], programs := []
    for clip in this._store.Clips {
      shown := clip.Clone()
      if (clip["secret"] != "")
        shown["text"] := "", shown["length"] := StrLen(clip["text"])
      clips.Push(shown)
      programs.Push(clip["program"])
    }
    settings := Map("openAt", this.Config["OpenAt"], "twoPanes", this.Config["TwoPanes"] ? 1 : 0, "paused", this.Config["Paused"] ? 1 : 0, "keepOpen", this._panel.KeepOpen ? 1 : 0, "hasPassword", this._store.Password ? 1 : 0, "unlocked", this._isUnlocked() ? 1 : 0)
    this._panel.Post("state", "clips", clips, "groups", this._store.Groups, "settings", settings)
    this._panel.PostIcons(programs)
  }

  _isUnlocked() => !this._store.Password || A_TickCount < this._unlockedUntil

  _onMessage(message) {
    type := message["type"], id := message.Get("id", "")
    clip := id != "" ? this._store.Find(id) : 0
    ; With a password, a secret opens only after the page sends the password ("unlock") and repeats the message.
    needsSecret := clip && clip["secret"] != "" && (ArrayContains(Clipboard.SECRET_MESSAGES, type) || type = "update" && Clipboard._touchesSecret(message))
    if (needsSecret && !this._isUnlocked()) {
      this._panel.Post("locked", "then", message, "wrong", 0)
      return
    }
    switch type {
      case "close": this._panel.Close()
      case "paste": clip ? this._paste(clip, message.Get("text", "")) : 0
      case "copy": clip ? this._write(clip["kind"], clip["text"]) : 0
      case "reveal": clip ? this._panel.Post("secret", "id", id, "text", clip["text"]) : 0
      case "update": this._update(clip, message.Get("fields", 0))
      case "remove": this._remove(message.Get("ids", 0))
      case "clear": this._changed(this._store.ClearUnprotected())
      case "groups": this._setGroups(message.Get("groups", 0))
      case "setting": ArrayContains(Clipboard.PANEL_SETTINGS, message.Get("key", "")) ? this.App.SavePluginSetting("Clipboard", message["key"], jsongo.Stringify(message.Get("value", ""))) : 0
      case "settings":
        this._panel.Close(false)
        this.App.GUI.ShowSettings("plugin-Clipboard")
      case "keepOpen": this._panel.KeepOpen := message.Get("value", 0) ? true : false
      case "unlock": this._unlock(message.Get("password", ""), message.Get("then", 0))
      case "lock":
        this._unlockedUntil := 0
        this._postState()
      case "password": this._setPassword(message.Get("current", ""), message.Get("next", ""))
    }
  }

  ; True for a change of the text of an entry, or of its secret mark.
  static _touchesSecret(message) {
    fields := message.Get("fields", 0)
    return fields is Map && (fields.Has("text") || fields.Has("secret"))
  }

  _changed(count := 1) {
    if (!count)
      return
    this._saveSoon(false), this._saveSoon(true)
    this._postState()
  }

  _update(clip, fields) {
    if (!clip || !(fields is Map))
      return
    this._store.Change(clip["id"], fields)
    if (fields.Has("secret"))
      clip["secret"] := fields["secret"] ? (clip["secret"] != "" ? clip["secret"] : "manual") : ""
    this._changed()
  }

  _remove(ids) {
    if (!(ids is Array))
      return
    count := 0
    for id in ids
      count += this._store.Remove(id)
    this._changed(count)
  }

  _setGroups(groups) {
    if (!(groups is Array))
      return
    this._store.Groups := groups
    this._changed()
  }

  ; Puts the entry on the clipboard. The clipboard event that follows is not a new copy.
  _write(kind, text) {
    this._ownText := text, this._ownUntil := A_TickCount + Clipboard.OWN_WRITE_MS
    ClipboardSystem.Write(kind, text)
  }

  ; text is the changed text of "Paste as", or "".
  _paste(clip, text) {
    this._write(text != "" ? "text" : clip["kind"], text != "" ? text : clip["text"])
    target := this._panel.Target
    if (!this._panel.KeepOpen)
      this._panel.Close(false)
    if (!ClipboardSystem.PasteInto(target))
      this.ShowInfo("The entry is on the clipboard. Paste it with Ctrl+V", "Clipboard", 3000)
    else if (this._panel.KeepOpen)
      SetTimer(() => this._panel.IsOpen ? this._panel.Focus() : 0, -Clipboard.REFOCUS_MS)
  }

  ; Each wrong password makes the wait before the next try longer, up to 30 seconds.
  _unlock(password, then) {
    if (!this._store.Password) {
      this._postState()
      return
    }
    isWaiting := A_TickCount < this._retryAt
    if (isWaiting || !this._isPassword(password)) {
      if (!isWaiting) {
        this._wrongCount += 1
        this._retryAt := A_TickCount + Min(30000, 500 * 2 ** this._wrongCount)
      }
      this._panel.Post("locked", "then", then is Map ? then : "", "wrong", 1, "waitMs", Max(0, this._retryAt - A_TickCount))
      return
    }
    this._wrongCount := 0, this._retryAt := 0
    this._unlockedUntil := A_TickCount + this.Config["SecretUnlockMinutes"] * 60000
    this._postState()
    if (then is Map && then.Has("type") && then["type"] != "unlock")
      this._onMessage(then)
  }

  ; The hashes are Base64, so the comparison is case-sensitive.
  _isPassword(password) => password != "" && DataProtection.PasswordHash(password, this._store.Password["salt"]) == this._store.Password["hash"]

  ; Sets, changes or removes (next is "") the password. A change needs the current password.
  _setPassword(current, next) {
    saved := this._store.Password
    if (saved && (A_TickCount < this._retryAt || !this._isPassword(current))) {
      this._panel.Post("passwordResult", "ok", 0)
      return
    }
    if (next = "")
      this._store.Password := 0
    else {
      salt := DataProtection.Salt()
      this._store.Password := Map("salt", salt, "hash", DataProtection.PasswordHash(next, salt))
    }
    this._unlockedUntil := next = "" ? 0 : A_TickCount + this.Config["SecretUnlockMinutes"] * 60000
    this._unsaved[true] := true
    this._save()
    this._panel.Post("passwordResult", "ok", 1)
    this._postState()
  }
}
