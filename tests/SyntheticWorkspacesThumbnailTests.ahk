#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\ThumbnailCache.ahk
#Include ..\plugins\SyntheticWorkspaces\ThumbnailCoordinator.ahk
#Include ..\plugins\SyntheticWorkspaces\RuntimeWindowCache.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesThumbnailTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesThumbnailTests)

class SyntheticWorkspacesThumbnailTests {
  static Image := "data:image/png;base64,AAAA"

  T01_DefaultGetsOneInitialImageAndDoesNotPoll() {
    clock := {now: 100}
    cache := SyntheticWorkspaceThumbnailCache(() => clock.now)
    Yunit.Assert(!cache.Observe("runtime-1", 900, 600, false, "resize", true) && cache.NextDelayMs() = -1)
    Yunit.Assert(!cache.Observe("runtime-1", 900, 600, true) && cache.NextDelayMs() = -1)
    Yunit.Assert(cache.Observe("runtime-1", 900, 600, true, "resize", true) && cache.NextDelayMs() = 0)
    job := cache.TakeReady()
    Yunit.Assert(job["maxWidth"] = 300 && job["maxHeight"] = 200)
    Yunit.Assert(cache.Complete(job, SyntheticWorkspacesThumbnailTests.Image))
    clock.now += 300000
    Yunit.Assert(!cache.Observe("runtime-1", 900, 600, true, "resize", true), "unchanged bounds must not request another image")
    cache.Hide("runtime-1")
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    Yunit.Assert(!cache.TakeReady() && cache.NextDelayMs() = -1, "opening the preview does not refresh a cached image")
    Yunit.Assert(cache.GetImage("runtime-1") = SyntheticWorkspacesThumbnailTests.Image)
  }

  T02_ResizeBurstProducesOneJobForTheFinalSize() {
    clock := {now: 100}
    cache := SyntheticWorkspaceThumbnailCache(() => clock.now)
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    Yunit.Assert(cache.Complete(cache.TakeReady(), SyntheticWorkspacesThumbnailTests.Image))
    clock.now += 30
    cache.Observe("runtime-1", 940, 620, true, "resize", true)
    clock.now += 50
    cache.Observe("runtime-1", 970, 670, true, "resize", true)
    clock.now += SyntheticWorkspaceThumbnailCache.ResizeSettleMs - 1
    Yunit.Assert(cache.NextDelayMs() = 1 && !cache.TakeReady())
    Yunit.Assert(cache.GetImage("runtime-1") = SyntheticWorkspacesThumbnailTests.Image, "use the old frame while the resize settles")
    clock.now += 1
    job := cache.TakeReady()
    Yunit.Assert(job["width"] = 970 && job["height"] = 670 && job["maxWidth"] = 323 && job["maxHeight"] = 223)
    Yunit.Assert(cache.Complete(job, "data:image/jpeg;base64,BBBB") && cache.NextDelayMs() = -1)
  }

  T03_ResizeAndRemovalRejectAnOldRunningJob() {
    clock := {now: 100}
    cache := SyntheticWorkspaceThumbnailCache(() => clock.now)
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    job := cache.TakeReady()
    cache.Observe("runtime-1", 1000, 700, true, "resize", true)
    cache.Observe("runtime-2", 900, 600, true, "resize", true)
    Yunit.Assert(cache.NextDelayMs() = -1 && !cache.TakeReady(), "a second job cannot run while the old job is in flight")
    Yunit.Assert(!cache.Complete(job, SyntheticWorkspacesThumbnailTests.Image))
    secondJob := cache.TakeReady()
    Yunit.Assert(secondJob["id"] = "runtime-2")
    cache.Forget("runtime-2")
    cache.Observe("runtime-2", 900, 600, true, "resize", true)
    Yunit.Assert(!cache.Complete(secondJob, SyntheticWorkspacesThumbnailTests.Image))
    replacement := cache.TakeReady()
    Yunit.Assert(replacement["generation"] != secondJob["generation"])
    Yunit.Assert(!cache.Complete(secondJob, SyntheticWorkspacesThumbnailTests.Image), "a stale callback cannot end the current job")
    Yunit.Assert(cache.Complete(replacement, SyntheticWorkspacesThumbnailTests.Image))
    clock.now += SyntheticWorkspaceThumbnailCache.ResizeSettleMs
    replacement := cache.TakeReady()
    Yunit.Assert(replacement["id"] = "runtime-1" && replacement["width"] = 1000)
  }

