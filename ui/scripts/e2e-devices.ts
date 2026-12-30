// End-to-end check of the Device Input page in Microsoft Edge, with the invented devices of src/devices/ExampleDeviceHost.ts: no real device is read.
// With HARIBOL_UI_E2E_SHOTS=<folder> it also writes a picture of each screen. Run: bun run test:e2e
import { join } from "node:path";
import { check, consoleErrors, inEdge, press, sleep, waitFor, type Page } from "./edge-page.ts";

const PORT = Number(process.env.HARIBOL_UI_E2E_DEVICES_PORT || 3232);
const DEBUG_PORT = Number(process.env.HARIBOL_UI_E2E_DEVICES_DEBUG_PORT || 9342);
const SHOTS = process.env.HARIBOL_UI_E2E_SHOTS;

const node = (selector: string) => `document.querySelector(${JSON.stringify(selector)})`;
const segment = (label: string, text: string) => `[...document.querySelectorAll('[aria-label="${label}"] button')].find(button => button.textContent.trim() === "${text}")`;
const button = (text: string) => `[...document.querySelectorAll("button")].find(entry => entry.textContent.trim() === "${text}")`;

async function shot(page: Page, name: string): Promise<void> {
  if (!SHOTS) return;
  await sleep(250);
  const { data } = await page.send("Page.captureScreenshot", { format: "png" });
  await Bun.write(join(SHOTS, `${name}.png`), Buffer.from(data, "base64"));
}

async function open(page: Page, scenario: string): Promise<void> {
  await page.send("Page.navigate", { url: `http://127.0.0.1:${PORT}/device-input.html?scenario=${scenario}` });
  await waitFor(() => page.eval<boolean>(`!!${node(".device-list")} && location.search.endsWith("${scenario}")`), `device page ${scenario}`);
}

const has = (page: Page, expression: string) => page.eval<boolean>(`!!(${expression})`);
const isDisabled = (page: Page, selector: string) => page.eval<boolean>(`${node(selector)}.disabled`);

async function checkAssignments(page: Page): Promise<void> {
  check(await page.eval<number>(`document.querySelectorAll(".device-row").length`) === 4, "Devices: one row for each physical device");
  check(await isDisabled(page, "[data-add]") && await isDisabled(page, "[data-stop]") && await isDisabled(page, "[data-stop-all]"), "Devices: nothing can be assigned or stopped before Start");
  check(await has(page, node("[data-similar]")), "Devices: an action of the AutoHotkey version gets a hint");
  await shot(page, "1-home");
  check(await isDisabled(page, "[data-start]"), "K20: Start alone never changes the mode of the device");
  await page.click(node("[data-k20-raw]"), "Raw mode");
  await waitFor(() => has(page, node(".ui-confirm-popover")), "question about the raw mode");
  check(!(await has(page, node(".k20-return"))), "K20: the mode does not change before the user confirms");
  await shot(page, "9-raw");
  await page.click(`[...document.querySelectorAll(".ui-confirm-popover button")].find(entry => entry.textContent.trim() === "Switch")`, "confirm the raw mode");
  await waitFor(() => page.eval<boolean>(`!${node("[data-add]")}.disabled`), "running device");
  check(await page.eval<string>(`${node(".chip")}.textContent`) === "actions on", "Devices: Start turns the actions on");
  await page.click(node("[data-add]"), "Add");
  await waitFor(() => has(page, node("[data-assignment-editor]")), "assignment editor");
  check(await isDisabled(page, "[data-save]") && /Press a button/.test(await page.eval(`${node(".learned")}.textContent`)), "Assignment: it waits for a button and cannot be saved");
  await waitFor(() => page.eval<boolean>(`/Button 2/.test(${node(".learned")}.textContent)`), "learned button");
  await page.click(segment("How you press the button", "hold"), "Assignment: hold");
  await waitFor(() => page.eval<boolean>(`/Button 2, held/.test(${node(".learned")}.textContent) && /half a second/.test(${node("[data-assignment-editor]")}.textContent)`), "held button");
  await shot(page, "12-gesture");
  await page.click(node('[data-assignment-editor] .ui-dropdown'), "Assignment: action list");
  await page.click(`[...document.querySelectorAll('[role="listbox"] [role="option"]')].find(option => /Send a key/.test(option.textContent)) ?? document.querySelector('[role="listbox"] [role="option"]')`, "Assignment: Send a key");
  await sleep(200);
  check(/Haribol cannot block them/.test(await page.eval(`${node("[data-assignment-editor]")}.textContent`)), "Assignment: Send a key says that Windows still gets the own keys");
  check(await isDisabled(page, "[data-save]"), "Assignment: a key to send is needed");
  await shot(page, "2-assignment");
  await page.click(`${node('[data-device="pad"]')}`, "another device with a draft");
  await waitFor(() => has(page, node(".leave-prompt")), "question about the draft");
  await page.click(`[...document.querySelectorAll(".leave-prompt button")].find(entry => entry.textContent.trim() === "Discard")`, "Discard");
  await waitFor(() => page.eval<boolean>(`${node(".device-head h1")}.textContent === "Example Macro Pad"`), "other device");
  await page.click(node('[data-device="k20"]'), "back to the K20");
  await waitFor(() => has(page, node("[data-similar]:not(:disabled)")), "K20 again");
  await page.click(node("[data-similar]"), "use the similar action");
  await waitFor(() => has(page, node("[data-assignment-editor]")), "editor under the row");
  check(await has(page, node('[data-assignment="K20.Button13.press"] [data-assignment-editor]')), "Assignment: Change opens under its row");
  await page.click(node("[data-save]"), "Save the similar action");
  await sleep(400);
  const problem = await page.eval<string>(`${node("[data-assignment-editor] .problem")}?.textContent ?? ""`);
  check(!!problem || !(await has(page, node("[data-assignment-editor]"))), "Assignment: Save closes the editor or says why not");
  if (problem) { await page.click(node("[data-cancel]"), "Cancel"); await sleep(200); if (await has(page, node(".leave-prompt"))) await page.click(button("Discard"), "Discard"); }
  await waitFor(async () => !(await has(page, node("[data-assignment-editor]"))), "closed editor");
  await page.click(node("[data-start]"), "Start again");
  const before = await page.eval<number>(`document.querySelectorAll("[data-assignment]").length`);
  await page.click(node('[data-assignment="K20.Dial.Positive.step"] [data-remove]'), "Remove");
  await page.click(`document.querySelector(".ui-confirm-popover") && [...document.querySelectorAll(".ui-confirm-popover button")].find(entry => entry.textContent.trim() === "Remove")`, "confirm Remove");
  await waitFor(() => page.eval<boolean>(`document.querySelectorAll("[data-assignment]").length === ${before - 1}`), "removed assignment");
}

