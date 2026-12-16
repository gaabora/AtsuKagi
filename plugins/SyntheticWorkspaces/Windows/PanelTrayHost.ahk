; The notification area host of the panel. Programs send Shell_NotifyIcon messages as WM_COPYDATA to the first top-level window of class Shell_TrayWnd.
; This host makes a hidden window of that class, keeps it above the Explorer taskbar in z-order, keeps a copy of each icon, and sends every message on to Explorer, so the Explorer tray works as before.
; Written from the Microsoft documentation of Shell_NotifyIcon, NOTIFYICONDATA and TaskbarCreated. ManagedShell (Apache-2.0) was a reference for the behavior only.
class WindowsSyntheticWorkspacePanelTrayHost {
  static CLASS_NAME := "Shell_TrayWnd"
  static RAISE_MS := 500
  static FORWARD_TIMEOUT_MS := 2000
  static SIGNATURE := 0x34753423

  __New(tray, iconEncoder:=0) {
    this.Tray := tray
    this._iconEncoder := iconEncoder
    this._hwnd := 0
    this._wndProc := 0
    this._classAtom := 0
    this._raiseTimer := this._keepFirst.Bind(this)
    this._copies := Map()
    this._images := Map()
    this._taskbarCreated := DllCall("RegisterWindowMessageW", "WStr", "TaskbarCreated", "UInt")
    this.LastError := ""
  }

  IsRunning() => !!this._hwnd

  Hwnd => this._hwnd