  T04_BlockedAndFailedRequestsDoNotCreateRetryLoops() {
    clock := {now: 100}
    cache := SyntheticWorkspaceThumbnailCache(() => clock.now)
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    firstJob := cache.TakeReady()
    cache.Observe("runtime-1", 900, 600, false, "resize", true)
    Yunit.Assert(!cache.Complete(firstJob, SyntheticWorkspacesThumbnailTests.Image) && cache.NextDelayMs() = -1)
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    secondJob := cache.TakeReady()
    Yunit.Assert(IsObject(secondJob) && secondJob["generation"] != firstJob["generation"])
    Yunit.Assert(!cache.Complete(secondJob, "data:image/svg+xml;base64,AAAA"))
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    Yunit.Assert(cache.NextDelayMs() = -1 && cache.GetImage("runtime-1") = "")
    cache.Observe("runtime-1", 900, 600, true, "off", true)
    Yunit.Assert(!cache.TakeReady() && cache.GetImage("runtime-1") = "")
  }

  T05_OptionalSlowModeRequiresAVisiblePreviewAndWaitsTheInterval() {
    clock := {now: 100}
    cache := SyntheticWorkspaceThumbnailCache(() => clock.now)
    cache.Observe("runtime-1", 900, 600, true, "slow", true)
    Yunit.Assert(cache.Complete(cache.TakeReady(), SyntheticWorkspacesThumbnailTests.Image))
    cache.Hide("runtime-1")
    clock.now += SyntheticWorkspaceThumbnailCache.SlowRefreshMs * 5
    Yunit.Assert(cache.NextDelayMs() = -1)
    cache.Observe("runtime-1", 900, 600, true, "slow", true)
    Yunit.Assert(cache.NextDelayMs() = SyntheticWorkspaceThumbnailCache.SlowRefreshMs)
    clock.now += SyntheticWorkspaceThumbnailCache.SlowRefreshMs
    recurring := cache.TakeReady()
    Yunit.Assert(IsObject(recurring) && !recurring["required"])
    cache.Observe("runtime-1", 900, 600, true, "slow", false)
    Yunit.Assert(!cache.Complete(recurring, "data:image/png;base64,BBBB"))
    Yunit.Assert(cache.GetImage("runtime-1") = SyntheticWorkspacesThumbnailTests.Image && cache.NextDelayMs() = -1)
  }

  T06_ImageAndWindowLimitsBoundMemoryWithoutRecapture() {
    cache := SyntheticWorkspaceThumbnailCache(() => 100, 2 * StrLen(SyntheticWorkspacesThumbnailTests.Image), 2)
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    cache.Observe("runtime-2", 900, 600, true, "resize", true)
    Yunit.Assert(!cache.Observe("runtime-3", 900, 600, true, "resize", true))
    Yunit.Assert(cache.Complete(cache.TakeReady(), SyntheticWorkspacesThumbnailTests.Image))
    Yunit.Assert(cache.Complete(cache.TakeReady(), "data:image/png;base64,BBBB"))
    Yunit.Assert(cache.GetImage("runtime-1") = "" && cache.GetImage("runtime-2") = "data:image/png;base64,BBBB")
    Yunit.Assert(cache.NextDelayMs() = -1, "an evicted image must not make an automatic recapture loop")
    cache.Forget("runtime-1")
    Yunit.Assert(cache.Observe("runtime-3", 900, 600, true, "resize", true))
    Yunit.Assert(!cache.Complete(cache.TakeReady(), "data:image/png;base64,AAAAFFFF") && cache.GetImage("runtime-3") = "")
  }

