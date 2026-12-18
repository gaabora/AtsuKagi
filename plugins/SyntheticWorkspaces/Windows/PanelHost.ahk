#Include MonitorBackend.ahk
#Include ExeResource.ahk
#Include ..\..\..\lib\jsongo.ahk
#Include ..\..\..\lib\WebViewToo-main\Lib\WebViewToo.ahk

; The Windows side of the panel: one WebView window on each selected monitor, registered as an app bar so maximized windows do not cover it.
class WindowsSyntheticWorkspacePanelHost {
  static ORIGIN := "https://haribol-panel.invalid"
  static PAGE_URL := "https://haribol-panel.invalid/panel.html"
  static ASSETS := ["panel.html", "panel.css", "panel.js"]
  static EDGE_CODES := Map("left", 0, "top", 1, "right", 2, "bottom", 3)
  static AUTO_HIDE_POLL_MS := 100
  static AUTO_HIDE_DELAY_MS := 600

  __New(monitorBackend:=0, iconResolver:=0) {
    this._monitorBackend := IsObject(monitorBackend) ? monitorBackend : WindowsSyntheticWorkspaceMonitorBackend()
    this._iconResolver := iconResolver
    this._views := []
    ; Hidden app bars that hold the panel space until the panel views take it (ReserveSpace).
    this._reserved := []
    this._commandCallback := 0
    this._latestState := Map()
    this._settings := Map()
    this._assetBytes := Map()
    this._appBarMessage := DllCall("RegisterWindowMessageW", "WStr", "HaribolPanelAppBar", "UInt")
    this._appBarHandler := this._onAppBarMessage.Bind(this)
    this._displayHandler := this._onDisplayChange.Bind(this)
    this._autoHideTimer := this._pollAutoHide.Bind(this)
    this._menuOpen := false
    this._pendingMenu := 0
    this._menuTimer := this._showPendingMenu.Bind(this)
    this._replaceTimer := this._replaceViews.Bind(this)
    ; A WebView2 view is created while messages run, so a display change can come in the middle of Open. The generation tells Open that its views are old.
    this._generation := 0
    this._opening := false
    this._replaceAgain := false
    SplitPath(A_LineFile,, &sourceDirectory)
    this._projectDirectory := A_IsCompiled ? A_ScriptDir : sourceDirectory "\..\..\.."
    this.LastError := ""
  }

  Open(commandCallback, state, settings) {
    if (this._views.Length || this._opening)
      this.Close()
    this._commandCallback := commandCallback
    this._latestState := state
    this._settings := settings
    generation := this._generation
    this._opening := true
    OnMessage(this._appBarMessage, this._appBarHandler)
    OnMessage(0x7E, this._displayHandler)
    try {
      for monitor in this._selectedMonitors() {
        view := this._createView(monitor)
        ; Close or another Open ran while the view was made: this view is old.
        if (generation != this._generation) {
          try view.Gui.Destroy()
          return false
        }
        this._views.Push(view)
      }
      ; The views take the space from the reservation: release it right before they register.
      this.ReleaseSpace()
      for view in this._views
        this._place(view, true)
      if (this._settings["autoHide"])
        SetTimer(this._autoHideTimer, WindowsSyntheticWorkspacePanelHost.AUTO_HIDE_POLL_MS)
    } finally {
      if (generation = this._generation) {
        this._opening := false
        if (this._replaceAgain) {
          this._replaceAgain := false
          SetTimer(this._replaceTimer, -500)
        }
      }
    }
    return true
  }

  ; Takes the panel space before the panel exists. The workspace runtime places the windows at startup, seconds before the panel page is ready.
  ; Without the reservation the work area becomes smaller after that placement, and the windows are placed again: they jump twice. Open gives the space to the panel views.
  ReserveSpace(settings) {
    this.ReleaseSpace()
    if (!settings["reserveSpace"] || settings["autoHide"])
      return 0
    this._settings := settings
    for monitor in this._selectedMonitors() {
      holder := Gui("-Caption +ToolWindow")
      view := {Monitor: monitor, Hwnd: holder.Hwnd, AppBar: false, Gui: holder}
      this._reserved.Push(view)
      left := monitor["left"], top := monitor["top"], right := monitor["right"], bottom := monitor["bottom"]
      this._registerSpace(view, &left, &top, &right, &bottom)
    }
    return this._reserved.Length
  }

