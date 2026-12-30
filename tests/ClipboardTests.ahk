#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\lib\jsongo.ahk
#Include ..\plugins\Clipboard\SensitiveText.ahk
#Include ..\plugins\Clipboard\ClipboardStore.ahk
#Include ..\plugins\Clipboard\ClipboardFiles.ahk
#Include ..\plugins\Clipboard\ClipboardPanel.ahk
#Include ..\plugins\Clipboard\ClipboardEditor.ahk
#Include ..\plugins\Clipboard\ScreenshotThumb.ahk
#Include ..\plugins\Clipboard\Windows\DataProtection.ahk
#Include ..\plugins\Clipboard\Windows\ClipboardImage.ahk
#Include ..\plugins\Clipboard\Windows\RegionWindow.ahk
#Include ..\plugins\Clipboard\ClipboardImages.ahk
#Include ..\plugins\Clipboard\ImageExports.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(ClipboardTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(ClipboardTests)

; ClipboardPanel.ahk and ClipboardPage.ahk name these classes of WebViewToo. No test makes a window.
class WebViewGui {
}
class WebViewCtrl {
}

; Reverses the text, so a test can see that a file is not plain.
class ClipboardTestProtection {
   static Protect(text) => "x" DllCall("msvcrt\_wcsrev", "Str", text, "Str")
   static Unprotect(text) {
      if (SubStr(text, 1, 1) != "x")
         throw ValueError("Not protected by the test")
      return DllCall("msvcrt\_wcsrev", "Str", SubStr(text, 2), "Str")
   }
}

; Reads no clipboard, shows no window and sends no input. Writes only to a folder of its own in the temp folder and deletes it.
class ClipboardTests {
   Begin() {
      this.directory := A_Temp "\Haribol\tests\clipboard-" DllCall("GetCurrentProcessId") "-" A_TickCount
      DirCreate(this.directory)
      this.store := ClipboardStore()
   }

   End() {
      DirDelete(this.directory, true)
   }

   SecretsAreFound() {
      secrets := Map("Tr0ub4dor&3", "password", "hunter2!", "password", "пароль123!", "password", "ghp_abcdefghijklmnopqrstuvwxyz0123456789", "token", "AKIAIOSFODNN7EXAMPLE", "token", "sk-abcdefghijklmnopqrstuvwx", "token", "4111 1111 1111 1111", "card", "4111-1111-1111-1111", "card", "-----BEGIN OPENSSH PRIVATE KEY-----`nabc`n-----END OPENSSH PRIVATE KEY-----", "key", "a8Kd92LmQp0Zx7TnWq3R", "password")
      for text, kind in secrets
         Yunit.assert(SensitiveText.KindOf(text) = kind, text " gives " SensitiveText.KindOf(text))
   }

   NormalTextIsNotASecret() {
      for text in ["", "hello", "Hello, world!", "two words1!", "https://example.com/a?b=1", "user99@example.com", "C:\Users\me\file1.txt", "file_name-2.txt", "v1.2.3-beta", "getElementById2", "clipboardHistoryManager2024", "name=value1!", "12345678", "1234 5678 9012 3456", "#ff8800", "2026-12-25", "ClipboardStore.KindOf(text1)"]
         Yunit.assert(SensitiveText.KindOf(text) = "", text " gives " SensitiveText.KindOf(text))
   }

   KindsOfText() {
      kinds := Map("https://example.com", "link", "www.example.com/page", "link", "#FF8800", "color", "rgb(10, 20, 30)", "color", "plain words", "text", "function add(a, b) {`n  return a + b;`n}", "code", "First line`nsecond line`nthird line", "text")
      for text, kind in kinds
         Yunit.assert(ClipboardStore.KindOf(text) = kind, text " gives " ClipboardStore.KindOf(text))
   }

   SameTextMovesToTheTop() {
      first := this.store.Add("text", "one", "notepad", "C:\notepad.exe", 100)
      this.store.Add("text", "two", "notepad", "C:\notepad.exe", 200)
      again := this.store.Add("text", "one", "code", "C:\code.exe", 300)
      Yunit.assert(this.store.Clips.Length = 2 && again = first)
      Yunit.assert(this.store.Clips[1]["text"] == "one" && first["copyCount"] = 2 && first["copiedAt"] = 300 && first["source"] = "code")
      ; The comparison is case-sensitive.
      this.store.Add("text", "ONE", "notepad", "", 400)
      Yunit.assert(this.store.Clips.Length = 3)
   }