  T07_ClearDropsImagesAndInvalidatesDetachedJobs() {
    cache := SyntheticWorkspaceThumbnailCache(() => 100)
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    oldJob := cache.TakeReady()
    mutatedJob := oldJob.Clone()
    mutatedJob["id"] := "runtime-fake"
    Yunit.Assert(!cache.Complete(mutatedJob, SyntheticWorkspacesThumbnailTests.Image))
    cache.Clear()
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    newJob := cache.TakeReady()
    Yunit.Assert(!cache.Complete(oldJob, SyntheticWorkspacesThumbnailTests.Image))
    Yunit.Assert(cache.Complete(newJob, SyntheticWorkspacesThumbnailTests.Image))
    cache.Observe("runtime-1", 900, 600, true, "off")
    Yunit.Assert(cache.NextDelayMs() = -1 && cache.GetImage("runtime-1") = "")
  }

  T08_CoordinatorArmsOnlyVisibleCardsAndWaitsForIdle() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Advance(3000)
    Yunit.Assert(fixture.Worker.Jobs.Length = 0 && !fixture.Timer, "startup must not queue a thumbnail")
    fixture.Ready := false
    fixture.Show(record)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 0, "an overview projection or switch must not launch a helper")
    fixture.Ready := true
    fixture.Advance(50)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1)
    fixture.Complete(1)
    fixture.Coordinator.SetPreviewVisible(Map())
    fixture.AddRecord(100, 1000, 900, 600, 20)
    fixture.Advance(300000)
    fixture.Show(record)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1 && fixture.Coordinator.GetImage(record.RuntimeRecordId) is Map, "move and reopen must reuse the first image")
    Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].generation = fixture.Updates[1].generation, "reopen delivers the same cached image through the timer")
  }

  T09_HiddenResizeRefreshesOnlyAfterReopenAndOneVisibleQuietPeriod() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.Coordinator.SetPreviewVisible(Map())
    fixture.AddRecord(100, 1000, 930, 600)
    fixture.Advance(500)
    fixture.AddRecord(100, 1000, 970, 660)
    fixture.Advance(500)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1 && !fixture.Timer, "a desktop resize must not start thumbnail work while the overview is hidden")
    Yunit.Assert(fixture.Coordinator.GetImage(record.RuntimeRecordId) is Map, "keep the verified frame while closed")
    fixture.Show(record)
    fixture.Advance(1)
    fixture.AddRecord(100, 1000, 990, 680)
    fixture.Advance(1)
    fixture.Advance(SyntheticWorkspaceThumbnailCache.ResizeSettleMs - 1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1 && fixture.Coordinator.GetImage(record.RuntimeRecordId) is Map)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && fixture.Worker.Jobs[2].hwnd = 100)
    fixture.Complete(2)
    fixture.Advance(300000)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && !fixture.Timer)
  }

  T10_ProtectedOrDisabledWindowLosesItsOldImage() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.Mode := "off"
    fixture.Coordinator.RefreshPolicies()
    Yunit.Assert(!fixture.Coordinator.GetImage(record.RuntimeRecordId), "do not replay a disabled image while its clear is queued")
    fixture.Advance(1)
    Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].uri = "" && fixture.Updates[2].generation > fixture.Updates[1].generation)
    fixture.Mode := "resize"
    fixture.Coordinator.RefreshPolicies()
    fixture.Advance(1)
    fixture.Complete(2)
    fixture.Protected := true
    Yunit.Assert(!fixture.Coordinator.GetImage(record.RuntimeRecordId), "do not replay an image after native protection is detectable")
    fixture.Coordinator.RefreshProtection()
    fixture.Advance(1)
    Yunit.Assert(fixture.Updates.Length = 4 && fixture.Updates[4].uri = "" && fixture.Updates[4].generation > fixture.Updates[3].generation)
    fixture.Advance(300000)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2)
  }

  T11_ReusedHandleCancelsTheFirstCaptureAndRejectsLateFrame() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    oldRecord := fixture.AddRecord()
    fixture.Show(oldRecord)
    fixture.Advance(1)
    newRecord := fixture.AddRecord(100, 2000)
    fixture.Worker.DelayRetirement := true
    fixture.Show(newRecord)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Canceled = 1 && fixture.Worker.Jobs.Length = 1)
    fixture.Complete(1)
    Yunit.Assert(!fixture.Updates.Length)
    fixture.Worker.Retiring := false
    fixture.Advance(20)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && fixture.Worker.Jobs[2].pid = 2000)
    fixture.Complete(2)
    Yunit.Assert(fixture.Updates.Length = 1 && fixture.Updates[1].id = newRecord.RuntimeRecordId && !fixture.Coordinator.GetImage(oldRecord.RuntimeRecordId))
    fixture.Cache.RemoveByHwnd(100)
    fixture.Advance(1)
    Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].uri = "")
  }

  T12_IneligibleOrFailedCaptureDoesNotLoop() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    minimized := fixture.AddRecord(100, 1000, 900, 600, 0, true)
    owned := fixture.AddRecord(101, 1001, 900, 600, 0, false, 100)
    fixture.Coordinator.SetPreviewVisible(Map(minimized.RuntimeRecordId, true, owned.RuntimeRecordId, true))
    fixture.Advance(1)
    Yunit.Assert(!fixture.Worker.Jobs.Length)
    fixture.Worker.Accept := false
    fixture.AddRecord()
    fixture.Advance(1)
    fixture.Advance(300000)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1 && !fixture.Updates.Length && !fixture.Timer)
  }

  T13_StopCancelsAnInFlightJobAndDoesNotReplayIt() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Coordinator.Stop()
    fixture.Complete(1)
    Yunit.Assert(fixture.Worker.Canceled = 1 && !fixture.Updates.Length && !fixture.Timer)
    fixture.Coordinator.Start()
    fixture.Advance(500)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1)
  }

  T14_LiveIdentityChangeCannotPublishOrReplayAFrame() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.AddRecord(100, 1000, 960)
    fixture.Advance(1)
    fixture.Advance(SyntheticWorkspaceThumbnailCache.ResizeSettleMs)
    fixture.LivePid := 2000
    Yunit.Assert(!fixture.Coordinator.GetImage(record.RuntimeRecordId), "do not replay while the native window no longer has the tracked PID")
    fixture.Complete(2)
    Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].uri = "", "only a clear may publish after a native PID change")
    Yunit.Assert(fixture.Cache.GetByHwnd(100).Pid = 1000, "the thumbnail check must not change the workspace cache record")
  }

  T15_FailedRefreshRemovesOldImageWithoutRetrying() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.AddRecord(100, 1000, 960)
    fixture.Advance(1)
    fixture.Advance(SyntheticWorkspaceThumbnailCache.ResizeSettleMs)
    fixture.Complete(2, "")
    Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].uri = "" && fixture.Updates[2].generation > fixture.Updates[1].generation)
    fixture.Advance(300000)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && !fixture.Coordinator.GetImage(record.RuntimeRecordId) && !fixture.Timer)
  }

  T16_HideCancelsRequiredCaptureAndRejectsLateFrameEvenWhileBusy() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Ready := false
    fixture.Coordinator.SetPreviewVisible(Map())
    fixture.Complete(1)
    Yunit.Assert(fixture.Worker.Canceled = 1 && !fixture.Updates.Length && !fixture.Timer, "hide cancels an initial job without starting another timer")
    fixture.Ready := true
    fixture.Show(record)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2)
    fixture.Complete(1, "data:image/jpeg;base64,BBBB")
    Yunit.Assert(!fixture.Updates.Length, "the former view's callback must not publish after reopen")
    fixture.Complete(2)
    Yunit.Assert(fixture.Updates.Length = 1 && fixture.Worker.Canceled = 1)
  }

  T17_HiddenPrivacyChangesStillClearParkedImages() {
    for reason in ["protection", "policy", "identity", "live process"] {
      fixture := WorkspaceThumbnailCoordinatorFixture()
      record := fixture.AddRecord()
      fixture.Show(record)
      fixture.Advance(1)
      fixture.Complete(1)
      fixture.Coordinator.SetPreviewVisible(Map())
      if (reason = "protection") {
        fixture.Protected := true
        fixture.Coordinator.RefreshProtection()
      } else if (reason = "policy") {
        fixture.Mode := "off"
        fixture.Coordinator.RefreshPolicies()
      } else if (reason = "identity")
        fixture.AddRecord(100, 2000)
      else {
        fixture.LivePid := 2000
        fixture.Coordinator.RefreshProtection()
      }
      fixture.Advance(1)
      Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].uri = "" && fixture.Updates[2].generation > fixture.Updates[1].generation, "clear the old image on hidden " reason)
      Yunit.Assert(fixture.Worker.Jobs.Length = 1 && !fixture.Coordinator.GetImage(record.RuntimeRecordId) && !fixture.Timer)
    }
  }

  T18_HiddenResizeBackToCachedSizeReusesOldImage() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.Coordinator.SetPreviewVisible(Map())
    fixture.AddRecord(100, 1000, 960, 620)
    fixture.Advance(500)
    fixture.AddRecord()
    fixture.Advance(500)
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Advance(500)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1 && fixture.Updates.Length = 2 && !fixture.Timer, "do not start a helper if the visible size still matches the frame")
    Yunit.Assert(fixture.Updates[2].generation = fixture.Updates[1].generation)
  }

  T19_HideBeforeFinishedCaptureIsPublishedKeepsTheOldImage() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.AddRecord(100, 1000, 960, 620)
    fixture.Advance(1)
    fixture.Advance(SyntheticWorkspaceThumbnailCache.ResizeSettleMs)
    fixture.Worker.Jobs[2].callback.Call("data:image/jpeg;base64,BBBB")
    fixture.Coordinator.SetPreviewVisible(Map())
    fixture.Advance(500)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && fixture.Worker.Canceled = 0 && !fixture.Timer, "a finished former-view job needs no worker cancellation or timer")
    Yunit.Assert(fixture.Updates.Length = 1 && fixture.Coordinator.GetImage(record.RuntimeRecordId)["generation"] = fixture.Updates[1].generation, "do not publish or clear the retained image after hide")
  }

  T20_CaptureRunsWhenWorkspaceSwitchingIsStopped() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    fixture.Switching := false
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1, "a stopped engine still captures previews")
    fixture.Complete(1)
    Yunit.Assert(fixture.Updates.Length = 1 && fixture.Updates[1].uri != "")
  }

  T21_CaptureResultsAndTheFirstImageAreTraced() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    first := fixture.AddRecord()
    second := fixture.AddRecord(200, 2000)
    fixture.Coordinator.SetPreviewVisible(Map(first.RuntimeRecordId, true, second.RuntimeRecordId, true))
    fixture.Advance(1)
    fixture.Now += 40
    fixture.Complete(1, "")
    fixture.Advance(1)
    fixture.Complete(2)
    captures := fixture.Diagnostics.Find("thumbnail.capture")
    Yunit.Assert(captures.Length = 2 && captures[1].details["result"] = "empty" && captures[1].details["durationMs"] >= 40 && captures[2].details["result"] = "image")
    firstImages := fixture.Diagnostics.Find("thumbnail.first-image")
    Yunit.Assert(firstImages.Length = 1 && firstImages[1].details["runtimeRecordId"] = captures[2].details["runtimeRecordId"] && firstImages[1].details["sinceVisibleMs"] >= 40)
    for entry in fixture.Diagnostics.Entries
      for key, value in entry.details
        Yunit.Assert(!InStr(value, "data:image"), "the journal never holds image data")
  }

  T22_CaptureBeforeHideStartsAtOnceAndKeepsTheImageHidden() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    first := fixture.AddRecord()
    second := fixture.AddRecord(200, 2000)
    fixture.Ready := false
    Yunit.Assert(fixture.Coordinator.CaptureBeforeHide([first.RuntimeRecordId, second.RuntimeRecordId]))
    Yunit.Assert(fixture.Worker.Jobs.Length = 1 && fixture.Worker.Jobs[1].hwnd = 100, "the first capture starts before the switch, also while the runtime is busy")
    fixture.Worker.Jobs[1].callback.Call("data:image/jpeg;base64,AAAA")
    fixture.Ready := true
    fixture.Advance(1)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && fixture.Worker.Jobs[2].hwnd = 200, "the next window follows when the runtime is free")
    fixture.Complete(2)
    Yunit.Assert(!fixture.Updates.Length, "a hidden card gets no image message")
    Yunit.Assert(fixture.Coordinator.GetImage(first.RuntimeRecordId) is Map && fixture.Coordinator.GetImage(second.RuntimeRecordId) is Map, "the images wait in the cache for the next overview")
    fixture.Advance(500)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2, "one capture per window, no repeat")
    fixture.Show(first)
    fixture.Advance(1)
    Yunit.Assert(fixture.Updates.Length = 1 && fixture.Updates[1].uri != "", "opening the overview shows the cached image")
  }

  T23_CaptureBeforeHideSkipsAMinimizedWindow() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    minimized := fixture.AddRecord(100, 1000, 900, 600, 0, true)
    Yunit.Assert(fixture.Coordinator.CaptureBeforeHide([minimized.RuntimeRecordId]))
    fixture.Advance(1)
    fixture.Advance(500)
    Yunit.Assert(!fixture.Worker.Jobs.Length && !fixture.Coordinator._prehide.Count, "Windows cannot capture a minimized window; it keeps its last image")
  }

  T25_AWindowOutsideTheMonitorsKeepsItsImage() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.OffMonitors := true
    fixture.Mode := "slow"
    fixture.Coordinator.RefreshPolicies()
    fixture.Advance(1)
    fixture.Advance(SyntheticWorkspaceThumbnailCache.SlowRefreshMs)
    fixture.Advance(1)
    Yunit.Assert(fixture.Worker.Jobs.Length = 1, "a hidden window with an image is not captured: the capture would be empty")
    image := fixture.Coordinator.GetImage(record.RuntimeRecordId)
    Yunit.Assert(image is Map && image["dataUri"] != "", "the image from the time on the monitor stays")
    second := fixture.AddRecord(200, 2000)
    fixture.Coordinator.SetPreviewVisible(Map(second.RuntimeRecordId, true))
    fixture.Advance(1)
    fixture.Complete(2)
    fixture.Coordinator._images.Require(second.RuntimeRecordId)
    fixture.Coordinator.RefreshPolicies()
    fixture.Advance(1)
    fixture.Advance(1)
    Yunit.Assert(fixture.Coordinator.GetImage(second.RuntimeRecordId) is Map, "an empty capture never removes the image of a window outside the monitors")
  }

  T26_ImagesSurviveARestartInOneFile() {
    path := A_Temp "\haribol-thumbnail-test-" A_TickCount ".cache"
    try {
      fixture := WorkspaceThumbnailCoordinatorFixture()
      fixture.Coordinator.StorePath := path
      record := fixture.AddRecord(A_ScriptHwnd, 1000)
      fixture.Show(record)
      fixture.Advance(1)
      fixture.Complete(1)
      Yunit.Assert(!FileExist(path), "no write while the image is new: the file is written rarely")
      fixture.Coordinator.Stop()
      Yunit.Assert(FileExist(path), "stop writes the images")
      next := WorkspaceThumbnailCoordinatorFixture()
      next.Coordinator.Stop()
      next.Coordinator.StorePath := path
      next.Coordinator.Start()
      again := next.AddRecord(A_ScriptHwnd, 1000)
      next.Show(again)
      next.Advance(1)
      next.Advance(1)
      image := next.Coordinator.GetImage(again.RuntimeRecordId)
      Yunit.Assert(image is Map && image["dataUri"] = "data:image/jpeg;base64,AAAA", "the same window gets its saved image at once")
      Yunit.Assert(next.Updates.Length >= 1 && next.Updates[1].uri != "", "the overview receives the saved image")
      other := WorkspaceThumbnailCoordinatorFixture()
      other.Coordinator.Stop()
      other.Coordinator.StorePath := path
      other.Coordinator.Start()
      resized := other.AddRecord(A_ScriptHwnd, 1000, 1000, 700)
      other.Show(resized)
      other.Advance(1)
      Yunit.Assert(!(other.Coordinator.GetImage(resized.RuntimeRecordId) is Map), "a window with another size does not use the saved image")
    } finally {
      try FileDelete(path)
    }
  }

  T27_BackgroundCaptureTakesTheOldestWindowOfTheActiveWorkspace() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    fixture.Coordinator.BackgroundCapture := true
    first := fixture.AddRecord(100, 1000)
    second := fixture.AddRecord(200, 2000)
    fixture.Coordinator._captureActiveInBackground()
    Yunit.Assert(fixture.Worker.Jobs.Length = 1, "one background capture at a time")
    fixture.Complete(1)
    fixture.Advance(1)
    fixture.Coordinator._captureActiveInBackground()
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && fixture.Worker.Jobs[2].hwnd != fixture.Worker.Jobs[1].hwnd, "the next window is the one without an image")
    fixture.Complete(2)
    fixture.Advance(1)
    fixture.Coordinator._captureActiveInBackground()
    Yunit.Assert(fixture.Worker.Jobs.Length = 2, "fresh images are not captured again")
    Yunit.Assert(!fixture.Updates.Length && fixture.Coordinator.GetImage(first.RuntimeRecordId) is Map, "background images wait for the overview")
    fixture.OffMonitors := true
    fixture.Now += SyntheticWorkspaceThumbnailCoordinator.BackgroundRefreshMs
    fixture.Coordinator._captureActiveInBackground()
    Yunit.Assert(fixture.Worker.Jobs.Length = 2, "a hidden window that has an image is not captured in the background")
    hidden := fixture.AddRecord(300, 3000)
    fixture.Coordinator._captureActiveInBackground()
    Yunit.Assert(fixture.Worker.Jobs.Length = 3 && fixture.Worker.Jobs[3].hwnd = 300, "a hidden window without an image is captured in the background")
    fixture.Complete(3, "")
    fixture.Advance(1)
    fixture.Coordinator._captureActiveInBackground()
    Yunit.Assert(fixture.Worker.Jobs.Length = 3, "a window that gave no image waits for the refresh time")
    fixture.OffMonitors := false
    fixture.Show(first)
    fixture.Coordinator._captureActiveInBackground()
    Yunit.Assert(fixture.Worker.Jobs.Length <= 4 && fixture.Coordinator._prehide.Count = 0, "no background capture while the overview is open")
  }

  T24_AHungWindowKeepsItsLastImageAndIsNotCaptured() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    Yunit.Assert(fixture.Updates.Length = 1 && fixture.Updates[1].uri != "")
    ; The window backend keeps a hung window managed and reports responsive=false.
    fixture.Cache.Upsert(Map("hwnd", 100, "pid", 1000, "classification", "managed", "classificationReason", "test", "executablePath", "example.exe",
      "visible", true, "minimized", false, "responsive", false, "geometry", Map("left", 0, "top", 0, "width", 900, "height", 600)), "workspace-test")
    fixture.Advance(1)
    fixture.Advance(300000)
    image := fixture.Coordinator.GetImage(record.RuntimeRecordId)
    Yunit.Assert(image is Map && image["dataUri"] != "", "the hung window must keep its last image")
    Yunit.Assert(fixture.Worker.Jobs.Length = 1 && fixture.Updates.Length = 1, "a hung window must not be captured and its image must not be cleared")
    fixture.Coordinator.SetPreviewVisible(Map())
    fixture.Show(record)
    fixture.Advance(20)
    Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].uri != "", "opening the overview again shows the last image")
  }
}

