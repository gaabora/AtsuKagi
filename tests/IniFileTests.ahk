#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ExecScript.ahk

#Include ..\lib\IniFile.ahk


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(IniFileTests)
else
   Yunit.Use(YunitWindow).Test(IniFileTests)


class IniFileTests {
   Begin() {
      this.ConfFile := "test.ini"
      this.EmptySettings := ""
   }
   
   T01_EmptyIniToString() {
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      expected := this.EmptySettings
      executed := conf.ToString()
      Yunit.assert(executed = expected)
      conf := ""
   }

   T02_NonEmptyIniToString() {
      DefaultSettings := "[GENERAL]`ntest=1"
      RecreateIniFile(this.ConfFile, DefaultSettings)
      WHITESPACE_CHARS := "`t`n "
      conf := IniFile(this.ConfFile)
      expected := Trim(DefaultSettings, WHITESPACE_CHARS)
      executed := Trim(conf.ToString(), WHITESPACE_CHARS)
      Yunit.assert(executed = expected)
      conf := ""
   }

   T03_TypeErrorIfSetObjectAsNewIniProperty() {
      this.ExpectedException := TypeError("You can not set Object as a value to ini prop. Path: GENERAL.new")
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      try {
         conf.GENERAL := {test: 123}
         conf.GENERAL.new := {test: 123}
      } finally {
         conf := ""
      }
   }
   T04_TypeErrorIfSetObjectAsExistingIniProperty() {
      this.ExpectedException := TypeError("You can not set Object as a value to ini prop. Path: GENERAL.test")
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      try {
         conf.GENERAL := {test: 123}
         conf.GENERAL.test := {test: 123}
      } finally {
         conf := ""
      }
   }
  
   T05_PropertyErrorIfDeleteIniSectionThatNotExist() {
      this.ExpectedException := PropertyError("Can not delete a section that does not exist. Path: NOTEXIST")
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      try {
         conf.Delete('NOTEXIST')
      } finally {
         conf := ""
      }
   }
  
   T06_PropertyErrorIfDeleteIniPropertyThatNotExist() {
      this.ExpectedException := PropertyError("Can not delete a property that does not exist. Path: GENERAL.no")
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      conf.GENERAL := { yes: '123' }
      try {
         conf.GENERAL.Delete('no')
      } finally {
         conf := ""
      }
   }

   T07_CreateSectionFromObject() {
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      expected := {
         testInt: -123,
         testFloat: 123.456,
         testString: "Hello World =) `;",
      }
      conf.SOME_SECTION := expected

      Yunit.assert(conf.SOME_SECTION.testInt = expected.testInt)
      Yunit.assert(conf.SOME_SECTION.testFloat = expected.testFloat)
      Yunit.assert(conf.SOME_SECTION.testString = expected.testString)
      conf := ""
   }

   T08_SavingWorks() {
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      expected := {
         testInt: -123,
         testFloat: 123.456,
         testString: "Hello World =) `;",
      }
      conf.SOME_SECTION := expected
      conf.Save()

      conf := ""
      conf := IniFile(this.ConfFile)
      Yunit.assert(conf.SOME_SECTION.testInt = expected.testInt)
      Yunit.assert(conf.SOME_SECTION.testFloat = expected.testFloat)
      Yunit.assert(conf.SOME_SECTION.testString = expected.testString)
      conf := ""
   }
   
   T09_LoopThruSections() {
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      expected := {
         sectionB: "bb=-123`nbbb=123",
         sectionA: "a=1",
         sectionC: "Hello World =) `;",
      }

      conf.sectionB := expected.sectionB
      conf.sectionA := expected.sectionA
      conf.sectionC := expected.sectionC
         
      For sectionName, sectionData in conf {
         a := Trim(sectionData.ToString(), '`n')
         b := Trim(expected.%sectionName%, '`n')
         Yunit.assert(a = b)
      }
      conf := ""
   }

   T10_LoopThruSectionPropertiesByKeys() {
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      expected := {
         testInt: -123,
         testFloat: 123.456,
         testString: "Hello World =) `;",
      }

      sectionName := 'SOME_SECTION'
      conf.%sectionName% := expected
      
      For key, val in conf.%sectionName% {
         Yunit.assert(val = expected.%key%)
      }

      conf := ""
   }
   T11_LoopThruSectionPropertiesByProps() {
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      expected := {
         testInt: -123,
         testFloat: 123.456,
         testString: "Hello World =) `;",
      }

      sectionName := 'SOME_SECTION'
      conf[sectionName] := expected
      
      For key, val in conf[sectionName] {
         Yunit.assert(val = expected.%key%)
      }

      conf := ""
   }
   T12_AccessSectionsAndPropertiesAsPropsAndKeys() {
      RecreateIniFile(this.ConfFile, this.EmptySettings)
      conf := IniFile(this.ConfFile)
      sectionName := 'SOME_SECTION'
      keyName := 'test'
      expected := '123.45'
      
      
      conf[sectionName] := {}
      conf[sectionName][keyName] := expected
      result := conf[sectionName][keyName]
      Yunit.assert(result = expected, '[][]')
      
      conf.%sectionName% := {}
      conf.%sectionName%[keyName] := expected
      result := conf.%sectionName%[keyName]
      Yunit.assert(result = expected, '.%%[]')
      
      conf.%sectionName% := {}
      conf.%sectionName%.%keyName% := expected
      result := conf.%sectionName%.%keyName%
      Yunit.assert(result = expected, '.%%.%%')
      
      conf[sectionName] := {}
      conf[sectionName].%keyName% := expected
      result := conf[sectionName].%keyName%
      Yunit.assert(result = expected, '[].%%')

      conf := ""
   }

