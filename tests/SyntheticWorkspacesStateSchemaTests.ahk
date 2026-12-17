#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceStateSchema.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesStateSchemaTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesStateSchemaTests)

CreateSyntheticWorkspaceSchemaFixture() {
  state := SyntheticWorkspaceStateSchema.CreateDefault()
  profile := Map("id", "profile-editor", "source", "user", "priority", 100, "identityConfirmed", true,
    "match", Map("executableName", "editor.exe", "title", Map("mode", "contains", "value", "Project One")),
    "workspaceId", "workspace-1", "placementsByMonitor", Map("display-A", Map("left", 0.1, "top", 0.2, "width", 0.6, "height", 0.5)),
    "visuals", Map("customTitle", "Editor", "titleFormat", "{title} - {workspaceName}", "color", "ab12cd"))
  state["windowProfiles"].Push(profile)
  state["workspaces"][1]["customName"] := "Writing"
  state["workspaces"][1]["customColor"] := "1122aa"
  state["workspaces"][1]["focusHistory"].Push("profile-editor")
  state["workspaces"][1]["layoutsByMonitor"]["display-A"] := Map("templateId", "freeform", "gaps", Map("outer", 0.01, "inner", 0), "profileOrder", ["profile-editor"])
  return state
}

AssertSyntheticWorkspaceSchemaRejected(state, message, expectedText:="", actionIds:=0) {
  rejected := false
  try SyntheticWorkspaceStateSchema.Validate(state, actionIds)
  catch Error as validationError {
    rejected := true
    if (expectedText != "")
      Yunit.Assert(InStr(validationError.Message, expectedText), "rejection should explain " expectedText ": " validationError.Message)
  }
  Yunit.Assert(rejected, message)
}