  ReleaseSpace() {
    for view in this._reserved {
      if (view.AppBar)
        try DllCall("Shell32\SHAppBarMessage", "UInt", 1, "Ptr", this._appBarData(view), "UPtr")
      try view.Gui.Destroy()
    }
    this._reserved := []
  }

  Close() {
    this.ReleaseSpace()
    this._generation += 1
    this._opening := false
    this._replaceAgain := false
    SetTimer(this._replaceTimer, 0)
    SetTimer(this._autoHideTimer, 0)
    SetTimer(this._menuTimer, 0)
    OnMessage(this._appBarMessage, this._appBarHandler, 0)
    OnMessage(0x7E, this._displayHandler, 0)
    for view in this._views {
      if (view.AppBar)
        try DllCall("Shell32\SHAppBarMessage", "UInt", 1, "Ptr", this._appBarData(view), "UPtr")
      try view.Gui.Destroy()
    }
    this._views := []
    return true
  }

  IsInternalWindow(windowHwnd) {
    for view in this._views {
      if (view.Hwnd = windowHwnd || DllCall("IsChild", "Ptr", view.Hwnd, "Ptr", windowHwnd))
        return true
    }
    return false
  }

  Schedule(callback, delayMs) {
    SetTimer(callback, -Max(1, delayMs))
  }

  ResolveIcon(record) {
    return IsObject(this._iconResolver) ? this._iconResolver.Call(record) : ""
  }

  ; The icon of a file for a toolbar button: "C:\path\app.exe", "app.exe" (found in PATH), "file.ico" or "file.dll,3" (zero-based index). The handles stay loaded, so the icon cache never sees a reused handle.
  ResolveFileIcon(source) {
    static icons := Map()
    if (icons.Has(source))
      return icons[source]
    icons[source] := ""
    path := this.FindFile(source, &index)
    if (path = "")
      return ""
    try {
      iconHandle := LoadPicture(path, "Icon" (index + 1) " w32 h32", &imageType)
      if (iconHandle && imageType = 1)
        icons[source] := this.ResolveIcon(Map("icon", iconHandle))
    }
    return icons[source]
  }