  Start() {
    if (this._hwnd)
      return false
    this._wndProc := CallbackCreate(this._windowProcedure.Bind(this), "F", 4)
    size := A_PtrSize = 8 ? 80 : 48
    windowClass := Buffer(size, 0)
    NumPut("UInt", size, windowClass, 0)
    NumPut("UInt", 0x8, windowClass, 4)
    NumPut("Ptr", this._wndProc, windowClass, 8)
    instance := DllCall("GetModuleHandleW", "Ptr", 0, "Ptr")
    NumPut("Ptr", instance, windowClass, A_PtrSize = 8 ? 24 : 20)
    className := WindowsSyntheticWorkspacePanelTrayHost.CLASS_NAME
    NumPut("Ptr", StrPtr(className), windowClass, A_PtrSize = 8 ? 64 : 40)
    this._classAtom := DllCall("RegisterClassExW", "Ptr", windowClass, "UShort")
    if (!this._classAtom) {
      CallbackFree(this._wndProc)
      this._wndProc := 0
      throw OSError(A_LastError, -1, "The tray window class cannot be registered")
    }
    ; WS_POPUP, WS_EX_TOPMOST | WS_EX_TOOLWINDOW. The window is never shown.
    this._hwnd := DllCall("CreateWindowExW", "UInt", 0x88, "WStr", className, "WStr", "", "UInt", 0x80000000, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr", 0, "Ptr", 0, "Ptr", instance, "Ptr", 0, "Ptr")
    if (!this._hwnd) {
      this._unregister()
      throw OSError(A_LastError, -1, "The tray window cannot be created")
    }
    this._keepFirst()
    SetTimer(this._raiseTimer, WindowsSyntheticWorkspacePanelTrayHost.RAISE_MS)
    ; Programs add their icons again when the taskbar is created. They come to this window, and it sends them on to Explorer.
    DllCall("SendNotifyMessageW", "Ptr", 0xFFFF, "UInt", this._taskbarCreated, "Ptr", 0, "Ptr", 0)
    return true
  }

  Stop() {
    if (!this._hwnd)
      return false
    SetTimer(this._raiseTimer, 0)
    DllCall("DestroyWindow", "Ptr", this._hwnd)
    this._hwnd := 0
    this._unregister()
    for runtimeId, copy in this._copies
      DllCall("DestroyIcon", "Ptr", copy)
    this._copies := Map()
    this._images := Map()
    ; Let programs add their icons to Explorer again, in case Explorer started while this window was first.
    DllCall("SendNotifyMessageW", "Ptr", 0xFFFF, "UInt", this._taskbarCreated, "Ptr", 0, "Ptr", 0)
    return true
  }

  _unregister() {
    if (this._classAtom)
      DllCall("UnregisterClassW", "WStr", WindowsSyntheticWorkspacePanelTrayHost.CLASS_NAME, "Ptr", DllCall("GetModuleHandleW", "Ptr", 0, "Ptr"))
    this._classAtom := 0
    if (this._wndProc)
      CallbackFree(this._wndProc)
    this._wndProc := 0
  }

  ; FindWindow returns the first window of the class in z-order. Explorer raises its taskbar, so raise this window again when it is not first. Also drop icons of closed programs.
  _keepFirst() {
    if (!this._hwnd)
      return
    if (DllCall("FindWindowW", "WStr", WindowsSyntheticWorkspacePanelTrayHost.CLASS_NAME, "Ptr", 0, "Ptr") != this._hwnd)
      DllCall("SetWindowPos", "Ptr", this._hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    for icon in this.Tray.All() {
      if (!DllCall("IsWindow", "Ptr", icon["hwnd"])) {
        this.Tray.RemoveWindow(icon["hwnd"])
        this._forgetCopies()
      }
    }
  }

  ; The Explorer taskbar: the other top-level window of the class.
  _explorerTray() {
    previous := 0
    loop 8 {
      candidate := DllCall("FindWindowExW", "Ptr", 0, "Ptr", previous, "WStr", WindowsSyntheticWorkspacePanelTrayHost.CLASS_NAME, "Ptr", 0, "Ptr")
      if (!candidate)
        return 0
      if (candidate != this._hwnd)
        return candidate
      previous := candidate
    }
    return 0
  }

  _forward(message, wParam, lParam, &result) {
    result := 0
    explorer := this._explorerTray()
    if (!explorer)
      return false
    ; SMTO_ABORTIFHUNG: a hung Explorer must not stop Haribol.
    return !!DllCall("SendMessageTimeoutW", "Ptr", explorer, "UInt", message, "Ptr", wParam, "Ptr", lParam, "UInt", 0x2, "UInt", WindowsSyntheticWorkspacePanelTrayHost.FORWARD_TIMEOUT_MS, "Ptr*", &result)
  }

  _windowProcedure(hwnd, message, wParam, lParam) {
    if (hwnd != this._hwnd)
      return DllCall("DefWindowProcW", "Ptr", hwnd, "UInt", message, "Ptr", wParam, "Ptr", lParam, "Ptr")
    if (message = 0x4A) {
      kind := NumGet(lParam, 0, "UPtr")
      handled := false
      ownResult := 0
      if (kind = 1) {
        try {
          ownResult := this._readNotifyMessage(NumGet(lParam, A_PtrSize * 2, "Ptr"), NumGet(lParam, A_PtrSize, "UInt"))
          handled := true
        } catch Error as readError
          this.LastError := readError.Message
      }
      forwarded := this._forward(message, wParam, lParam, &explorerResult)
      return handled ? ownResult : forwarded ? explorerResult : 0
    }
    ; App bar messages, Explorer commands and other taskbar messages belong to Explorer.
    if (message >= 0x400 || message = 0x111 || message = 0x1C) {
      if (this._forward(message, wParam, lParam, &explorerResult))
        return explorerResult
      return 0
    }
    return DllCall("DefWindowProcW", "Ptr", hwnd, "UInt", message, "Ptr", wParam, "Ptr", lParam, "Ptr")
  }

  ; SHELLTRAYDATA: a signature, the NIM_ message, then NOTIFYICONDATAW with 32-bit window and icon handles, so 32-bit and 64-bit programs send the same layout.
  _readNotifyMessage(data, size) {
    if (!data || size < 8 + 24 || NumGet(data, 0, "UInt") != WindowsSyntheticWorkspacePanelTrayHost.SIGNATURE)
      return 0
    message := NumGet(data, 4, "UInt")
    icon := data + 8
    available := size - 8
    fields := Map("hwnd", NumGet(icon, 4, "UInt"), "uid", NumGet(icon, 8, "UInt"), "flags", NumGet(icon, 12, "UInt"), "callback", NumGet(icon, 16, "UInt"))
    iconHandle := NumGet(icon, 20, "UInt")
    if (available >= 24 + 256)
      fields["tip"] := StrGet(icon + 24, 128, "UTF-16")
    if (available >= 288) {
      fields["state"] := NumGet(icon, 280, "UInt")
      fields["stateMask"] := NumGet(icon, 284, "UInt")
    }
    if (available >= 804) {
      fields["info"] := StrGet(icon + 288, 256, "UTF-16")
      fields["version"] := NumGet(icon, 800, "UInt")
    }
    if (available >= 932)
      fields["infoTitle"] := StrGet(icon + 804, 64, "UTF-16")
    if (available >= 952)
      fields["guid"] := this._guidText(icon + 936)
    DllCall("GetWindowThreadProcessId", "Ptr", fields["hwnd"], "UInt*", &pid := 0)
    fields["pid"] := pid
    ; The program can destroy its icon after the call. Keep an own copy until the icon changes or goes away.
    if ((fields["flags"] & SyntheticWorkspacePanelTray.NIF_ICON) && (message = SyntheticWorkspacePanelTray.NIM_ADD || message = SyntheticWorkspacePanelTray.NIM_MODIFY))
      fields["iconHandle"] := iconHandle ? DllCall("CopyIcon", "Ptr", iconHandle, "Ptr") : 0
    result := this.Tray.Apply(message, fields)
    if (!result && fields.Get("iconHandle", 0))
      DllCall("DestroyIcon", "Ptr", fields["iconHandle"])
    this._forgetCopies()
    return result
  }

  _guidText(pointer) {
    text := Buffer(80, 0)
    DllCall("Ole32\StringFromGUID2", "Ptr", pointer, "Ptr", text, "Int", 40)
    value := StrGet(text)
    return value = "{00000000-0000-0000-0000-000000000000}" ? "" : value
  }

  ; Destroy the copies that no icon uses now, and drop their images.
  _forgetCopies() {
    used := Map()
    for icon in this.Tray.All() {
      if (icon["iconHandle"])
        used[icon["iconHandle"]] := true
    }
    for handle in this._copies.Clone() {
      if (!used.Has(handle)) {
        DllCall("DestroyIcon", "Ptr", handle)
        this._copies.Delete(handle)
        this._images.Delete(handle)
      }
    }
    for handle in used
      this._copies[handle] := handle
  }

  ; A PNG data URI of the icon. A copy is never reused for another image while it is alive, so the image is cached by the copy.
  IconImage(icon) {
    handle := icon["iconHandle"]
    if (!handle || !IsObject(this._iconEncoder))
      return ""
    if (!this._images.Has(handle)) {
      image := ""
      try image := this._iconEncoder.Call(handle)
      this._images[handle] := image
    }
    return this._images[handle]
  }

  ; Send a click to the program, as Explorer does. The program may show a menu or a window, so let it take the foreground.
  Click(icon, button, x, y) {
    if (!icon["callback"] || !DllCall("IsWindow", "Ptr", icon["hwnd"]))
      return false
    try DllCall("AllowSetForegroundWindow", "Int", -1)
    if (icon["pid"])
      try DllCall("AllowSetForegroundWindow", "UInt", icon["pid"])
    for message in SyntheticWorkspacePanelTray.CallbackMessages(icon, button, x, y)
      DllCall("PostMessageW", "Ptr", icon["hwnd"], "UInt", icon["callback"], "Ptr", message["wParam"], "Ptr", message["lParam"])
    return true
  }
}
