#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\includes\ActionFormat.ahk


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(ActionFormatTests)
else
   Yunit.Use(YunitWindow).Test(ActionFormatTests)


class ActionFormatTests {
   static GESTURE := Map("action", "Gesture", "params", [Map("name", "fingers", "type", "integer", "default", 1, "validation", Map("min", 1, "max", 10)), Map("name", "movingThreshold", "type", "integer", "default", 0), Map("name", "runIfNoMove", "type", "action", "default", "")])
   static RUN := Map("action", "Run", "params", [Map("name", "cmdLine", "type", "string")])
   static SHOW := Map("action", "Show", "params", [Map("name", "text", "type", "string"), Map("name", "title", "type", "string", "default", "")])
   static IF := Map("action", "If", "params", [Map("name", "first", "type", "action"), Map("name", "second", "type", "action"), Map("name", "third", "type", "action")])
   static WINDOW := Map("action", "Opacity", "params", [Map("name", "value", "type", "integer", "default", -1, "validation", Map("min", 0, "max", 255)), ActionFormat.WindowParam()])

   T01_OldPositionalTextKeepsItsMeaning() {
      AssertActionValues("Gesture(1, 4)", ActionFormatTests.GESTURE, ["1", "4"])
      AssertActionValues("Gesture(4, 4, ToggleTaskView)", ActionFormatTests.GESTURE, ["4", "4", "ToggleTaskView"])
      AssertActionValues("Gesture", ActionFormatTests.GESTURE, [])
      AssertActionValues("Gesture()", ActionFormatTests.GESTURE, [])
      AssertActionValues("Run({Blind} {vkE8})", ActionFormatTests.RUN, ["{Blind} {vkE8}"])
      AssertActionValues("Run(.)", ActionFormatTests.RUN, ["."])
      AssertActionValues("If(A, B(1, 2), C(D(3), 4))", ActionFormatTests.IF, ["A", "B(1, 2)", "C(D(3), 4)"])
   }

   T02_NamesCountOnlyForKnownParameters() {
      AssertActionValues("Gesture(movingThreshold=4, fingers=2)", ActionFormatTests.GESTURE, ["2", "4"])
      AssertActionValues("Gesture(2, runIfNoMove = Other(a=1, b))", ActionFormatTests.GESTURE, ["2", unset, "Other(a=1, b)"])
      AssertActionValues("Run(set name=value)", ActionFormatTests.RUN, ["set name=value"])
      AssertActionValues("Run(PATH=C:\tools)", ActionFormatTests.RUN, ["PATH=C:\tools"])
      AssertActionValues("Run(CMDLINE=a=b)", ActionFormatTests.RUN, ["a=b"])
      for text, part in Map("Gesture(speed=4)", 'unknown parameter "speed"', "Gesture(fingers=1, 4)", "has a name", "Gesture(fingers=1, fingers=2)", "two values", "Gesture(1, 2, A, 4)", "at most 3", "Show(text=a, extra=b)", 'unknown parameter "extra"') {
         problems := BindActionText(text, SubStr(text, 1, 4) = "Show" ? ActionFormatTests.SHOW : ActionFormatTests.GESTURE).problems
         Yunit.Assert(problems.Length && InStr(problems[1]["message"], part), text)
      }
   }

   T03_QuotesAndSkippedValues() {
      AssertActionValues('Run("scrnsave.scr /s")', ActionFormatTests.RUN, ["scrnsave.scr /s"])
      AssertActionValues('Show("a, (b", title="x ""y"" = z")', ActionFormatTests.SHOW, ["a, (b", 'x "y" = z'])
      AssertActionValues('Run("C:\my dir\app.exe" /x)', ActionFormatTests.RUN, ['"C:\my dir\app.exe" /x'])
      AssertActionValues('Run(")', ActionFormatTests.RUN, ['"'])
      AssertActionValues('Show("", "")', ActionFormatTests.SHOW, ["", ""])
      AssertActionValues("Gesture(, 4)", ActionFormatTests.GESTURE, [unset, "4"])
      AssertActionValues("Gesture(fingers=, movingThreshold=4)", ActionFormatTests.GESTURE, [unset, "4"])
      AssertActionValues('If(A("1, )"), B, C)', ActionFormatTests.IF, ['A("1, )")', "B", "C"])
   }