class WorkspaceThumbnailTestDiagnostics {
  __New() {
    this.Entries := []
  }

  Write(stage, details:=0, startedAt:=-1, level:="debug") {
    this.Entries.Push({stage: stage, details: details, level: level})
  }

  Find(stage) {
    found := []
    for entry in this.Entries
      if (entry.stage = stage)
        found.Push(entry)
    return found
  }
}

class WorkspaceThumbnailTestWorker {
  __New() {
    this.Jobs := []
    this.Canceled := 0
    this.Accept := true
    this.DelayRetirement := false
    this.Retiring := false
  }

  Available() => true
  Busy() => this.Retiring

  Start(windowHwnd, processId, callback) {
    this.Jobs.Push({hwnd: windowHwnd, pid: processId, callback: callback})
    return this.Accept
  }

  Cancel() {
    this.Canceled += 1
    this.Retiring := this.DelayRetirement
  }
}

class WorkspaceThumbnailCoordinatorFixture {
  __New() {
    this.Cache := SyntheticWorkspaceRuntimeWindowCache()
    this.WindowBackend := this
    this.Now := 100
    this.Due := -1
    this.Timer := 0
    this.Ready := true
    this.Switching := true
    this.Diagnostics := WorkspaceThumbnailTestDiagnostics()
    this.Mode := "resize"
    this.Model := this
    this.OffMonitors := false
    this.Protected := false
    this.LivePid := 0
    this.Updates := []
    this.Worker := WorkspaceThumbnailTestWorker()
    this.Coordinator := SyntheticWorkspaceThumbnailCoordinator(this, this.Worker, (*) => this.Mode, this._onImage.Bind(this), () => this.Now, this._schedule.Bind(this), this._cancel.Bind(this))
    this.Coordinator.Start()
  }

