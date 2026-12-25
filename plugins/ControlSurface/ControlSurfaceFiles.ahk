; Reads the user Surface and Zone texts of the on-screen control surface. An empty path means the built-in text of the page.
class ControlSurfaceFiles {
  ; A larger file is not a Surface or Zone text.
  static MAX_BYTES := 1048576
  static MAX_ZONE_FILES := 200

  ; Returns a Map: "surface" is the text or "", "zones" is an Array of Map("name", "text"), "errors" is an Array of texts for the person.
  static Read(surfacePath, zonePath) {
    errors := []
    surface := surfacePath = "" ? "" : ControlSurfaceFiles._readText(surfacePath, "Surface file", errors)
    zones := []
    if (zonePath != "") {
      if (InStr(FileExist(zonePath), "D")) {
        loop files RTrim(zonePath, "\/") "\*.zon", "FR" {
          if (zones.Length >= ControlSurfaceFiles.MAX_ZONE_FILES) {
            errors.Push("The Zone folder '" zonePath "' has more than " ControlSurfaceFiles.MAX_ZONE_FILES " .zon files. Only the first " ControlSurfaceFiles.MAX_ZONE_FILES " are used. Move the other files to another folder.")
            break
          }
          text := ControlSurfaceFiles._readText(A_LoopFileFullPath, "Zone file", errors)
          if (text != "")
            zones.Push(Map("name", ControlSurfaceFiles._zoneName(A_LoopFileName), "text", text))
        }
        if (!zones.Length && !errors.Length)
          errors.Push("The Zone folder '" zonePath "' has no .zon file. Put a file there, for example Home.zon, or clear the Zone setting to use the built-in Zone.")
      } else {
        text := ControlSurfaceFiles._readText(zonePath, "Zone file", errors)
        if (text != "") {
          SplitPath(zonePath, &fileName)
          zones.Push(Map("name", ControlSurfaceFiles._zoneName(fileName), "text", text))
        }
      }
    }
    return Map("surface", surface, "zones", zones, "errors", errors)
  }

  ; The Zone name for GoZone is the file name without extension.
  static _zoneName(fileName) {
    SplitPath(fileName,,,, &nameOnly)
    return nameOnly
  }

  static _readText(path, kind, errors) {
    if (!FileExist(path) || InStr(FileExist(path), "D")) {
      errors.Push("The " kind " '" path "' does not exist. Set the full path of a file in the Control Surface settings, for example C:\Surfaces\Home.zon, or clear the setting to use the built-in text.")
      return ""
    }
    if (FileGetSize(path) > ControlSurfaceFiles.MAX_BYTES) {
      errors.Push("The " kind " '" path "' is larger than 1 MB, so it is not a Surface or Zone text. Select the text file of the device or of the Zone.")
      return ""
    }
    try
      return FileRead(path, "UTF-8")
    catch {
      errors.Push("The " kind " '" path "' could not be read. Close the program that has it open, then open the control surface again.")
      return ""
    }
  }
}