async function checkProfile(page: Page): Promise<void> {
  await page.click(node('[data-device="pad"]'), "macro pad");
  await waitFor(() => page.eval<boolean>(`${node(".device-head h1")}.textContent === "Example Macro Pad"`), "macro pad");
  await page.click(segment("Part of the device", "profile"), "profile tab");
  await waitFor(() => has(page, node("[data-read]")), "profile");
  await page.click(segment("Input", "Custom HID"), "custom input");
  check(await isDisabled(page, "[data-add-field]"), "Profile: no field before the input is read");
  await page.click(node("[data-read]"), "Read");
  await waitFor(() => has(page, node('[data-sample="3"]')), "samples");
  for (const place of [0, 1, 2, 3]) await page.click(node(`[data-sample="${place}"]`), `sample ${place + 1}`);
  await waitFor(() => has(page, node("[data-candidate]")), "found bit");
  await page.click(node("[data-candidate]"), "use the found bit");
  await waitFor(() => has(page, node('[data-rule="LearnedR3B18"]')), "learned button");
  await page.click(node("[data-add-axis]"), "axis rule");
  await page.click(node("[data-apply-rule]"), "Apply without a name");
  await waitFor(() => page.eval<boolean>(`/Give the control a name/.test(${node("[data-rule-editor]")}?.textContent ?? "")`), "problem of the rule");
  await page.click(node("[data-rule-name]"), "rule name");
  await page.send("Input.insertText", { text: "Dial" });
  await shot(page, "3-profile");
  await page.click(node("[data-apply-rule]"), "Apply");
  await waitFor(() => has(page, node('[data-rule="Control1"]')), "axis rule in the list");
  await page.click(node("[data-save-profile]"), "Save the profile");
  await waitFor(() => page.eval<boolean>(`${node("[data-save-profile]")}.disabled && /Saved/.test(${node('section[aria-label="Profile"]')}.textContent)`), "saved profile");
  await page.click(segment("Part of the device", "key protection"), "key protection");
  await page.click(node("[data-check]"), "Check the keyboard");
  await waitFor(() => page.eval<boolean>(`/Ctrl/.test(${node(".result")}?.textContent ?? "")`), "keyboard check");
  await shot(page, "4-protection");
}

