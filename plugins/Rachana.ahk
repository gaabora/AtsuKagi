; Sends commands to the running Rachana score editor through its local control API (POST http://127.0.0.1:47869/__control-surface).
; Rachana owns the Zones, modifiers and hold rules of its control surface. An action here only presses, turns or sets a control of that surface.
class Rachana extends AKPlugin {
  static URL := "http://127.0.0.1:47869/__control-surface"
  ; After a failed connection, requests are skipped for this time, so a turned wheel does not wait for each step.
  static RETRY_PAUSE_MS := 2000
  _token := ""
  _retryAfter := 0
  _lastError := ""
  _lastErrorTick := 0

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "Rachana",
        "title", "Rachana",
        "description", "Control the Rachana score editor: run its commands and press the controls of its control surface",
        "category", "Utility"
      ),
      "page", Map(
        "description", "Connection to the running Rachana",
        "icon", "icons10-puzzle"
      ),
      "config", [
        Map(
          "key", "ProfileFolder",
          "label", "Rachana profile folder",
          "description", "Leave empty for the standard folder %LOCALAPPDATA%\Rachana. For a portable Rachana, give the data folder beside Rachana.exe",
          "type", "path", "control", "path", "default", ""
        )
      ],
      "actions", [
        Map("action", "RachanaCommand", "label", "Rachana command", "description", "Run a Rachana command. It works also while the control surface of Rachana is off", "category", "Rachana", "params", [
          Map("name", "command", "label", "Command", "description", "The command ID, the same as after the word Rachana in a Zone file", "type", "string", "rowText", "{}", "choices", [Map("value", "play", "label", "Play"), Map("value", "stop", "label", "Stop"), Map("value", "record-midi", "label", "Record"), Map("value", "toggle-metronome", "label", "Metronome"), Map("value", "toggle-loop", "label", "Loop"), Map("value", "undo", "label", "Undo"), Map("value", "redo", "label", "Redo"), Map("value", "track-previous", "label", "Previous track"), Map("value", "track-next", "label", "Next track"), Map("value", "toggle-control-surface-screen", "label", "On-screen controller")])
        ]),
        Map("action", "RachanaControl", "label", "Rachana control", "description", "Press, turn or set a control of the Rachana control surface, the same as on the device. The Zones and modifiers of Rachana apply. Turn the control surface on in Rachana first; the device is not necessary", "category", "Rachana", "params", [
          Map("name", "action", "label", "Action", "description", "Give press to a key press and release to its release, so a held key works as a held button", "type", "string", "options", [Map("value", "tap", "label", "Press and release"), Map("value", "press", "label", "Press"), Map("value", "release", "label", "Release"), Map("value", "turn", "label", "Turn"), Map("value", "value", "label", "Set value")]),
          Map("name", "widget", "label", "Control", "description", "The widget name from the device description of Rachana, for example Play, Click, Shift, RotaryBig, Fader", "type", "string", "rowText", "{}"),
          Map("name", "amount", "label", "Amount", "description", "For Turn: the number of steps, negative to the left. For Set value: a number from 0 to 1. Other actions do not use it", "type", "number", "default", 1, "validation", Map("min", -64, "max", 64))
        ])
      ],
      "hooks", []
    )
  }

  _processPluginConfig() {
    this._token := ""
    this._retryAfter := 0
  }

  RachanaCommand(command) { ;;;
    this._send(Map("action", "command", "target", String(command)))
  }

  RachanaControl(action, widget, amount := 1) { ;;;
    this._send(Map("action", String(action), "target", String(widget), "amount", IsNumber(amount) ? Number(amount) : amount))
  }

  _profileFolder() {
    folder := ""
    try folder := Trim(this.Config.ProfileFolder)
    folder := RTrim(folder, "\/")
    return folder != "" ? folder : EnvGet("LOCALAPPDATA") "\Rachana"
  }

  ; Rachana writes a new token into this file at each start.
  _readToken(folder) {
    try {
      if (RegExMatch(FileRead(folder "\tmp\open-session.json", "UTF-8"), '"token"\s*:\s*"([0-9a-fA-F]+)"', &found))
        return found[1]
    }
    return ""
  }

  ; The same result as encodeURIComponent of JavaScript, which Rachana uses for the profile header.
  static UriEncode(text) {
    bytes := Buffer(StrPut(text, "UTF-8") - 1)
    StrPut(text, bytes, "UTF-8")
    encoded := ""
    loop bytes.Size {
      code := NumGet(bytes, A_Index - 1, "UChar")
      encoded .= (code < 128 && InStr("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()", Chr(code), true)) ? Chr(code) : Format("%{:02X}", code)
    }
    return encoded
  }

  _send(request) {
    if (A_TickCount < this._retryAfter)
      return
    folder := this._profileFolder()
    notOpen := "Rachana is not open, or its profile folder is not '" folder "'. Start Rachana. For a portable Rachana, set its data folder in the Rachana plugin settings."
    body := jsongo.Stringify(request)
    ; The second pass reads the token again: Rachana has a new one after a restart.
    loop 2 {
      if (this._token = "")
        this._token := this._readToken(folder)
      if (this._token = "")
        return this._fail(notOpen, true)
      try {
        http := ComObject("WinHttp.WinHttpRequest.5.1")
        http.SetTimeouts(300, 300, 1000, 4000)
        http.Open("POST", Rachana.URL, false)
        http.SetRequestHeader("Authorization", "Bearer " this._token)
        http.SetRequestHeader("X-Rachana-Profile", Rachana.UriEncode(folder))
        http.SetRequestHeader("Content-Type", "application/json")
        http.Send(body)
        status := http.Status
        reply := http.ResponseText
      } catch {
        return this._fail(notOpen, true)
      }
      if (status != 403)
        break
      this._token := ""
    }
    if (status = 200)
      return
    if (status = 403)
      return this._fail(notOpen, true)
    message := ""
    try message := jsongo.Parse(reply).Get("error", "")
    this._fail(message != "" ? message : "Rachana refused the request (status " status "). Update Rachana and Haribol to matching versions.", false)
  }

  _fail(message, pause) {
    if (pause)
      this._retryAfter := A_TickCount + Rachana.RETRY_PAUSE_MS
    ; A turned wheel repeats the same failure many times: show it one time in three seconds.
    if (message = this._lastError && A_TickCount - this._lastErrorTick < 3000)
      return
    this._lastError := message
    this._lastErrorTick := A_TickCount
    this.ShowInfo(message, "Rachana", 7000, "warning")
  }
}