class SyntheticWorkspacesStateSchemaTests {
  SplitTreeStoresOnlyStableProfilesAndHasNoSecondOrder() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    layout := Map("templateId", "split", "gaps", Map("outer", 0, "inner", 0), "profileOrder", [], "tileTree", Map("windowId", "profile-editor"))
    state["workspaces"][1]["layoutsByMonitor"]["display-A"] := layout
    stored := SyntheticWorkspaceStateSchema.Validate(state)
    layout["tileTree"]["windowId"] := "runtime-15"
    Yunit.Assert(stored["workspaces"][1]["layoutsByMonitor"]["display-A"]["tileTree"]["windowId"] = "profile-editor")
    AssertSyntheticWorkspaceSchemaRejected(state, "tile leaves must use saved profile IDs", "runtime ID")
    layout["tileTree"]["windowId"] := "profile-editor"
    layout["profileOrder"].Push("profile-editor")
    AssertSyntheticWorkspaceSchemaRejected(state, "a split does not repeat its own order", "no separate order")
    layout["profileOrder"].Pop()
    layout["tileTree"] := Map("axis", "x", "share", 500, "first", Map("windowId", "profile-editor"), "second", Map("windowId", "profile-editor"))
    AssertSyntheticWorkspaceSchemaRejected(state, "a tile leaf must be unique", "repeated window")
  }

  SplitTreeKeepsAKnownTileMode() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    layout := Map("templateId", "split", "gaps", Map("outer", 0, "inner", 0), "profileOrder", [], "tileTree", Map("windowId", "profile-editor"), "tileMode", "strict")
    state["workspaces"][1]["layoutsByMonitor"]["display-A"] := layout
    Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(state)["workspaces"][1]["layoutsByMonitor"]["display-A"]["tileMode"] = "strict")
    layout["tileMode"] := "loose"
    AssertSyntheticWorkspaceSchemaRejected(state, "an unknown tile mode is refused", "tileMode")
    layout := Map("templateId", "freeform", "gaps", Map("outer", 0, "inner", 0), "profileOrder", [], "tileMode", "strict")
    state["workspaces"][1]["layoutsByMonitor"]["display-A"] := layout
    AssertSyntheticWorkspaceSchemaRejected(state, "a freeform layout has no tile mode", "tile tree")
  }

  T01_DefaultContainsEightMappedWorkspaces() {
    state := SyntheticWorkspaceStateSchema.Validate(SyntheticWorkspaceStateSchema.CreateDefault())
    model := SyntheticWorkspaceStateSchema.ToModel(state)
    Yunit.Assert(state["schemaVersion"] = 1 && state["workspaces"].Length = 8 && state["slotMap"].Count = 8, "default should be complete")
    for idx, slotId in SyntheticWorkspaceModel.GetSlotIds()
      Yunit.Assert(model.GetWorkspaceIdForSlot(slotId) = "workspace-" idx, "every slot should map to its stable default workspace")
    Yunit.Assert(model.GetActiveWorkspaceId() = "workspace-1", "default should have a known active workspace")
    Yunit.Assert(!state["windowProfiles"].Length && !state["appVisualRules"].Length && !state["quickLaunchEntries"].Length, "default should have no saved windows or launches")
  }

  T02_ValidateDeepCopiesAndNormalizes() {
    source := CreateSyntheticWorkspaceSchemaFixture()
    state := SyntheticWorkspaceStateSchema.Validate(source)
    source["windowProfiles"][1]["placementsByMonitor"]["display-A"]["left"] := 0.9
    source["workspaces"][1]["focusHistory"].Push("profile-missing")
    source["workspaces"][1]["layoutsByMonitor"]["display-A"]["profileOrder"].Pop()
    Yunit.Assert(state["windowProfiles"][1]["placementsByMonitor"]["display-A"]["left"] = 0.1, "geometry should be detached")
    Yunit.Assert(state["workspaces"][1]["focusHistory"].Length = 1, "focus list should be detached")
    Yunit.Assert(state["workspaces"][1]["layoutsByMonitor"]["display-A"]["profileOrder"].Length = 1, "layout order should be detached")
    Yunit.Assert(state["workspaces"][1]["customColor"] == "1122AA" && state["windowProfiles"][1]["visuals"]["color"] == "AB12CD", "colors should be normalized")
  }

  T03_ToModelKeepsStableValuesButDoesNotLoadProfileIdsAsRuntimeFocus() {
    source := CreateSyntheticWorkspaceSchemaFixture()
    source["slotMap"]["n"] := "workspace-2"
    source["slotMap"]["ne"] := "workspace-1"
    source["activeWorkspaceId"] := "workspace-2"
    model := SyntheticWorkspaceStateSchema.ToModel(source)
    workspace := model.GetWorkspace("workspace-1")
    Yunit.Assert(model.GetWorkspaceIdForSlot("ne") = "workspace-1" && model.GetActiveWorkspaceId() = "workspace-2", "model should preserve committed mapping and active identity")
    Yunit.Assert(workspace.CustomName = "Writing" && workspace.CustomColor = "1122AA", "model should keep custom values")
    Yunit.Assert(!workspace.FocusHistory.Length, "profile IDs must not become live runtime focus IDs")
    source["workspaces"][1]["layoutsByMonitor"]["display-A"]["profileOrder"].Pop()
    Yunit.Assert(workspace.LayoutsByMonitor["display-A"]["profileOrder"].Length = 1, "model should own detached layout data")
  }

  T03b_WallpaperIsOptionalAndMustBeAPicturePath() {
    source := CreateSyntheticWorkspaceSchemaFixture()
    source["workspaces"][2]["wallpaper"] := "D:\Pictures\Work desk.JPG"
    source["workspaces"][3]["wallpaper"] := ""
    state := SyntheticWorkspaceStateSchema.Validate(source)
    Yunit.Assert(state["workspaces"][2]["wallpaper"] = "D:\Pictures\Work desk.JPG" && !state["workspaces"][1].Has("wallpaper") && !state["workspaces"][3].Has("wallpaper"), "a picture path is kept and an empty one is left out")
    model := SyntheticWorkspaceStateSchema.ToModel(source)
    Yunit.Assert(model.GetWorkspace("workspace-2").Wallpaper = "D:\Pictures\Work desk.JPG" && model.GetWorkspace("workspace-1").Wallpaper = "", "the model keeps the picture of each workspace")
    for badPath in ["Pictures\relative.jpg", "C:\Pictures\notes.txt", "C:\Pictures\a|b.png", 42] {
      source["workspaces"][2]["wallpaper"] := badPath
      AssertSyntheticWorkspaceSchemaRejected(source, "a wallpaper must be the full path of a picture file", "wallpaper")
    }
  }

  T04_UnsupportedVersionsFailClearly() {
    for version in [0, 2, "1", 1.5] {
      state := SyntheticWorkspaceStateSchema.CreateDefault()
      state["schemaVersion"] := version
      AssertSyntheticWorkspaceSchemaRejected(state, "only exact integer version 1 should load", "Unsupported")
    }
  }

  T05_MissingUnknownAndRuntimeTopFieldsAreRejected() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state.Delete("controlCenter")
    AssertSyntheticWorkspaceSchemaRejected(state, "missing top-level fields should fail", "missing")
    for fieldName in ["unknown", "hwnd", "pid", "runtimeRecordId", "observed", "desired", "pending"] {
      state := SyntheticWorkspaceStateSchema.CreateDefault()
      state[fieldName] := 123
      AssertSyntheticWorkspaceSchemaRejected(state, "runtime fields must not be saved", "unknown or runtime-only")
    }
  }

  T06_ExactlyEightWorkspacesAndSlotsAreRequired() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["workspaces"].Pop()
    AssertSyntheticWorkspaceSchemaRejected(state, "seven records should fail", "exactly eight")
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["slotMap"].Delete("nw")
    AssertSyntheticWorkspaceSchemaRejected(state, "missing direction should fail", "missing")
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["slotMap"]["north"] := "workspace-1"
    AssertSyntheticWorkspaceSchemaRejected(state, "extra direction should fail", "unknown")
  }

  T07_DuplicateWorkspaceAndSlotTargetsAreRejected() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["workspaces"][2]["id"] := "workspace-1"
    AssertSyntheticWorkspaceSchemaRejected(state, "workspace IDs must be unique", "duplicate")
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["slotMap"]["e"] := "workspace-1"
    AssertSyntheticWorkspaceSchemaRejected(state, "slot targets must be one-to-one", "duplicate")
  }

  T08_UnknownActiveAndSlotReferencesAreRejected() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["activeWorkspaceId"] := "profile-editor"
    AssertSyntheticWorkspaceSchemaRejected(state, "active ID should use workspace namespace", "unknown ID")
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["slotMap"]["n"] := "workspace-missing"
    AssertSyntheticWorkspaceSchemaRejected(state, "slot should reference a saved workspace", "unknown ID")
  }

  T09_DuplicateProfileAndInvalidWorkspaceAreRejected() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"].Push(state["windowProfiles"][1])
    AssertSyntheticWorkspaceSchemaRejected(state, "profile IDs must be unique", "duplicate")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["workspaceId"] := "profile-editor"
    AssertSyntheticWorkspaceSchemaRejected(state, "profile assignment must use workspace namespace", "unknown ID")
  }

  T10_FocusHistoryMustUseSameWorkspaceProfiles() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][2]["focusHistory"] := ["profile-editor"]
    AssertSyntheticWorkspaceSchemaRejected(state, "focus reference from another workspace should fail", "another workspace")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["focusHistory"] := ["profile-missing"]
    AssertSyntheticWorkspaceSchemaRejected(state, "unknown focus reference should fail", "unknown ID")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["focusHistory"].Push("profile-editor")
    AssertSyntheticWorkspaceSchemaRejected(state, "duplicate focus reference should fail", "duplicate")
  }

  T11_LayoutOrderMustUseSameWorkspaceProfiles() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][2]["layoutsByMonitor"] := state["workspaces"][1]["layoutsByMonitor"]
    AssertSyntheticWorkspaceSchemaRejected(state, "layout reference from another workspace should fail", "another workspace")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["layoutsByMonitor"]["display-A"]["profileOrder"] := ["profile-missing"]
    AssertSyntheticWorkspaceSchemaRejected(state, "layout references must resolve", "unknown ID")
  }

  T12_DuplicateAndConflictingMonitorOrdersAreRejected() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["layoutsByMonitor"]["display-A"]["profileOrder"].Push("profile-editor")
    AssertSyntheticWorkspaceSchemaRejected(state, "one order cannot repeat a profile", "duplicate")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["layoutsByMonitor"]["display-B"] := state["workspaces"][1]["layoutsByMonitor"]["display-A"]
    AssertSyntheticWorkspaceSchemaRejected(state, "profile cannot occupy conflicting monitor orders", "conflicting monitor order")
  }

  T13_ParallelTemplateIndexIsRejected() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["layoutsByMonitor"]["display-A"]["templateIndex"] := Map("profile-editor", 2)
    AssertSyntheticWorkspaceSchemaRejected(state, "profileOrder must be the only persisted order", "unknown or runtime-only")
  }

  T14_KnownTemplatesAndNormalizedGapsAreValidated() {
    for templateId in ["freeform", "full", "two-columns", "two-rows", "four-grid"] {
      state := CreateSyntheticWorkspaceSchemaFixture()
      state["workspaces"][1]["layoutsByMonitor"]["display-A"]["templateId"] := templateId
      Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(state)["workspaces"][1]["layoutsByMonitor"]["display-A"]["templateId"] = templateId, "known template should be valid data")
    }
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["layoutsByMonitor"]["display-A"]["templateId"] := "unknown-template"
    AssertSyntheticWorkspaceSchemaRejected(state, "unknown templates should fail", "unsupported")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["layoutsByMonitor"]["display-A"]["gaps"]["inner"] := -0.1
    AssertSyntheticWorkspaceSchemaRejected(state, "negative normalized gaps should fail", "finite number")
  }

  T15_GeometryRejectsUnsafeRangesAndWrongTypes() {
    for invalidValue in [0, -0.5, 10.1, "0.5", Map()] {
      state := CreateSyntheticWorkspaceSchemaFixture()
      state["windowProfiles"][1]["placementsByMonitor"]["display-A"]["width"] := invalidValue
      AssertSyntheticWorkspaceSchemaRejected(state, "geometry size must be positive finite bounded numeric data")
    }
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["placementsByMonitor"]["display-A"]["left"] := -0.5
    Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(state)["windowProfiles"][1]["placementsByMonitor"]["display-A"]["left"] = -0.5, "bounded partly offscreen geometry can be safely clamped at restore")
  }

  T16_MissingMonitorPlacementSurvivesValidation() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["placementsByMonitor"]["missing-display"] := Map("left", 0.2, "top", 0.3, "width", 0.4, "height", 0.5)
    validated := SyntheticWorkspaceStateSchema.Validate(state)
    Yunit.Assert(validated["windowProfiles"][1]["placementsByMonitor"].Has("missing-display"), "validation must not remove absent monitors")
    state["windowProfiles"][1]["placementsByMonitor"]["1"] := Map("left", 0, "top", 0, "width", 1, "height", 1)
    AssertSyntheticWorkspaceSchemaRejected(state, "monitor index should not be saved as stable identity", "stable monitor key")
  }

  T17_RuntimeIdsAndNestedHandlesAreRejected() {
    for invalidId in ["runtime-1", "123456", "0xABCD"] {
      state := CreateSyntheticWorkspaceSchemaFixture()
      state["windowProfiles"][1]["id"] := invalidId
      AssertSyntheticWorkspaceSchemaRejected(state, "runtime identity should never become persistent identity", "runtime ID or native handle")
    }
    for fieldName in ["hwnd", "pid", "runtimeRecordId", "observed", "desired", "pending"] {
      state := CreateSyntheticWorkspaceSchemaFixture()
      state["windowProfiles"][1]["match"][fieldName] := 123
      AssertSyntheticWorkspaceSchemaRejected(state, "nested runtime values should fail", "unknown or runtime-only")
    }
  }

  T18_MatchConditionsAndRootOwnerUseStrictShape() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["match"]["rootOwner"] := Map("executablePath", "C:\Apps\editor.exe", "windowClass", "EditorMain", "title", Map("mode", "wildcard", "value", "Project *"))
    Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(state)["windowProfiles"][1]["match"]["rootOwner"]["windowClass"] = "EditorMain", "root owner can use stable conditions")
    state["windowProfiles"][1]["match"]["rootOwner"]["rootOwner"] := Map("windowClass", "Other")
    AssertSyntheticWorkspaceSchemaRejected(state, "root-owner rules must not recurse", "unknown")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["match"] := Map()
    AssertSyntheticWorkspaceSchemaRejected(state, "empty unique match should fail", "at least one")
  }

  T19_TitleMatchersAndSafeTitleFormatsAreValidated() {
    for mode in ["exact", "contains", "wildcard", "regex"] {
      state := CreateSyntheticWorkspaceSchemaFixture()
      state["windowProfiles"][1]["match"]["title"]["mode"] := mode
      Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(state)["windowProfiles"][1]["match"]["title"]["mode"] = mode, "known title matcher should be accepted")
    }
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["match"]["title"] := Map("mode", "regex", "value", "[")
    AssertSyntheticWorkspaceSchemaRejected(state, "invalid regex should fail", "regular expression")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["visuals"]["titleFormat"] := "{hwnd}"
    AssertSyntheticWorkspaceSchemaRejected(state, "unknown title format fields should fail", "unknown title field")
  }

  T20_PrioritiesSourceAndConfirmationHaveExactTypes() {
    for priority in [1.5, "100", 1000001] {
      state := CreateSyntheticWorkspaceSchemaFixture()
      state["windowProfiles"][1]["priority"] := priority
      AssertSyntheticWorkspaceSchemaRejected(state, "priority should be a bounded integer", "priority")
    }
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["identityConfirmed"] := "yes"
    AssertSyntheticWorkspaceSchemaRejected(state, "confirmation should be a boolean", "boolean")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["source"] := "observed"
    AssertSyntheticWorkspaceSchemaRejected(state, "unknown profile source should fail", "unsupported")
  }

  T21_BroadVisualRulesCannotOwnPlacementFocusOrUniqueTitle() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    rule := Map("id", "app-editor", "priority", 10, "match", Map("executableName", "editor.exe"), "visuals", Map("baseColor", "aabbcc", "icon", "editor.ico", "sameAppColorPreset", "soft"))
    state["appVisualRules"].Push(rule)
    Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(state)["appVisualRules"][1]["visuals"]["baseColor"] == "AABBCC", "broad rules may own presentation defaults")
    for fieldName in ["workspaceId", "placementsByMonitor", "focusHistory"] {
      rule[fieldName] := "workspace-1"
      AssertSyntheticWorkspaceSchemaRejected(state, "broad rule must not own " fieldName, "unknown")
      rule.Delete(fieldName)
    }
    rule["visuals"]["customTitle"] := "Unique editor"
    AssertSyntheticWorkspaceSchemaRejected(state, "broad rules must not own unique titles", "unknown")
  }

  T22_AppRuleIdsAreUniqueAndMatchCannotUseWindowTitle() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    rule := Map("id", "app-editor", "priority", 0, "match", Map("groupingKey", "editor"), "visuals", Map())
    state["appVisualRules"] := [rule, rule]
    AssertSyntheticWorkspaceSchemaRejected(state, "app-rule IDs should be unique", "duplicate")
    state["appVisualRules"] := [rule]
    rule["match"]["title"] := Map("mode", "exact", "value", "Document")
    AssertSyntheticWorkspaceSchemaRejected(state, "broad matcher must not identify one title", "unknown")
  }

  T23_InvalidColorsAndSparseArraysAreRejected() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"][1]["customColor"] := "#FFFFFF"
    AssertSyntheticWorkspaceSchemaRejected(state, "color must use six RGB digits", "six-digit")
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["workspaces"].Delete(3)
    AssertSyntheticWorkspaceSchemaRejected(state, "sparse arrays must fail", "empty array entries")
  }

  ProfileOutlineColorIsSeparateFromCardAndAppColors() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    visuals := state["windowProfiles"][1]["visuals"]
    visuals["color"] := "123456"
    visuals["outlineColor"] := "abcdef"
    normalized := SyntheticWorkspaceStateSchema.Validate(state)["windowProfiles"][1]["visuals"]
    Yunit.Assert(normalized["outlineColor"] == "ABCDEF" && normalized["color"] == "123456")
    visuals["outlineColor"] := "#abcdef"
    AssertSyntheticWorkspaceSchemaRejected(state, "saved outline must use six digits without #", "six-digit")
    visuals.Delete("outlineColor")
    state["appVisualRules"] := [Map("id", "app-editor", "priority", 0, "match", Map("executableName", "editor.exe"), "visuals", Map("outlineColor", "123456"))]
    AssertSyntheticWorkspaceSchemaRejected(state, "an app rule cannot override one window's outline", "unknown")
  }

  ThumbnailRulesRequireOneExactAppAndKnownMode() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    rule := Map("id", "app-editor", "priority", 0, "match", Map("executablePath", "C:\Apps\Editor.exe"), "visuals", Map(), "thumbnailMode", "off")
    state["appVisualRules"] := [rule]
    Yunit.Assert(SyntheticWorkspaceStateSchema.Validate(state)["appVisualRules"][1]["thumbnailMode"] == "off")
    rule["thumbnailMode"] := "OFF"
    AssertSyntheticWorkspaceSchemaRejected(state, "thumbnail modes are exact", "thumbnail mode")
    rule["thumbnailMode"] := "slow"
    duplicateRule := Map("id", "editor-duplicate", "priority", 10, "match", Map("executablePath", "c:\apps\editor.exe"), "visuals", Map(), "thumbnailMode", "off")
    state["appVisualRules"].Push(duplicateRule)
    AssertSyntheticWorkspaceSchemaRejected(state, "case variants must not create two app settings", "duplicate")
    state["appVisualRules"].Pop()
    rule["match"] := Map("executableName", "Editor.exe")
    AssertSyntheticWorkspaceSchemaRejected(state, "a filename alone cannot identify the app", "exact app identity")
  }

  T24_QuickLaunchArgumentsStaySeparateAndDetached() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    arguments := ["", "space value", 'a"b', "trailing\"]
    state["quickLaunchEntries"].Push(Map("id", "launch-editor", "displayName", "Editor", "executablePath", "C:\Program Files\Editor\editor.exe", "arguments", arguments))
    state["controlCenter"]["providers"] := ["actions", "workspaces", "windows", "quickLaunch"]
    state["controlCenter"]["pins"] := [Map("type", "quickLaunch", "id", "launch-editor")]
    validated := SyntheticWorkspaceStateSchema.Validate(state)
    arguments[2] := "changed"
    Yunit.Assert(validated["quickLaunchEntries"][1]["arguments"][2] = "space value", "argument array should be detached")
    Yunit.Assert(validated["quickLaunchEntries"][1]["arguments"][1] = "" && validated["quickLaunchEntries"][1]["arguments"][3] = 'a"b', "empty and quoted arguments should remain data")
    Yunit.Assert(validated["controlCenter"]["pins"][1]["id"] = "launch-editor", "typed launch pin should resolve")
  }

  T25_QuickLaunchFieldsAndDuplicateIdsAreRejected() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    entry := Map("id", "launch-editor", "displayName", "Editor", "executablePath", "C:\Editor\editor.exe", "arguments", [])
    state["quickLaunchEntries"] := [entry, entry]
    AssertSyntheticWorkspaceSchemaRejected(state, "launch IDs should be unique", "duplicate")
    state["quickLaunchEntries"] := [entry]
    entry["executablePath"] := '"C:\Editor\editor.exe" --bad'
    AssertSyntheticWorkspaceSchemaRejected(state, "executable must not include a shell command", "absolute path without quotes")
    entry["executablePath"] := "editor.exe"
    AssertSyntheticWorkspaceSchemaRejected(state, "relative launch paths should fail", "absolute path")
    entry["executablePath"] := "/usr/bin/editor"
    entry["arguments"] := "--one --two"
    AssertSyntheticWorkspaceSchemaRejected(state, "launch arguments must be an array", "Array")
  }

  T26_PinsRequireCorrectNamespaceAndKnownActions() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["controlCenter"]["pins"] := [Map("type", "quickLaunch", "id", "profile-editor")]
    AssertSyntheticWorkspaceSchemaRejected(state, "profile ID cannot stand in for launch ID", "unknown ID")
    state["controlCenter"]["pins"] := [Map("type", "action", "id", "App.Open")]
    AssertSyntheticWorkspaceSchemaRejected(state, "action pins need a host catalog", "host action ID namespace")
    AssertSyntheticWorkspaceSchemaRejected(state, "unknown action should fail", "unknown ID", Map("App.Close", true))
    validated := SyntheticWorkspaceStateSchema.Validate(state, Map("App.Open", true))
    Yunit.Assert(validated["controlCenter"]["pins"][1]["id"] = "App.Open", "known action pin should be accepted")
  }

  T27_UnknownProvidersPinTypesAndDuplicatePinsAreRejected() {
    state := SyntheticWorkspaceStateSchema.CreateDefault()
    state["controlCenter"]["providers"] := ["arbitrary-shell"]
    AssertSyntheticWorkspaceSchemaRejected(state, "unknown provider should fail", "unsupported")
    state["controlCenter"]["providers"] := ["windows", "windows"]
    AssertSyntheticWorkspaceSchemaRejected(state, "provider should not repeat", "duplicate")
    state["controlCenter"]["providers"] := []
    state["controlCenter"]["pins"] := [Map("type", "window", "id", "runtime-1")]
    AssertSyntheticWorkspaceSchemaRejected(state, "pin type must be canonical", "unsupported")
    state["controlCenter"]["pins"] := [Map("type", "action", "id", "App.Open"), Map("type", "action", "id", "App.Open")]
    AssertSyntheticWorkspaceSchemaRejected(state, "typed pins should not repeat", "duplicate", Map("App.Open", true))
  }

  T28_PreferredMonitorMustReferToPreservedPlacement() {
    state := CreateSyntheticWorkspaceSchemaFixture()
    state["windowProfiles"][1]["placementsByMonitor"]["missing-display"] := Map("left", 0.2, "top", 0.3, "width", 0.4, "height", 0.5)
    state["windowProfiles"][1]["preferredMonitorKey"] := "missing-display"
    validated := SyntheticWorkspaceStateSchema.Validate(state)
    Yunit.Assert(validated["windowProfiles"][1]["preferredMonitorKey"] = "missing-display", "absent preferred monitor should remain the intended monitor")
    state["windowProfiles"][1]["preferredMonitorKey"] := "unknown-display"
    AssertSyntheticWorkspaceSchemaRejected(state, "preferred monitor needs a saved placement", "saved placement")
  }
}