   LimitKeepsProtectedEntries() {
      loop 6
         this.store.Add("text", "entry " A_Index, "", "", A_Index)
      this.store.Change(this.store.Clips[6]["id"], Map("favorite", 1))
      this.store.Change(this.store.Clips[5]["id"], Map("pinned", true, "note", "keep", "id", "other", "secret", "x"))
      Yunit.assert(this.store.Trim(2) = 2 && this.store.Clips.Length = 4)
      texts := ""
      for clip in this.store.Clips
         texts .= clip["text"] ","
      Yunit.assert(texts == "entry 6,entry 5,entry 2,entry 1,", texts)
      Yunit.assert(this.store.Clips[4]["favorite"] = 1 && this.store.Clips[3]["note"] == "keep" && this.store.Clips[3]["secret"] == "")
      Yunit.assert(this.store.ClearUnprotected(7) = 2 && this.store.Clips.Length = 2)
   }

   UserCanTakeADeleteBackForSomeTime() {
      store := this.store
      texts() {
         joined := ""
         for clip in store.Clips
            joined .= (joined = "" ? "" : " ") clip["text"]
         return joined
      }
      idOf(text) {
         for clip in store.Clips {
            if (clip["text"] == text)
               return clip["id"]
         }
      }
      for entry in [[10, "a"], [20, "b"], [20, "c"], [30, "d"], [40, "e"]]
         store.Add("text", entry[2], "", "", entry[1], entry[2] == "d" ? "password" : "")
      store.Add("image", "Picture 10 x 12", "", "", 50, "manual", {Hash: "h", Width: 10, Height: 12})
      changed := idOf("b"), secretId := idOf("d")
      store.Change(changed, Map("favorite", 1, "note", "n", "groups", ["g"]))
      Yunit.assert(texts() == "Picture 10 x 12 e d c b a", texts())
      ; Two deletes. The second one has a secret, a picture, and two entries of the same time.
      Yunit.assert(store.Delete([idOf("a")], 100) = 1 && store.Delete(["none"], 100) = 0 && store.Delete([], 100) = 0)
      Yunit.assert(store.Delete([idOf("b"), idOf("c"), secretId, idOf("Picture 10 x 12")], 110) = 4)
      last := store.LastDelete()
      Yunit.assert(texts() == "e" && store.Removed.Length = 2 && last["number"] = 2 && last["count"] = 4)
      ; The files do not have the deleted entries, but the picture stays, protected as before.
      images := store.Images()
      Yunit.assert(store.Content(false)["clips"].Length = 1 && store.Content(true)["clips"].Length = 0 && !store.HasSecrets() && images.Count = 1 && images["h"] = true)
      ; A new copy comes in between. The last delete comes back first, each entry at its place with its fields.
      store.Add("text", "f", "", "", 115)
      Yunit.assert(store.Undo(120) = 4 && texts() == "f Picture 10 x 12 e d c b", texts())
      back := store.Find(changed)
      Yunit.assert(back["favorite"] = 1 && back["note"] == "n" && back["groups"].Length = 1 && store.Find(secretId)["secret"] == "password")
      Yunit.assert(store.Undo(130) = 1 && texts() == "f Picture 10 x 12 e d c b a" && store.Undo(130) = 0 && store.LastDelete()["number"] = 0)
      ; After the time a delete cannot come back, and its picture is not wanted any more.
      store.Delete([idOf("Picture 10 x 12")], 200)
      Yunit.assert(!store.ForgetOldDeletes(200 + ClipboardStore.UNDO_SECONDS - 1) && store.ForgetOldDeletes(200 + ClipboardStore.UNDO_SECONDS))
      Yunit.assert(store.Undo(900) = 0 && store.Images().Count = 0)
      store.Delete([idOf("a")], 1000)
      Yunit.assert(store.Undo(1000 + ClipboardStore.UNDO_SECONDS) = 0)
      ; "Delete the history" is one delete, and the protected entry stays. An entry that comes back goes after an entry of the same second that stayed.
      Yunit.assert(store.ClearUnprotected(1100) = 4 && texts() == "b" && store.Undo(1101) = 4 && texts() == "f e d b c", texts())
      ; Only the last deletes stay.
      loop ClipboardStore.UNDO_DELETES + 3 {
         again := store.Add("text", "again", "", "", 2000 + A_Index)
         store.Delete([again["id"]], 2000 + A_Index)
      }
      Yunit.assert(store.Removed.Length = ClipboardStore.UNDO_DELETES && store.Removed[1].Number = 9, store.Removed[1].Number)
   }

