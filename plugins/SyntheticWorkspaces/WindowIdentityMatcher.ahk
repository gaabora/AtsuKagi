#Include WindowTitleKey.ahk

class SyntheticWorkspaceWindowIdentityMatcher {
  Evaluate(profiles, runtimeRecords, &roots:=0) {
    results := Map()
    roots := []
    recordsByHwnd := Map()
    needsOwnerIndex := false
    for profile in profiles {
      if (profile["match"].Has("rootOwner")) {
        needsOwnerIndex := true
        break
      }
    }
    for record in runtimeRecords {
      if (needsOwnerIndex)
        recordsByHwnd[this._recordValue(record, "hwnd", 0)] := record
      result := this._emptyResult("No matching identity rule")
      if (this._isRoot(record)) {
        roots.Push(record)
      } else {
        result["reason"] := "Window does not use a separate identity profile"
        result["needsIdentityRule"] := false
        result["saveMessage"] := ""
      }
      results[this._recordValue(record, "runtimeRecordId")] := result
    }
    bestByRuntimeId := Map()
    titleProfiles := []
    for profile in profiles {
      ; A title profile is the weakest tier. It is checked after all other profiles.
      if (this.IsTitleProfile(profile)) {
        titleProfiles.Push(profile)
        continue
      }
      matchingIds := []
      for record in roots {
        if (this._matches(profile["match"], record, recordsByHwnd))
          matchingIds.Push(this._recordValue(record, "runtimeRecordId"))
      }
      for runtimeRecordId in matchingIds {
        previous := bestByRuntimeId.Get(runtimeRecordId, 0)
        priority := profile["priority"]
        if (IsObject(previous) && priority < previous.Profile["priority"])
          continue
        if (IsObject(previous) && priority = previous.Profile["priority"])
          previous.Tied := true
        else
          bestByRuntimeId[runtimeRecordId] := {Profile: profile, Shared: matchingIds.Length > 1, Tied: false}
      }
    }
    for runtimeRecordId, best in bestByRuntimeId {
      if (best.Tied) {
        results[runtimeRecordId] := this._emptyResult("Several identity rules share the highest priority", true)
        continue
      }
      profile := best.Profile
      if (best.Shared) {
        results[runtimeRecordId] := this._emptyResult("Identity rule matches several live root windows", true)
        continue
      }
      confidence := this._confidence(profile)
      saveEligible := confidence = "strong"
      results[runtimeRecordId] := Map(
        "profileId", profile["id"], "ambiguous", false, "confidence", confidence,
        "reason", this._matchReason(profile["match"]), "saveEligible", saveEligible,
        "needsIdentityRule", !saveEligible, "sessionLabel", "",
        "saveMessage", saveEligible ? "" : "Not saved - define identity"
      )
    }
    this._matchTitleProfiles(titleProfiles, roots, results)
    this._setSessionLabels(roots, results)
    return results
  }

  IsTitleProfile(profile) {
    match := profile["match"]
    return match.Has("title") && match["title"]["mode"] = "key"
  }

  ; A title profile matches a root only when no other profile matches it, and only when its key is unique among the live roots of the app.
  _matchTitleProfiles(titleProfiles, roots, results) {
    if (!titleProfiles.Length)
      return
    titleMatches := Map()
    for profile in titleProfiles {
      matchingIds := []
      for record in roots {
        if (this._matches(profile["match"], record, Map()))
          matchingIds.Push(this._recordValue(record, "runtimeRecordId"))
      }
      if (matchingIds.Length != 1 || results[matchingIds[1]]["profileId"] != "")
        continue
      runtimeRecordId := matchingIds[1]
      titleMatches[runtimeRecordId] := titleMatches.Has(runtimeRecordId) ? 0 : profile
    }
    for runtimeRecordId, profile in titleMatches {
      if (!IsObject(profile))
        continue
      results[runtimeRecordId] := Map(
        "profileId", profile["id"], "ambiguous", false, "confidence", "strong",
        "reason", "Matched title key " profile["match"]["title"]["value"], "saveEligible", true,
        "needsIdentityRule", false, "sessionLabel", "", "saveMessage", ""
      )
    }
  }