/** The option that keeps Win+D and Browser Home of a mouse for Haribol. */
async function checkOwnKeys(page: Page): Promise<void> {
  const toggle = `${node("[data-own-keys]")}.querySelector("input, button, [role=switch]")`;
  await page.click(node('[data-device="mouse"]'), "mouse");
  await waitFor(() => page.eval<boolean>(`${node(".device-head h1")}.textContent === "Example Mouse"`), "mouse");
  await page.click(segment("Part of the device", "buttons"), "buttons tab");
  await waitFor(() => has(page, node("[data-own-keys]")), "option of the own keys");
  check(await page.eval<boolean>(`${toggle}.disabled`), "Own keys: the option needs a running device");
  await page.click(node("[data-start]"), "Start the mouse");
  await waitFor(() => page.eval<boolean>(`!${toggle}.disabled`), "running mouse");
  check(/Single keys.*are not blocked/s.test(await page.eval(`${node("[data-own-keys]")}.textContent`)), "Own keys: the text says that single keys are not blocked");
  await page.click(toggle, "Own keys");
  await waitFor(() => has(page, node(".ui-confirm-popover")), "question about the own keys");
  await shot(page, "10-own-keys-question");
  await page.click(`[...document.querySelectorAll(".ui-confirm-popover button")].find(entry => entry.textContent.trim() === "Turn on")`, "Turn on");
  await waitFor(() => page.eval<boolean>(`/they do only what you assign/.test(${node("[data-own-keys]")}.textContent)`), "own keys are on");
  await page.click(node("[data-add]"), "Add for the mouse");
  await waitFor(() => page.eval<boolean>(`/Win\\+D/.test(${node(".learned")}?.textContent ?? "")`), "learned combination");
  await page.click(node("[data-assignment-editor] .ui-dropdown"), "mouse: action list");
  await page.click(`[...document.querySelectorAll('[role="listbox"] [role="option"]')].find(option => /Send a key/.test(option.textContent))`, "mouse: Send a key");
  await sleep(200);
  check(!/cannot block them/.test(await page.eval(`${node("[data-assignment-editor]")}.textContent`)), "Own keys: no warning about a key that Windows does not get");
  await shot(page, "11-own-keys");
  await page.click(node("[data-cancel]"), "Cancel");
  await sleep(200);
  if (await has(page, node(".leave-prompt"))) await page.click(button("Discard"), "Discard");
  await waitFor(async () => !(await has(page, node("[data-assignment-editor]"))), "closed editor of the mouse");
}

async function checkDiagnostics(page: Page): Promise<void> {
  await page.click(segment("Page", "diagnostics"), "diagnostics");
  await waitFor(() => page.eval<boolean>(`document.querySelectorAll("[data-row]").length === 6`), "rows of the diagnostics");
  await page.click(segment("Find a device", "by a button"), "find by a button");
  await page.click(node('[data-row="5"]'), "row 5");
  await page.click(node("[data-watch]"), "Watch");
  await waitFor(() => page.eval<boolean>(`/vk=41/.test(${node(".events")}.textContent)`), "event");
  await shot(page, "5-diagnostics");
  await page.click(segment("Page", "devices"), "devices");
  await waitFor(() => has(page, node(".device-list")), "devices again");
}

async function checkSizes(page: Page): Promise<void> {
  for (const [width, height] of [[1100, 800], [480, 640]] as const) {
    await page.send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: false });
    await sleep(150);
    const wide = await page.eval<number>(`Math.max(...[...document.querySelectorAll(".content")].map(entry => entry.scrollWidth - entry.clientWidth))`);
    check(wide <= 1, `The page fits a window of ${width} px (${wide} px too wide)`);
    if (width < 1000) await shot(page, "6-narrow");
  }
  await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 800, deviceScaleFactor: 1, mobile: false });
}

await inEdge(PORT, DEBUG_PORT, async page => {
  await open(page, "default");
  await checkAssignments(page);
  await checkProfile(page);
  await checkOwnKeys(page);
  await checkDiagnostics(page);
  await checkSizes(page);
  await press(page, "Escape");
  await open(page, "k20");
  await shot(page, "7-k20");
  await page.click(node("[data-k20-back]"), "Give its keys back");
  await waitFor(() => has(page, `${node("[data-k20-confirm]")} && !${node("[data-k20-confirm]")}.disabled`), "K20 can be confirmed");
  await page.click(node("[data-k20-confirm]"), "The keys work");
  await waitFor(async () => !(await has(page, node(".k20-return"))), "K20 has its keys");
  await open(page, "empty");
  check(/No devices/.test(await page.eval(`${node(".device-list")}.textContent`)), "Empty: the list says that there is no device");
  await shot(page, "8-empty");
  check(consoleErrors.length === 0, `no console errors: ${consoleErrors.slice(0, 5).join(" | ")}`);
}).catch(error => { console.error(error); process.exit(1); });
