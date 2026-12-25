import { expect, test } from "bun:test";
import { actionLabel, actionText } from "./haribol-host.ts";
import { createSurfaceSession } from "./surface-session.ts";

const surfaceText = await Bun.file(new URL("./files/FaderPortV2.txt", import.meta.url)).text();
const zoneText = await Bun.file(new URL("./files/Home.zon", import.meta.url)).text();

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
  const session = createSurfaceSession(surfaceText, [{ name: "Home", text: zoneText }], () => {});
  expect(session.problems).toEqual([]);
  const screen = session.screen()!;
  expect(screen.zones).toEqual(["Home"]);
  const play = screen.rows.flat().find(cell => cell.widget === "Play")!;
  expect(play.state?.hasAction).toBe(true);
  expect(play.state?.label).toBe("Play");
  session.runtime.dispose();
});

test("a press runs the Haribol action of the Zone line, and Shift selects the other line", () => {
  const actions: string[] = [];
  const session = createSurfaceSession(surfaceText, [{ name: "Home", text: zoneText }], text => actions.push(text));
  tap(session, "Play");
  tap(session, "Master");
  session.runtime.turnWidget("RotaryBig", 1);
  session.runtime.pressWidget("Shift", true);
  expect(session.screen()!.modifiers).toEqual(["Shift"]);
  tap(session, "Prev");
  session.runtime.pressWidget("Shift", false);
  tap(session, "Prev");
  expect(actions).toEqual(["RachanaCommand(play)", "RemapKeyTo({Volume_Mute})", "RemapKeyTo({Volume_Up})", "RachanaCommand(undo)", "RachanaCommand(track-previous)"]);
  session.runtime.dispose();
});

test("an action that Haribol does not have for a surface is reported, and a wrong line has its line number", () => {
  const session = createSurfaceSession(surfaceText, [{ name: "Home", text: "@Zone { Version=2 Role=Home }\nFader TrackVolume\nPlay\n" }], () => {});
  expect(session.problems.some(problem => problem.includes("TrackVolume"))).toBe(true);
  expect(session.problems.some(problem => problem.startsWith("Zone Home, line 3:"))).toBe(true);
  session.runtime.dispose();
});

test("a Surface without OSKLayout has no picture and says how to add one", () => {
  const session = createSurfaceSession('@Surface { Version=2 Protocol=MIDI Channels=1 Name="Empty" }\n', [{ name: "Home", text: zoneText }], () => {});
  expect(session.screen()).toBeNull();
  expect(session.problems[0]).toContain("OSKLayout");
  session.runtime.dispose();
});