  ; Return the match of a title profile for the record, or 0 when the record has no title key or its key is not unique among the live roots of the app.
  BuildTitleMatch(record, runtimeRecords) {
    if (!this._isRoot(record) || this._recordValue(record, "classification") != "managed" || !this._recordValue(record, "metadataReadable", true) || this._recordValue(record, "snapshotFailed", false))
      return 0
    titleKey := SyntheticWorkspaceWindowTitleKey.Read(this._recordValue(record, "executableName"), this._recordValue(record, "title"))
    if (titleKey = "")
      return 0
    match := Map()
    executablePath := this._recordValue(record, "executablePath")
    executableName := this._recordValue(record, "executableName")
    if (executablePath != "")
      match["executablePath"] := executablePath
    else if (executableName != "")
      match["executableName"] := executableName
    else
      return 0
    windowClass := this._recordValue(record, "windowClass")
    if (windowClass != "")
      match["windowClass"] := windowClass
    appMatch := match.Clone()
    match["title"] := Map("mode", "key", "value", titleKey)
    matchingCount := 0
    appCount := 0
    for currentRecord in runtimeRecords {
      if (!this._isRoot(currentRecord) || !this._matches(appMatch, currentRecord, Map()))
        continue
      appCount += 1
      if (this._matches(match, currentRecord, Map()) && ++matchingCount > 1)
        return 0
    }
    ; An app without its own rule gets title profiles only while it has several windows. One window is told apart by the app profile.
    hasOwnRule := SyntheticWorkspaceWindowTitleKey.RuleFor(executableName) != SyntheticWorkspaceWindowTitleKey.DefaultRule
    return matchingCount = 1 && (hasOwnRule || appCount > 1) ? match : 0
  }

  SameTitleMatch(firstMatch, secondMatch) {
    for fieldName in ["executablePath", "executableName", "windowClass"] {
      if (StrCompare(firstMatch.Get(fieldName, ""), secondMatch.Get(fieldName, ""), false) != 0)
        return false
    }
    return firstMatch.Has("title") && secondMatch.Has("title") && StrCompare(firstMatch["title"]["value"], secondMatch["title"]["value"], false) = 0
  }

  BuildAutomaticProfile(record, runtimeRecords, profileId) {
    if (!this._isRoot(record) || !this._recordValue(record, "metadataReadable", true) || this._recordValue(record, "snapshotFailed", false))
      return 0
    match := Map()
    executablePath := this._recordValue(record, "executablePath")
    executableName := this._recordValue(record, "executableName")
    if (executablePath != "")
      match["executablePath"] := executablePath
    else if (executableName != "")
      match["executableName"] := executableName
    for fieldName in ["windowClass", "appUserModelId"] {
      fieldValue := this._recordValue(record, fieldName)
      if (fieldValue != "")
        match[fieldName] := fieldValue
    }
    if (!match.Has("executablePath") && !match.Has("executableName") && !match.Has("appUserModelId"))
      return 0
    matchingCount := 0
    for currentRecord in runtimeRecords {
      if (this._isRoot(currentRecord) && this._matches(match, currentRecord, Map()) && ++matchingCount > 1)
        return 0
    }
    if (matchingCount != 1)
      return 0
    return Map(
      "id", profileId, "source", "auto", "priority", 0, "identityConfirmed", false,
      "match", match, "workspaceId", this._recordValue(record, "workspaceId"),
      "placementsByMonitor", Map(), "visuals", Map()
    )
  }

  _matches(match, record, recordsByHwnd) {
    for fieldName in ["executablePath", "executableName", "windowClass", "appUserModelId"] {
      if (!match.Has(fieldName))
        continue
      observedValue := this._recordValue(record, fieldName)
      expectedValue := match[fieldName]
      if (fieldName = "executablePath" || fieldName = "executableName") {
        if (StrCompare(observedValue, expectedValue, false) != 0)
          return false
      } else if (StrCompare(observedValue, expectedValue, true) != 0) {
        return false
      }
    }
    if (match.Has("title")) {
      if (match["title"]["mode"] = "key") {
        titleKey := SyntheticWorkspaceWindowTitleKey.Read(this._recordValue(record, "executableName"), this._recordValue(record, "title"))
        if (titleKey = "" || StrCompare(titleKey, match["title"]["value"], false) != 0)
          return false
      } else if (!this._matchesTitle(match["title"], this._recordValue(record, "title")))
        return false
    }
    if (match.Has("rootOwner")) {
      rootOwnerHwnd := this._recordValue(record, "rootOwnerHwnd", this._recordValue(record, "hwnd", 0))
      if (!recordsByHwnd.Has(rootOwnerHwnd) || !this._matches(match["rootOwner"], recordsByHwnd[rootOwnerHwnd], Map()))
        return false
    }
    return true
  }

