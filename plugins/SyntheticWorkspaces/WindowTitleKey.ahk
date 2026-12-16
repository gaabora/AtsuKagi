; Read a stable key from a window title, such as the folder of a VS Code window.
; Apps with several windows (VS Code, browsers) cannot be told apart by executable and class. The title key tells them apart, and a saved title profile keeps the workspace of each key across an app or PC restart.
; Add a rule to Rules to support a new app. Fields:
;   executableNames - the executables that use the rule (case does not matter).
;   appNames - the app name that the title ends with. The key does not include it.
;   stripPatterns - regular expressions to remove from the title before the key is read.
;   part - "last" keeps only the last remaining title part (VS Code puts the folder there). "all" keeps all remaining parts.
; Apps without a rule use DefaultRule: it removes the last title part (usually the app name) and keeps the rest.
class SyntheticWorkspaceWindowTitleKey {
  static Rules := [
    Map("executableNames", ["Code.exe", "Code - Insiders.exe", "VSCodium.exe", "Cursor.exe", "Windsurf.exe"],
      "appNames", ["Visual Studio Code - Insiders", "Visual Studio Code", "VSCodium", "Cursor", "Windsurf"],
      "stripPatterns", ["\s*\[(Administrator|Администратор|Extension Development Host)\]\s*"],
      "part", "last")
  ]

  static DefaultRule := Map("executableNames", [], "appNames", [], "stripPatterns", [], "part", "all")

  ; Title parts are separated by a dash, an en dash, an em dash or a bar with spaces around it.
  static Separator := "\s+[-" Chr(0x2013) Chr(0x2014) "|]\s+"

  ; Return the key, or "" when the title has no stable key.
  static Read(executableName, title) {
    if (Type(title) != "String" || title = "")
      return ""
    rule := this.RuleFor(executableName)
    text := title
    for pattern in rule["stripPatterns"]
      text := RegExReplace(text, pattern, " ")
    text := this._clean(text)
    appFound := false
    for appName in rule["appNames"] {
      if (StrCompare(text, appName, false) = 0)
        return ""
      if (RegExMatch(text, "i)^(.*?)" this.Separator "\Q" appName "\E$", &found)) {
        text := found[1]
        appFound := true
        break
      }
    }
    if (!appFound) {
      ; Without a known app name the last part is the app name. A title with one part has no key.
      if (!RegExMatch(text, "^(.*?)" this.Separator "(?:(?!" this.Separator ").)+$", &found))
        return ""
      text := found[1]
    }
    if (rule["part"] = "last") {
      parts := StrSplit(RegExReplace(text, this.Separator, Chr(0x1F)), Chr(0x1F))
      text := parts[parts.Length]
    }
    return this._clean(text)
  }

  static RuleFor(executableName) {
    for rule in this.Rules {
      for ruleExecutable in rule["executableNames"] {
        if (StrCompare(ruleExecutable, executableName, false) = 0)
          return rule
      }
    }
    return this.DefaultRule
  }

  ; Remove dirty markers and counters, and join white space.
  static _clean(text) {
    text := Trim(RegExReplace(text, "\s+", " "))
    loop 3 {
      before := text
      text := RegExReplace(text, "^(?:[" Chr(0x25CF) Chr(0x2022) "*]\s*|\(\d+\)\s*|\[\d+\]\s*)", "")
      text := RegExReplace(text, "(?:\s*[" Chr(0x25CF) Chr(0x2022) "*]|\s*\(\d+\)|\s*\[\d+\])$", "")
      text := Trim(text)
      if (text = before)
        break
    }
    return text
  }
}
