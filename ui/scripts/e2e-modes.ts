// End-to-end check of the keyboard editor of the hotkey modes in Microsoft Edge, with the example data of the preview: a key moves with the mouse
// and with the keyboard, two keys change places, Undo and Escape. Then the key hints: their settings page and their picture as a keyboard and as a list. Also the page of text to speech. With HARIBOL_UI_E2E_SHOTS=<folder> it also writes pictures. Run: bun run test:e2e
import { join } from "node:path";
import { check, consoleErrors, inEdge, press, sleep, waitFor, type Page } from "./edge-page.ts";

const PORT = Number(process.env.HARIBOL_UI_E2E_MODES_PORT || 3233);
const DEBUG_PORT = Number(process.env.HARIBOL_UI_E2E_MODES_DEBUG_PORT || 9343);
const SHOTS = process.env.HARIBOL_UI_E2E_SHOTS;

const keyOf = (name: string) => `document.querySelector('.modes-panel [data-key="${name}"]')`;
const button = (text: string) => `[...document.querySelectorAll(".modes-panel button")].find(entry => entry.textContent.trim() === "${text}")`;
/** What a key of the board does, for example "E: Toggle maximize". */
const actionOf = (page: Page, name: string) => page.eval<string>(`(${keyOf(name)}?.getAttribute("aria-label") ?? "").replace(/^[^:]*: /, "")`);
const message = (page: Page) => page.eval<string>(`document.querySelector(".modes-message")?.textContent ?? ""`);

async function shot(page: Page, name: string): Promise<void> {
  if (!SHOTS) return;
  const { data } = await page.send("Page.captureScreenshot", { format: "png" });
  await Bun.write(join(SHOTS, `${name}.png`), Buffer.from(data, "base64"));
}

/** Holds a key of the board and pulls it to another one. `before` runs while the button is still down. */
async function pull(page: Page, from: string, to: string, before?: () => Promise<void>): Promise<void> {
  const start = (await page.center(keyOf(from)))!;
  const end = (await page.eval<{ x: number; y: number }>(`(() => { const box = ${keyOf(to)}.getBoundingClientRect(); return { x: box.left + box.width / 2, y: box.top + box.height / 2 }; })()`));
  const mouse = (type: string, point: { x: number; y: number }, buttons: number) => page.send("Input.dispatchMouseEvent", { type, x: point.x, y: point.y, button: "left", buttons, clickCount: 1 });
  await mouse("mouseMoved", start, 0);
  await mouse("mousePressed", start, 1);
  await mouse("mouseMoved", { x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 }, 1);
  await mouse("mouseMoved", end, 1);
  await sleep(80);
  await before?.();
  await mouse("mouseReleased", end, 0);
  await sleep(120);
}

