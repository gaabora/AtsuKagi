; The script that uses this class also includes WebViewToo-main\Lib\WebViewToo.ahk. This file does not include it, so a test can give its own WebViewGui.
; The one place for the setup of a WebView window of Haribol: the WebView2 loader, the browser features that are off, the pages that the window may open, and the host functions that its page gets.
; WebViewToo gives each page two open host objects by itself: "gui" calls any method of the window, and "global" reads any function or global variable of the script, for example FileDelete. Limit removes both. WebViewToo adds "global" again at each navigation to a .localhost page, so Limit removes it there again.
class WebViewHost {
  static LIBRARY_OBJECTS := ["gui", "global"]
  static BROWSER_FEATURES := ["AreDefaultContextMenusEnabled", "IsStatusBarEnabled", "AreDevToolsEnabled", "AreDefaultScriptDialogsEnabled", "IsZoomControlEnabled", "AreBrowserAcceleratorKeysEnabled"]
  ; WebViewToo serves the project folder (or the resources of the compiled program) from this host.
  static PROJECT_HOST := "ahk.localhost"
  static PROJECT_ORIGIN := "https://ahk.localhost/"

  ; The settings object of WebViewGui with the size and the path of the WebView2 loader.
  static LoaderSettings(width, height) {
    settings := {DefaultWidth: width, DefaultHeight: height}
    loaderName := (A_PtrSize * 8) "bit\WebView2Loader.dll"
    if (A_IsCompiled) {
      WebViewCtrl.CreateFileFromResource(loaderName, WebViewCtrl.TempDir)
      settings.DllPath := WebViewCtrl.TempDir "\" loaderName
    } else {
      SplitPath(A_LineFile,, &libDirectory)
      if (FileExist(libDirectory "\WebViewToo-main\Lib\" loaderName))
        settings.DllPath := libDirectory "\WebViewToo-main\Lib\" loaderName
    }
    return settings
  }

  ; A new window with the limits of Limit.
  static Create(guiOptions, title, settings, rules) {
    view := WebViewGui(guiOptions, title,, settings)
    WebViewHost.Limit(view, rules)
    return view
  }

  ; Sets the web view of a WebViewGui to the whole client area of its window. Call it after each Show or Move that can change the size.
  ; WebViewGui changes the web view only in its Size event, and that event does not always come, for example for a size that changes while the window is hidden. Then the page stays at the start size in the upper left corner.
  static Fit(view) {
    view.GetClientPos(,, &clientWidth, &clientHeight)
    if (clientWidth > 0 && clientHeight > 0)
      view.Control.Move(0, 0, clientWidth, clientHeight)
  }

  ; True for a page of the project folder.
  static IsProjectPage(uri) => InStr(uri, WebViewHost.PROJECT_ORIGIN) = 1

  ; Applies the limits to a new WebViewGui, or to the test double of one. rules is a Map:
  ;   "functions"     - Map of name and callback. The page gets these host functions and no other. A callback gets the WebView control first, then the values from the page.
  ;   "allowsPage"    - function (uri) that returns true for a page that the window may open. Each other navigation of the window is cancelled.
  ;   "objects"       - optional Map of name and object with a fixed set of methods, for a page that calls host.<name>.<method>().
  ;   "featuresOff"   - optional names of browser settings to turn off. The default is all of BROWSER_FEATURES.
  ;   "projectFolder" - optional. True keeps PROJECT_HOST for a page that loads from the project folder. The default removes it.
  ; Frames, new windows and downloads are always refused.
  ; Returns the registered events as Maps with "removeMethod", "token" and "callback", for a caller that removes them at close.
  static Limit(view, rules) {
    core := view.Control.wv
    objects := rules.Get("objects", Map())
    WebViewHost._removeLibraryObjects(core, Map())
    if (!rules.Get("projectFolder", false))
      try core.ClearVirtualHostNameToFolderMapping(WebViewHost.PROJECT_HOST)
    for settingName in rules.Get("featuresOff", WebViewHost.BROWSER_FEATURES)
      try core.Settings.%settingName% := false
    for objectName, hostObject in objects
      core.AddHostObjectToScript(objectName, hostObject)
    for functionName, callback in rules["functions"]
      view.AddCallbackToScript(functionName, callback)
    handlers := [
      ["NavigationStarting", ObjBindMethod(WebViewHost, "_onNavigation", objects, rules["allowsPage"])],
      ["FrameNavigationStarting", ObjBindMethod(WebViewHost, "_onFrameNavigation")],
      ["NewWindowRequested", ObjBindMethod(WebViewHost, "_onNewWindow")],
      ["DownloadStarting", ObjBindMethod(WebViewHost, "_onDownload")]
    ]
    events := []
    for handler in handlers {
      token := core.%"add_" handler[1]%(handler[2])
      events.Push(Map("removeMethod", "remove_" handler[1], "token", token, "callback", handler[2]))
    }
    return events
  }

  ; keptObjects has the names that the window itself added again with a limited object.
  static _removeLibraryObjects(core, keptObjects) {
    for objectName in WebViewHost.LIBRARY_OBJECTS {
      if (!keptObjects.Has(objectName))
        try core.RemoveHostObjectFromScript(objectName)
    }
  }

  static _onNavigation(keptObjects, allowsPage, core, args) {
    WebViewHost._removeLibraryObjects(core, keptObjects)
    if (!allowsPage.Call(args.Uri))
      args.Cancel := true
  }

  static _onFrameNavigation(core, args) {
    args.Cancel := true
  }

  static _onNewWindow(core, args) {
    args.Handled := true
  }

  static _onDownload(core, args) {
    args.Cancel := true
    args.Handled := true
  }
}