   T04_WrittenTextReadsBack() {
      Yunit.Assert(ActionFormat.Write(ActionFormatTests.GESTURE, Map("fingers", 1, "movingThreshold", 4)) == "Gesture(movingThreshold=4)")
      Yunit.Assert(ActionFormat.Write(ActionFormatTests.GESTURE, []) == "Gesture()")
      Yunit.Assert(ActionFormat.Write(ActionFormatTests.WINDOW, Map("window", "cursor")) == "Opacity(window=cursor)")
      Yunit.Assert(ActionFormat.Write(ActionFormatTests.IF, ["A", "B(1, 2)", "C"]) == "If(first=A, second=B(1, 2), third=C)")
      for value in ["plain", "a, b", "(", ")", '"', 'say "hi"', "a=b", " outer ", "", "C:\dir\", 'x"', '"",""', "title=1", "Привет"]
         AssertActionValues(ActionFormat.Write(ActionFormatTests.SHOW, [value, value]), ActionFormatTests.SHOW, value = "" ? [""] : [value, value])
      nested := ActionFormat.Write(ActionFormatTests.SHOW, ["a, )", 'b "c"'])
      AssertActionValues(ActionFormat.Write(ActionFormatTests.IF, [nested, nested, nested]), ActionFormatTests.IF, [nested, nested, nested])
      twice := ActionFormat.Write(ActionFormatTests.IF, [nested, "B", "C"])
      AssertActionValues(ActionFormat.Write(ActionFormatTests.IF, [twice, "B", "C"]), ActionFormatTests.IF, [twice, "B", "C"])
   }

   T05_ChecksUseTheDescription() {
      for entry in [[ActionFormatTests.GESTURE, ["11"], "fingers", "at most 10"], [ActionFormatTests.GESTURE, ["1.5"], "fingers", "whole number"], [ActionFormatTests.RUN, [], "cmdLine", "needs a value"], [ActionFormatTests.RUN, [""], "cmdLine", "needs a value"], [ActionFormatTests.WINDOW, ["1", "mouse"], "window", "active or cursor"], [ActionFormatTests.RUN, ["a`nb"], "cmdLine", "line break"]] {
         problems := ActionTextProblems(entry[1], entry[2])
         Yunit.Assert(problems.Length = 1 && problems[1]["parameter"] = entry[3] && InStr(problems[1]["message"], entry[4]), entry[4])
      }
      for entry in [[ActionFormatTests.WINDOW, ["-1", "cursor"]], [ActionFormatTests.WINDOW, [-1, 0]], [ActionFormatTests.WINDOW, ["", ""]], [ActionFormatTests.SHOW, ["a", ""]]]
         Yunit.Assert(!ActionTextProblems(entry[1], entry[2]).Length)
      Yunit.Assert(ActionTextProblems(ActionFormatTests.WINDOW, [-2]).Length = 1, "-1 is allowed only because it is the default")
      typed := Map("action", "Typed", "params", [Map("name", "flag", "type", "boolean", "default", false), Map("name", "color", "type", "color", "default", -1), Map("name", "style", "type", "string", "default", "info", "options", [Map("value", "info"), Map("value", "error")])])
      Yunit.Assert(!ActionTextProblems(typed, ["true", "0xAACCFF", "Error"]).Length && !ActionTextProblems(typed, ["0", "#aabbcc"]).Length)
      Yunit.Assert(ActionTextProblems(typed, ["yes", "red", "loud"]).Length = 3)
   }

   T06_NestedProblemsHaveAPath() {
      nestedProblems(text) => text = "Bad" ? [Map("parameter", "x", "path", "x", "message", "Bad: x is wrong.")] : []
      problems := ActionFormat.Problems(ActionFormatTests.IF, ["A", "Bad", "C"], nestedProblems)
      Yunit.Assert(problems.Length = 1 && problems[1]["parameter"] = "second" && problems[1]["path"] = "second.x" && InStr(problems[1]["message"], "Bad: x is wrong."))
   }

   T07_WindowIsFoundJustBeforeTheCall() {
      calls := []
      find(kind) => (calls.Push(kind), 0x123)
      resolved := ActionFormat.Resolve(ActionFormatTests.WINDOW, ["7", "cursor"], find)
      Yunit.Assert(resolved.values.Length = 2 && resolved.values[1] = 7 && resolved.values[2] = 0x123 && !resolved.noWindow)
      for value in ["active", "", 0, "0"]
         Yunit.Assert(ActionFormat.Resolve(ActionFormatTests.WINDOW, ["7", value], find).values.Length = 1)
      Yunit.Assert(ActionFormat.Resolve(ActionFormatTests.WINDOW, ["7", 0x456], find).values[2] = 0x456)
      Yunit.Assert(calls.Length = 1, "only cursor looks for a window")
      Yunit.Assert(ActionFormat.Resolve(ActionFormatTests.WINDOW, ["7", "cursor"], (*) => 0).noWindow)
      skipped := ActionFormat.Resolve(ActionFormatTests.WINDOW, [unset, "cursor"], find).values
      Yunit.Assert(skipped.Length = 2 && !skipped.Has(1))
      Yunit.Assert(((first := "default", second := 0) => first "/" second)(skipped*) = "default/291", "a skipped value uses the default of the method")
   }

   T08_SettingsGetFieldDescriptions() {
      fields := ActionFormat.Fields(ActionFormatTests.WINDOW)
      Yunit.Assert(fields[1]["key"] = "value" && fields[1]["control"] = "number" && fields[1]["validation"]["max"] = 255 && !fields[1]["validation"]["required"])
      Yunit.Assert(fields[2]["control"] = "select" && fields[2]["options"].Length = 2 && fields[2]["default"] = "active")
      Yunit.Assert(ActionFormat.Fields(ActionFormatTests.RUN)[1]["validation"]["required"] && !ActionFormat.Fields(ActionFormatTests.RUN)[1].Has("default"))
      hints := Map("action", "Hints", "params", [Map("name", "layout", "type", "layout", "default", "", "defaultLabel", "Next", "rowText", "to {}", "choices", [Map("value", "ENG")])])
      hint := ActionFormat.Fields(hints)[1]
      Yunit.Assert(hint["control"] = "select" && hint["options"].Length = 1 && hint["defaultLabel"] = "Next" && hint["rowText"] = "to {}")
      Yunit.Assert(!ActionTextProblems(hints, ["RUS"]).Length, "choices are only suggestions")
      command := Map("action", "Command", "params", [Map("name", "command", "options", [Map("value", "up"), Map("value", "down")]), Map("name", "keyId", "default", "")])
      Yunit.Assert(ActionFormat.FirstArgChoices(command).Length = 2 && !ActionFormat.FirstArgChoices(ActionFormatTests.WINDOW).Length)
   }

   T09_ActionsWithoutDescriptionsKeepTheirValues() {
      Yunit.Assert(ActionFormat.Bind(["a=1", '"b"'], 0).values[1] = "a=1" && ActionFormat.Bind(["a=1", '"b"'], 0).values[2] = "b")
      Yunit.Assert(!ActionTextProblems(Map("action", "Free"), ["a", "b"]).Length)
   }
}

BindActionText(text, definition) => ActionFormat.Bind(ActionFormat.ParseCall(text).arguments, definition)

ActionTextProblems(definition, values) => ActionFormat.Problems(definition, values, (*) => [])

AssertActionValues(text, definition, expected) {
   bound := BindActionText(text, definition)
   Yunit.Assert(!bound.problems.Length, text)
   Yunit.Assert(bound.values.Length = expected.Length, text ": " bound.values.Length " values")
   for idx, value in expected
      Yunit.Assert(IsSet(value) ? bound.values.Has(idx) && bound.values[idx] == value : !bound.values.Has(idx), text ": value " idx)
}
