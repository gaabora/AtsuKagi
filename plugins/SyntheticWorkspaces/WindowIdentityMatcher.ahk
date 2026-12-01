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
    matchesByProfile := Map()
    for profile in profiles {
      matchingIds := Map()
      for record in roots {
        if (this._matches(profile["match"], record, recordsByHwnd))
          matchingIds[this._recordValue(record, "runtimeRecordId")] := true
      }
      matchesByProfile[profile["id"]] := matchingIds
    }
    for record in roots {
      runtimeRecordId := this._recordValue(record, "runtimeRecordId")
      bestProfiles := []
      bestPriority := 0
      for profile in profiles {
        if (!matchesByProfile[profile["id"]].Has(runtimeRecordId))
          continue
        priority := profile["priority"]
        if (!bestProfiles.Length || priority > bestPriority) {
          bestProfiles := [profile]
          bestPriority := priority
        } else if (priority = bestPriority) {
          bestProfiles.Push(profile)
        }
      }
      if (!bestProfiles.Length)
        continue
      if (bestProfiles.Length > 1) {
        results[runtimeRecordId] := this._emptyResult("Several identity rules share the highest priority", true)
        continue
      }
      profile := bestProfiles[1]
      if (matchesByProfile[profile["id"]].Count > 1) {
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
    this._setSessionLabels(roots, results)
    return results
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
      if (this._isRoot(currentRecord) && this._matches(match, currentRecord, Map()))
        matchingCount += 1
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
    if (match.Has("title") && !this._matchesTitle(match["title"], this._recordValue(record, "title")))
      return false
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