await inEdge(PORT, DEBUG_PORT, async page => {
  await page.send("Page.navigate", { url: `http://127.0.0.1:${PORT}/?scenario=default` });
  const isOpen = () => page.eval<boolean>(`document.querySelectorAll(".nav-item").length > 3`);
  await waitFor(isOpen, "settings page");
  await page.click(`[...document.querySelectorAll(".nav-item")].find(item => item.textContent.trim() === "Hotkey Modes")`, "Hotkey Modes in the navigation");
  await waitFor(() => page.eval<boolean>(`!!${button("Create from sample")}`), "an empty page of the modes");
  await page.click(button("Create from sample"), "Create from sample");
  await waitFor(() => page.eval<boolean>(`!!${keyOf("E")}`), "keyboard editor");
  const [first, second] = [await actionOf(page, "E"), await actionOf(page, "M")];
  check(first !== "nothing" && second !== "nothing" && first !== second && await actionOf(page, "J") === "nothing", `Modes: the sample has actions on E and M and none on J (${first}, ${second})`);

  await pull(page, "E", "J", async () => {
    check(await page.eval<boolean>(`${keyOf("J")}.classList.contains("drop-place") && /E → J/.test(document.querySelector(".pull-label")?.textContent ?? "")`), "Modes: the key below the pointer shows that it takes the action");
    await shot(page, "modes-1-pull");
  });
  check(await actionOf(page, "E") === "nothing" && await actionOf(page, "J") === first, "Modes: a pull to a free key moves the action");
  check(await page.eval<boolean>(`${keyOf("J")}.dataset.state === "on" && !document.querySelector(".pull-label")`), "Modes: the new key is chosen, and the release is no click on the old key");

  await pull(page, "J", "M");
  check(await actionOf(page, "M") === first && await actionOf(page, "J") === second, "Modes: a pull to a key with an action changes places");
  check(/J and M changed places/.test(await message(page)), `Modes: the page says what happened (${await message(page)})`);
  await shot(page, "modes-2-swap");
  await page.click(button("Undo"), "Undo");
  check(await actionOf(page, "J") === first && await actionOf(page, "M") === second, "Modes: Undo gives both keys their actions back");

  await pull(page, "J", "K", async () => { await press(page, "Escape"); });
  check(await actionOf(page, "J") === first && await actionOf(page, "K") === "nothing", "Modes: Escape ends a pull without a change");
  await pull(page, "J", "Esc");
  check(await actionOf(page, "J") === first, "Modes: Escape on the board takes no action");
  await pull(page, "Q", "K");
  check(await actionOf(page, "K") === "nothing", "Modes: a free key cannot be pulled");

  // Without the mouse: the button in the form, then a key of the board with Enter. A modifier key changes the layer on the way.
  await page.click(keyOf("J"), "choose J");
  await page.eval(`${button("Move to another key")}.focus()`);
  await enter(page);
  check(await page.eval<boolean>(`/Choose the new key for J/.test(document.querySelector(".key-form")?.textContent ?? "")`), "Modes: the page asks for the new key");
  await shot(page, "modes-3-ask");
  await press(page, "Escape");
  check(await page.eval<boolean>(`!${button("Cancel the move")}`) && await actionOf(page, "J") === first, "Modes: Escape ends the question without a change");
  await page.click(button("Move to another key") + ` ?? ${keyOf("J")}`, "ask again");
  await page.eval(`${keyOf("LShift")}.focus()`);
  await enter(page);
  await page.eval(`${keyOf("K")}.focus()`);
  await enter(page);
  check(await actionOf(page, "K") === first && /Moved from J to Shift \+ K/.test(await message(page)), `Modes: the keyboard moves an action to another layer (${await message(page)})`);
  await page.click(button("Save"), "Save");
  await sleep(200);
  check(/Modes saved/.test(await message(page)) && !(await page.eval<boolean>(`!!${button("Undo")}`)), `Modes: the changed keys are saved (${await message(page)})`);

  // The key hints of the Rust core. The preview has their settings page with the defaults.
  await page.click(`[...document.querySelectorAll(".nav-item")].find(item => item.textContent.trim() === "Key History")`, "Key History in the navigation");
  await waitFor(() => page.eval<boolean>(`!!document.querySelector('[data-field-key="Letters"]')`), "the settings of the key history");
  check(await page.eval<boolean>(`/passwords/.test(document.querySelector('[data-field-key="Letters"]').textContent) && !document.querySelector('[data-field-key="Letters"] :is([aria-checked="true"], input:checked)')`), "History: letters are off, and the setting warns of passwords");
  await shot(page, "history-0-settings");
  await page.click(`[...document.querySelectorAll(".nav-item")].find(item => item.textContent.trim() === "Key Hints")`, "Key Hints in the navigation");
  await waitFor(() => page.eval<boolean>(`!!document.querySelector('[data-field-key="ClosedIn"]')`), "the settings of the key hints");
  await page.eval(`(() => { const name = document.querySelector('[data-field-key="ClosedIn"] .program-name'); name.value = "invented"; name.dispatchEvent(new Event("input", { bubbles: true })); })()`);
  await sleep(60);
  await page.click(`document.querySelector('[data-field-key="ClosedIn"] [aria-label="Add program"]')`, "Add program");
  check(await page.eval<boolean>(`document.querySelector('[data-field-key="ClosedIn"] .window-chip')?.textContent.trim() === "invented.exe"`), "Hints: a program goes to the list");
  await shot(page, "hints-1-settings");
  await page.click(`document.querySelector('[data-field-key="ClosedIn"] .window-chip button')`, "Remove the program");
  check(await page.eval<boolean>(`!document.querySelector('[data-field-key="ClosedIn"] .window-chip')`), "Hints: a program leaves the list");
  // Text to speech, with invented voices.
  await page.click(`[...document.querySelectorAll(".nav-item")].find(item => item.textContent.trim() === "Text-to-Speech")`, "Text-to-Speech in the navigation");
  await waitFor(() => page.eval<boolean>(`!!document.querySelector('[data-field-key="VoiceRussian"]')`), "the settings of text to speech");
  check(await page.eval<boolean>(`["russian", "english", "japanese"].every(word => document.querySelector('[data-field-key="Language"]').textContent.includes(word)) && ["auto", "Irina", "Pavel"].every(word => document.querySelector('[data-field-key="VoiceRussian"]').textContent.includes(word))`), "Speech: the languages and the voices of a language are there");
  check(await page.eval<boolean>(`["Speak text", "Speak selected text", "Speak the time", "Stop speaking"].every(word => document.querySelector(".settings-content").textContent.includes(word))`), "Speech: the page has the four actions");
  await shot(page, "speech");
  const hintKey = (name: string) => page.eval<string>(`document.querySelector('[data-key="${name}"]')?.getAttribute("aria-label") ?? ""`);
  await page.send("Page.navigate", { url: `http://127.0.0.1:${PORT}/hotkey-mode.html?example=hints` });
  await waitFor(() => page.eval<boolean>(`!!document.querySelector('[data-key="LWin"]')`), "the picture of the key hints");
  check(/Held/.test(await hintKey("LWin")) && !/Held/.test(await hintKey("RWin")), "Hints: only the side that is down is held");
  check(/6 more/.test(await hintKey("RShift")) && /2 more/.test(await hintKey("RAlt")) && /nothing/.test(await hintKey("LAlt")), "Hints: a modifier key says how many hotkeys it adds");
  check(/: Home$/.test(await hintKey("J")) && /Workspace up/.test(await hintKey("W")), "Hints: a key says the key that it gives, or its action");
  check(await page.eval<boolean>(`document.querySelectorAll(".other-key").length === 3 && !document.querySelector(".mode-hint")`), "Hints: the mouse has a row, and there is no Escape");
  await shot(page, "hints-2-keyboard");
  await page.send("Page.navigate", { url: `http://127.0.0.1:${PORT}/hotkey-mode.html?example=hints&view=list` });
  await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".list-item").length === 12`), "the list of the key hints");
  await shot(page, "hints-3-list");

  // The strip of the key history.
  const strip = async (query: string) => {
    await page.send("Page.navigate", { url: `http://127.0.0.1:${PORT}/hotkey-mode.html?page=history${query}` });
    await waitFor(() => page.eval<boolean>(`!!document.querySelector(".history-strip")`), "the strip of the key history");
  };
  const entries = () => page.eval<string[]>(`[...document.querySelectorAll(".history-strip li")].map(entry => entry.getAttribute("aria-label"))`);
  await page.send("Emulation.setDeviceMetricsOverride", { width: 1920, height: 200, deviceScaleFactor: 1, mobile: false });
  await strip("");
  const words = await entries();
  check(JSON.stringify(words) === JSON.stringify(["Ctrl + C", "Mouse Left, 2 times", "Win + Enter: Toggle maximize", "Ctrl + Mouse Wheel Up, 7 times", "Win + Shift + .: Switch workspace"]), `History: the entries (${words.join(" | ")})`);
  check(await page.eval<boolean>(`!!document.querySelector(".history-strip .sign") && document.querySelectorAll(".history-strip .mouse").length === 2`), "History: a sign shows that it is on, and the mouse has pictures");
  check(await page.eval<boolean>(`new Set([...document.querySelectorAll(".history-strip li")].map(entry => Math.round(entry.getBoundingClientRect().top))).size === 1`), "History: the entries stand in one line");
  await shot(page, "history-1-strip");
  const height = await page.eval<number>(`document.querySelector(".history-strip").getBoundingClientRect().height`);
  await strip("&size=200");
  check(Math.abs(await page.eval<number>(`document.querySelector(".history-strip").getBoundingClientRect().height`) - height * 2) < 4, "History: the size of the setting counts");
  await shot(page, "history-2-large");
  await strip("&letters=1");
  check((await entries()).includes("HELLO␣1") && /letters/.test(await page.eval<string>(`document.querySelector(".sign").textContent`)), "History: letters stand together, and the sign warns of them");
  await shot(page, "history-3-letters");
  await strip("&empty=1&theme=light");
  check((await entries()).length === 0 && await page.eval<boolean>(`document.querySelector(".sign").getBoundingClientRect().width > 0`), "History: without entries the sign stays");
  await shot(page, "history-4-empty");
  check(consoleErrors.length === 0, `no console errors: ${consoleErrors.slice(0, 5).join(" | ")}`);
}).catch(error => { console.error(error); process.exit(1); });

/** Enter on the focused button, as a key of the user: the browser makes a click of it. */
async function enter(page: Page): Promise<void> {
  await page.send("Input.dispatchKeyEvent", { type: "keyDown", key: "Enter", code: "Enter", windowsVirtualKeyCode: 13, text: "\r" });
  await page.send("Input.dispatchKeyEvent", { type: "keyUp", key: "Enter", code: "Enter", windowsVirtualKeyCode: 13 });
  await sleep(120);
}
