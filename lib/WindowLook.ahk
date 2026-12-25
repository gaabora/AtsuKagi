#Include LayeredPaint.ahk
#Include AtomicFile.ahk

; The icons of windows, also large ones for the dock.
class WindowIcons {
  static _large := Map()   ; program path -> icon of 48 pixels, kept for the life of the program

  ; The icon of the window, or of its program when large is true and the program has one. 0 when there is none.
  static Of(windowHwnd, large:=false) {
    if (large) {
      try {
        path := WinGetProcessPath(windowHwnd)
        ; A window of a store app belongs to ApplicationFrameHost: its own icon is the right one.
        if (!InStr(path, "ApplicationFrameHost")) {
          icon := WindowIcons.OfProgram(path)
          if (icon)
            return icon
        }
      }
    }
    ; WM_GETICON, large. SMTO_ABORTIFHUNG.
    DllCall("SendMessageTimeoutW", "Ptr", windowHwnd, "UInt", 0x7F, "Ptr", 1, "Ptr", 0, "UInt", 2, "UInt", 30, "Ptr*", &icon := 0)
    return icon ? icon : DllCall("GetClassLongPtrW", "Ptr", windowHwnd, "Int", -14, "Ptr")
  }

  ; A Windows icon (0 for the default one) as a PNG data address of size x size pixels, for a web page.
  static Url(icon, size) {
    LayeredPaint.Start()
    static pngEncoder := (DllCall("ole32\CLSIDFromString", "Str", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", classId := Buffer(16)), classId)
    if (!icon)
      icon := DllCall("LoadIconW", "Ptr", 0, "Ptr", 32512, "Ptr")
    ; GDI+ loses the transparency of modern icons, so Windows draws the icon. Old icons have no transparency in their pixels: GDI+ is right for them.
    info := Buffer(40, 0)
    NumPut("UInt", 40, "Int", size, "Int", -size, "UShort", 1, "UShort", 32, info)
    dc := DllCall("CreateCompatibleDC", "Ptr", 0, "Ptr")
    picture := DllCall("CreateDIBSection", "Ptr", dc, "Ptr", info, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    previous := DllCall("SelectObject", "Ptr", dc, "Ptr", picture, "Ptr")
    DllCall("DrawIconEx", "Ptr", dc, "Int", 0, "Int", 0, "Ptr", icon, "Int", size, "Int", size, "UInt", 0, "Ptr", 0, "UInt", 3)
    DllCall("GdiFlush")
    hasAlpha := false
    loop size * size
      hasAlpha := NumGet(bits, A_Index * 4 - 1, "UChar")
    until hasAlpha
    if (hasAlpha)
      DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", size, "Int", size, "Int", size * 4, "Int", 0xE200B, "Ptr", bits, "Ptr*", &bitmap := 0)
    else
      DllCall("gdiplus\GdipCreateBitmapFromHICON", "Ptr", icon, "Ptr*", &bitmap := 0)
    stream := DllCall("shlwapi\SHCreateMemStream", "Ptr", 0, "UInt", 0, "Ptr")
    DllCall("gdiplus\GdipSaveImageToStream", "Ptr", bitmap, "Ptr", stream, "Ptr", pngEncoder, "Ptr", 0)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
    DllCall("SelectObject", "Ptr", dc, "Ptr", previous)
    DllCall("DeleteObject", "Ptr", picture)
    DllCall("DeleteDC", "Ptr", dc)
    ; IStream: Seek to the end gives the length, then Read from the start.
    ComCall(5, stream, "Int64", 0, "UInt", 2, "UInt64*", &length := 0)
    ComCall(5, stream, "Int64", 0, "UInt", 0, "Ptr", 0)
    data := Buffer(length)
    ComCall(3, stream, "Ptr", data, "UInt", length, "Ptr", 0)
    ObjRelease(stream)
    ; CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF.
    DllCall("crypt32\CryptBinaryToStringW", "Ptr", data, "UInt", length, "UInt", 0x40000001, "Ptr", 0, "UInt*", &characters := 0)
    text := Buffer(characters * 2)
    DllCall("crypt32\CryptBinaryToStringW", "Ptr", data, "UInt", length, "UInt", 0x40000001, "Ptr", text, "UInt*", &characters)
    return "data:image/png;base64," StrGet(text, "UTF-16")
  }

  ; The 48 pixel icon of a program by the full path of its file, also without an open window: the icon that Explorer shows (SHIL_EXTRALARGE). Kept for the life of the program; the caller must not destroy it. 0 when there is none.
  static OfProgram(path) {
    if (WindowIcons._large.Has(path))
      return WindowIcons._large[path]
    icon := 0
    fileInfo := Buffer(696, 0)
    ; SHGFI_SYSICONINDEX.
    if (DllCall("shell32\SHGetFileInfoW", "WStr", path, "UInt", 0, "Ptr", fileInfo, "UInt", fileInfo.Size, "UInt", 0x4000, "Ptr")) {
      ; IID_IImageList.
      iid := Buffer(16)
      DllCall("ole32\CLSIDFromString", "WStr", "{46EB5926-582E-4017-9FDF-E8998DAA0950}", "Ptr", iid)
      if (DllCall("shell32\SHGetImageList", "Int", 2, "Ptr", iid, "Ptr*", &imageList := 0) = 0 && imageList) {
        ; ILD_TRANSPARENT.
        icon := DllCall("comctl32\ImageList_GetIcon", "Ptr", imageList, "Int", NumGet(fileInfo, 8, "Int"), "UInt", 1, "Ptr")
        ObjRelease(imageList)
      }
    }
    return WindowIcons._large[path] := icon
  }
}

; The color of a window: auto (the main color of the icon of its program), a color picked from the window, or an own color. One color for each program (process name in lower case), kept in window-colors.ini.
; A line of the file is "program=RRGGBB" for an own color or "program=RRGGBB picked" for a picked one. A program without a line is auto.
; The dock, the stash handles and the settings page use it. Listeners get the window after a change, or 0 after a change of a program from the settings.
class WindowColors {
  static FilePath := A_ScriptDir "\window-colors.ini"
  static Listeners := []
  static _rules := 0       ; program -> {Color: "RRGGBB", Source: "own" | "picked"}
  static _auto := Map()    ; program -> color found in its icon

  ; 0xRRGGBB.
  static Of(windowHwnd) {
    program := WindowColors._programOf(windowHwnd)
    rule := WindowColors._load().Get(program, 0)
    if (rule)
      return Integer("0x" rule.Color)
    if (!WindowColors._auto.Has(program))
      WindowColors._auto[program] := WindowColors.FromIcon(WindowIcons.Of(windowHwnd, true))
    return WindowColors._auto[program]
  }

  static IsAuto(windowHwnd) => !WindowColors._load().Has(WindowColors._programOf(windowHwnd))

  ; color: 0xRRGGBB, or "auto". source: "own" (the color dialog) or "picked" (from the window).
  static Set(windowHwnd, color, source:="own") {
    program := WindowColors._programOf(windowHwnd)
    if (program != "")
      WindowColors._save(program, color, source, windowHwnd)
  }

  ; The same for a program by its process name, also without an open window.
  static SetProgram(program, color, source:="own") {
    if (program != "")
      WindowColors._save(StrLower(program), color, source, 0)
  }

  ; The saved colors: program -> {Color: 0xRRGGBB, Source: "own" | "picked"}. A copy.
  static Saved() {
    saved := Map()
    for program, rule in WindowColors._load()
      saved[program] := {Color: Integer("0x" rule.Color), Source: rule.Source}
    return saved
  }

  ; "auto", "own" or "picked".
  static SourceOf(program) {
    rule := WindowColors._load().Get(StrLower(program), 0)
    return rule ? rule.Source : "auto"
  }

  static _save(program, color, source, windowHwnd) {
    rules := WindowColors._load()
    if (color = "auto")
      rules.Delete(program)
    else
      rules[program] := {Color: Format("{:06X}", color & 0xFFFFFF), Source: source = "picked" ? "picked" : "own"}
    text := ""
    for name, rule in rules
      text .= name "=" rule.Color (rule.Source = "picked" ? " picked" : "") "`n"
    AtomicFile.WriteText(WindowColors.FilePath, text, "UTF-8")
    for listener in WindowColors.Listeners
      try listener.Call(windowHwnd)
  }

  ; The main color of an icon: the hue that most strong pixels share, as their mean. Grey icons give their mean grey. Too dark or too light colors move to the middle, so the color shows on dark and light.
  static FromIcon(icon) {
    bitmap := LayeredPaint.IconBitmap(icon)
    if (!bitmap)
      return 0x6B8AFD
    pixels := LayeredPaint.Pixels(bitmap)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
    bins := [], greys := [0, 0, 0, 0]
    loop 24
      bins.Push([0, 0, 0, 0])
    data := pixels.Data
    loop pixels.Width * pixels.Height {
      color := NumGet(data, (A_Index - 1) * 4, "UInt")
      if ((color >> 24) < 128)
        continue
      red := (color >> 16) & 0xFF, green := (color >> 8) & 0xFF, blue := color & 0xFF
      high := Max(red, green, blue), low := Min(red, green, blue)
      saturation := high ? (high - low) / high : 0
      if (saturation < 0.25 || high < 50) {
        greys[1] += red, greys[2] += green, greys[3] += blue, greys[4] += 1
        continue
      }
      hue := WindowColors._hueOf(red, green, blue, high, low)
      bin := bins[Floor(hue / 15) + 1], weight := saturation * high / 255
      bin[1] += red * weight, bin[2] += green * weight, bin[3] += blue * weight, bin[4] += weight
    }
    best := 0
    for bin in bins
      best := !best || bin[4] > best[4] ? bin : best
    if (best[4] > 0.5)
      return WindowColors._fit(best[1] / best[4], best[2] / best[4], best[3] / best[4])
    if (greys[4])
      return WindowColors._fit(greys[1] / greys[4], greys[2] / greys[4], greys[3] / greys[4])
    return 0x808080
  }

  static _hueOf(red, green, blue, high, low) {
    if (high = low)
      return 0
    hue := high = red ? (green - blue) / (high - low) : high = green ? 2 + (blue - red) / (high - low) : 4 + (red - green) / (high - low)
    hue *= 60
    return hue < 0 ? hue + 360 : Min(359.9, hue)
  }

  ; Brightness between 110 and 230 for the strongest channel.
  static _fit(red, green, blue) {
    high := Max(red, green, blue, 1), scale := high < 110 ? 110 / high : high > 230 ? 230 / high : 1
    return Round(Min(255, red * scale)) << 16 | Round(Min(255, green * scale)) << 8 | Round(Min(255, blue * scale))
  }

  ; The color dialog of Windows. Returns 0xRRGGBB, or "" when the user cancels.
  static Choose(start:=0x6B8AFD, ownerHwnd:=0) {
    static custom := Buffer(64, 0xFF)
    ; CHOOSECOLORW. CC_RGBINIT | CC_FULLOPEN. The dialog uses BGR.
    dialog := Buffer(A_PtrSize = 8 ? 72 : 36, 0)
    NumPut("UInt", dialog.Size, dialog, 0)
    NumPut("Ptr", ownerHwnd ? ownerHwnd : A_ScriptHwnd, dialog, A_PtrSize)
    NumPut("UInt", WindowColors._swap(start), dialog, A_PtrSize * 3)
    NumPut("Ptr", custom.Ptr, dialog, A_PtrSize * 4)
    NumPut("UInt", 3, dialog, A_PtrSize * 5)
    if (!DllCall("comdlg32\ChooseColorW", "Ptr", dialog))
      return ""
    return WindowColors._swap(NumGet(dialog, A_PtrSize * 3, "UInt"))
  }

  static _swap(color) => (color & 0xFF) << 16 | color & 0xFF00 | (color >> 16) & 0xFF

  ; A picture of the window: a click takes the color under the pointer. Esc closes it. Calls onPick(color) after a click.
  static Pick(windowHwnd, onPick) {
    WinGetPos(, , &width, &height, windowHwnd)
    if (!width || !height)
      return
    scale := Min(1, 900 / width, 700 / height), shownWidth := Round(width * scale), shownHeight := Round(height * scale)
    screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
    fullDc := DllCall("CreateCompatibleDC", "Ptr", screenDc, "Ptr"), full := DllCall("CreateCompatibleBitmap", "Ptr", screenDc, "Int", width, "Int", height, "Ptr")
    previousFull := DllCall("SelectObject", "Ptr", fullDc, "Ptr", full, "Ptr")
    ; PW_RENDERFULLCONTENT, so browsers and new apps draw too.
    DllCall("PrintWindow", "Ptr", windowHwnd, "Ptr", fullDc, "UInt", 2)
    shownDc := DllCall("CreateCompatibleDC", "Ptr", screenDc, "Ptr"), shown := DllCall("CreateCompatibleBitmap", "Ptr", screenDc, "Int", shownWidth, "Int", shownHeight, "Ptr")
    previousShown := DllCall("SelectObject", "Ptr", shownDc, "Ptr", shown, "Ptr")
    ; HALFTONE.
    DllCall("SetStretchBltMode", "Ptr", shownDc, "Int", 4)
    DllCall("StretchBlt", "Ptr", shownDc, "Int", 0, "Int", 0, "Int", shownWidth, "Int", shownHeight, "Ptr", fullDc, "Int", 0, "Int", 0, "Int", width, "Int", height, "UInt", 0xCC0020)
    DllCall("SelectObject", "Ptr", fullDc, "Ptr", previousFull), DllCall("DeleteObject", "Ptr", full), DllCall("DeleteDC", "Ptr", fullDc)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDc)
    picker := Gui("+AlwaysOnTop +ToolWindow -MinimizeBox", "Click a color of " WinGetTitle(windowHwnd))
    picker.BackColor := "202020"
    picker.MarginX := 0, picker.MarginY := 0
    ; The picture control gets a copy, the memory picture stays for the color reads.
    copy := DllCall("CopyImage", "Ptr", shown, "UInt", 0, "Int", 0, "Int", 0, "UInt", 0, "Ptr")
    picture := picker.Add("Picture", "x0 y0 w" shownWidth " h" shownHeight, "HBITMAP:" copy)
    swatch := picker.Add("Text", "x0 y" shownHeight " w" shownWidth " h28 0x200 cE0E0E0 Background303030", "  Move the pointer over the picture and click a color. Esc closes.")
    ; IDC_CROSS.
    cross := DllCall("LoadCursorW", "Ptr", 0, "Ptr", 32515, "Ptr")
    colorAt(lParam) => WindowColors._swap(DllCall("GetPixel", "Ptr", shownDc, "Int", lParam & 0xFFFF, "Int", (lParam >> 16) & 0xFFFF, "UInt"))
    onMove(wParam, lParam, msg, hwnd) {
      if (hwnd != picture.Hwnd)
        return
      DllCall("SetCursor", "Ptr", cross)
      color := colorAt(lParam)
      swatch.Opt("Background" Format("{:06X}", color) " c" ((((color >> 16) & 0xFF) + ((color >> 8) & 0xFF) + (color & 0xFF)) > 384 ? "000000" : "FFFFFF"))
      swatch.Text := "  #" Format("{:06X}", color)
    }
    onDown(wParam, lParam, msg, hwnd) {
      if (hwnd != picture.Hwnd)
        return
      color := colorAt(lParam)
      close()
      onPick(color)
      return 0
    }
    onKey(wParam, *) {
      if (wParam = 27 && WinActive("ahk_id " picker.Hwnd))
        close()
    }
    close(*) {
      OnMessage(0x200, onMove, 0), OnMessage(0x201, onDown, 0), OnMessage(0x100, onKey, 0)
      DllCall("SelectObject", "Ptr", shownDc, "Ptr", previousShown), DllCall("DeleteObject", "Ptr", shown), DllCall("DeleteDC", "Ptr", shownDc)
      try picker.Destroy()
    }
    OnMessage(0x200, onMove), OnMessage(0x201, onDown), OnMessage(0x100, onKey)
    picker.OnEvent("Close", close)
    picker.Show("w" shownWidth " h" (shownHeight + 28))
  }

  ; Adds the submenu "Color" with Auto, From the window and Own color.
  static AddMenu(commands, windowHwnd) {
    colors := Menu()
    colors.Add("Auto (from the icon)", (*) => WindowColors.Set(windowHwnd, "auto"))
    if (WindowColors.IsAuto(windowHwnd))
      colors.Check("Auto (from the icon)")
    colors.Add("Pick from the window...", (*) => WindowColors.Pick(windowHwnd, color => WindowColors.Set(windowHwnd, color, "picked")))
    if (DllCall("IsIconic", "Ptr", windowHwnd))
      colors.Disable("Pick from the window...")
    colors.Add("Own color...", (*) => WindowColors._chooseFor(windowHwnd))
    commands.Add("Color", colors)
  }

  static _chooseFor(windowHwnd) {
    color := WindowColors.Choose(WindowColors.Of(windowHwnd))
    if (color != "")
      WindowColors.Set(windowHwnd, color)
  }

  static _programOf(windowHwnd) {
    try return StrLower(WinGetProcessName(windowHwnd))
    return ""
  }

  static _load() {
    if (WindowColors._rules)
      return WindowColors._rules
    rules := Map()
    if (FileExist(WindowColors.FilePath)) {
      loop parse FileRead(WindowColors.FilePath, "UTF-8"), "`n", "`r" {
        if (RegExMatch(A_LoopField, "^([^=]+)=([0-9A-Fa-f]{6})( picked)?$", &found))
          rules[found[1]] := {Color: found[2], Source: found[3] != "" ? "picked" : "own"}
      }
    }
    return WindowColors._rules := rules
  }
}
