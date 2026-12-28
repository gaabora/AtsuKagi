// The menu window of a hotkey mode, for both versions of Haribol (ui/dist/hotkey-mode.html). In a browser it shows an invented level.
import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "@karatala/ui-theme/tokens.css";
import "./styles.css";
import ModeMenuPage from "./hotkeys/modes/ModeMenuPage.svelte";
import type { HostMenuState } from "./hotkeys/modes/menuModel";
import { hasWebViewHost } from "./host/HostBridge";

const EXAMPLE: HostMenuState = {
  type: "mode", trail: ["Windows"], view: "keyboard", layer: "", held: ["LAlt"], room: { width: 1200, height: 700 }, theme: new URLSearchParams(location.search).get("theme") === "light" ? 0 : 1,
  keys: [{ key: "E", mods: "", action: "ToggleWindowMaximized", next: "" }, { key: "M", mods: "", action: "MinimizeWindow", next: "" }, { key: "C", mods: "", action: "CloseWindow", next: "" }, { key: "1", mods: "", action: "SwitchWorkspace(1)", next: "" }, { key: "2", mods: "", action: "SwitchWorkspace(2)", next: "" }, { key: "W", mods: "", action: "EnterHotkeyMode(Windows.SendTo)", next: "Send to" }, { key: "M", mods: "+", action: "MinimizeOtherWindows", next: "" }],
  actions: { ToggleWindowMaximized: { label: "Toggle maximize", group: "WindowManager" }, MinimizeWindow: { label: "Minimize window", group: "WindowManager" }, CloseWindow: { label: "Close window", group: "GeneralHandlers" }, SwitchWorkspace: { label: "Switch workspace", group: "Workspaces" }, MinimizeOtherWindows: { label: "Minimize others", group: "WindowManager" } },
};

const target = document.getElementById("root");
if (!target) throw new Error("The menu could not start.");
mount(ModeMenuPage, { target, props: { example: hasWebViewHost() ? null : EXAMPLE } });
