; Easing curves, and Play for an animation that must end before the next step. A window that animates on a timer uses the curves with Now.
; Play follows the Windows setting "Show animations in Windows": when it is off, only the last frame shows.
class Animation {
  ; SPI_GETCLIENTAREAANIMATION.
  static Enabled() {
    DllCall("SystemParametersInfoW", "UInt", 0x1042, "UInt", 0, "Int*", &isOn := 1, "UInt", 0)
    return !!isOn
  }

  static Linear(progress) => progress
  static EaseOut(progress) => 1 - (1 - progress) ** 3
  static EaseIn(progress) => progress ** 3
  static EaseInOut(progress) => progress < 0.5 ? 4 * progress ** 3 : 1 - ((-2 * progress + 2) ** 3) / 2
  ; A damped spring: past the end by about 8 %, then back. 1 at progress 1 (the rest is below 0.001).
  static Spring(progress) => progress >= 1 ? 1 : 1 - Exp(-7 * progress) * Cos(9 * progress)
  ; Three jumps, each one lower: 0 at the start and at the end, 1 at the top of the first jump.
  static Bounce(progress) {
    if (progress <= 0 || progress >= 1)
      return 0
    jump := Min(2, Floor(progress * 3)), phase := progress * 3 - jump
    return Sin(phase * 3.14159265) * 0.55 ** jump
  }

  ; Calls onFrame(value) for each frame until durationMs passed, the last time with the value of the curve at 1. ease is the name of a curve above. Each frame waits for the screen (DwmFlush), so the steps are even.
  static Play(durationMs, onFrame, ease:="EaseOut") {
    if (durationMs <= 0 || !Animation.Enabled()) {
      onFrame(Animation.%ease%(1))
      return
    }
    started := Animation.Now()
    loop {
      progress := Min(1, (Animation.Now() - started) / durationMs)
      onFrame(Animation.%ease%(progress))
      if (progress >= 1)
        return
      if (DllCall("dwmapi\DwmFlush") != 0)
        Sleep(10)
    }
  }

  ; Milliseconds with fractions.
  static Now() {
    static frequency := (DllCall("QueryPerformanceFrequency", "Int64*", &value := 0), value)
    DllCall("QueryPerformanceCounter", "Int64*", &counter := 0)
    return counter * 1000 / frequency
  }
}