   End() {
      if (this.HasOwnProp("_ownFile"))
         FileDelete(this._ownFile), this.DeleteProp("_ownFile")
   }

   T13_SaveWritesOnlyChangedTextAndCanRevert() {
      UseOwnIniFile(this, "T13")
      RecreateIniFile(this.ConfFile, "[GENERAL]`ntest=one")
      conf := IniFile(this.ConfFile)
      FileSetTime("20200101000000", this.ConfFile, "M")
      conf.Save()
      Yunit.assert(FileGetTime(this.ConfFile, "M") = "20200101000000", "a save with no change must not write")
      for value in ["two", "one", "ONE"] {
         conf["GENERAL"]["test"] := value
         conf.Save()
         Yunit.assert(IniRead(this.ConfFile, "GENERAL", "test") == value, "each change must be saved, also back to the loaded value")
      }
      conf := ""
   }

   T14_FailedSaveKeepsTheOldFileAndTheNextSaveTriesAgain() {
      UseOwnIniFile(this, "T14")
      RecreateIniFile(this.ConfFile, "[GENERAL]`ntest=one`n")
      conf := IniFile(this.ConfFile)
      blocker := FileOpen(this.ConfFile, "r-d")
      conf["GENERAL"]["test"] := "two"
      failed := false
      try conf.Save()
      catch OSError
         failed := true
      blocker.Close()
      Yunit.assert(failed && FileRead(this.ConfFile) == "[GENERAL]`ntest=one`n", "a failed save must report an error and keep the old text")
      loop files this.ConfFile ".*.tmp*"
         Yunit.assert(false, "a failed save must remove its temporary file")
      conf.Save()
      Yunit.assert(IniRead(this.ConfFile, "GENERAL", "test") = "two")
      conf := ""
   }

   T15_Utf16FileKeepsItsEncoding() {
      UseOwnIniFile(this, "T15")
      FileDelete(this.ConfFile)
      cyrillicText := Chr(0x41F) Chr(0x440) Chr(0x438) Chr(0x432) Chr(0x435) Chr(0x442)
      FileAppend("[GENERAL]`nname=" cyrillicText "`n", this.ConfFile, "UTF-16")
      conf := IniFile(this.ConfFile)
      conf["GENERAL"]["other"] := cyrillicText
      conf.Save()
      Yunit.assert(IniRead(this.ConfFile, "GENERAL", "name") == cyrillicText && IniRead(this.ConfFile, "GENERAL", "other") == cyrillicText)
      conf := ""
   }


   
; ; ass := Map('GE', 123)
; ; OutputDebug(ass['GE'] . "`n")
; ; ; OutputDebug(ass['GR'] . "`n")
; ; OutputDebug(ass.GE . "`n")

; aconf := IniFile("sconfig.ini")
; aconf['ass'] := 'aaa=123'
; ; OutputDebug(aconf['D']["xxx"] . "`n")
; ; OutputDebug(aconf['D'].xxx . "`n")
; ; OutputDebug(aconf.D["xxx"] . "`n")
; ; OutputDebug(aconf.D.xxx . "`n")

; OutputDebug(aconf['GENERAL']["xxx"] . "`n")
; ; OutputDebug(aconf['GENERAL']["yyy"] . "`n")
; OutputDebug(aconf['GENERAL'].xxx . "`n")
; ; OutputDebug(aconf['GENERAL'].yyy . "`n")
; OutputDebug(aconf.GENERAL["xxx"] . "`n")
; ; OutputDebug(aconf.GENERAL["yyy"] . "`n")
; OutputDebug(aconf.GENERAL.xxx . "`n")
; ; OutputDebug(aconf.GENERAL.yyy . "`n")
; ; OutputDebug("---yyy=" . aconf.GENERAL.yyy . ".")



; ; aconf.GENERAL :=  {
; ;   testInt: -123,
; ;   testFloat: 123.456,
; ;   testString: "Hello World =) `;",
; ; }
; ; aconf.GENERAL :=  {
; ;   testInt: -1234,
; ;   testFloat: 123.456,
; ;   testString: "Hello World =) `;",
; ; }

; ass := aconf['GENERAL'].Has("HotkeyInterval")

}


; A late autosave of an earlier test can still write test.ini.
UseOwnIniFile(testCase, testName) {
   testCase.ConfFile := testCase._ownFile := A_Temp "\haribol-ini-" ProcessExist() "-" testName ".ini"
   FileAppend("", testCase.ConfFile)
}

RecreateIniFile(Path, Content) {
   FileDelete(Path)
   FileAppend(Content, Path)
}
