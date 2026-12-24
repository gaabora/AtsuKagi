#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\WebViewHost.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(WebViewHostTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(WebViewHostTests)

; The tests use a fake WebView. They create no window.
class WebViewGui {
}

class WebViewCtrl {
}

class WebViewHostCoreFake {
   Settings := {}
   Events := Map()
   Objects := Map("gui", "library", "global", "library")
   ClearedHosts := []

   __Call(methodName, params) {
      if (SubStr(methodName, 1, 4) != "add_")
         throw Error("Unknown fake core method: " methodName)
      this.Events[SubStr(methodName, 5)] := params[1]
      return this.Events.Count
   }

   AddHostObjectToScript(objectName, hostObject) => this.Objects[objectName] := hostObject
   ClearVirtualHostNameToFolderMapping(hostName) => this.ClearedHosts.Push(hostName)
   Emit(eventName, args) => this.Events[eventName].Call(this, args)

   RemoveHostObjectFromScript(objectName) {
      if (this.Objects.Has(objectName))
         this.Objects.Delete(objectName)
   }
}

class WebViewHostViewFake {
   Functions := Map()
   Control := {wv: WebViewHostCoreFake()}
   AddCallbackToScript(functionName, callback) => this.Functions[functionName] := callback
}

; Rules with two functions and one allowed page, plus the given options.
WebViewHostTestRules(more*) => Map("functions", Map("ReadState", (*) => 1, "Close", (*) => 2), "allowsPage", (uri) => uri = WebViewHostTests.PAGE, more*)

class WebViewHostTests {
   static PAGE := "https://page.invalid/index.html"

   ThePageGetsOnlyTheListedFunctions() {
      view := WebViewHostViewFake()
      core := view.Control.wv
      events := WebViewHost.Limit(view, WebViewHostTestRules())
      Yunit.Assert(view.Functions.Count = 2 && view.Functions.Has("ReadState") && view.Functions.Has("Close"))
      Yunit.Assert(!core.Objects.Count, "the open gui and global objects of the library must be removed")
      Yunit.Assert(core.ClearedHosts.Length = 1 && core.ClearedHosts[1] = "ahk.localhost", "a window with its own pages must not serve the project folder")
      for settingName in WebViewHost.BROWSER_FEATURES
         Yunit.Assert(core.Settings.%settingName% = false, settingName)
      Yunit.Assert(events.Length = 4 && events[1]["removeMethod"] = "remove_NavigationStarting" && events[1]["token"] = 1)
   }

   OptionsKeepTheProjectFolderAndChosenFeatures() {
      view := WebViewHostViewFake()
      core := view.Control.wv
      limited := {Minimize: (*) => 1}
      WebViewHost.Limit(view, WebViewHostTestRules("objects", Map("gui", limited), "featuresOff", ["IsStatusBarEnabled"], "projectFolder", true))
      Yunit.Assert(!core.ClearedHosts.Length && ObjOwnPropCount(core.Settings) = 1 && core.Settings.IsStatusBarEnabled = false)
      Yunit.Assert(core.Objects.Count = 1 && core.Objects["gui"] = limited, "the page gets the limited object in place of the open one")
   }

   EachNavigationRemovesTheOpenObjectsAgain() {
      view := WebViewHostViewFake()
      core := view.Control.wv
      limited := {Minimize: (*) => 1}
      WebViewHost.Limit(view, WebViewHostTestRules("objects", Map("gui", limited)))
      ; WebViewToo adds "global" again before each navigation to a .localhost page.
      core.Objects["global"] := "library"
      allowed := {Uri: WebViewHostTests.PAGE, Cancel: false}
      core.Emit("NavigationStarting", allowed)
      Yunit.Assert(!allowed.Cancel && !core.Objects.Has("global") && core.Objects["gui"] = limited)
      core.Objects["global"] := "library"
      other := {Uri: "https://example.com/", Cancel: false}
      core.Emit("NavigationStarting", other)
      Yunit.Assert(other.Cancel && !core.Objects.Has("global"), "a page that is not allowed must not open")
   }

   FramesNewWindowsAndDownloadsAreRefused() {
      view := WebViewHostViewFake()
      core := view.Control.wv
      WebViewHost.Limit(view, WebViewHostTestRules())
      frame := {Cancel: false}, popup := {Handled: false}, download := {Cancel: false, Handled: false}
      core.Emit("FrameNavigationStarting", frame)
      core.Emit("NewWindowRequested", popup)
      core.Emit("DownloadStarting", download)
      Yunit.Assert(frame.Cancel && popup.Handled && download.Cancel && download.Handled)
   }

   OnlyPagesOfTheProjectFolderAreProjectPages() {
      Yunit.Assert(WebViewHost.IsProjectPage("https://ahk.localhost/ui/dist/index.html") && WebViewHost.IsProjectPage("HTTPS://AHK.localhost/includes/ui/settings.html"))
      for uri in ["https://example.com/", "http://ahk.localhost/x.html", "https://ahk.localhost.example.com/", "https://example.com/?https://ahk.localhost/", "data:text/html,x"]
         Yunit.Assert(!WebViewHost.IsProjectPage(uri), uri)
   }

   ; The settings pages call host functions by name. Each name must be in the list of AKGui, or the page loses that function.
   TheSettingsPagesCallOnlyListedFunctions() {
      source := ReadRepoFile("includes\AKGui.ahk")
      Yunit.Assert(!InStr(source, "WebViewGui(") && !InStr(source, "AddCallbackToScript("), "the settings window must be made by WebViewHost")
      listed := Map()
      position := 1
      while (position := RegExMatch(source, 'm)^\s*functions\["(\w+)"\] := ', &match, position)) {
         listed[match[1]] := true
         position += match.Len
      }
      Yunit.Assert(listed.Count > 30)
      for pagePath, pattern in Map("ui\src\host\HostBridge.ts", 'this\.call(?:Parsed)?\("(\w+)"', "includes\ui\classes\AhkHostBridge.js", "this\.host\.(\w+)\(") {
         page := ReadRepoFile(pagePath)
         position := 1, found := 0
         while (position := RegExMatch(page, pattern, &match, position)) {
            Yunit.Assert(listed.Has(match[1]), pagePath " calls " match[1] ", which the settings window does not give to the page")
            position += match.Len
            found += 1
         }
         Yunit.Assert(found > 20, pagePath)
      }
   }
}
