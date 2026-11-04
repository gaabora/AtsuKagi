#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\plugins\Automations\AutomationCron.ahk
#Include ..\plugins\Automations\AutomationDefinition.ahk
#Include ..\plugins\Automations\AutomationScheduler.ahk


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(AutomationsTests)
else
   Yunit.Use(YunitWindow).Test(AutomationsTests)


class AutomationsTests {
   T01_PluginDescriptorContract() {
      AssertPluginSourceContract("Automations", ["RunAutomation", "TestAutomationAction", "EnableAutomation", "DisableAutomation", "ToggleAutomation"], ["SchedulerEnabled", "PollingIntervalMs", "CatchUpMaximumHours", "BatterySampleIntervalMs", "BatteryHistoryRetentionDays"])
   }
   T02_CronOncePerMinute() {
      fixture := AutomationsTestBackend.Fixture(Map("type", "schedule", "value", "* * * * *"))
      fixture.scheduler._poll()
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 1, "Repeated polls in one minute must not repeat the action")
      fixture.backend.timestamp := "20261104100100"
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 2, "The next minute must run")
      Yunit.assert(fixture.backend.errors.Length = 0, "Polls must not fail")
   }
   T03_IntervalSkipsMissedOccurrences() {
      fixture := AutomationsTestBackend.Fixture(Map("type", "interval", "value", 1000))
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 0, "Interval must wait for its first due time")
      fixture.backend.tick := 5500
      fixture.scheduler._poll()
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 1, "Elapsed intervals must run only once")
      fixture.backend.tick := 6000
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 2, "Next due time must stay on the original interval")
      Yunit.assert(fixture.backend.errors.Length = 0, "Interval polls must not fail")
   }
   T04_ExpiredTriggerDoesNotRun() {
      fixture := AutomationsTestBackend.Fixture(Map("type", "schedule", "value", "* * * * *", "expires", "2026-11-03"))
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 0, "Expired triggers must not run")
      Yunit.assert(fixture.backend.errors.Length = 0, "Expiry check must not fail")
   }
   T05_OnEnterRearmsAfterFalse() {
      fixture := AutomationsTestBackend.Fixture(Map("type", "schedule", "value", "* * * * *"), [Map("type", "idle", "value", 1000)], "on-enter")
      fixture.backend.idle := 2000
      fixture.scheduler._poll()
      fixture.backend.timestamp := "20261104100100"
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 1, "A true condition must not repeat on-enter")
      fixture.backend.idle := 0
      fixture.backend.timestamp := "20261104100200"
      fixture.scheduler._poll()
      fixture.backend.idle := 2000
      fixture.backend.timestamp := "20261104100300"
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 2, "A false condition must rearm on-enter")
      Yunit.assert(fixture.backend.errors.Length = 0, "Condition polls must not fail")
   }
   T06_ManualRunChecksConditionsButTestSkipsThem() {
      fixture := AutomationsTestBackend.Fixture(Map("type", "schedule", "value", "* * * * *"), [Map("type", "idle", "value", 1000)])
      fixture.scheduler.RunAutomation("test")
      Yunit.assert(fixture.backend.calls = 0, "Run now must check conditions")
      result := fixture.scheduler.TestAutomationAction("test")
      Yunit.assert(result["ok"] && fixture.backend.calls = 1, "Test action must skip conditions")
   }
   T07_CronRestrictedDaysUseOr() {
      compiled := AutomationCron.Parse("0 10 1 * 3")
      Yunit.assert(AutomationCron.Matches("20261104100000", compiled), "Wednesday must match even when it is not day one")
      Yunit.assert(AutomationCron.Matches("20261201100000", compiled), "Day one must match even when it is not Wednesday")
      Yunit.assert(!AutomationCron.Matches("20261105100000", compiled), "Other dates must not match")
   }

   T08_CronWhitespaceAndInvalidFieldCount() {
      compiled := AutomationCron.Parse(" 0`t 9   * * 1-5  ")
      Yunit.assert(AutomationCron.Matches("20261104090000", compiled), "Spaces and tabs must separate fields")
      rejected := false
      try AutomationCron.Parse("0 9 * * * extra")
      catch
         rejected := true
      Yunit.assert(rejected, "An extra cron field must be rejected")
   }
   T09_SimultaneousTriggersRunOnce() {
      fixture := AutomationsTestBackend.Fixture(Map("type", "schedule", "value", "* * * * *"))
      fixture.automation["triggers"].Push(Map("type", "schedule", "value", "0 10 * * *"))
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 1, "Two matching triggers must run one action")
      state := fixture.scheduler._getRuntimeState("test")
      Yunit.assert(state["lastResult"]["matchedTriggers"].Length = 2, "Both matching triggers must be recorded")
   }
   T10_FailedActionDoesNotStopOtherRules() {
      fixture := AutomationsTestBackend.Fixture(Map("type", "schedule", "value", "* * * * *"))
      second := fixture.automation.Clone()
      second["id"] := "second"
      second["action"] := "Healthy()"
      fixture.backend.failExample := true
      fixture.scheduler.SetAutomations([fixture.automation, second])
      fixture.scheduler._poll()
      Yunit.assert(fixture.backend.calls = 2, "A failed action must not stop the next rule")
      failedState := fixture.scheduler._getRuntimeState("test")
      healthyState := fixture.scheduler._getRuntimeState("second")
      Yunit.assert(!failedState["running"] && !failedState["lastResult"]["ok"], "Failure must be recorded and the run guard released")
      Yunit.assert(healthyState["lastResult"]["ok"], "The second action must complete")
   }

}


class AKBase {
   static LOG_ERROR := 0
   static LOG_WARNING := 1
   static LOG_INFO := 3
}

class AutomationsTestBackend {
   static Fixture(trigger, conditions:=[], conditionMode:="each-trigger") {
      backend := AutomationsTestBackend()
      raw := Map("id", "test", "name", "Test", "enabled", true, "action", "Example()", "triggers", [trigger], "conditions", conditions, "options", Map("conditionMode", conditionMode, "logRuns", false))
      normalized := AutomationDefinition.Normalize(raw)
      Yunit.assert(normalized["errors"].Length = 0, "Fixture must be valid")
      scheduler := AutomationScheduler(backend, backend, backend.RunAction.Bind(backend), backend.Log.Bind(backend))
      scheduler.SetAutomations([normalized["automation"]])
      return { backend: backend, scheduler: scheduler, automation: normalized["automation"] }
   }
   __New() {
      this.timestamp := "20261104100000"
      this.tick := 0
      this.idle := 0
      this.calls := 0
      this.failExample := false
      this.errors := []
   }
   GetLocalTimestamp() => this.timestamp
   GetMonotonicMilliseconds() => this.tick
   GetPhysicalIdleMilliseconds() => this.idle
   Update(force:=false) => 0
   GetStatus() => Map()
   RunAction(action, notify) {
      this.calls += 1
      if (this.failExample && action = "Example()")
         throw Error("Example action failed")
      return Map("ok", true)
   }
   Log(level, message) {
      if (level = 0)
         this.errors.Push(message)
   }
}
