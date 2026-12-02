#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\ThumbnailCache.ahk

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
    Yunit.Assert(!cache.Observe("runtime-1", 900, 600, false) && cache.NextDelayMs() = -1)
    Yunit.Assert(cache.Observe("runtime-1", 900, 600, true) && cache.NextDelayMs() = 0)
    job := cache.TakeReady()
    Yunit.Assert(job["maxWidth"] = 300 && job["maxHeight"] = 200)
    Yunit.Assert(cache.Complete(job, SyntheticWorkspacesThumbnailTests.Image))
    clock.now += 300000
    Yunit.Assert(!cache.Observe("runtime-1", 900, 600, true), "unchanged bounds must not request another image")
    cache.Observe("runtime-1", 900, 600, true, "resize", true)
    Yunit.Assert(!cache.TakeReady() && cache.NextDelayMs() = -1, "opening the preview does not refresh a cached image")
    Yunit.Assert(cache.GetImage("runtime-1") = SyntheticWorkspacesThumbnailTests.Image)
  }

  T02_ResizeBurstProducesOneJobForTheFinalSize() {
    clock := {now: 100}
    cache := SyntheticWorkspaceThumbnailCache(() => clock.now)
    cache.Observe("runtime-1", 900, 600, true)
    Yunit.Assert(cache.Complete(cache.TakeReady(), SyntheticWorkspacesThumbnailTests.Image))
    clock.now += 30
    cache.Observe("runtime-1", 940, 620, true)
    clock.now += 50
    cache.Observe("runtime-1", 970, 670, true)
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
    cache.Observe("runtime-1", 900, 600, true)
    job := cache.TakeReady()
    cache.Observe("runtime-1", 1000, 700, true)
    cache.Observe("runtime-2", 900, 600, true)
    Yunit.Assert(cache.NextDelayMs() = -1 && !cache.TakeReady(), "a second job cannot run while the old job is in flight")
    Yunit.Assert(!cache.Complete(job, SyntheticWorkspacesThumbnailTests.Image))
    secondJob := cache.TakeReady()
    Yunit.Assert(secondJob["id"] = "runtime-2")
    cache.Forget("runtime-2")
    cache.Observe("runtime-2", 900, 600, true)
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
    cache.Observe("runtime-1", 900, 600, true)
    firstJob := cache.TakeReady()
    cache.Observe("runtime-1", 900, 600, false)
    Yunit.Assert(!cache.Complete(firstJob, SyntheticWorkspacesThumbnailTests.Image) && cache.NextDelayMs() = -1)
    cache.Observe("runtime-1", 900, 600, true)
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
    cache.Observe("runtime-1", 900, 600, true, "slow")
    Yunit.Assert(cache.Complete(cache.TakeReady(), SyntheticWorkspacesThumbnailTests.Image))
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
    cache.Observe("runtime-1", 900, 600, true)
    cache.Observe("runtime-2", 900, 600, true)
    Yunit.Assert(!cache.Observe("runtime-3", 900, 600, true))
    Yunit.Assert(cache.Complete(cache.TakeReady(), SyntheticWorkspacesThumbnailTests.Image))
    Yunit.Assert(cache.Complete(cache.TakeReady(), "data:image/png;base64,BBBB"))
    Yunit.Assert(cache.GetImage("runtime-1") = "" && cache.GetImage("runtime-2") = "data:image/png;base64,BBBB")
    Yunit.Assert(cache.NextDelayMs() = -1, "an evicted image must not make an automatic recapture loop")
    cache.Forget("runtime-1")
    Yunit.Assert(cache.Observe("runtime-3", 900, 600, true))
    Yunit.Assert(!cache.Complete(cache.TakeReady(), "data:image/png;base64,AAAAFFFF") && cache.GetImage("runtime-3") = "")
  }

  T07_ClearDropsImagesAndInvalidatesDetachedJobs() {
    cache := SyntheticWorkspaceThumbnailCache(() => 100)
    cache.Observe("runtime-1", 900, 600, true)
    oldJob := cache.TakeReady()
    mutatedJob := oldJob.Clone()
    mutatedJob["id"] := "runtime-fake"
    Yunit.Assert(!cache.Complete(mutatedJob, SyntheticWorkspacesThumbnailTests.Image))
    cache.Clear()
    cache.Observe("runtime-1", 900, 600, true)
    newJob := cache.TakeReady()
    Yunit.Assert(!cache.Complete(oldJob, SyntheticWorkspacesThumbnailTests.Image))
    Yunit.Assert(cache.Complete(newJob, SyntheticWorkspacesThumbnailTests.Image))
    cache.Observe("runtime-1", 900, 600, true, "off")
    Yunit.Assert(cache.NextDelayMs() = -1 && cache.GetImage("runtime-1") = "")
  }
}