  FindFile(source, &index:=0) {
    index := 0
    if (RegExMatch(source, "^(.*),\s*(-?\d{1,5})$", &parts))
      source := parts[1], index := Integer(parts[2])
    source := Trim(source, " `t`"")
    size := DllCall("ExpandEnvironmentStringsW", "WStr", source, "Ptr", 0, "UInt", 0, "UInt")
    expanded := Buffer(size * 2 + 2)
    DllCall("ExpandEnvironmentStringsW", "WStr", source, "Ptr", expanded, "UInt", size + 1, "UInt")
    source := StrGet(expanded)
    if (source = "")
      return ""
    if (FileExist(source) && !InStr(FileExist(source), "D"))
      return source
    if (RegExMatch(source, "[\\/:]"))
      return ""
    found := Buffer(2048 * 2)
    for extension in ["", ".exe"] {
      if (DllCall("SearchPathW", "Ptr", 0, "WStr", source, "Ptr", extension = "" ? 0 : StrPtr(extension), "UInt", 2048, "Ptr", found, "Ptr", 0, "UInt"))
        return StrGet(found)
    }
    return ""
  }

  SendState(state) {
    this._latestState := state
    for view in this._views
      this._deliver(view)
  }

  ; Windows commands go to the window like a click on its own title bar buttons, so the window can ask before it closes.
  WindowCommand(windowHwnd, action) {
    static COMMANDS := Map("minimize", 0xF020, "maximize", 0xF030, "restore", 0xF120, "close", 0xF060)
    if (!COMMANDS.Has(action))
      throw ValueError("Unknown window command")
    return !!DllCall("PostMessageW", "Ptr", windowHwnd, "UInt", 0x112, "Ptr", COMMANDS[action], "Ptr", 0)
  }

  ; The view call must return before a menu opens, so the menu shows from a timer.
  ShowMenu(items, x, y, callback) {
    this._pendingMenu := {Items: items, X: x, Y: y, Callback: callback}
    SetTimer(this._menuTimer, -1)
  }

  _showPendingMenu() {
    pending := this._pendingMenu
    this._pendingMenu := 0
    if (!IsObject(pending))
      return
    panelMenu := this._buildMenu(pending.Items, pending.Callback)
    ; The menu opens away from the panel edge: above a bottom panel, left of a right panel. Menu.Show has no such option, so call TrackPopupMenuEx with the script window; its WM_COMMAND runs the item as Menu.Show does.
    edge := this._settings.Get("edge", "bottom")
    flags := 0x2 | (edge = "bottom" ? 0x20 : 0) | (edge = "right" ? 0x8 : 0)
    this._menuOpen := true
    try {
      DllCall("SetForegroundWindow", "Ptr", A_ScriptHwnd)
      DllCall("TrackPopupMenuEx", "Ptr", panelMenu.Handle, "UInt", flags, "Int", pending.X, "Int", pending.Y, "Ptr", A_ScriptHwnd, "Ptr", 0)
      ; Windows needs a message after the menu, or the next menu can close at once.
      DllCall("PostMessageW", "Ptr", A_ScriptHwnd, "UInt", 0, "Ptr", 0, "Ptr", 0)
    } finally
      this._menuOpen := false
  }

  _buildMenu(items, callback) {
    panelMenu := Menu()
    for item in items {
      if (item.Get("separator", false)) {
        panelMenu.Add()
        continue
      }
      label := item["label"]
      if (item.Has("items"))
        panelMenu.Add(label, this._buildMenu(item["items"], callback))
      else
        panelMenu.Add(label, this._runMenuItem.Bind(this, callback, item))
      if (item.Get("disabled", false))
        panelMenu.Disable(label)
      iconHandle := item.Get("iconHandle", 0)
      if (iconHandle is Integer && iconHandle) {
        try panelMenu.SetIcon(label, "HICON:*" iconHandle)
      } else if (item.Get("iconPath", "") != "") {
        iconPath := this.FindFile(item["iconPath"], &iconIndex)
        if (iconPath != "")
          try panelMenu.SetIcon(label, iconPath, iconIndex + 1)
      }
    }
    return panelMenu
  }

  _runMenuItem(callback, item, *) {
    callback.Call(item)
  }

  _selectedMonitors() {
    monitors := this._monitorBackend.ReadMonitors()
    if (!(monitors is Array) || !monitors.Length)
      throw Error("No monitor is available for the panel")
    if (this._settings["monitors"] = "all")
      return monitors
    for monitor in monitors {
      if (monitor.Get("primary", false))
        return [monitor]
    }
    return [monitors[1]]
  }

  _createView(monitor) {
    settings := {DefaultWidth: 640, DefaultHeight: 40}
    loaderPath := this._projectDirectory "\lib\WebViewToo-main\Lib\" (A_PtrSize * 8) "bit\WebView2Loader.dll"
    if (A_IsCompiled) {
      loaderName := (A_PtrSize * 8) "bit\WebView2Loader.dll"
      WebViewCtrl.CreateFileFromResource(loaderName, WebViewCtrl.TempDir)
      settings.DllPath := WebViewCtrl.TempDir "\" loaderName
    } else if (FileExist(loaderPath))
      settings.DllPath := loaderPath
    ; WS_EX_NOACTIVATE: a click on the panel must not take the focus from the window the user works in.
    panelGui := WebViewGui("+AlwaysOnTop -Caption -DPIScale +ToolWindow +E0x08000000", "Haribol! - Panel",, settings)
    view := {Gui: panelGui, Hwnd: panelGui.Hwnd, MonitorKey: monitor["key"], Monitor: monitor, AppBar: false, Shown: false, Hidden: false, LeftAt: 0, Ready: false, Rect: 0}
    panelGui.RemoveHostObjectFromScript("gui")
    try panelGui.RemoveHostObjectFromScript("global")
    try panelGui.Control.wv.ClearVirtualHostNameToFolderMapping("ahk.localhost")
    for settingName in ["AreDefaultContextMenusEnabled", "IsStatusBarEnabled", "AreDevToolsEnabled", "AreDefaultScriptDialogsEnabled", "IsZoomControlEnabled", "AreBrowserAcceleratorKeysEnabled"]
      try panelGui.Control.wv.Settings.%settingName% := false
    core := panelGui.Control.wv
    core.add_NavigationStarting(this._onNavigation.Bind(this))
    core.add_FrameNavigationStarting((sender, args) => args.Cancel := true)
    core.add_NewWindowRequested((sender, args) => args.Handled := true)
    core.add_DownloadStarting(this._onDownload.Bind(this))
    core.add_DOMContentLoaded(this._onDocumentReady.Bind(this, view))
    core.add_WebResourceRequested(this._onAssetRequest.Bind(this))
    core.AddWebResourceRequestedFilter(WindowsSyntheticWorkspacePanelHost.ORIGIN "/*", 0)
    for commandName in SyntheticWorkspacePanelRuntime.COMMANDS
      panelGui.AddCallbackToScript(commandName, this._dispatchCommand.Bind(this, commandName, view))
    for assetName in WindowsSyntheticWorkspacePanelHost.ASSETS
      panelGui.Control.AddRoute("/" assetName, this._readAsset.Bind(this, assetName), "haribol-panel.invalid")
    panelGui.OnEvent("Close", (*) => true)
    panelGui.Navigate(WindowsSyntheticWorkspacePanelHost.PAGE_URL)
    return view
  }

  _onNavigation(core, args) {
    try core.RemoveHostObjectFromScript("global")
    try core.RemoveHostObjectFromScript("gui")
    if (StrCompare(args.Uri, WindowsSyntheticWorkspacePanelHost.PAGE_URL, false) != 0)
      args.Cancel := true
  }

  _onDownload(core, args) {
    args.Cancel := true
    args.Handled := true
  }

  _onDocumentReady(view, core, args) {
    if (StrCompare(core.Source, WindowsSyntheticWorkspacePanelHost.PAGE_URL, false) != 0)
      return
    view.Ready := true
    this._deliver(view)
  }

  _deliver(view) {
    if (!view.Ready)
      return
    state := this._latestState.Clone()
    state["view"] := Map("monitorKey", view.MonitorKey, "edge", this._settings["edge"])
    statement := "(() => { const panel = window.HaribolPanel; return !!panel && panel.setState(" this._stringify(state) ") !== false; })()"
    try view.Gui.ExecuteScriptAsync(statement)
    catch Error as deliveryError
      this.LastError := deliveryError.Message
  }

  _readAsset(assetName, *) {
    if (!this._assetBytes.Has(assetName)) {
      resourcePath := "plugins\SyntheticWorkspaces\panel-ui\" assetName
      this._assetBytes[assetName] := A_IsCompiled ? WindowsSyntheticWorkspaceExeResource.ReadBytes(resourcePath) : FileRead(this._projectDirectory "\" resourcePath, "RAW")
    }
    return this._assetBytes[assetName]
  }

  _onAssetRequest(core, args) {
    if (!RegExMatch(args.Request.Uri, "^https://haribol-panel\.invalid/(panel\.(html|css|js))$", &assetMatch)) {
      args.Response := this._makeResponse(core, Buffer(0), "text/plain", 403)
      return
    }
    mimeType := assetMatch[2] = "js" ? "text/javascript" : assetMatch[2] = "css" ? "text/css" : "text/html"
    try args.Response := this._makeResponse(core, this._readAsset(assetMatch[1]), mimeType, 200)
    catch Error
      args.Response := this._makeResponse(core, Buffer(0), "text/plain", 404)
  }

  _makeResponse(core, bytes, mimeType, statusCode) {
    headers := "Content-Type: " mimeType "; charset=utf-8`r`nX-Content-Type-Options: nosniff`r`nCache-Control: no-store"
    headers .= "`r`nContent-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    stream := WebView2.CreateMemStream(bytes)
    return core.Environment.CreateWebResourceResponse(stream, statusCode, statusCode = 200 ? "OK" : "Unavailable", headers)
  }

  _dispatchCommand(commandName, view, webView, payload:="") {
    try {
      if (!IsObject(this._commandCallback) || StrCompare(webView.Control.wv.Source, WindowsSyntheticWorkspacePanelHost.PAGE_URL, false) != 0)
        throw Error("The panel command source is not allowed")
      if (Type(payload) != "String" || StrLen(payload) > 8192)
        throw ValueError("The panel command must be a small JSON object")
      previousSilent := jsongo.silent_error
      try {
        jsongo.silent_error := false
        request := payload = "" ? Map() : jsongo.Parse(payload)
      } finally jsongo.silent_error := previousSilent
      if (!(request is Map))
        throw TypeError("The panel command must be a JSON object")
      ; The view sends menu points in its own pixels. Add the window position to get a screen point.
      if ((commandName = "OpenPanelMenu" || commandName = "ClickTrayIcon") && request.Get("x", "") is Number && request.Get("y", "") is Number) {
        WinGetPos(&viewX, &viewY,,, view.Hwnd)
        request["x"] := viewX + Round(request["x"])
        request["y"] := viewY + Round(request["y"])
      }
      return this._stringify(this._commandCallback.Call(commandName, request))
    } catch Error as commandError {
      this.LastError := commandError.Message
      return this._stringify(Map("ok", false, "error", commandError.Message))
    }
  }

  ; Thickness in screen pixels. The size setting is in pixels at 100% scale.
  _thickness() => Round(this._settings["size"] * A_ScreenDPI / 96)

  _appBarData(view) {
    data := Buffer(A_PtrSize = 8 ? 48 : 36, 0)
    NumPut("UInt", data.Size, data, 0)
    NumPut("Ptr", view.Hwnd, data, A_PtrSize = 8 ? 8 : 4)
    return data
  }

  _place(view, show:=false) {
    monitor := view.Monitor
    left := monitor["left"], top := monitor["top"], right := monitor["right"], bottom := monitor["bottom"]
    this._registerSpace(view, &left, &top, &right, &bottom)
    view.Rect := Map("left", left, "top", top, "right", right, "bottom", bottom)
    view.Gui.Show("NA x" left " y" top " w" (right - left) " h" (bottom - top))
    this._fit(view)
    view.Shown := true
    view.Hidden := false
    view.LeftAt := 0
    if (this._settings["autoHide"] && !show)
      this._hideView(view)
  }

  ; Cuts the monitor rectangle to the panel edge. With reserveSpace, registers the view as an app bar, so the rectangle is the one Windows gives.
  _registerSpace(view, &left, &top, &right, &bottom) {
    thickness := this._thickness()
    edge := this._settings["edge"]
    switch edge {
      case "bottom": top := bottom - thickness
      case "top": bottom := top + thickness
      case "left": right := left + thickness
      case "right": left := right - thickness
    }
    if (this._settings["reserveSpace"] && !this._settings["autoHide"]) {
      offset := A_PtrSize = 8 ? 8 : 4
      data := this._appBarData(view)
      if (!view.AppBar) {
        NumPut("UInt", this._appBarMessage, data, offset + A_PtrSize)
        view.AppBar := !!DllCall("Shell32\SHAppBarMessage", "UInt", 0, "Ptr", data, "UPtr")
      }
      if (view.AppBar) {
        rectOffset := offset + A_PtrSize + 8
        NumPut("UInt", WindowsSyntheticWorkspacePanelHost.EDGE_CODES[edge], data, offset + A_PtrSize + 4)
        NumPut("Int", left, data, rectOffset), NumPut("Int", top, data, rectOffset + 4), NumPut("Int", right, data, rectOffset + 8), NumPut("Int", bottom, data, rectOffset + 12)
        DllCall("Shell32\SHAppBarMessage", "UInt", 2, "Ptr", data, "UPtr")
        ; Other app bars (the Windows taskbar) can push the proposed rectangle. Keep the thickness on our edge.
        left := NumGet(data, rectOffset, "Int"), top := NumGet(data, rectOffset + 4, "Int"), right := NumGet(data, rectOffset + 8, "Int"), bottom := NumGet(data, rectOffset + 12, "Int")
        switch edge {
          case "bottom": top := bottom - thickness
          case "top": bottom := top + thickness
          case "left": right := left + thickness
          case "right": left := right - thickness
        }
        NumPut("Int", left, data, rectOffset), NumPut("Int", top, data, rectOffset + 4), NumPut("Int", right, data, rectOffset + 8), NumPut("Int", bottom, data, rectOffset + 12)
        DllCall("Shell32\SHAppBarMessage", "UInt", 3, "Ptr", data, "UPtr")
        left := NumGet(data, rectOffset, "Int"), top := NumGet(data, rectOffset + 4, "Int"), right := NumGet(data, rectOffset + 8, "Int"), bottom := NumGet(data, rectOffset + 12, "Int")
      }
    }
  }

  _fit(view) {
    try {
      view.Gui.GetClientPos(,, &width, &height)
      if (width > 0 && height > 0)
        view.Gui.Control.Move(0, 0, width, height)
    }
  }

  ; Auto-hide: the panel slides away and leaves 2 pixels on its edge. The pointer on that strip shows it again.
  _hideView(view) {
    rect := view.Rect
    keep := 2
    switch this._settings["edge"] {
      case "bottom": y := rect["bottom"] - keep, x := rect["left"]
      case "top": y := rect["top"] - (rect["bottom"] - rect["top"]) + keep, x := rect["left"]
      case "left": x := rect["left"] - (rect["right"] - rect["left"]) + keep, y := rect["top"]
      case "right": x := rect["right"] - keep, y := rect["top"]
    }
    WinMove(x, y,,, view.Hwnd)
    view.Hidden := true
  }

  _pollAutoHide() {
    if (this._menuOpen)
      return
    previousMode := A_CoordModeMouse
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mouseX, &mouseY)
    CoordMode("Mouse", previousMode)
    for view in this._views {
      rect := view.Rect
      inside := mouseX >= rect["left"] && mouseX < rect["right"] && mouseY >= rect["top"] && mouseY < rect["bottom"]
      if (view.Hidden) {
        edgeHit := false
        switch this._settings["edge"] {
          case "bottom": edgeHit := mouseY >= rect["bottom"] - 2 && mouseY < rect["bottom"] && mouseX >= rect["left"] && mouseX < rect["right"]
          case "top": edgeHit := mouseY >= rect["top"] && mouseY < rect["top"] + 2 && mouseX >= rect["left"] && mouseX < rect["right"]
          case "left": edgeHit := mouseX >= rect["left"] && mouseX < rect["left"] + 2 && mouseY >= rect["top"] && mouseY < rect["bottom"]
          case "right": edgeHit := mouseX >= rect["right"] - 2 && mouseX < rect["right"] && mouseY >= rect["top"] && mouseY < rect["bottom"]
        }
        if (edgeHit) {
          WinMove(rect["left"], rect["top"],,, view.Hwnd)
          view.Hidden := false
          view.LeftAt := 0
        }
      } else if (inside)
        view.LeftAt := 0
      else if (!view.LeftAt)
        view.LeftAt := A_TickCount
      else if (A_TickCount - view.LeftAt >= WindowsSyntheticWorkspacePanelHost.AUTO_HIDE_DELAY_MS)
        this._hideView(view)
    }
  }

  _onAppBarMessage(wParam, lParam, msg, hwnd) {
    for view in this._views {
      if (view.Hwnd != hwnd)
        continue
      switch wParam {
        case 1:
          this._place(view)
        case 2:
          ; A full-screen window on this monitor: step back so it is not covered.
          WinSetAlwaysOnTop(lParam ? 0 : 1, view.Hwnd)
          if (lParam)
            DllCall("SetWindowPos", "Ptr", view.Hwnd, "Ptr", 1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
      }
      return 0
    }
  }

  ; Several display changes come together (a remote session reconnects). One timer waits for the last one.
  _onDisplayChange(*) {
    SetTimer(this._replaceTimer, -500)
  }

  _replaceViews() {
    if (this._opening) {
      this._replaceAgain := true
      return
    }
    if (!this._views.Length)
      return
    try this.Open(this._commandCallback, this._latestState, this._settings)
    catch Error as displayError
      this.LastError := displayError.Message
  }

  _stringify(value) {
    previousSilent := jsongo.silent_error
    try {
      jsongo.silent_error := false
      return jsongo.Stringify(value)
    } finally jsongo.silent_error := previousSilent
  }
}
