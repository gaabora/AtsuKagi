#Requires AutoHotKey v2.0
; A warning is a line of the run, not a dialog that waits.
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\lib\helpers.ahk
#Include ..\lib\jsongo.ahk
#Include ..\lib\Notify.ahk
#Include ..\lib\WebViewToo-main\Lib\WebViewToo.ahk
#Include ..\includes\WindowsConstants.ahk
#Include ..\includes\AKBase.ahk
#Include ..\includes\AKPlugin.ahk
#Include ..\includes\WindowLists.ahk
#Include ..\plugins\Workspaces.ahk

; The commands of the overview page go through the real handlers of WorkspaceOverview and Workspaces, as JSON from the page. Only the screen, the page, the settings file and the programs of the quick panel are fakes.
; The example page (ui/src/example.ts) has its own handlers, so it did not show two errors of these (2026-12-26): a command without a workspace, and the preview of the rule card.

; The log levels of the app, without the app.
class AKApp extends AKBase {
}

; The overview without a window and without a page.
class PageTestOverview extends WorkspaceOverview {
  Opened := 0, Closed := 0, Posts := 0
  Open() {
    this.IsOpen := true, this.Opened++
  }
  Close(*) {
    this.Closed++
    this._rule := 0
  }
  _postState() => this.Posts++
  _postIcons() => 0
  _takeFocus() => 0
  _refreshSoon() => 0
}

class PageTestQuick {
  Count := 3, Runs := [], Added := [], Removed := [], Moved := []
  Stays(idx) => idx = 1
  Run(idx) => this.Runs.Push(idx)
  Add(kind, ownerHwnd) => (this.Added.Push(kind), true)
  Remove(idx) => this.Removed.Push(idx)
  Move(idx, step) => this.Moved.Push(idx ":" step)
  IconOf(idx) => idx = 2 ? 1 : 0
}

class PageTestApp {
  Config := Map("BLOCKLISTS", Map("AutoClose", "exe:nag.exe +title:Buy now"))
  Saved := []
  SaveWindowList(oldName, name, windowsJson) {
    this.Saved.Push(name "=" windowsJson)
    return Map("ok", true)
  }
}

class PageTest {
  static Make() {
    plugin := {}
    plugin.base := Workspaces.Prototype
    plugin.App := PageTestApp()
    plugin._watch := WorkspaceRules()
    plugin._windows := {ProcessOf: (self, hwnd) => 0, RootOf: (self, hwnd) => hwnd}
    plugin._dock := {Refresh: (*) => 0}
    plugin.DefineProp("ToolTip", {Call: (*) => 0})
    plugin.DefineProp("outputDebugLine", {Call: (*) => 0})
    plugin._watch.ReadList := ObjBindMethod(plugin, "_listText")
    page := PageTestOverview({}, {})
    page.IsOpen := true
    page._view := {ForgetIcons: (*) => 0, Post: (*) => 0}
    page._gui := {Hwnd: 0}
    page.Quick := PageTestQuick()
    page.ReadSettings := (*) => {}
    page.RuleWindows := ObjBindMethod(plugin, "_ruleWindows")
    page.RulePreview := ObjBindMethod(plugin, "_rulePreview")
    page.RuleSave := ObjBindMethod(plugin, "_ruleSave")
    return {page: page, plugin: plugin}
  }

  static Send(page, json) => page._onPageMessage(jsongo.Parse(json))
}

class WorkspacePageTests {
  T01_QuickCommandsComeWithoutAWorkspace() {
    test := PageTest.Make(), page := test.page, quick := page.Quick
    PageTest.Send(page, '{"type":"command","name":"quick","value":0}')
    PageTest.Send(page, '{"type":"command","name":"quick","value":2}')
    PageTest.Send(page, '{"type":"command","name":"quick","value":9}')
    PageTest.Send(page, '{"type":"command","name":"quick-add","value":"folder"}')
    cleared := []
    page._view.Post := (self, type, fields*) => type = "icon" && fields[4] = "" && cleared.Push(fields[2])
    PageTest.Send(page, '{"type":"command","name":"quick-remove","value":1}')
    Yunit.Assert(cleared.Length = 2 && cleared[1] = -1 && cleared[2] = -3, "items without an icon lose the icon that their number had before")
    PageTest.Send(page, '{"type":"command","name":"quick-move","value":"0,1"}')
    Yunit.Assert(quick.Runs.Length = 2 && quick.Runs[1] = 1 && quick.Runs[2] = 3, "a switch runs in the overview, a program after it closed, a wrong number does nothing")
    Yunit.Assert(page.Closed = 1, "only the program closes the overview")
    Yunit.Assert(quick.Added.Length = 1 && quick.Removed[1] = 2 && quick.Moved[1] = "1:1", "add, remove and move get their numbers")
    page.Quick := 0
    PageTest.Send(page, '{"type":"command","name":"quick","value":0}')
    PageTest.Send(page, '{"type":"command","name":"some-new-command"}')
    Yunit.Assert(true, "without a panel and with an unknown command nothing happens")
  }

