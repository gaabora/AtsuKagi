// The menu window of a hotkey mode, for both versions of Haribol (ui/dist/hotkey-mode.html), and the key hints of the Rust core.
// With ?page=history it is the strip of the key history, also only for the Rust core.
// In a browser it shows an invented level, and with ?example=hints invented key hints (&view=list, &theme=light). ?page=history shows invented keys (&letters=1, &empty=1, &size=200).
import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "@karatala/ui-theme/tokens.css";
import "./styles.css";
import ModeMenuPage from "./hotkeys/modes/ModeMenuPage.svelte";
import type { HostMenuState } from "./hotkeys/modes/menuModel";
import type { HostHintState } from "./hotkeys/modes/keyHints";
import KeyHistoryPage from "./hotkeys/history/KeyHistoryPage.svelte";
import type { HostHistoryState } from "./hotkeys/history/history";
import { hasWebViewHost } from "./host/HostBridge";

const options = new URLSearchParams(location.search);
const theme = options.get("theme") === "light" ? 0 : 1;
const EXAMPLE: HostMenuState = {
  type: "mode", trail: ["Windows"], view: "keyboard", layer: "", held: ["LAlt"], room: { width: 1200, height: 700 }, theme,
  keys: [{ key: "E", mods: "", action: "ToggleWindowMaximized", next: "" }, { key: "M", mods: "", action: "MinimizeWindow", next: "" }, { key: "C", mods: "", action: "CloseWindow", next: "" }, { key: "1", mods: "", action: "SwitchWorkspace(1)", next: "" }, { key: "2", mods: "", action: "SwitchWorkspace(2)", next: "" }, { key: "W", mods: "", action: "EnterHotkeyMode(Windows.SendTo)", next: "Send to" }, { key: "M", mods: "+", action: "MinimizeOtherWindows", next: "" }],
  actions: { ToggleWindowMaximized: { label: "Toggle maximize", group: "WindowManager" }, MinimizeWindow: { label: "Minimize window", group: "WindowManager" }, CloseWindow: { label: "Close window", group: "GeneralHandlers" }, SwitchWorkspace: { label: "Switch workspace", group: "Workspaces" }, MinimizeOtherWindows: { label: "Minimize others", group: "WindowManager" } },
};

const HINTS: HostHintState = {
  type: "hints", view: options.get("view") === "list" ? "list" : "keyboard", held: ["LWin"], room: { width: 1200, height: 700 }, theme, picture: 1,
  keys: [{ key: "Esc", action: "Run(notes.exe)" }, { key: "F11", action: "ToggleWindowFullScreen" }, { key: "Enter", action: "ToggleWindowMaximized" }, { key: "1", action: "SwitchWorkspace(1)" }, { key: "2", action: "SwitchWorkspace(2)" }, { key: "W", label: "Workspace up", group: "Workspaces" }, { key: "J", gives: "Home" }, { key: "K", gives: "End" }, { key: "T", action: "ToggleWindowOnTop" }, { key: "LButton", action: "EnterWindowMovingMode" }, { key: "RButton", action: "EnterWindowResizingMode" }, { key: "WheelUp", gives: "Volume_Up" }],
  more: { LShift: 6, RShift: 6, LCtrl: 4, RCtrl: 4, RAlt: 2 },
  actions: { Run: { label: "Run command", group: "GeneralHandlers" }, ToggleWindowFullScreen: { label: "Toggle full screen", group: "WindowManager" }, ToggleWindowMaximized: { label: "Toggle maximize", group: "WindowManager" }, ToggleWindowOnTop: { label: "Keep on top", group: "WindowManager" }, SwitchWorkspace: { label: "Switch workspace", group: "Workspaces" }, EnterWindowMovingMode: { label: "Move window", group: "WinDrag" }, EnterWindowResizingMode: { label: "Resize window", group: "WinDrag" } },
};

const HISTORY: HostHistoryState = {
  type: "history", on: true, place: "bc", size: Number(options.get("size")) || 100, letters: options.get("letters") === "1", room: { width: 1920, height: 1040 }, theme, picture: 1,
  entries: options.get("empty") === "1" ? [] : [
    { id: 1, modifiers: ["Ctrl"], keys: ["C"], label: "", count: 1 }, { id: 2, modifiers: [], keys: ["LButton"], label: "", count: 2 },
    ...(options.get("letters") === "1" ? [{ id: 3, modifiers: [], keys: ["H", "E", "L", "L", "O", "Space", "1"], label: "", count: 1 }] : []),
    { id: 4, modifiers: ["Win"], keys: ["Enter"], label: "Toggle maximize", count: 1 }, { id: 5, modifiers: ["Ctrl"], keys: ["WheelUp"], label: "", count: 7 }, { id: 6, modifiers: ["Win", "Shift"], keys: ["vkBE"], label: "Switch workspace", count: 1 },
  ],
};

const target = document.getElementById("root");
if (!target) throw new Error("The menu could not start.");
if (options.get("page") === "history") mount(KeyHistoryPage, { target, props: { example: hasWebViewHost() ? null : HISTORY } });
else mount(ModeMenuPage, { target, props: { example: hasWebViewHost() ? null : options.get("example") === "hints" ? HINTS : EXAMPLE } });
