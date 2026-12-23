#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\scripts\ActionCatalog.ahk
#Include ..\includes\DeviceInputBindingsWindow.ahk


; The key binding in RDPWindowHandler.ahk would keep this script open, so it ends itself.
if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(ActionCatalogTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(ActionCatalogTests)


; Compares the action descriptions with the real methods. No plugin is created and no action runs.
class ActionCatalogTests {
   static TYPES := ["integer", "number", "string", "boolean", "color", "key", "layout", "action", "window"]

   T01_EveryPluginFileIsInTheCatalog() {
      names := Map()
      for plugin in ActionCatalog.PLUGINS
         names[plugin.Prototype.__Class] := true
      Loop Files A_ScriptDir "\..\plugins\*.ahk"
         Yunit.Assert(names.Has(RegExReplace(A_LoopFileName, "\.ahk$")), A_LoopFileName " is missing in scripts/ActionCatalog.ahk")
   }

   T02_EveryParameterIsDescribed() {
      for entry in DescribedActions() {
         Yunit.Assert(entry.action.Has("params"), entry.name " has no params list")
         for param in entry.action["params"] {
            label := entry.name "." (param is Map ? param.Get("name", "?") : param)
            Yunit.Assert(param is Map && param.Has("name") && param.Has("type") && param.Has("label"), label " needs a name, type and label")
            Yunit.Assert(ArrayContains(ActionCatalogTests.TYPES, param["type"]), label " has an unknown type")
         }
      }
   }

   T03_DescriptionsMatchTheMethods() {
      checked := 0
      for entry in DescribedActions() {
         Yunit.Assert(entry.plugin.Prototype.HasMethod(entry.name), entry.name " has no method")
         method := entry.plugin.Prototype.GetMethod(entry.name)
         params := entry.action["params"]
         Yunit.Assert(RegExMatch(entry.source, "m)^\s*" entry.name "\((.*)\)\s*(?:\{|=>)", &signature), entry.name " has no signature")
         if (method.IsVariadic)
            continue
         required := 0
         for param in params
            required += param.Has("default") ? 0 : 1
         Yunit.Assert(method.MaxParams - 1 = params.Length, entry.name " has " (method.MaxParams - 1) " parameters, described " params.Length)
         Yunit.Assert(method.MinParams - 1 = required, entry.name " needs " (method.MinParams - 1) " values, described " required)
         for idx, part in ActionFormat.Split(signature[1]) {
            RegExMatch(part, "^(\w+)\s*(?::=\s*(.*))?$", &code)
            param := params[idx]
            isWindow := param["type"] = "window"
            Yunit.Assert(code[1] = (isWindow ? "hwnd" : param["name"]), entry.name " parameter " idx " is " code[1])
            if (param.Has("default"))
               Yunit.Assert(Trim(code[2], "`"'") = (isWindow ? "0" : "" param["default"]), entry.name "." param["name"] " default is " code[2])
            checked += 1
         }
      }
      Yunit.Assert(checked > 50, "only " checked " parameters were compared")
   }

   T04_DefaultsAndOptionsPassTheirOwnCheck() {
      for entry in DescribedActions() {
         for param in entry.action["params"] {
            for option in param.Get("options", [])
               Yunit.Assert(ActionFormat._valueProblem(param, option["value"]) = "", entry.name "." param["name"])
         }
         text := ActionFormat.Write(entry.action, [])
         Yunit.Assert(text = entry.name "()", text)
      }
   }

   T05_CursorActionsAreMarked() {
      marked := Map()
      for entry in DescribedActions() {
         if (entry.action.Get("target", "") = "cursor")
            marked[entry.name] := true
      }
      for name in ["EnterGestureMode", "EnterWindowMovingMode", "EnterWindowResizingMode", "EnterWindowQuickPositioningMode", "UnstashHoveredWindow", "SkipIfBlocklisted"]
         Yunit.Assert(marked.Has(name), name)
   }

   T06_CatalogFileIsUpToDate() {
      saved := StrReplace(FileRead(A_ScriptDir "\..\ACTION_CATALOG.md", "UTF-8"), "`r`n", "`n")
      Yunit.Assert(saved == ActionCatalog.Build(), "run scripts/UpdateActionCatalog.ahk")
   }

   ; The shipped hotkeys must pass the same check as the ones that the user saves.
   T07_DefaultHotkeysAreValid() {
      definitions := Map()
      for entry in DescribedActions()
         definitions[entry.name] := entry.action
      count := 0
      for hotkeyText, text in GetDefaultHotkeysConfig() {
         problems := CatalogActionProblems(definitions, text)
         Yunit.Assert(!problems.Length, hotkeyText "=" text ": " (problems.Length ? problems[1]["message"] : ""))
         count += 1
      }
      Yunit.Assert(count > 50)
   }

   ; The list of the device window must have every value that it can open with, or it would save another one. No window is opened.
   T08_DeviceWindowKeepsEveryListValue() {
      checked := 0
      for entry in DescribedActions() {
         for field in ActionFormat.Fields(entry.action) {
            if (!field["options"].Length)
               continue
            values := []
            for option in field["options"]
               values.Push(option["value"])
            if (field.Has("default"))
               values.Push(field["default"])
            if (field["type"] != "window")
               values.Push("a saved value")
            for value in values {
               choices := DeviceInputBindingsWindow.ChoicesOf(field, value)
               place := DeviceInputBindingsWindow._choicePlace(choices, value)
               Yunit.Assert(place && "" choices[place]["value"] = "" value, entry.name "." field["key"] " loses " value)
               checked += 1
            }
            Yunit.Assert(DeviceInputBindingsWindow.ChoicesOf(field, values[1]).Length <= field["options"].Length + 1)
         }
      }
      Yunit.Assert(checked > 20, "only " checked " values were checked")
      windowField := Map("options", ActionFormat.WINDOW_OPTIONS, "type", "window", "default", "active")
      Yunit.Assert(DeviceInputBindingsWindow.ChoicesOf(windowField, 0)[1]["value"] = "active", "0 in old assignments is the active window")
   }
}

DescribedActions() {
   entries := []
   for plugin in ActionCatalog.PLUGINS {
      name := plugin.Prototype.__Class
      source := ReadRepoFile((name = "GeneralHandlers" ? "includes\" : "plugins\") name ".ahk")
      for action in ActionCatalog.Descriptor(plugin).Get("actions", [])
         entries.Push({plugin: plugin, name: action["action"], action: action, source: source})
   }
   return entries
}

CatalogActionProblems(definitions, text) {
   call := ActionFormat.ParseCall(text)
   if (!definitions.Has(call.name))
      return [Map("path", "", "message", "Unknown action: " call.name)]
   bound := ActionFormat.Bind(call.arguments, definitions[call.name])
   return bound.problems.Length ? bound.problems : ActionFormat.Problems(definitions[call.name], bound.values, (nested) => CatalogActionProblems(definitions, nested))
}
