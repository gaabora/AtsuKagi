; The web page above the live pictures: names, icons, outlines, dimming, menus and the hint line (ui/src). Windows draws thumbnails above all controls of their own window, so the page has its own transparent window.
; The start of a web view takes about 0.6 s, so one hidden window stays for the whole run.
class WorkspaceView {
  static PAGE := "plugins/Workspaces/ui/dist/index.html"
  static ICON_SIZE := 32

  ; onMessage gets each message of the page as a Map.
  __New(onMessage) {
    this._onMessage := onMessage
    this._isReady := false
    this._waiting := []
    this._icons := Map()
    settings := {DefaultWidth: 640, DefaultHeight: 480}
    loader := (A_PtrSize * 8) "bit\WebView2Loader.dll"
    if (A_IsCompiled) {
      WebViewCtrl.CreateFileFromResource(loader, WebViewCtrl.TempDir)
      settings.DllPath := WebViewCtrl.TempDir "\" loader
    } else
      settings.DllPath := A_ScriptDir "\lib\WebViewToo-main\Lib\" loader
    ; WS_EX_NOREDIRECTIONBITMAP: the window has no surface of its own, so it is transparent where the page is.
    this._gui := WebViewGui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x200000", "Haribol workspace map",, settings)
    this._gui.Control.wvc.DefaultBackgroundColor := 0
    for name in ["AreDefaultContextMenusEnabled", "IsStatusBarEnabled", "IsZoomControlEnabled", "AreBrowserAcceleratorKeysEnabled"]
      this._gui.Control.wv.Settings.%name% := false
    this._gui.Control.wv.add_WebMessageReceived(ObjBindMethod(this, "_receive"))
    this._gui.Navigate(WorkspaceView.PAGE)
  }

  Hwnd => this._gui.Hwnd

  ; Below the screen is a strip that nobody sees, unless a monitor is there. There the page draws the name and the frame of a dragged window (WorkspaceOverview._takeSprites).
  Show(screen) => this._gui.Show("NA x" screen.Left " y" screen.Top " w" screen.Width " h" screen.Height * 3 // 2)

  Hide() => this._gui.Hide()

  ; Keys go to the page. The window itself must be active before this.
  FocusPage() => this._gui.Control.wvc.MoveFocus(0)

  ; The page starts after the window, so early messages wait.
  Post(type, fields*) {
    text := jsongo.Stringify(Map("type", type, fields*))
    if (this._isReady)
      this._gui.Control.wv.PostWebMessageAsJson(text)
    else
      this._waiting.Push(text)
  }

  ; The page keeps the icons, so only a new window costs time. A slow program can take 30 ms for its answer.
  PostIcons(handles, readIcon) {
    for windowHwnd in handles {
      if (this._icons.Has(windowHwnd))
        continue
      this._icons[windowHwnd] := true
      this.Post("icon", "id", windowHwnd, "url", WorkspaceView.IconUrl(readIcon(windowHwnd)))
      Sleep(-1)
    }
  }

  ; Windows can use the handle of a closed window again.
  ForgetIcons(handles) {
    kept := Map()
    for windowHwnd in handles {
      if (this._icons.Has(windowHwnd))
        kept[windowHwnd] := true
    }
    this._icons := kept
  }

  ; Leave the callback of the web view at once. The work runs in its own thread.
  _receive(core, args) {
    message := jsongo.Parse(args.WebMessageAsJson)
    if (message["type"] = "ready") {
      this._isReady := true
      for text in this._waiting
        core.PostWebMessageAsJson(text)
      this._waiting := []
    } else
      SetTimer(() => this._onMessage.Call(message), -1)
  }

  ; A Windows icon (0 for the default one) as a PNG data address.
  static IconUrl(icon) {
    static token := (DllCall("LoadLibrary", "Str", "gdiplus.dll"), NumPut("UInt", 1, startup := Buffer(24, 0)), DllCall("gdiplus\GdiplusStartup", "Ptr*", &started := 0, "Ptr", startup, "Ptr", 0), started)
    static pngEncoder := (DllCall("ole32\CLSIDFromString", "Str", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", classId := Buffer(16)), classId)
    size := WorkspaceView.ICON_SIZE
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
}
