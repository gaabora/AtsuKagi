#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\WindowIdentityMatcher.ahk
#Include ..\plugins\SyntheticWorkspaces\RuntimeWindowCache.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesIdentityTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesIdentityTests)

CreateSyntheticWorkspaceIdentityWindow(runtimeRecordId:="runtime-1", windowHwnd:=101, title:="Project Alpha - Editor") {
  return Map(
    "runtimeRecordId", runtimeRecordId, "hwnd", windowHwnd, "ownerHwnd", 0, "rootOwnerHwnd", windowHwnd,
    "classification", "managed", "classificationReason", "Test root", "metadataReadable", true,
    "executablePath", "C:\Apps\Editor.exe", "executableName", "Editor.exe", "windowClass", "EditorWindow",
    "appUserModelId", "Example.Editor", "title", title, "workspaceId", "workspace-n"
  )
}

CreateSyntheticWorkspaceIdentityProfile(profileId, match, priority:=100) {
  return Map(
    "id", profileId, "source", "user", "priority", priority, "identityConfirmed", false,
    "match", match, "workspaceId", "workspace-n", "placementsByMonitor", Map(), "visuals", Map()
  )
}

class SyntheticWorkspacesIdentityTests {
  T01_AllProfileConditionsMustMatch() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    record := CreateSyntheticWorkspaceIdentityWindow()
    match := Map("executablePath", "c:\apps\EDITOR.exe", "windowClass", "EditorWindow", "appUserModelId", "Example.Other")
    profile := CreateSyntheticWorkspaceIdentityProfile("editor", match)
    result := matcher.Evaluate([profile], [record])["runtime-1"]
    Yunit.assert(result["profileId"] = "", "one wrong field must reject the full profile")
    match["appUserModelId"] := "Example.Editor"
    result := matcher.Evaluate([profile], [record])["runtime-1"]
    Yunit.assert(result["profileId"] = "editor" && result["saveEligible"], "all stable fields must match, with case-free executable paths")
    Yunit.assert(!InStr(result["reason"], "C:\"), "match reasons must not copy private paths")
  }

  T02_HighestPriorityWins() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    broad := CreateSyntheticWorkspaceIdentityProfile("broad", Map("executableName", "Editor.exe"), 0)
    broad["source"] := "auto"
    user := CreateSyntheticWorkspaceIdentityProfile("chosen", Map("executableName", "Editor.exe"), 100)
    result := matcher.Evaluate([broad, user], [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]
    Yunit.assert(result["profileId"] = "chosen" && !result["ambiguous"], "the unique highest priority must win")
  }

  T03_TopPriorityTieDoesNotUseProfileOrder() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    first := CreateSyntheticWorkspaceIdentityProfile("first", Map("executableName", "Editor.exe"))
    second := CreateSyntheticWorkspaceIdentityProfile("second", Map("windowClass", "EditorWindow"))
    for profiles in [[first, second], [second, first]] {
      result := matcher.Evaluate(profiles, [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]
      Yunit.assert(result["ambiguous"] && result["profileId"] = "" && !result["saveEligible"], "a tied top priority must not choose by file order")
    }
  }

  T04_ProfileMatchingSeveralRootsIsAmbiguous() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    records := [CreateSyntheticWorkspaceIdentityWindow(), CreateSyntheticWorkspaceIdentityWindow("runtime-2", 102, "Project Beta - Editor")]
    profile := CreateSyntheticWorkspaceIdentityProfile("editor", Map("executableName", "Editor.exe"))
    for currentRecords in [records, [records[2], records[1]]] {
      results := matcher.Evaluate([profile], currentRecords)
      for record in currentRecords {
        result := results[record["runtimeRecordId"]]
        Yunit.assert(result["ambiguous"] && !result["saveEligible"] && result["profileId"] = "", "a shared profile must not choose by launch order")
        Yunit.assert(result["needsIdentityRule"] && result["saveMessage"] = "Not saved - define identity", "ambiguous changes must remain session-only")
      }
    }
  }

