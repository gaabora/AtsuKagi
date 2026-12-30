#Include Clipboard\SensitiveText.ahk
#Include Clipboard\ClipboardStore.ahk
#Include Clipboard\ClipboardFiles.ahk
#Include Clipboard\ClipboardPanel.ahk
#Include Clipboard\ClipboardEditor.ahk
#Include Clipboard\ScreenshotThumb.ahk
#Include Clipboard\ClipboardImages.ahk
#Include Clipboard\ImageExports.ahk
#Include Clipboard\Windows\ClipboardImage.ahk
#Include Clipboard\Windows\ClipboardSystem.ahk
#Include Clipboard\Windows\ScreenFrame.ahk
#Include Clipboard\Windows\RegionWindow.ahk
#Include Clipboard\Windows\DataProtection.ahk

; The clipboard history: records each copied text, picture and file list, takes screenshots, keeps probable secrets in an encrypted file of their own, and pastes an entry from a side panel.
class Clipboard extends AKPlugin {
  static SAVE_DELAY_MS := 1500
  static CLEANUP_MS := 60000
  ; A copy of Haribol itself comes back as a clipboard event within this time.
  static OWN_WRITE_MS := 2000
  ; After a paste the panel that stays open takes the focus again.
  static REFOCUS_MS := 120
  static EDIT_CHECK_MS := 2000
  ; The largest preview in the page, in pixels.
  static PREVIEW_WIDTH := 1000
  static PREVIEW_HEIGHT := 1400
  ; How long a secret entry stays, in seconds, for each value of SecretKeep.
  static KEEP_SECONDS := Map("10m", 600, "1h", 3600, "1d", 86400, "7d", 604800, "30d", 2592000)
  ; The settings that the buttons of the panel change.
  static PANEL_SETTINGS := ["OpenAt", "TwoPanes", "Paused"]
  ; These messages of the page read or change a secret, so they need the password when one is set.
  static SECRET_MESSAGES := ["paste", "copy", "reveal", "image", "open", "saveAs", "edit"]

