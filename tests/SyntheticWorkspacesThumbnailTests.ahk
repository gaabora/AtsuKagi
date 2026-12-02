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

  T09_CoordinatorRefreshesOnlyOnceAfterHiddenResizeSettles() {
    fixture := WorkspaceThumbnailCoordinatorFixture()
    record := fixture.AddRecord()
    fixture.Show(record)
    fixture.Advance(1)
    fixture.Complete(1)
    fixture.Coordinator.SetPreviewVisible(Map())
    fixture.AddRecord(100, 1000, 930, 600)
    fixture.Advance(1)
    fixture.Advance(80)
    fixture.AddRecord(100, 1000, 970, 660)
    fixture.Advance(1)
    fixture.Advance(199)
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
    fixture.Show(newRecord)
    fixture.Worker.DelayRetirement := true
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
    fixture.Advance(200)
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
    fixture.Advance(200)
    fixture.Complete(2, "")
    Yunit.Assert(fixture.Updates.Length = 2 && fixture.Updates[2].uri = "" && fixture.Updates[2].generation > fixture.Updates[1].generation)
    fixture.Advance(300000)
    Yunit.Assert(fixture.Worker.Jobs.Length = 2 && !fixture.Coordinator.GetImage(record.RuntimeRecordId) && !fixture.Timer)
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
    this.Mode := "resize"
    this.Protected := false
    this.LivePid := 0
    this.Updates := []
    this.Worker := WorkspaceThumbnailTestWorker()
    this.Coordinator := SyntheticWorkspaceThumbnailCoordinator(this, this.Worker, (*) => this.Mode, this._onImage.Bind(this), () => this.Now, this._schedule.Bind(this), this._cancel.Bind(this))
    this.Coordinator.Start()
  }

  IsSwitchingEnabled() => true
  CanStartThumbnailWork() => this.Ready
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