  T05_TwoProjectsUseDifferentExplicitProfiles() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    records := [CreateSyntheticWorkspaceIdentityWindow(), CreateSyntheticWorkspaceIdentityWindow("runtime-2", 102, "Project Beta - Editor")]
    first := CreateSyntheticWorkspaceIdentityProfile("project-alpha", Map("executableName", "Editor.exe", "title", Map("mode", "contains", "value", "Project Alpha")))
    second := CreateSyntheticWorkspaceIdentityProfile("project-beta", Map("executableName", "Editor.exe", "title", Map("mode", "regex", "value", "^Project Beta\b")))
    results := matcher.Evaluate([first, second], records)
    Yunit.assert(results["runtime-1"]["profileId"] = "project-alpha" && results["runtime-2"]["profileId"] = "project-beta", "explicit project rules must split same-app windows")
    Yunit.assert(results["runtime-1"]["saveEligible"] && results["runtime-2"]["saveEligible"], "both unique project rules must allow persistent state")
  }

  T06_TitleModesMatchAndReject() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    rules := [
      Map("mode", "exact", "value", "Project Alpha - Editor"),
      Map("mode", "contains", "value", "Alpha"),
      Map("mode", "wildcard", "value", "Project A?pha*"),
      Map("mode", "regex", "value", "^Project (Alpha|Beta) - Editor$")
    ]
    for titleRule in rules {
      profile := CreateSyntheticWorkspaceIdentityProfile("project", Map("executableName", "Editor.exe", "title", titleRule))
      result := matcher.Evaluate([profile], [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]
      Yunit.assert(result["profileId"] = "project", titleRule["mode"] " must match the title")
      titleRule["value"] := "No match"
      result := matcher.Evaluate([profile], [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]
      Yunit.assert(result["profileId"] = "", titleRule["mode"] " must reject another title")
    }
  }

  T07_WildcardsEscapeRegexCharactersAndMatchWholeTitle() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    profile := CreateSyntheticWorkspaceIdentityProfile("project", Map("executableName", "Editor.exe", "title", Map("mode", "wildcard", "value", "[Alpha].txt*")))
    record := CreateSyntheticWorkspaceIdentityWindow("runtime-1", 101, "[Alpha].txt - Editor")
    Yunit.assert(matcher.Evaluate([profile], [record])["runtime-1"]["profileId"] = "project", "wildcard syntax must keep regex symbols literal")
    record["title"] := "Other [Alpha].txt - Editor"
    Yunit.assert(matcher.Evaluate([profile], [record])["runtime-1"]["profileId"] = "", "wildcards must match the full title")
    profile["match"]["title"] := Map("mode", "regex", "value", "[")
    Yunit.assert(matcher.Evaluate([profile], [record])["runtime-1"]["profileId"] = "", "a broken regex must not crash matching")
  }

  T08_CurrentTitleOnlyRuleStaysFragileUntilConfirmed() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    profile := CreateSyntheticWorkspaceIdentityProfile("draft", Map("title", Map("mode", "exact", "value", "Project Alpha - Editor")))
    result := matcher.Evaluate([profile], [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]
    Yunit.assert(result["confidence"] = "fragile" && !result["saveEligible"] && result["needsIdentityRule"], "the current title alone must stay a fragile session draft")
    profile["identityConfirmed"] := true
    result := matcher.Evaluate([profile], [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]
    Yunit.assert(result["confidence"] = "strong" && result["saveEligible"], "an explicit confirmed unique title rule may save")
  }

  T09_ClassOnlyRuleIsWeak() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    profile := CreateSyntheticWorkspaceIdentityProfile("generic", Map("windowClass", "EditorWindow"))
    result := matcher.Evaluate([profile], [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]
    Yunit.assert(result["confidence"] = "weak" && !result["saveEligible"], "a generic class alone must not become stable identity")
    profile["identityConfirmed"] := true
    Yunit.assert(!matcher.Evaluate([profile], [CreateSyntheticWorkspaceIdentityWindow()])["runtime-1"]["saveEligible"], "confirmation must not make a class-only rule stable")
  }

  T10_AutomaticProfileUsesStableFieldsOnly() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    record := CreateSyntheticWorkspaceIdentityWindow()
    profile := matcher.BuildAutomaticProfile(record, [record], "auto-editor")
    Yunit.assert(profile is Map, "one unique stable root must permit an automatic profile")
    Yunit.assert(profile["source"] = "auto" && profile["priority"] < 100 && profile["id"] = "auto-editor", "automatic profiles need stable IDs and lower priority")
    Yunit.assert(profile["match"].Has("executablePath") && !profile["match"].Has("title"), "automatic identity must not depend on the current title")
    for fieldName in ["hwnd", "pid", "runtimeRecordId"]
      Yunit.assert(!profile.Has(fieldName) && !profile["match"].Has(fieldName), "runtime handles must not become persistent identity")
    record["title"] := "A changed document"
    Yunit.assert(matcher.Evaluate([profile], [record])["runtime-1"]["profileId"] = "auto-editor", "a title change must not break stable automatic identity")
  }

  T11_AutomaticProfileDoesNotGuessAmongSameAppRoots() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    records := [CreateSyntheticWorkspaceIdentityWindow(), CreateSyntheticWorkspaceIdentityWindow("runtime-2", 102, "Other document")]
    Yunit.assert(!matcher.BuildAutomaticProfile(records[1], records, "auto-editor"), "different current titles must not hide a shared stable identity")
    records[2]["windowClass"] := "OtherWindow"
    Yunit.assert(matcher.BuildAutomaticProfile(records[1], records, "auto-editor") is Map, "a stable class may split different root kinds")
  }

  T12_WeakOrUnreadableRootsDoNotCreateAutomaticProfiles() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    record := CreateSyntheticWorkspaceIdentityWindow()
    record["metadataReadable"] := false
    Yunit.assert(!matcher.BuildAutomaticProfile(record, [record], "auto-editor"), "unreadable metadata must not create stable identity")
    record["metadataReadable"] := true
    record["snapshotFailed"] := true
    Yunit.assert(!matcher.BuildAutomaticProfile(record, [record], "auto-editor"), "a failed snapshot must not create stable identity")
    record["snapshotFailed"] := false
    for fieldName in ["executablePath", "executableName", "appUserModelId"]
      record[fieldName] := ""
    Yunit.assert(!matcher.BuildAutomaticProfile(record, [record], "auto-editor"), "title and class alone must not create an automatic profile")
  }

  T13_OwnedDialogsAndShellDoNotMakeRootIdentityAmbiguous() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    root := CreateSyntheticWorkspaceIdentityWindow()
    dialog := CreateSyntheticWorkspaceIdentityWindow("runtime-2", 102)
    dialog["classification"] := "owned-dialog"
    dialog["ownerHwnd"] := 101
    dialog["rootOwnerHwnd"] := 101
    shell := CreateSyntheticWorkspaceIdentityWindow("runtime-3", 103)
    shell["classification"] := "shell"
    profile := CreateSyntheticWorkspaceIdentityProfile("editor", Map("executableName", "Editor.exe"))
    results := matcher.Evaluate([profile], [root, dialog, shell])
    Yunit.assert(results["runtime-1"]["saveEligible"] && results["runtime-2"]["profileId"] = "" && results["runtime-3"]["profileId"] = "", "only root windows may receive independent profiles")
    Yunit.assert(!results["runtime-2"]["needsIdentityRule"] && !results["runtime-3"]["needsIdentityRule"], "dialogs and shell must not show a missing root identity marker")
    Yunit.assert(matcher.BuildAutomaticProfile(root, [root, dialog, shell], "auto-editor") is Map, "dialogs must not block a unique root profile")
  }

  T14_AmbiguousSameAppRootsHaveSessionLabels() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    records := [CreateSyntheticWorkspaceIdentityWindow(), CreateSyntheticWorkspaceIdentityWindow("runtime-2", 102), CreateSyntheticWorkspaceIdentityWindow("runtime-3", 103)]
    results := matcher.Evaluate([], records)
    for idx, record in records
      Yunit.assert(results[record["runtimeRecordId"]]["sessionLabel"] = idx " of 3", "same-app roots without identity need visible session labels")
    Yunit.assert(!records[1].Has("sessionLabel"), "matching must not change live records")
  }

  T15_RuntimeRecordObjectsUseTheSameMatchingContract() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    snapshot := CreateSyntheticWorkspaceIdentityWindow()
    record := SyntheticWorkspaceRuntimeWindowRecord("runtime-live", snapshot, "workspace-n")
    profile := CreateSyntheticWorkspaceIdentityProfile("editor", Map("executableName", "Editor.exe"))
    Yunit.assert(matcher.Evaluate([profile], [record])["runtime-live"]["saveEligible"], "cache record objects must match without snapshot conversion")
    Yunit.assert(matcher.BuildAutomaticProfile(record, [record], "auto-editor")["workspaceId"] = "workspace-n", "automatic profiles must keep the root assignment")
  }

  T16_RootOwnerConditionsAreAdditionalConditions() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    profile := CreateSyntheticWorkspaceIdentityProfile("editor", Map("executableName", "Editor.exe", "rootOwner", Map("windowClass", "EditorWindow")))
    record := CreateSyntheticWorkspaceIdentityWindow()
    Yunit.assert(matcher.Evaluate([profile], [record])["runtime-1"]["saveEligible"], "root-owner conditions must use the root snapshot")
    profile["match"]["rootOwner"]["windowClass"] := "OtherWindow"
    Yunit.assert(matcher.Evaluate([profile], [record])["runtime-1"]["profileId"] = "", "a wrong root-owner condition must reject the profile")
  }

  T17_HigherSpecificRuleDoesNotMakeBroadRuleUnique() {
    global Yunit
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    records := [CreateSyntheticWorkspaceIdentityWindow(), CreateSyntheticWorkspaceIdentityWindow("runtime-2", 102, "Project Beta - Editor")]
    broad := CreateSyntheticWorkspaceIdentityProfile("broad", Map("executableName", "Editor.exe"), 0)
    specific := CreateSyntheticWorkspaceIdentityProfile("alpha", Map("executableName", "Editor.exe", "title", Map("mode", "contains", "value", "Alpha")), 100)
    results := matcher.Evaluate([broad, specific], records)
    Yunit.assert(results["runtime-1"]["profileId"] = "alpha", "the specific unique higher-priority rule must work")
    Yunit.assert(results["runtime-2"]["ambiguous"], "a shared lower rule must stay ambiguous even when another rule takes one root")
  }

  T18_NoPlatformCallsInPortableMatcher() {
    global Yunit
    matcherPath := A_ScriptDir "\..\plugins\SyntheticWorkspaces\WindowIdentityMatcher.ahk"
    source := FileRead(matcherPath)
    Yunit.assert(!RegExMatch(source, "i)\b(DllCall|WinGet\w*|WinMove|WinActivate|FileRead|FileAppend|RegRead|GetKeyState)\s*\("), "identity matching must use passed records only")
  }

  T19_ReuseExactProfileRootsWithoutDroppingOtherResults() {
    matcher := SyntheticWorkspaceWindowIdentityMatcher()
    root := CreateSyntheticWorkspaceIdentityWindow()
    otherRoot := CreateSyntheticWorkspaceIdentityWindow("runtime-2", 102)
    otherRoot["classification"] := "unsupported"
    records := [root, otherRoot]
    loop 500 {
      ignored := CreateSyntheticWorkspaceIdentityWindow("ignored-" A_Index, 200 + A_Index)
      ignored["classification"] := "ignored"
      records.Push(ignored)
    }
    dialog := CreateSyntheticWorkspaceIdentityWindow("dialog", 900)
    dialog["classification"] := "owned-dialog"
    dialog["ownerHwnd"] := root["hwnd"]
    records.Push(dialog)
    results := matcher.Evaluate([], records, &roots)
    Yunit.assert(roots.Length = 2 && roots[1] = root && roots[2] = otherRoot, "one full pass must return only the real profile roots")
    Yunit.assert(results.Count = 503 && !results["ignored-1"]["needsIdentityRule"] && !results["dialog"]["needsIdentityRule"], "non-root identity results must remain present")
    Yunit.assert(!matcher.BuildAutomaticProfile(root, roots, "auto-editor"), "an unsupported root with the same identity must still prevent unsafe automatic persistence")
  }
}