  __DescribePlugin() {
    return Map(
      "plugin", Map("id", "Clipboard", "title", "Clipboard", "description", "A history of copied texts, pictures and files in a side panel, screenshots, and an encrypted place for passwords", "category", "Utility"),
      "page", Map("description", "Clipboard history, secrets and the panel", "icon", "icons10-copy"),
      "config", [
        Map("key", "Paused", "label", "Pause recording", "description", "New copies are not recorded. The panel still pastes the old entries", "type", "boolean", "control", "checkbox", "default", false, "section", "History"),
        Map("key", "HistoryLimit", "label", "Entries to keep", "description", "Older entries go away. Favorite and pinned entries always stay and do not count", "type", "integer", "control", "range", "default", 500, "validation", Map("min", 50, "max", 2000, "step", 50), "section", "History"),
        Map("key", "ImageLimit", "label", "Pictures to keep", "description", "Pictures need more space on the disk, so they have their own limit. Zero records no pictures except your screenshots. Favorite and pinned ones always stay", "type", "integer", "control", "range", "default", 100, "validation", Map("min", 0, "max", 500, "step", 10), "section", "History"),
        Map("key", "ExcludedPrograms", "label", "Programs without recording", "description", "Program file names with commas between them. A copy from these programs is not recorded. Copies that a program marks as private are never recorded", "type", "string", "default", "KeePass.exe, KeePassXC.exe, 1Password.exe, Bitwarden.exe", "section", "History"),
        Map("key", "EncryptHistory", "label", "Encrypt the history file", "description", "Windows encrypts clipboard-history.json and the pictures for your account: only you on this computer can read them. Without this they are plain files", "type", "boolean", "control", "checkbox", "default", false, "section", "History"),
        Map("key", "DetectSecrets", "label", "Find passwords and keys", "description", "A copy that looks like a password, an access key or a card number becomes a secret entry. The file of the secret entries (clipboard-secrets.json) is always encrypted, and the panel shows such an entry with a lock. You can also mark an entry by hand", "type", "boolean", "control", "checkbox", "default", true, "section", "Secrets"),
        Map("key", "SecretKeep", "label", "Remove secret entries after", "description", "Favorite and pinned entries stay", "type", "string", "control", "select", "options", [Map("value", "10m", "label", "10 minutes"), Map("value", "1h", "label", "1 hour"), Map("value", "1d", "label", "1 day"), Map("value", "7d", "label", "7 days"), Map("value", "30d", "label", "30 days"), Map("value", "never", "label", "Never")], "default", "1d", "section", "Secrets"),
        Map("key", "SecretUnlockMinutes", "label", "Ask for the password again after (minutes)", "description", "Only with a password for the secret entries. Set the password with the lock button of the panel", "type", "integer", "control", "range", "default", 5, "validation", Map("min", 1, "max", 60, "step", 1), "section", "Secrets"),
        Map("key", "ScreenshotAfter", "label", "After a screenshot", "description", "The picture is in the history and on the clipboard in any case", "type", "string", "control", "select", "options", [Map("value", "thumbnail", "label", "Show a small preview with commands"), Map("value", "menu", "label", "Show a menu at the pointer"), Map("value", "edit", "label", "Open in the screenshot editor of Haribol"), Map("value", "editor", "label", "Open in the first program of Picture editors"), Map("value", "panel", "label", "Open the clipboard panel"), Map("value", "nothing", "label", "Nothing more")], "default", "thumbnail", "section", "Screenshots"),
        Map("key", "ThumbnailCommands", "label", "Buttons of the small preview", "description", "Names with commas between them, in the order of the buttons: edit (the screenshot editor of Haribol), copy (copy again), saveAs, editor1 (the first program of Picture editors; editor2 is the second), panel (show in the clipboard panel), delete, close. A click on the picture always opens the screenshot editor", "type", "string", "default", "edit, saveAs, panel, delete", "section", "Screenshots"),
        Map("key", "ThumbnailSeconds", "label", "Small preview stays (seconds)", "description", "The time does not run while the pointer is over the preview", "type", "integer", "control", "range", "default", 6, "validation", Map("min", 2, "max", 60, "step", 1), "section", "Screenshots"),
      Map("key", "ScreenshotFrameMinutes", "label", "Keep the full screen of a screenshot (minutes)", "description", "For this time the screenshot editor can change the part of the screen: the window, the monitor, the whole screen or a new region. The full picture stays only in memory, for the last screenshot. 0: do not keep it", "type", "integer", "control", "range", "default", 10, "validation", Map("min", 0, "max", 120, "step", 1), "section", "Screenshots"),
        Map("key", "ThumbnailCorner", "label", "Small preview place", "description", "A corner of the monitor with the pointer", "type", "string", "control", "select", "options", [Map("value", "bottomRight", "label", "Bottom right"), Map("value", "bottomLeft", "label", "Bottom left"), Map("value", "topRight", "label", "Top right"), Map("value", "topLeft", "label", "Top left")], "default", "bottomRight", "section", "Screenshots"),
        Map("key", "ImageEditors", "label", "Picture editors", "description", "Other programs for pictures. Name=program with semicolons between them, for example: Paint=mspaint.exe; GIMP=C:\Program Files\GIMP\gimp.exe. A program gets a copy. When you save there, the changed picture comes back as a new entry", "type", "string", "default", "Paint=mspaint.exe", "section", "Screenshots"),
        Map("key", "ScreenshotFolder", "label", "Save each screenshot to this folder", "description", "The full path of a folder. Empty: the screenshots are only in the history", "type", "string", "default", "", "section", "Screenshots"),
        Map("key", "OpenAt", "label", "Panel place", "description", "At the right edge of the monitor with the pointer, or next to the pointer", "type", "string", "control", "select", "options", [Map("value", "edge", "label", "Screen edge"), Map("value", "mouse", "label", "Next to the pointer")], "default", "edge", "section", "Panel"),
        Map("key", "TwoPanes", "label", "Two panes", "description", "The list and the details of the selected entry side by side. Ctrl+E in the panel", "type", "boolean", "control", "checkbox", "default", false, "section", "Panel")
      ],
      "actions", [
        Map("action", "ToggleClipboardPanel", "label", "Open or close the clipboard panel", "description", "Enter pastes the selected entry into the window that was active. Ctrl+1 to Ctrl+9 paste by number, Escape closes", "params", []),
        Map("action", "ToggleClipboardRecording", "label", "Pause or continue clipboard recording", "description", "While paused, new copies are not recorded", "params", []),
        Map("action", "TakeScreenshot", "label", "Take a screenshot", "description", "The picture goes to the clipboard and its history, also while recording is paused. The setting After a screenshot decides what comes next", "params", [Map("name", "area", "label", "Area", "description", "region: select a part of the screen; window: the active window; monitor: the monitor with the pointer", "type", "string", "control", "select", "options", [Map("value", "region", "label", "Region"), Map("value", "window", "label", "Active window"), Map("value", "monitor", "label", "Monitor")], "default", "region")])
      ]
    )
  }