  _matchesTitle(titleRule, title) {
    mode := titleRule["mode"]
    expectedValue := titleRule["value"]
    switch mode {
      case "exact":
        return StrCompare(title, expectedValue, true) = 0
      case "contains":
        return InStr(title, expectedValue, true) != 0
      case "wildcard":
        expression := "\A"
        Loop Parse expectedValue {
          character := A_LoopField
          if (character = "*")
            expression .= ".*"
          else if (character = "?")
            expression .= "."
          else
            expression .= InStr("\.^$|()[]{}+", character, true) ? "\" character : character
        }
        return RegExMatch(title, expression "\z") != 0
      case "regex":
        try return RegExMatch(title, expectedValue) != 0
        catch
          return false
    }
    return false
  }

  _confidence(profile) {
    match := profile["match"]
    if (match.Has("executablePath") || match.Has("executableName") || match.Has("appUserModelId"))
      return "strong"
    if (profile.Get("identityConfirmed", false) && match.Has("title"))
      return "strong"
    if (match.Count = 1 && match.Has("title") && match["title"]["mode"] = "exact")
      return "fragile"
    return "weak"
  }

  _matchReason(match) {
    reason := "Matched "
    separator := ""
    for fieldName, fieldValue in match {
      reason .= separator fieldName
      separator := ", "
    }
    return reason
  }

  _emptyResult(reason, ambiguous:=false) {
    return Map(
      "profileId", "", "ambiguous", ambiguous, "confidence", "none", "reason", reason,
      "saveEligible", false, "needsIdentityRule", true, "sessionLabel", "", "saveMessage", "Not saved - define identity"
    )
  }

  _setSessionLabels(roots, results) {
    groups := Map()
    for record in roots {
      groupKey := this._appGroup(record)
      if (!groups.Has(groupKey))
        groups[groupKey] := []
      groups[groupKey].Push(this._recordValue(record, "runtimeRecordId"))
    }
    for groupKey, runtimeIds in groups {
      if (runtimeIds.Length < 2)
        continue
      for idx, runtimeRecordId in runtimeIds {
        if (results[runtimeRecordId]["needsIdentityRule"])
          results[runtimeRecordId]["sessionLabel"] := idx " of " runtimeIds.Length
      }
    }
  }

  _appGroup(record) {
    for fieldName in ["appUserModelId", "executablePath", "executableName", "windowClass"] {
      fieldValue := this._recordValue(record, fieldName)
      if (fieldValue != "")
        return fieldName ":" ((fieldName = "executablePath" || fieldName = "executableName") ? StrLower(fieldValue) : fieldValue)
    }
    return "unknown:" this._recordValue(record, "runtimeRecordId")
  }

  _isRoot(record) {
    classification := this._recordValue(record, "classification")
    if (classification != "managed" && classification != "unsupported")
      return false
    windowHwnd := this._recordValue(record, "hwnd", 0)
    rootOwnerHwnd := this._recordValue(record, "rootOwnerHwnd", windowHwnd)
    return !this._recordValue(record, "ownerHwnd", 0) && (!rootOwnerHwnd || rootOwnerHwnd = windowHwnd)
  }

  _recordValue(record, fieldName, defaultValue:="") {
    if (record is Map)
      return record.Get(fieldName, defaultValue)
    propertyName := StrUpper(SubStr(fieldName, 1, 1)) SubStr(fieldName, 2)
    return record.HasProp(propertyName) ? record.%propertyName% : defaultValue
  }
}
