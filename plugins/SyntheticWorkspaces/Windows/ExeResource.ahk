; Reads a file that Ahk2Exe added to the compiled program (;@Ahk2Exe-AddResource). Returns a Buffer with a copy of the bytes.
; WebViewCtrl.ExeRead returns a stream that can be read only once, so a page asset that is sent more than once needs this copy.
class WindowsSyntheticWorkspaceExeResource {
  static ReadBytes(resourcePath) {
    name := StrUpper(LTrim(StrReplace(resourcePath, "/", "\"), "\"))
    SplitPath(name, , , &extension)
    ; Ahk2Exe uses the resource type of the extension: RT_HTML (23) for html, RT_RCDATA (10) for other text files.
    resourceType := extension = "htm" || extension = "html" || extension = "mht" ? 23 : 10
    module := DllCall("GetModuleHandle", "Ptr", 0, "Ptr")
    resource := DllCall("FindResource", "Ptr", module, "Str", name, "Ptr", resourceType, "Ptr")
    if (!resource)
      throw Error("The program has no resource " resourcePath)
    size := DllCall("SizeofResource", "Ptr", module, "Ptr", resource, "UInt")
    data := DllCall("LockResource", "Ptr", DllCall("LoadResource", "Ptr", module, "Ptr", resource, "Ptr"), "Ptr")
    if (!data || !size)
      throw Error("The resource " resourcePath " is empty")
    bytes := Buffer(size)
    DllCall("RtlMoveMemory", "Ptr", bytes, "Ptr", data, "UPtr", size)
    return bytes
  }
}