  _init() {
    this.__ApplyDefaultConfig()
    this._historyPath := A_ScriptDir "\clipboard-history.json"
    this._secretsPath := A_ScriptDir "\clipboard-secrets.json"
    this._files := ClipboardFiles(DataProtection)
    this._store := ClipboardStore()
    this._images := ClipboardImages(A_ScriptDir "\clipboard-images", DataProtection)
    this._exports := ImageExports(A_Temp "\Haribol\clipboard")
    this._exports.Clean()
    this._editTimer := ObjBindMethod(this, "_takeEdited")
    ; The open region selection, the program that was active when it started, and its picture of the screen.
    this._regionWindow := 0, this._regionSource := 0, this._regionFrame := 0
    ; The picture of all monitors behind the last screenshot as {Frame, Chosen, Id}: a ScreenFrame, the region of the screenshot and its entry. In memory only, for ScreenshotFrameMinutes.
    this._kept := 0
    this._frameTimer := ObjBindMethod(this, "_dropFrame")
    ; The entry whose picture of all monitors the page of the editor has. "" when it has none.
    this._editorFrameId := ""
    this._panel := 0
    this._editor := 0
    ; True while the editor shows a secret picture. Its result is a secret too.
    this._editorSecret := false
    this._thumb := 0
    ; The entry of the screenshot in the small preview.
    this._thumbClipId := ""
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
    if (this._trim() + this._expire())
      this._saveSoon(false), this._saveSoon(true)
    OnClipboardChange(ObjBindMethod(this, "_onClipboardChange"))
    SetTimer(ObjBindMethod(this, "_cleanup"), Clipboard.CLEANUP_MS)
    ; The next run does not know the deletes that the user can still take back, so their pictures go at the end.
    OnExit((*) => (this._store.Removed := [], this._save(), 0))
  }

  OnConfigChanged(key, value) {
    if (key = "HistoryLimit" || key = "ImageLimit") {
      if (this._trim())
        this._saveSoon(false), this._saveSoon(true)
    } else if (key = "EncryptHistory") {
      this._unsaved[false] := true
      this._save()
    } else if (key = "SecretKeep")
      this._cleanup()
    else if (key = "ScreenshotFrameMinutes")
      this._checkFrame()
    else if ((key = "OpenAt" || key = "TwoPanes") && this._panel)
      this._panel.Place(this.Config["OpenAt"] = "mouse", this.Config["TwoPanes"])
    this._postState()
  }

  ToggleClipboardPanel() {
    if (this._panel && this._panel.IsOpen)
      this._panel.Close()
    else
      this._openPanel()
  }

  _openPanel(selectId := "") {
    if (this._isPreparing)
      return
    if (!this._panel) {
      this._isPreparing := true
      try this._panel := ClipboardPanel(ObjBindMethod(this, "_onMessage"), () => this._panel.Close(false), (text) => this.App.outputDebugLine(AKApp.LOG_WARNING, text, Map("source", "Clipboard")))
      finally this._isPreparing := false
    }
    this._panel.IsOpen := true
    this._postState()
    this._panel.Open(this.Config["OpenAt"] = "mouse", this.Config["TwoPanes"], selectId)
  }

  TakeScreenshot(area := "region") {
    ; The preview of the last screenshot must not be in the new one.
    if (this._thumb && this._thumb.IsShown) {
      this._thumb.Hide()
      Sleep(60)
    }
    ; A second hotkey does nothing while the user selects.
    if (this._regionWindow)
      return
    ; The picture of all monitors is made now, before a selection starts. Each screenshot is a part of it.
    this._dropFrame()
    frame := ScreenFrame()
    source := ClipboardSystem.Active()
    if (area != "region") {
      this._finishScreenshot(frame, area = "window" ? frame.Active : RegionSelect.PartAt(frame.Parts, frame.Pointer.X, frame.Pointer.Y, "monitor"), source)
      return
    }
    this._regionSource := source, this._regionFrame := frame
    this._regionWindow := RegionWindow(frame, ObjBindMethod(this, "_onRegion"))
    if (!this._regionWindow.IsOpen) {
      this._regionWindow := 0
      this._onRegion(0)
      this.ShowInfo("The screenshot did not work", "Clipboard", 3000, "warning")
    }
  }

