#Requires AutoHotKey v2.0
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off

ReadRepoFile(relativePath) {
   return FileRead(A_ScriptDir "\..\" relativePath)
}

AssertSourceContains(source, needle, message) {
   Yunit.assert(InStr(source, needle) > 0, message)
}

AssertSourceMatches(source, pattern, message) {
   Yunit.assert(RegExMatch(source, pattern), message)
}

AssertSourceContainsAll(source, needles, messagePrefix) {
   for needle in needles {
      AssertSourceContains(source, needle, messagePrefix ": " needle)
   }
}

AssertPluginSourceContract(pluginName, expectedActions, expectedConfigKeys, descriptorPath:="") {
   source := ReadRepoFile("plugins\" pluginName ".ahk")
   descriptorSource := descriptorPath != "" ? ReadRepoFile(descriptorPath) : source
   AssertSourceMatches(source, "m)^class\s+" pluginName "\s+extends\s+AKPlugin\b", pluginName " class must extend AKPlugin")
   AssertSourceContains(source, "__DescribePlugin()", pluginName " must describe itself")
   AssertSourceContains(descriptorSource, '"id", "' pluginName '"', pluginName " descriptor id must match filename/class")
   for actionName in expectedActions {
      AssertSourceContains(descriptorSource, '"action", "' actionName '"', pluginName " descriptor must declare action " actionName)
      AssertSourceMatches(source, "m)^\s*" actionName "\([^`r`n{]*\)\s*\{", pluginName " must implement action " actionName)
   }
   for keyName in expectedConfigKeys {
      AssertSourceContains(descriptorSource, '"key", "' keyName '"', pluginName " descriptor must declare config key " keyName)
   }
}
