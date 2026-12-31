import { expect, test } from "bun:test";
import { actionLabel, actionText, HaribolState } from "./haribol-host.ts";
import type { ToHost } from "./host.ts";
import { createSurfaceSession, withoutSound } from "./surface-session.ts";

const surfaceText = await Bun.file(new URL("./files/FaderPortV2.txt", import.meta.url)).text();
const zoneText = await Bun.file(new URL("./files/Home.zon", import.meta.url)).text();

/** A page of the Rust version, with its sound, and the messages that it sends. */
function openPage(zone = zoneText, hasSound = true) {
  const messages: ToHost[] = [], state = new HaribolState();
  if (hasSound) state.receive({ type: "state", soundId: 0, sound: { level: 0.5, isMuted: false }, active: [] });
  const session = createSurfaceSession(surfaceText, [{ name: "Home", text: zone }], message => messages.push(message), state, hasSound);
  session.runtime.refresh();
  const cell = (widget: string) => { session.runtime.refresh(); return session.screen()!.rows.flat().find(item => item.widget === widget)!.state!; };
  return { session, messages, state, cell };
}

function tap(session: ReturnType<typeof createSurfaceSession>, widget: string) {
  session.runtime.pressWidget(widget, true);
  session.runtime.pressWidget(widget, false);
}

test("a quoted Zone word gives the action text", () => {
  expect(actionText("RachanaCommand(play)")).toBe("RachanaCommand(play)");
  expect(actionText('"RemapKeyTo({Volume_Mute})"')).toBe("RemapKeyTo({Volume_Mute})");
  expect(actionText('"Run(cmdLine=\\"notepad.exe\\")"')).toBe('Run(cmdLine="notepad.exe")');
  expect(actionLabel("RachanaCommand(play)")).toBe("play");
  expect(actionLabel('"RemapKeyTo({Volume_Up})"')).toBe("Volume_Up");
  expect(actionLabel("ToggleControlSurface")).toBe("ToggleControlSurface");
});

test("the built-in files have a picture and no problems", () => {
  const { session } = openPage();
  expect(session.problems).toEqual([]);
  const screen = session.screen()!;
  expect(screen.zones).toEqual(["Home"]);
  const play = screen.rows.flat().find(cell => cell.widget === "Play")!;
  expect(play.state?.hasAction).toBe(true);
  expect(play.state?.label).toBe("Play");
  session.runtime.dispose();
});

test("a press runs the Haribol action of the Zone line, and Shift selects the other line", () => {
  const { session, messages } = openPage();
  tap(session, "Play");
  session.runtime.turnWidget("RotaryBig", 1);
  session.runtime.pressWidget("Shift", true);
  expect(session.screen()!.modifiers).toEqual(["Shift"]);
  tap(session, "Prev");
  session.runtime.pressWidget("Shift", false);
  tap(session, "Prev");
  expect(messages.map(message => message.type === "action" ? message.text : "")).toEqual(["RachanaCommand(play)", "RemapKeyTo({Volume_Up})", "RachanaCommand(undo)", "RachanaCommand(track-previous)"]);
  session.runtime.dispose();
});

test("an action that Haribol does not have for a surface is reported, and a wrong line has its line number", () => {
  const { session } = openPage("@Zone { Version=2 Role=Home }\nFader TrackVolume\nPlay\n");
  expect(session.problems.some(problem => problem.includes("TrackVolume"))).toBe(true);
  expect(session.problems.some(problem => problem.startsWith("Zone Home, line 3:"))).toBe(true);
  session.runtime.dispose();
});

test("a Surface without OSKLayout has no picture and says how to add one", () => {
  const session = createSurfaceSession('@Surface { Version=2 Protocol=MIDI Channels=1 Name="Empty" }\n', [{ name: "Home", text: zoneText }], () => {}, new HaribolState(), true);
  expect(session.screen()).toBeNull();
  expect(session.problems[0]).toContain("OSKLayout");
  session.runtime.dispose();
});

test("the fader and the mute button change the sound of Windows at once", () => {
  const { session, messages, state, cell } = openPage();
  expect([cell("Fader").value, cell("RotaryBig").value, cell("Master").isOn]).toEqual([0.5, 0.5, false]);
  session.runtime.setWidgetValue("Fader", 0.7);
  tap(session, "Master");
  expect(messages).toEqual([{ type: "sound", id: 1, level: 0.7 }, { type: "sound", id: 2, isMuted: true }]);
  expect([cell("Fader").value, cell("Master").isOn]).toEqual([0.7, true]);
  // An answer from before the last wish does not move the fader back. The one after it counts.
  state.receive({ type: "state", soundId: 1, sound: { level: 0.2, isMuted: false }, active: [] });
  expect([cell("Fader").value, cell("Master").isOn]).toEqual([0.7, true]);
  state.receive({ type: "state", soundId: 2, sound: { level: 0.699, isMuted: true }, active: [] });
  expect(cell("Fader").value).toBe(0.699);
  session.runtime.dispose();
});

test("a computer without a device that plays sound shows no level and sends nothing", () => {
  const { session, messages, state, cell } = openPage();
  state.receive({ type: "state", soundId: 0, sound: null, active: [] });
  session.runtime.setWidgetValue("Fader", 0.7);
  tap(session, "Master");
  expect([messages, cell("Fader").value]).toEqual([[], null]);
  session.runtime.dispose();
});

test("a button is lit while Haribol says that its action is on", () => {
  const { session, state, cell } = openPage('@Zone { Version=2 Role=Home }\nPlay Haribol SwitchWorkspace(2)\nStop Haribol "ToggleAutomation(\\"night\\")"\n');
  expect(session.actions).toEqual(["SwitchWorkspace(2)", 'ToggleAutomation("night")']);
  expect([cell("Play").isOn, cell("Stop").isOn]).toEqual([false, false]);
  state.receive({ type: "state", soundId: 0, sound: null, active: ['ToggleAutomation("night")'] });
  expect([cell("Play").isOn, cell("Stop").isOn]).toEqual([false, true]);
  session.runtime.dispose();
});

test("the AutoHotkey version has no sound, so its built-in Zone sends the volume keys and has no problems", () => {
  const { session, messages } = openPage(withoutSound(zoneText), false);
  expect(session.problems).toEqual([]);
  tap(session, "Master");
  session.runtime.turnWidget("RotaryBig", -1);
  expect(messages).toEqual([{ type: "action", text: "RemapKeyTo({Volume_Mute})" }, { type: "action", text: "RemapKeyTo({Volume_Down})" }]);
  session.runtime.dispose();
});