  ; The region selection is done. region is 0 when the user gave up.
  _onRegion(region) {
    this._regionWindow := 0
    frame := this._regionFrame, this._regionFrame := 0
    if (region)
      this._finishScreenshot(frame, region, this._regionSource)
    else if (frame)
      frame.Free()
  }

  ; Cuts the screenshot from the picture of all monitors, puts it on the clipboard and records it.
  _finishScreenshot(frame, region, source) {
    picture := region ? frame.Part(region) : 0
    if (!picture) {
      frame.Free()
      this.ShowInfo("The screenshot did not work", "Clipboard", 3000, "warning")
      return
    }
    this._own(picture.Hash)
    ClipboardImage.ToClipboard(picture.Bytes)
    this._screenshot(picture, source, frame, region)
  }

  ; Forgets the picture of all monitors. A hidden page of the editor forgets its copy too; an open one keeps what the user sees until the window hides.
  _dropFrame() {
    SetTimer(this._frameTimer, 0)
    if (!this._kept)
      return
    this._kept.Frame.Free()
    this._kept := 0
    if (this._editorFrameId != "" && this._editor && !this._editor.IsShown) {
      this._editor.Clear()
      this._editorFrameId := ""
    }
  }

  ; Forgets the picture of all monitors when its entry is gone or the setting says to keep none.
  _checkFrame() {
    if (this._kept && (this.Config["ScreenshotFrameMinutes"] <= 0 || !this._store.Find(this._kept.Id)))
      this._dropFrame()
  }