   PictureOfADeleteStaysUntilNobodyCanTakeItBack() {
      hash := ClipboardTests._testHash("c"), folder := this.directory "\undo-images"
      images := ClipboardImages(folder, DataProtection)
      images.Save(hash, Buffer(100, 5), true)
      clip := this.store.Add("image", "Picture 10 x 12", "", "", 50, "manual", {Hash: hash, Width: 10, Height: 12})
      this.store.Delete([clip["id"]], 100)
      images.Sync(this.store.Images())
      ; The file stays encrypted, and no plain copy comes.
      Yunit.assert(FileExist(folder "\" hash ".bin") && !FileExist(folder "\" hash ".png"))
      this.store.Undo(110)
      images.Sync(this.store.Images())
      Yunit.assert(this.store.Clips.Length = 1 && images.Read(hash).Size = 100)
      this.store.Delete([clip["id"]], 200)
      this.store.ForgetOldDeletes(200 + ClipboardStore.UNDO_SECONDS)
      images.Sync(this.store.Images())
      Yunit.assert(!FileExist(folder "\" hash ".bin"))
   }

   OldSecretsExpire() {
      this.store.Add("text", "plain", "", "", 100)
      this.store.Add("text", "old secret", "", "", 100, "password")
      kept := this.store.Add("text", "kept secret", "", "", 100, "password")
      this.store.Change(kept["id"], Map("favorite", 1))
      this.store.Add("text", "new secret", "", "", 900, "token")
      Yunit.assert(this.store.Expire(1000, 600) = 1 && this.store.Clips.Length = 3)
      Yunit.assert(!this.store.Remove("none") && this.store.Remove(kept["id"]) && !this.store.Find(kept["id"]))
   }

   TwoFilesKeepAllFields() {
      this.store.Groups := [Map("id", "g1", "name", "Work")]
      this.store.Password := Map("salt", "c2FsdA==", "hash", "aGFzaA==")
      plain := this.store.Add("link", "https://example.com/`"q`"\n", "chrome", "C:\chrome.exe", 100)
      this.store.Change(plain["id"], Map("pinned", 1, "groups", ["g1"], "note", "Заметка"))
      this.store.Add("text", "12345", "notepad", "", 300)
      this.store.Add("text", "Tr0ub4dor&3", "notepad", "", 200, "password")
      files := ClipboardFiles(ClipboardTestProtection)
      historyPath := this.directory "\history.json", secretsPath := this.directory "\secrets.json"
      files.Write(historyPath, this.store.Content(false), false)
      files.Write(secretsPath, this.store.Content(true), true)
      Yunit.assert(InStr(FileRead(historyPath, "UTF-8"), "example.com") && !InStr(FileRead(historyPath, "UTF-8"), "Tr0ub4dor"))
      Yunit.assert(!InStr(FileRead(secretsPath, "UTF-8"), "Tr0ub4dor") && !InStr(FileRead(secretsPath, "UTF-8"), "aGFzaA"))
      loaded := ClipboardStore()
      Yunit.assert(loaded.Load(files.Read(historyPath), false) = 2 && loaded.Load(files.Read(secretsPath), true) = 1)
      Yunit.assert(loaded.Clips.Length = 3 && loaded.Clips[1]["text"] == "12345" && loaded.Clips[2]["secret"] == "password" && loaded.Clips[2]["text"] == "Tr0ub4dor&3")
      link := loaded.Clips[3]
      Yunit.assert(link["text"] == "https://example.com/`"q`"\n" && link["kind"] == "link" && link["pinned"] = 1 && link["groups"][1] == "g1" && link["note"] == "Заметка" && link["program"] == "C:\chrome.exe" && link["copiedAt"] = 100)
      Yunit.assert(loaded.Groups[1]["name"] == "Work" && loaded.Password["hash"] == "aGFzaA==")
      Yunit.assert(loaded.Clips[1]["id"] != loaded.Clips[2]["id"] && loaded.Find(loaded.Clips[2]["id"]) = loaded.Clips[2])
      ; The history can be encrypted too.
      files.Write(historyPath, this.store.Content(false), true)
      Yunit.assert(!InStr(FileRead(historyPath, "UTF-8"), "example.com") && files.Read(historyPath)["clips"].Length = 2)
   }

   BadFilesAreNotLoaded() {
      files := ClipboardFiles(ClipboardTestProtection)
      Yunit.assert(files.Read(this.directory "\none.json") = 0)
      for text in ["", "[1]", "{`"version`":1}", "{`"version`":1,`"protected`":`"other`"}", "{broken"] {
         path := this.directory "\bad.json"
         FileOpen(path, "w", "UTF-8-RAW").Write(text)
         refused := false
         try files.Read(path)
         catch Error
            refused := true
         Yunit.assert(refused, text)
      }
      aside := ClipboardFiles.SetAside(path)
      Yunit.assert(!FileExist(path) && FileExist(aside))
      store := ClipboardStore()
      Yunit.assert(store.Load(Map("clips", [Map("kind", "text"), "x", Map("kind", "text", "text", "ok", "secret", "password", "copiedAt", "bad")]), false) = 1)
      Yunit.assert(store.Clips[1]["secret"] == "" && store.Clips[1]["copiedAt"] = 0 && store.Clips[1]["copyCount"] = 1)
      Yunit.assert(store.Load(Map("clips", [Map("kind", "text", "text", "hidden")]), true) = 1 && store.HasSecrets())
   }

   PanelStaysOnTheWorkArea() {
      workArea := {left: 0, top: 0, right: 1920, bottom: 1040}
      place := ClipboardPanel.PlaceFor({X: 500, Y: 500}, workArea, 1, false, false)
      Yunit.assert(place.Left = 1920 - ClipboardPanel.WIDTH && place.Top = 0 && place.Width = ClipboardPanel.WIDTH && place.Height = 1040)
      place := ClipboardPanel.PlaceFor({X: 500, Y: 300}, workArea, 1.5, true, true)
      Yunit.assert(place.Left = 480 && place.Top = 110 && place.Width = 1440 && place.Height = 930)
      ; Near the corner the panel moves back onto the work area. A panel that is wider than a small monitor gets its width.
      place := ClipboardPanel.PlaceFor({X: 1900, Y: 1000}, workArea, 1, true, false)
      Yunit.assert(place.Left = 1920 - ClipboardPanel.WIDTH && place.Top = 1040 - ClipboardPanel.MOUSE_HEIGHT)
      place := ClipboardPanel.PlaceFor({X: -700, Y: 10}, {left: -800, top: 0, right: 0, bottom: 600}, 1, false, true)
      Yunit.assert(place.Left = -800 && place.Width = 800 && place.Height = 600)
   }

   PictureEntriesHaveTheirOwnLimit() {
      loop 3
         this.store.Add("image", "Picture 10 x 10", "", "", A_Index, "", {Hash: "hash" A_Index, Width: 10, Height: 10})
      this.store.Add("text", "plain", "", "", 4)
      again := this.store.Add("image", "Picture 10 x 10", "", "", 5, "", {Hash: "hash1", Width: 10, Height: 10})
      Yunit.assert(this.store.Clips.Length = 4 && again["copyCount"] = 2)
      Yunit.assert(this.store.Trim(2, "image") = 1 && this.store.Clips.Length = 3)
      again["secret"] := "manual"
      images := this.store.Images()
      Yunit.assert(images.Count = 2 && images["hash1"] && !images["hash3"])
      loaded := ClipboardStore()
      Yunit.assert(loaded.Load(this.store.Content(true), true) = 1 && loaded.Clips[1]["image"] = "hash1" && loaded.Clips[1]["width"] = 10)
      Yunit.assert(loaded.Load(Map("clips", [Map("kind", "image", "text", "no file")]), false) = 0)
   }

   PictureFilesFollowTheEntries() {
      hash := ClipboardTests._testHash("a"), other := ClipboardTests._testHash("b")
      folder := this.directory "\images", plainPath := folder "\" hash ".png", protectedPath := folder "\" hash ".bin"
      bytes := Buffer(1000, 7)
      images := ClipboardImages(folder, DataProtection)
      images.Save(hash, bytes, false)
      Yunit.assert(FileExist(plainPath) && !FileExist(protectedPath) && images.Read(hash).Size = 1000)
      images.Sync(Map(hash, true))
      Yunit.assert(!FileExist(plainPath) && FileExist(protectedPath) && NumGet(images.Read(hash), 999, "UChar") = 7)
      FileAppend("x", folder "\" other ".png")
      ; A picture that no loaded entry named stays.
      images.Sync(Map())
      Yunit.assert(!FileExist(protectedPath) && FileExist(folder "\" other ".png"))
      Yunit.assert(images.Know(other) && !images.Know(hash) && !images.Know("..\" other))
   }

   static _testHash(digit) {
      text := ""
      loop 64
         text .= digit
      return text
   }

   EditedCopiesComeBack() {
      editors := ImageExports.Editors("Paint=mspaint.exe; `"C:\My Tools\edit.exe`";; Empty=")
      Yunit.assert(editors.Length = 2 && editors[1].Name = "Paint" && editors[2].Name = "edit" && editors[2].Program = "C:\My Tools\edit.exe")
      exports := ImageExports(this.directory "\exports")
      first := exports.Add(Buffer(10, 1), "Picture", true), second := exports.Add(Buffer(10, 1), "Picture", false)
      Yunit.assert(first != second && exports.TakeChanged().Length = 0)
      ImageExports.Write(first, Buffer(20, 2))
      changed := exports.TakeChanged()
      Yunit.assert(changed.Length = 1 && changed[1].IsSecret && changed[1].Bytes.Size = 20 && exports.TakeChanged().Length = 0)
      FileDelete(first), FileDelete(second)
      exports.TakeChanged()
      Yunit.assert(!exports.HasWatched)
   }

   PngDataIsRead() {
      ; A red picture of 1 x 1 pixel, then 4 bytes that do not belong to it.
      png := DataProtection._fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==")
      longer := Buffer(png.Size + 4, 0)
      DllCall("RtlMoveMemory", "Ptr", longer, "Ptr", png, "UPtr", png.Size)
      Yunit.assert(ClipboardImage.PngSize(longer.Ptr, longer.Size) = png.Size && ClipboardImage.PngSize(longer.Ptr, png.Size - 1) = 0)
      picture := ClipboardImage.FromBytes(png)
      Yunit.assert(picture.Width = 1 && picture.Height = 1 && ClipboardImages.IsHash(picture.Hash))
      Yunit.assert(InStr(ClipboardImage.Preview(png, 100, 100), "data:image/png;base64,iVBOR") = 1)
      Yunit.assert(ClipboardImage.FromBytes(Buffer(50, 1)) = 0 && ClipboardImage.Preview(Buffer(50, 1), 10, 10) = "")
   }

   EditorResultIsRead() {
      ; The page sends "png|<what>|<Base64>". A red picture of 1 x 1 pixel.
      base64 := "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="
      result := ClipboardEditor.Result("png|copy|" base64)
      Yunit.assert(result.Use == "copy" && result.Base64 == base64)
      for text in ["", "png|copy|", "png|copy", "png|other|" base64, "jpg|copy|" base64, "PNG|done|" base64, base64]
         Yunit.assert(ClipboardEditor.Result(text) = 0, text)
      bytes := ClipboardImage.FromBase64(result.Base64)
      picture := ClipboardImage.FromBytes(bytes)
      Yunit.assert(picture.Width = 1 && picture.Height = 1)
      ; The data address of the picture gives the same bytes back.
      url := ClipboardImage.DataUrl(bytes)
      Yunit.assert(url == "data:image/png;base64," base64 && ClipboardImage.FromBase64(SubStr(url, 23)).Size = bytes.Size)
      Yunit.assert(ClipboardImage.FromBase64("") = 0 && ClipboardImage.FromBase64("not Base64 !") = 0)
   }

   EditorStartsInTheMiddle() {
      place := ClipboardEditor.PlaceFor({left: 0, top: 0, right: 1920, bottom: 1040}, 1)
      Yunit.assert(place.Width = ClipboardEditor.WIDTH && place.Height = ClipboardEditor.HEIGHT && place.Left = (1920 - ClipboardEditor.WIDTH) // 2 && place.Top = (1040 - ClipboardEditor.HEIGHT) // 2)
      ; On a small monitor, or at a large scale, the window takes a part of the work area.
      place := ClipboardEditor.PlaceFor({left: -1280, top: 100, right: 0, bottom: 820}, 1.5)
      Yunit.assert(place.Width = 1152 && place.Height = 648 && place.Left = -1216 && place.Top = 136)
   }

   ThumbCommandsComeFromTheSetting() {
      editors := ImageExports.Editors("Paint=mspaint.exe; GIMP=gimp.exe")
      commands := ScreenshotThumb.Commands("edit, saveAs , EDITOR2,, panel, delete, edit, editor3, editor0, fly, Copy, close, editor1", editors)
      ids := "", labels := ""
      for command in commands
         ids .= command["id"] ",", labels .= command["label"] ","
      Yunit.assert(ids == "edit,saveAs,editor2,panel,delete,copy,close,editor1,", ids)
      Yunit.assert(labels == "Edit,Save as...,Open in GIMP,Show in the clipboard panel,Delete,Copy again,Close,Open in Paint,", labels)
      Yunit.assert(ScreenshotThumb.Commands("", editors).Length = 0 && ScreenshotThumb.Commands("editor1", []).Length = 0)
      Yunit.assert(ScreenshotThumb.EditorNumber("editor2") = 2 && ScreenshotThumb.EditorNumber("edit") = 0 && ScreenshotThumb.EditorNumber("editor") = 0)
   }

   ThumbStaysInItsCorner() {
      workArea := {left: 0, top: 0, right: 1920, bottom: 1040}
      ; A picture of 1920 x 1080 in a box of 248: 140 high. With buttons: 140 + 16 + 6 + 28.
      place := ScreenshotThumb.PlaceFor(workArea, 1, "bottomRight", 1920, 1080, 4)
      Yunit.assert(place.Width = 264 && place.Height = 190 && place.Left = 1920 - 16 - 264 && place.Top = 1040 - 16 - 190)
      place := ScreenshotThumb.PlaceFor(workArea, 1, "topLeft", 1920, 1080, 0)
      Yunit.assert(place.Height = 156 && place.Left = 16 && place.Top = 16)
      ; A high picture and a wide picture stay inside the limits of the picture box.
      Yunit.assert(ScreenshotThumb.PlaceFor(workArea, 1, "bottomLeft", 100, 3000, 0).Height = ScreenshotThumb.PICTURE_MAX + 16)
      Yunit.assert(ScreenshotThumb.PlaceFor(workArea, 1, "topRight", 3000, 20, 0).Height = ScreenshotThumb.PICTURE_MIN + 16)
      ; At 150 % on a second monitor at the left.
      place := ScreenshotThumb.PlaceFor({left: -1280, top: 0, right: 0, bottom: 720}, 1.5, "bottomRight", 1920, 1080, 4)
      Yunit.assert(place.Width = 396 && place.Height = 285 && place.Left = -24 - 396 && place.Top = 720 - 24 - 285)
      ; An unknown corner is the bottom right one. A tiny work area gives a window inside it.
      Yunit.assert(ScreenshotThumb.PlaceFor(workArea, 1, "", 100, 100, 0).Left = 1920 - 16 - 264)
      place := ScreenshotThumb.PlaceFor({left: 0, top: 0, right: 200, bottom: 100}, 1, "bottomRight", 100, 100, 4)
      Yunit.assert(place.Left = 0 && place.Top = 0 && place.Width = 200 && place.Height = 100)
   }

   ThumbWaitsWhileThePointerIsOver() {
      tick := ScreenshotThumb.TICK_MS
      Yunit.assert(ScreenshotThumb.Remaining(6000, false, tick) = 6000 - tick && ScreenshotThumb.Remaining(6000, true, tick) = 6000)
      ; After the pointer leaves, the preview stays a moment.
      Yunit.assert(ScreenshotThumb.Remaining(100, true, tick) = ScreenshotThumb.LEAVE_MS && ScreenshotThumb.Remaining(100, false, tick) <= 0)
   }

   RegionOfADragStaysInsideTheScreens() {
      screens := {left: -1920, top: 0, right: 1920, bottom: 1080}
      region := RegionSelect.Between(400, 250, -100, 50, screens)
      Yunit.assert(region.Left = -100 && region.Top = 50 && region.Width = 500 && region.Height = 200 && RegionSelect.Label(region) == "500 x 200")
      region := RegionSelect.Between(1800, 1000, 5000, 5000, screens)
      Yunit.assert(region.Left = 1800 && region.Top = 1000 && region.Width = 120 && region.Height = 80)
      region := RegionSelect.Between(-5000, -5, -1900, 30, screens)
      Yunit.assert(region.Left = -1920 && region.Top = 0 && region.Width = 20 && region.Height = 30)
      ; A click, a thin drag and a drag outside of the screens take no picture.
      Yunit.assert(!RegionSelect.Between(10, 10, 10, 10, screens) && !RegionSelect.Between(10, 10, 12, 300, screens) && !RegionSelect.Between(10, 10, 300, 12, screens) && !RegionSelect.Between(3000, 10, 4000, 500, screens))
      Yunit.assert(RegionSelect.Between(10, 10, 13, 13, screens).Width = 3)
   }

   RegionSizeTextStaysNearTheRegion() {
      screens := {left: -1920, top: 0, right: 1920, bottom: 1080}
      place := RegionSelect.LabelPlace({Left: 100, Top: 50, Width: 300, Height: 200}, 90, 24, screens)
      Yunit.assert(place.Left = 100 && place.Top = 256)
      ; No room under the region: above it. No room above it too: inside it.
      place := RegionSelect.LabelPlace({Left: 100, Top: 700, Width: 300, Height: 370}, 90, 24, screens)
      Yunit.assert(place.Left = 100 && place.Top = 670)
      place := RegionSelect.LabelPlace({Left: 1900, Top: 0, Width: 20, Height: 1080}, 90, 24, screens)
      Yunit.assert(place.Left = 1830 && place.Top = 6)
      Yunit.assert(RegionSelect.LabelPlace({Left: -1920, Top: 10, Width: 5, Height: 5}, 90, 24, screens).Left = -1920)
   }

   ; The window is not on the screen here. It gets the mouse messages by post.
   RegionWindowGivesTheRegionOfADragAndOfAClick() {
      frame := ScreenFrame()
      Yunit.assert(frame.IsValid && frame.Parts.Length > 0 && frame.Parts[frame.Parts.Length].Kind == "monitor", "the picture of all monitors")
      ; The pointer goes from the first place to the second one, in the places of the window, and the last message ends the selection.
      drag(fromX, fromY, toX, toY, lastMessage) {
         answer := {Region: "none"}
         window := RegionWindow(frame, (region) => answer.Region := region, false)
         if (!window.IsOpen)
            return "not open"
         ; WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_MOUSEMOVE, then the last message. The place is in the window: x in the low word.
         for step in [[0x200, fromX, fromY], [0x201, fromX, fromY], [0x200, toX, toY], [lastMessage, toX, toY]]
            DllCall("PostMessageW", "Ptr", window.Hwnd, "UInt", step[1], "Ptr", 0, "Ptr", step[3] << 16 | step[2])
         loop 200 {
            if (answer.Region != "none")
               break
            Sleep(10)
         }
         window.Cancel()
         return answer.Region
      }
      same(first, second) => IsObject(first) && IsObject(second) && first.Left = second.Left && first.Top = second.Top && first.Width = second.Width && first.Height = second.Height
      region := drag(40, 30, 140, 90, 0x202)
      Yunit.assert(same(region, {Left: frame.Bounds.left + 40, Top: frame.Bounds.top + 30, Width: 100, Height: 60}), IsObject(region) ? region.Left " " region.Top " " region.Width " x " region.Height : String(region))
      picture := frame.Part(region)
      Yunit.assert(IsObject(picture) && picture.Width = 100 && picture.Height = 60 && picture.Bytes.Size > 0)
      ; A click without a drag takes the window or the monitor under the pointer: here the middle of the last monitor.
      monitor := frame.Parts[frame.Parts.Length]
      middleX := monitor.Left + monitor.Width // 2, middleY := monitor.Top + monitor.Height // 2
      under := RegionSelect.PartAt(frame.Parts, middleX, middleY)
      Yunit.assert(same(drag(middleX - frame.Bounds.left, middleY - frame.Bounds.top, middleX - frame.Bounds.left, middleY - frame.Bounds.top, 0x202), under))
      ; WM_RBUTTONUP: the user gives up.
      Yunit.assert(drag(40, 30, 140, 90, 0x205) = 0)
      ; The picture of all monitors, and no picture after Free.
      whole := frame.Part(frame.Whole)
      Yunit.assert(whole.Width = frame.Bounds.right - frame.Bounds.left && whole.Height = frame.Bounds.bottom - frame.Bounds.top)
      frame.Free()
      Yunit.assert(!frame.IsValid && frame.Part(region) = 0)
   }

   PartOfTheScreenUnderThePointerIsTheTopWindowElseTheMonitor() {
      screens := {left: -1920, top: 0, right: 1920, bottom: 1080}
      parts := [{Kind: "window", Left: 100, Top: 100, Width: 300, Height: 200}, {Kind: "window", Left: 0, Top: 0, Width: 800, Height: 600}, {Kind: "monitor", Left: -1920, Top: 0, Width: 1920, Height: 1080}, {Kind: "monitor", Left: 0, Top: 0, Width: 1920, Height: 1080}]
      at(pointX, pointY, kind := "") => (part := RegionSelect.PartAt(parts, pointX, pointY, kind)) ? part.Left " " part.Top " " part.Width " " part.Height : "none"
      Yunit.assert(at(150, 150) == "100 100 300 200" && at(50, 50) == "0 0 800 600" && at(1000, 700) == "0 0 1920 1080" && at(-5, 5) == "-1920 0 1920 1080")
      ; The right and the bottom edge are outside.
      Yunit.assert(at(400, 150) == "0 0 800 600" && at(99, 100) == "0 0 800 600" && at(5000, 5) == "none")
      Yunit.assert(at(150, 150, "monitor") == "0 0 1920 1080" && at(-1, 1079, "monitor") == "-1920 0 1920 1080")
      inside := RegionSelect.Inside({Left: 1900, Top: 1000, Width: 500, Height: 400}, screens)
      Yunit.assert(inside.Left = 1900 && inside.Top = 1000 && inside.Width = 20 && inside.Height = 80 && !RegionSelect.Inside({Left: 1920, Top: 0, Width: 100, Height: 100}, screens))
      ; The page gets places in the picture of all monitors, whose corner is the corner of the screens.
      Yunit.assert(RegionSelect.FrameJson(screens, {Left: -1900, Top: 10, Width: 30, Height: 40}, [parts[1], parts[3]]) == '{"chosen":{"x":20,"y":10,"width":30,"height":40},"areas":[{"kind":"window","x":2020,"y":100,"width":300,"height":200},{"kind":"monitor","x":0,"y":0,"width":1920,"height":1080}]}')
      Yunit.assert(ClipboardEditor.PictureMessage("c1", "data:x") == '{"type":"picture","id":"c1","url":"data:x"}' && ClipboardEditor.PictureMessage("c1", "data:x", '{"a":1}') == '{"type":"picture","id":"c1","url":"data:x","frame":{"a":1}}')
   }

   WindowsEncryptsAndHashes() {
      text := "Секрет `"quoted`" \ line`nnext"
      encrypted := DataProtection.Protect(text)
      Yunit.assert(encrypted != "" && !InStr(encrypted, "quoted") && DataProtection.Unprotect(encrypted) == text)
      refused := false
      try DataProtection.Unprotect("AAAA" SubStr(encrypted, 5))
      catch Error
         refused := true
      Yunit.assert(refused)
      salt := DataProtection.Salt()
      Yunit.assert(StrLen(salt) = 24 && salt !== DataProtection.Salt())
      hash := DataProtection.PasswordHash("пароль", salt)
      Yunit.assert(StrLen(hash) = 44 && hash == DataProtection.PasswordHash("пароль", salt) && hash !== DataProtection.PasswordHash("Пароль", salt) && hash !== DataProtection.PasswordHash("пароль", DataProtection.Salt()))
      ; PBKDF2-HMAC-SHA256 of "password" and "salt" with 1 round is a known value.
      rounds := DataProtection.PASSWORD_ROUNDS
      DataProtection.PASSWORD_ROUNDS := 1
      Yunit.assert(DataProtection.PasswordHash("password", "c2FsdA==") == "Eg+2z/z4syxD5yJSVsT4N6hlSMkszDVICAWYfLcL4Xs=")
      DataProtection.PASSWORD_ROUNDS := rounds
   }
}