  T02_TheRuleCardWithoutAWindow() {
    test := PageTest.Make(), page := test.page
    PageTest.Send(page, '{"type":"command","name":"rule","id":0,"workspace":1,"value":""}')
    Yunit.Assert(!page._rule, "the menu item of no window opens no card")
    page.OpenRule(0)
    Yunit.Assert(page._rule && page._rule["recent"].Length = 0, "the action with no window opens an empty card")
    PageTest.Send(page, '{"type":"command","name":"rule-preview","value":""}')
    Yunit.Assert(page._rule["problem"] = "" && page._rule["matches"].Length = 0, "an empty entry fits nothing")
    PageTest.Send(page, '{"type":"command","name":"rule-close"}')
    Yunit.Assert(!page._rule, "the card closes")
    PageTest.Send(page, '{"type":"command","name":"rule-preview","value":"exe:a.exe"}')
    PageTest.Send(page, '{"type":"command","name":"rule-save","value":"{}"}')
    Yunit.Assert(!page._rule && !test.plugin.App.Saved.Length, "without a card the commands of the card do nothing")
  }

  T03_ThePreviewOfTheRuleCard() {
    test := PageTest.Make(), page := test.page
    test.plugin._watch.Recent.Push({Hwnd: 0x12345, Time: A_Now, Program: "gone.exe", Class: "Gone", Title: "Gone window"})
    page.OpenRule(0)
    Yunit.Assert(page._rule["recent"].Length = 1 && page._rule["recent"][1]["open"] = 0, "a window that is gone stays in the list")
    PageTest.Send(page, '{"type":"command","name":"rule-preview","value":"title~:(unclosed"}')
    Yunit.Assert(page._rule["problem"] != "" && page._rule["matches"].Length = 0, "a broken expression gives its problem")
    PageTest.Send(page, '{"type":"command","name":"rule-preview","value":"exe:explorer.exe"}')
    Yunit.Assert(page._rule["problem"] = "", "a good entry has no problem")
    found := false
    for window in WindowReader.OpenWindows() {
      if (WinGetProcessName(window.hwnd) = "explorer.exe")
        found := true
    }
    Yunit.Assert(!found || page._rule["matches"].Length > 0, "the open windows that fit are in the card")
  }

  T04_SavingARule() {
    test := PageTest.Make(), page := test.page, app := test.plugin.App
    page.OpenRule(0)
    for request in ['not json', '{"entry":"","action":"close"}', '{"entry":"exe:tool.exe","action":""}', '{"entry":"exe:tool.exe","action":"close"}', '{"entry":"title~:(x","action":"ignore"}'] {
      PageTest.Send(page, '{"type":"command","name":"rule-save","value":' jsongo.Stringify(request) '}')
      Yunit.Assert(page._rule && page._rule["problem"] != "", "not saved, with the reason: " request)
    }
    Yunit.Assert(!app.Saved.Length, "nothing is written")
    PageTest.Send(page, '{"type":"command","name":"rule-save","value":' jsongo.Stringify('{"entry":"exe:nag.exe +title:Buy now","action":"workspace","workspace":3}') '}')
    Yunit.Assert(!page._rule, "a good rule closes the card")
    Yunit.Assert(app.Saved.Length = 2 && InStr(app.Saved[1], "AutoClose=") = 1 && InStr(app.Saved[2], "OnWorkspace3=") = 1 && InStr(app.Saved[2], "Buy now"), "the entry leaves AutoClose and goes to OnWorkspace3")
  }
}

if (A_Args.Length && A_Args[1] = "--cli") {
  OnError((err, *) => (FileAppend("FAIL: WorkspacePageTests uncaught error: " err.Message " " err.Stack "`n", "*"), ExitApp(1)))
  SetTimer(() => (FileAppend("FAIL: WorkspacePageTests did not end in 60 s`n", "*"), ExitApp(1)), -60000)
  Yunit.Use(YunitStdOut).Test(WorkspacePageTests)
  ExitApp()
}
else
  Yunit.Use(YunitWindow).Test(WorkspacePageTests)