  ; Records the screenshot and does what the settings say. frame is the picture of all monitors that it came from, region its part.
  _screenshot(picture, source, frame, region) {
    clip := this._addPicture(picture, "Screenshot", source)
    minutes := this.Config["ScreenshotFrameMinutes"]
    if (clip && minutes > 0) {
      this._kept := {Frame: frame, Chosen: region, Id: clip["id"]}
      SetTimer(this._frameTimer, -minutes * 60000)
    } else
      frame.Free()
    if (!clip)
      return
    folder := Trim(this.Config["ScreenshotFolder"])
    if (folder != "") {
      try {
        DirCreate(folder)
        ImageExports.Write(RTrim(folder, "\") "\Screenshot " FormatTime(, "yyyy-MM-dd HH-mm-ss") ".png", picture.Bytes)
      } catch Error as writeError
        this._warn("The screenshot could not be saved to " folder, writeError)
    }
    switch this.Config["ScreenshotAfter"] {
      case "thumbnail": this._showThumb(clip, picture)
      case "menu": this._showPictureMenu(clip)
      case "edit": this._editPicture(clip)
      case "editor": this._openPicture(clip, 1)
      case "panel": (this._panel && this._panel.IsOpen) ? 0 : this._openPanel(clip["id"])
    }
  }

  _showPictureMenu(clip) {
    commands := Menu()
    commands.Add("Edit", this._menuCommand("_editPicture", clip))
    for index, editor in ImageExports.Editors(this.Config["ImageEditors"])
      commands.Add("Open in " StrReplace(editor.Name, "&", "&&"), this._menuCommand("_openPicture", clip, index))
    commands.Add("Open in the default program", this._menuCommand("_openPicture", clip, 0))
    commands.Add("Save as...", this._menuCommand("_savePictureAs", clip))
    commands.Add()
    commands.Add("Show in the clipboard panel", (*) => this._openPanel(clip["id"]))
    commands.Add("Delete", (*) => this._remove([clip["id"]]))
    commands.Show()
  }

  _menuCommand(methodName, params*) => (*) => this.%methodName%(params*)

  ; Opens a copy of the picture. editorNumber 0 is the default program of Windows for PNG files.
  _openPicture(clip, editorNumber) {
    editors := ImageExports.Editors(this.Config["ImageEditors"])
    try {
      path := this._exports.Add(this._images.Read(clip["image"]), "Clipboard " FormatTime(, "yyyy-MM-dd HH-mm-ss"), clip["secret"] != "")
      if (editorNumber >= 1 && editorNumber <= editors.Length)
        Run('"' editors[editorNumber].Program '" "' path '"')
      else
        Run('"' path '"')
      SetTimer(this._editTimer, Clipboard.EDIT_CHECK_MS)
    } catch Error as openError
      this._warn("The picture could not be opened. Check the setting Picture editors", openError)
  }

  _savePictureAs(clip) {
    try this._saveBytesAs(this._images.Read(clip["image"]))
    catch Error as readError
      this._warn("The picture could not be read", readError)
  }

  _saveBytesAs(bytes) {
    path := FileSelect("S16", "Picture " FormatTime(, "yyyy-MM-dd HH-mm-ss") ".png", "Save the picture", "PNG (*.png)")
    if (path = "")
      return false
    try ImageExports.Write(RegExMatch(path, "i)\.png$") ? path : path ".png", bytes)
    catch Error as writeError {
      this._warn("The picture could not be saved", writeError)
      return false
    }
    return true
  }

  ; The small preview of a new screenshot in a corner of the monitor with the pointer. It takes no focus.
  _showThumb(clip, picture) {
    if (!this._thumb) {
      try this._thumb := ScreenshotThumb(ObjBindMethod(this, "_onThumbCommand"), ObjBindMethod(this, "_logWarning"))
      catch Error as windowError {
        this._warn("The small preview could not be made", windowError)
        return
      }
    }
    commands := ScreenshotThumb.Commands(this.Config["ThumbnailCommands"], ImageExports.Editors(this.Config["ImageEditors"]))
    scale := A_ScreenDPI / 96
    place := ScreenshotThumb.PlaceFor(this._pointerWorkArea(), scale, this.Config["ThumbnailCorner"], picture.Width, picture.Height, commands.Length)
    this._thumbClipId := clip["id"]
    this._thumb.Show(ClipboardImage.Preview(picture.Bytes, place.Width, Round(ScreenshotThumb.PICTURE_MAX * scale)), commands, place, this.Config["ThumbnailSeconds"])
  }

  _onThumbCommand(id) {
    clip := this._store.Find(this._thumbClipId)
    this._thumb.Hide()
    if (!clip)
      return
    switch id {
      case "edit": this._editPicture(clip)
      case "copy": this._write(clip)
      case "saveAs": this._savePictureAs(clip)
      case "panel": this._openPanel(clip["id"])
      case "delete": this._remove([clip["id"]])
      default:
        if (editorNumber := ScreenshotThumb.EditorNumber(id))
          this._openPicture(clip, editorNumber)
    }
  }

  _pointerWorkArea() {
    previousMode := A_CoordModeMouse
    CoordMode("Mouse", "Screen")
    MouseGetPos(&pointerX, &pointerY)
    CoordMode("Mouse", previousMode)
    monitors := WindowInfo.Monitors()
    return monitors[Max(1, WindowInfo.MonitorAt(pointerX, pointerY))].workArea
  }

  _logWarning(text) {
    this.App.outputDebugLine(AKApp.LOG_WARNING, text, Map("source", "Clipboard"))
  }

  ; Opens the picture of the entry in the screenshot editor of Haribol. A secret picture needs the password first: then the panel opens and asks for it.
  _editPicture(clip) {
    if (clip["kind"] != "image")
      return
    if (clip["secret"] != "" && !this._isUnlocked()) {
      this._openPanel(clip["id"])
      return
    }
    try {
      ; With the picture of all monitors behind the screenshot the page gets all of it, and the screenshot is its crop.
      kept := (this._kept && this._kept.Id == clip["id"]) ? this._kept : 0
      screen := kept ? kept.Frame.Part(kept.Frame.Whole) : 0
      url := ClipboardImage.DataUrl(screen ? screen.Bytes : this._images.Read(clip["image"]))
      if (!this._editor)
        this._editor := ClipboardEditor(ObjBindMethod(this, "_onEditorResult"), ObjBindMethod(this, "_onEditorClosed"), ObjBindMethod(this, "_logWarning"))
      this._editorSecret := clip["secret"] != ""
      this._editorFrameId := screen ? clip["id"] : ""
      this._editor.Open(clip["id"], url, this._pointerWorkArea(), screen ? RegionSelect.FrameJson(kept.Frame.Bounds, kept.Chosen, kept.Frame.Parts) : "")
    } catch Error as openError
      this._warn("The picture could not be opened in the screenshot editor", openError)
  }

  ; The result of the editor. "done" and "copy" store it as a new entry and put it on the clipboard; the entry of the first picture stays. "saveAs" writes a file.
  _onEditorResult(use, base64) {
    bytes := ClipboardImage.FromBase64(base64)
    picture := bytes ? ClipboardImage.FromBytes(bytes) : 0
    if (!picture) {
      this._editor.Notice("The result could not be read")
      return
    }
    if (use = "saveAs") {
      this._editor.OwnDialogs()
      if (this._saveBytesAs(picture.Bytes))
        this._editor.Notice("Saved")
      return
    }
    if (!this._addPicture(picture, "Edited picture", {Name: "", Path: ""}, this._editorSecret ? "manual" : ""))
      return
    this._own(picture.Hash)
    isCopied := ClipboardImage.ToClipboard(picture.Bytes)
    if (use = "done")
      this._editor.Close()
    else
      this._editor.Notice(isCopied ? "Copied. The result is also in the clipboard history" : "The result is in the clipboard history, but the clipboard is busy")
  }

  ; The page forgets a secret picture when the window hides, and a picture of all monitors that Haribol does not keep any more. After "done" it forgets its picture by itself.
  _onEditorClosed() {
    isFrameGone := this._editorFrameId != "" && !(this._kept && this._kept.Id == this._editorFrameId)
    if (this._editorSecret || isFrameGone) {
      this._editor.Clear()
      this._editorFrameId := ""
    }
    this._editorSecret := false
  }

  ; A copy that an editor saved comes back as a new entry.
  _takeEdited() {
    for changed in this._exports.TakeChanged() {
      if (picture := ClipboardImage.FromBytes(changed.Bytes))
        this._addPicture(picture, "Edited picture", {Name: "", Path: ""}, changed.IsSecret ? "manual" : "")
    }
    if (!this._exports.HasWatched)
      SetTimer(this._editTimer, 0)
  }

  ; Records a picture. Returns the entry, or 0 when the file could not be written.
  _addPicture(picture, caption, source, secret := "") {
    try this._images.Save(picture.Hash, picture.Bytes, secret != "" || this.Config["EncryptHistory"])
    catch Error as writeError {
      this._warn("The picture could not be saved in the history", writeError)
      return 0
    }
    clip := this._store.Add("image", caption " " picture.Width " x " picture.Height, source.Name, source.Path, Clipboard.Now(), secret, picture)
    this._trim()
    this._changed()
    return clip
  }

  _warn(text, thrown) {
    this.App.outputDebugLine(AKApp.LOG_WARNING, text ": " thrown.Message, Map("source", "Clipboard"))
    this.ShowInfo(text, "Clipboard", 6000, "warning")
  }

  ; Returns the number of removed entries.
  _trim() => this._store.Trim(this.Config["HistoryLimit"]) + this._store.Trim(Max(1, this.Config["ImageLimit"]), "image")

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
    ; 1: the clipboard has text or files. 2: other data, for example a picture.
    if (dataType = 2) {
      this._onPicture()
      return
    }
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
    this._trim()
    ; The limit can remove an entry of the other file.
    this._saveSoon(false), this._saveSoon(true)
    this._postState()
  }

  _onPicture() {
    if (this.Config["Paused"] || !this.Config["ImageLimit"] || ClipboardSystem.IsPrivate())
      return
    source := ClipboardSystem.Source()
    if (ArrayContains(Clipboard.ProgramNames(this.Config["ExcludedPrograms"]), StrLower(source.Name)))
      return
    picture := ClipboardImage.FromClipboard()
    if (!picture)
      return
    if (this._ownText == picture.Hash && A_TickCount < this._ownUntil) {
      this._ownText := ""
      return
    }
    this._addPicture(picture, "Picture", source)
  }

  ; Runs each minute: removes old secret entries, and forgets the deletes that are too old to take back. The pictures of those go with the save.
  _cleanup() {
    isForgotten := this._store.ForgetOldDeletes(Clipboard.Now())
    if (this._expire() || isForgotten) {
      this._checkFrame()
      this._saveSoon(true)
      this._postState()
    }
  }

  ; Takes the last delete of the user back. The cleanup of old secrets and the limits work at once, so the undo brings back nothing that they remove.
  _undo() {
    if (!this._store.Undo(Clipboard.Now()))
      return
    this._expire()
    this._trim()
    this._changed()
  }

  _expire() => Clipboard.KEEP_SECONDS.Has(this.Config["SecretKeep"]) ? this._store.Expire(Clipboard.Now(), Clipboard.KEEP_SECONDS[this.Config["SecretKeep"]]) : 0

  _load(path, isSecret) {
    try {
      content := this._files.Read(path)
      if (content)
        this._store.Load(content, isSecret)
      ; An entry without its picture file is of no use.
      for clip in this._store.Clips.Clone() {
        if (clip["kind"] = "image" && !this._images.Know(clip["image"]))
          this._store.Remove(clip["id"])
      }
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
    wanted := this._store.Images()
    if (this.Config["EncryptHistory"]) {
      for hash in wanted
        wanted[hash] := true
    }
    try this._images.Sync(wanted)
    catch Error as syncError
      this.App.outputDebugLine(AKApp.LOG_ERROR, "The folder of the clipboard pictures could not be updated: " syncError.Message, Map("source", "Clipboard"))
  }

  ; The entries for the page. A secret entry goes without its text.
  _postState() {
    if (!this._panel || !this._panel.IsOpen)
      return
    clips := [], programs := [], editors := []
    for editor in ImageExports.Editors(this.Config["ImageEditors"])
      editors.Push(editor.Name)
    for clip in this._store.Clips {
      shown := clip.Clone()
      if (clip["secret"] != "")
        shown["text"] := "", shown["length"] := StrLen(clip["text"])
      clips.Push(shown)
      programs.Push(clip["program"])
    }
    settings := Map("openAt", this.Config["OpenAt"], "twoPanes", this.Config["TwoPanes"] ? 1 : 0, "paused", this.Config["Paused"] ? 1 : 0, "keepOpen", this._panel.KeepOpen ? 1 : 0, "hasPassword", this._store.Password ? 1 : 0, "unlocked", this._isUnlocked() ? 1 : 0, "editors", editors)
    this._panel.Post("state", "clips", clips, "groups", this._store.Groups, "settings", settings, "undo", this._store.LastDelete())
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
      case "copy": clip ? this._write(clip) : 0
      case "image": clip ? this._postPicture(clip) : 0
      case "open", "saveAs":
        if (!clip || clip["kind"] != "image")
          return
        this._panel.Close(false)
        type = "open" ? this._openPicture(clip, message.Get("editor", 0)) : this._savePictureAs(clip)
      case "edit":
        if (!clip || clip["kind"] != "image")
          return
        this._panel.Close(false)
        this._editPicture(clip)
      case "reveal": clip ? this._panel.Post("secret", "id", id, "text", clip["text"]) : 0
      case "update": this._update(clip, message.Get("fields", 0))
      case "remove": this._remove(message.Get("ids", 0))
      case "clear": this._changed(this._store.ClearUnprotected(Clipboard.Now()))
      case "undo": this._undo()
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
    this._checkFrame()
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

  ; A delete of the user. The user can take it back (_undo).
  _remove(ids) {
    if (ids is Array)
      this._changed(this._store.Delete(ids, Clipboard.Now()))
  }

  _setGroups(groups) {
    if (!(groups is Array))
      return
    this._store.Groups := groups
    this._changed()
  }

  _postPicture(clip) {
    if (clip["kind"] != "image")
      return
    url := ""
    try url := ClipboardImage.Preview(this._images.Read(clip["image"]), Clipboard.PREVIEW_WIDTH, Clipboard.PREVIEW_HEIGHT)
    this._panel.Post("image", "id", clip["id"], "url", url)
  }

  ; Puts the entry on the clipboard, or the changed text of it. False when it did not work.
  _write(clip, text := "") {
    if (clip["kind"] = "image" && text = "") {
      try {
        this._own(clip["image"])
        return ClipboardImage.ToClipboard(this._images.Read(clip["image"]))
      } catch Error as readError {
        this._warn("The picture could not be read", readError)
        return false
      }
    }
    this._own(text != "" ? text : clip["text"])
    ClipboardSystem.Write(text != "" ? "text" : clip["kind"], text != "" ? text : clip["text"])
    return true
  }

  ; The clipboard event with this text, or with the picture of this hash, comes from Haribol: it is not a new copy.
  _own(content) {
    this._ownText := content, this._ownUntil := A_TickCount + Clipboard.OWN_WRITE_MS
  }

  ; text is the changed text of "Paste as", or "".
  _paste(clip, text) {
    if (!this._write(clip, text))
      return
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