  ; The fixture is also the runtime model: every test record is on the active workspace.
  GetActiveWorkspaceId() => "workspace-test"
  _isOutsideMonitors(geometry) => this.OffMonitors
  IsSwitchingEnabled() => this.Switching
  CanStartThumbnailWork() => this.Switching && this.Ready
  CanCaptureThumbnails() => this.Ready
  IsCaptureProtected(windowHwnd) => this.Protected
  IsThumbnailTargetCurrent(windowHwnd, expectedPid) => !this.LivePid || this.LivePid = expectedPid

  AddRecord(windowHwnd:=100, processId:=1000, width:=900, height:=600, left:=0, minimized:=false, ownerHwnd:=0) {
    return this.Cache.Upsert(Map("hwnd", windowHwnd, "pid", processId, "classification", "managed", "classificationReason", "test",
      "executablePath", "example.exe", "visible", true, "minimized", minimized, "ownerHwnd", ownerHwnd,
      "geometry", Map("left", left, "top", 0, "width", width, "height", height)), "workspace-test")
  }

  Show(record) => this.Coordinator.SetPreviewVisible(Map(record.RuntimeRecordId, true))

  Complete(jobIndex, dataUri:="data:image/jpeg;base64,AAAA") {
    this.Worker.Jobs[jobIndex].callback.Call(dataUri)
    this.Advance(1)
  }

  Advance(ms) {
    this.Now += ms
    if (IsObject(this.Timer) && this.Due <= this.Now) {
      callback := this.Timer
      this.Timer := 0
      this.Due := -1
      callback.Call()
    }
  }

  _schedule(callback, delayMs) {
    this.Timer := callback
    this.Due := this.Now + delayMs
  }

  _cancel(callback) {
    this.Timer := 0
    this.Due := -1
  }

  _onImage(runtimeRecordId, generation, dataUri) {
    this.Updates.Push({id: runtimeRecordId, generation: generation, uri: dataUri})
  }
}
