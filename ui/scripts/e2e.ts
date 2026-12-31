// End-to-end check of the settings page in Microsoft Edge, the engine of WebView2. No extra package: it drives Edge through the DevTools protocol.
// It starts the preview server and a headless Edge with an empty temporary profile, then uses real mouse and key events (Input.dispatch*).
// Checks: every dropdown on every page opens with a mouse click and takes a value, a number field changes with the arrow keys,
// a hotkey is recorded through Manual Setup and saved, and the console has no errors. Run: bun run test:e2e
import { check, consoleErrors, inEdge, press, sleep, waitFor, type Page } from "./edge-page.ts";

const PORT = Number(process.env.HARIBOL_UI_E2E_PORT || 3231);
const DEBUG_PORT = Number(process.env.HARIBOL_UI_E2E_DEBUG_PORT || 9341);
const ZOOM = Number(process.env.HARIBOL_UI_E2E_ZOOM || 1);

/** Opens every visible dropdown of the current page with a mouse click and chooses another option. */
async function checkDropdowns(page: Page, where: string): Promise<void> {
  const count = await page.eval<number>(`document.querySelectorAll("main .ui-dropdown:not(:disabled), .settings-content .ui-dropdown:not(:disabled)").length || document.querySelectorAll(".ui-dropdown:not(:disabled)").length`);
  for (let idx = 0; idx < Math.min(count, 12); idx += 1) {
    const selector = `document.querySelectorAll(".ui-dropdown:not(:disabled)")[${idx}]`;
    const label = await page.eval<string>(`${selector}?.getAttribute("aria-label") ?? ""`);
    if (!(await page.click(selector, `${where}: dropdown ${label}`))) continue;
    const open = await page.eval<boolean>(`${selector}?.getAttribute("aria-expanded") === "true" && !!document.querySelector('[role="listbox"]')`);
    // The list must stay open after the click (a blur after pointer up closed it before).
    await sleep(150);
    const stillOpen = await page.eval<boolean>(`!!document.querySelector('[role="listbox"]')`);
    check(open && stillOpen, `${where}: dropdown "${label}" opens with a click and stays open`);
    if (!stillOpen) continue;
    const before = await page.eval<string>(`${selector}?.textContent?.trim() ?? ""`);
    const target = `[...document.querySelectorAll('[role="listbox"] [role="option"]:not([aria-disabled="true"])')].find(option => option.getAttribute("aria-selected") !== "true")`;
    const hasOther = await page.eval<boolean>(`!!${target}`);
    if (!hasOther) { await press(page, "Escape"); continue; }
    const wanted = await page.eval<string>(`${target}.textContent.replace("✓", "").trim()`);
    await page.click(target, `${where}: option of ${label}`);
    await sleep(200);
    const after = await page.eval<string>(`${selector}?.textContent?.trim() ?? ""`);
    const closed = await page.eval<boolean>(`!document.querySelector('[role="listbox"]')`);
    check(closed && after === wanted && after !== before, `${where}: dropdown "${label}" takes "${wanted}" (shows "${after}")`);
  }
}

/** In the open recorder: Manual Setup, exactly these modifiers, then the key on the mini keyboard, then Save. */
async function recordManual(page: Page, modifiers: string[], key: string, where: string): Promise<void> {
  await waitFor(() => page.eval<boolean>(`!!document.querySelector(".recorder")`), "hotkey recorder").catch(() => undefined);
  check(await page.eval<boolean>(`!!document.querySelector(".recorder")`), `${where}: hotkey recorder opens`);
  await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.getAttribute("aria-label") === "Manual Setup")`, `${where}: Manual Setup tab`);
  // The action may already have a hotkey, so a modifier can be on.
  for (const name of ["Shift", "Ctrl", "Win", "Alt"]) {
    const button = `[...document.querySelectorAll(".recorder-manual button")].find(button => button.textContent.trim() === "${name}")`;
    const on = await page.eval<boolean>(`${button}?.getAttribute("aria-pressed") === "true" || ${button}?.getAttribute("aria-checked") === "true"`);
    if (on !== modifiers.includes(name)) await page.click(button, `${where}: ${name} modifier`);
  }
  const keyName = await pickKey(page, key, where);
  const shown = await page.eval<string>(`document.querySelector(".display-keys")?.getAttribute("aria-label") ?? ""`);
  check(modifiers.every(part => shown.includes(part)) && (shown.includes(key) || (!!keyName && shown.includes(keyName))), `${where}: recorder shows ${[...modifiers, keyName || key].join(" + ")} ("${shown}")`);
  await page.click(`[...document.querySelectorAll(".recorder button")].find(button => /^(Save|Replace)$/.test(button.textContent.trim()))`, `${where}: Save in the recorder`);
  await sleep(400);
  check(await page.eval<boolean>(`!document.querySelector(".recorder")`), `${where}: the recorder closes after Save`);
}

/** On the mini keyboard of Manual Setup: opens the key group that holds the key, then clicks the key. */
async function pickKey(page: Page, key: string, where: string, expectPressed = true): Promise<string> {
  const keyButton = `document.querySelector('.recorder-manual [data-key-picker] button[data-key="${key}"]')`;
  if (!(await page.eval<boolean>(`!!${keyButton}`))) {
    const groups = ["Keys", "F1-F24", "Navigation", "NumPad", "Media", "Mouse"];
    for (const group of groups) {
      await page.click(`[...document.querySelectorAll('.recorder-manual [data-key-picker] button')].find(button => button.textContent.trim() === "${group}" && !button.dataset.key)`, `${where}: key group ${group}`);
      if (await page.eval<boolean>(`!!${keyButton}`)) break;
    }
  }
  check(await page.eval<boolean>(`!!${keyButton}`), `${where}: the mini keyboard has ${key}`);
  const name = await page.eval<string>(`${keyButton}?.getAttribute("aria-label") ?? ""`);
  await page.click(keyButton, `${where}: key ${key}`);
  // After the held key of a custom combination the keyboard goes on to the second key, so that key is not shown as pressed.
  if (expectPressed) check(await page.eval<boolean>(`${keyButton}?.getAttribute("aria-pressed") === "true"`), `${where}: ${key} is pressed on the mini keyboard`);
  return name;
}
/** Chooses an option of the open dropdown list: the first one whose text passes the test, else the first one not selected. */
async function chooseOption(page: Page, pattern: string, where: string): Promise<string> {
  const option = `(() => { const options = [...document.querySelectorAll('[role="listbox"] [role="option"]:not([aria-disabled="true"])')]; return options.find(option => new RegExp(${JSON.stringify(pattern)}).test(option.textContent)) ?? options.find(option => option.getAttribute("aria-selected") !== "true"); })()`;
  const text = await page.eval<string>(`${option}?.textContent.replace("✓", "").trim() ?? ""`);
  // Without a match the click takes another option, and only a later check would fail, far from the cause.
  const isMatched = await page.eval<boolean>(`[...document.querySelectorAll('[role="listbox"] [role="option"]:not([aria-disabled="true"])')].some(option => new RegExp(${JSON.stringify(pattern)}).test(option.textContent))`);
  if (text && !isMatched) check(false, `${where}: no option matches ${pattern}, so the test takes ${text}`);
  if (text) await page.click(option, `${where}: option ${text}`);
  else check(false, `${where}: the list has an option`);
  await sleep(150);
  return text;
}

/** The action editor of the Hotkeys page: fields and exact saved texts, nested actions, the automatic window, text mode, problems, Escape and the focus. */
async function checkActionEditor(page: Page, row: (hotkey: string) => string, savedText: (hotkey: string) => Promise<string>, editorAction: string, editorButton: (text: string) => string): Promise<void> {
  const allTexts = () => page.eval<Record<string, string>>(`Object.fromEntries([...document.querySelectorAll(".shortcut-row")].map(row => [row.dataset.hotkey, row.querySelector(".shortcut-label").title]))`);
  const pencil = (hotkey: string) => page.click(`${row(hotkey)}?.querySelector(".shortcut-change-action")`, `Editor: pencil of ${hotkey}`);
  const field = (key: string, rest: string) => `document.querySelector('.shortcut-editor [data-field-key="${key}"] ${rest}')`;
  const isOpen = () => page.eval<boolean>(`!!document.querySelector(".shortcut-editor")`);
  const type = async (selector: string, text: string, what: string) => {
    await page.click(selector, what);
    await page.eval(`${selector}.select()`);
    if (text) await page.send("Input.insertText", { text });
    else await page.key("Backspace", "Backspace", 8);
    await press(page, "Tab");
    await sleep(120);
  };
  const save = async (what: string) => { await page.click(editorButton("Save"), `Editor: Save ${what}`); await sleep(400); };
  const answer = async (text: string) => { await page.click(`[...document.querySelectorAll("button")].find(button => button.textContent.trim() === "${text}" && !button.closest(".shortcut-editor, .hotkeys-top"))`, `Editor: answer ${text}`); await sleep(250); };
  const gesture = "^XButton2";
  const rowWords = () => page.eval<string>(`${row(gesture)}?.querySelector("small")?.textContent ?? ""`);

  check(await rowWords() === "3 fingers, starts after 4 px", `Editor: the row says the values in words (${await rowWords()})`);
  const before = await allTexts();
  await pencil(gesture);
  await type(field("fingers", "input"), "2", "Editor: fingers");
  await type(field("movingThreshold", "input"), "12", "Editor: threshold");
  await save("a gesture");
  check(await savedText(gesture) === "EnterGestureMode(fingers=2, movingThreshold=12)", `Editor: fingers and threshold give the exact text (${await savedText(gesture)})`);
  check(await rowWords() === "2 fingers, starts after 12 px", `Editor: the row words follow the values (${await rowWords()})`);
  check(await page.eval<boolean>(`document.activeElement?.matches('.shortcut-row[data-hotkey="${gesture}"] .shortcut-change-action')`), "Editor: after Save the focus is on the pencil");
  const after = await allTexts();
  check(Object.keys(before).every(key => key === gesture || before[key] === after[key]) && Object.keys(before).length === Object.keys(after).length, "Editor: other hotkeys keep their text");

  // Opening the editor changes nothing, and Reset brings back the default.
  await pencil(gesture);
  await press(page, "Escape");
  await sleep(150);
  check(!(await isOpen()) && await page.eval<boolean>(`document.activeElement?.matches('.shortcut-row[data-hotkey="${gesture}"] .shortcut-change-action')`), "Editor: Escape without changes closes the editor and the focus returns to the pencil");
  await pencil(gesture);
  await page.click(field("movingThreshold", ".setting-reset"), "Editor: reset the threshold");
  check(await page.eval<boolean>(`!${field("movingThreshold", ".setting-reset")}`), "Editor: a default value has no reset button");
  check(await page.eval<boolean>(`document.activeElement === ${field("movingThreshold", "input")}`), "Editor: after Reset the focus stays in the field");
  await press(page, "Escape");
  await sleep(200);
  check(await isOpen() && await page.eval<boolean>(`/changes that are not saved/.test(document.body.textContent)`), "Editor: Escape with changes asks first");
  await answer("Cancel");
  check(await isOpen(), "Editor: Cancel in the question keeps the editor");
  // The editor is a modal window: a click on the navigation does not reach the page, or it asks first; either way the page and the editor stay.
  await page.click(`[...document.querySelectorAll(".nav-item")].find(node => node.textContent.trim() === "General")`, "Editor: another page");
  await sleep(200);
  if (await page.eval<boolean>(`/changes that are not saved/.test(document.body.textContent)`)) await answer("Cancel");
  check(await isOpen() && await page.eval<boolean>(`document.querySelector(".settings-content h1")?.textContent !== "General"`), "Editor: with changes, the page and the editor stay");

  // A nested action: the empty choice is the normal click; a chosen action gets the window of a mouse hotkey and its own fields.
  const click = field("runIfNoMove", ".ui-dropdown");
  check(await page.eval<string>(`${click}?.textContent.trim() ?? ""`) === "Normal click", "Editor: the empty nested action is called Normal click");
  await page.click(click, "Editor: nested action");
  await chooseOption(page, "Go to desktop\\s*(\\(|$)|: Go to desktop", "Editor: nested action");
  await save("a nested action without its value");
  check(await isOpen() && await page.eval<boolean>(`!!document.querySelector('.action-inner [data-field-key="desktopNumber"] [role="alert"], .action-inner [data-field-key="desktopNumber"] .setting-error')`), "Editor: a missing nested value shows at its field and nothing is saved");
  await type(`document.querySelector('.action-inner [data-field-key="desktopNumber"] input')`, "3", "Editor: nested desktop number");
  await save("a nested action");
  check(await savedText(gesture) === "EnterGestureMode(fingers=2, runIfNoMove=GoToDesktop(desktopNumber=3))", `Editor: a nested action gives the exact text (${await savedText(gesture)})`);

  // Edit as text: a wrong text shows the host answer, a right one goes back to the form.
  await pencil(gesture);
  await page.click(editorButton("Edit as text"), "Editor: Edit as text");
  const area = `document.querySelector(".shortcut-editor textarea")`;
  check(await page.eval<string>(`${area}?.value ?? ""`) === await savedText(gesture), "Editor: the text mode shows the action text");
  await type(area, "EnterGestureMode(fingers=99)", "Editor: a finger count over the limit");
  await waitFor(() => page.eval<boolean>(`/fingers must be at most/.test(document.querySelector(".shortcut-editor .action-problems")?.textContent ?? "")`), "text check").then(() => check(true, ""), () => check(false, "Editor: the text mode shows the problem from the host"));
  await page.click(editorButton("Back to the form"), "Editor: back to the form");
  await save("a value over the limit");
  check(await isOpen() && await page.eval<boolean>(`/at most/.test(document.querySelector('.shortcut-editor [data-field-key="fingers"]')?.textContent ?? "")`), "Editor: a problem from the host shows at its field and the editor stays open");
  await page.click(editorButton("Edit as text"), "Editor: text again");
  await type(area, "Broken((", "Editor: a broken text");
  check(await page.eval<boolean>(`${editorButton("Back to the form")}?.disabled === true`), "Editor: a text that the form cannot show stays in text mode");
  await page.click(editorButton("Cancel"), "Editor: Cancel");
  await sleep(150);
  check(!(await isOpen()) && await savedText(gesture) === "EnterGestureMode(fingers=2, runIfNoMove=GoToDesktop(desktopNumber=3))", "Editor: Cancel drops the changes");

  // The window: a saved one stays, a new action for mouse keys gets the window under the cursor.
  const mouse = "^!MButton";
  check(/active window/.test(await page.eval<string>(`${row(mouse)}?.querySelector("small")?.textContent ?? ""`)), "Editor: a mouse hotkey on the active window says so");
  await pencil(mouse);
  check(await page.eval<string>(`document.querySelector('.shortcut-editor [data-field-key="window"] [aria-checked="true"], .shortcut-editor [data-field-key="window"] [aria-pressed="true"]')?.textContent.trim() ?? ""`) === "Active", "Editor: opening keeps the saved window");
  await page.click(editorAction, "Editor: action of a mouse hotkey");
  await chooseOption(page, "Close window\\s*$", "Editor: another window action");
  await save("another action for a mouse hotkey");
  check(await savedText(mouse) === "CloseWindow(window=cursor)", `Editor: another action of a mouse hotkey works under the cursor (${await savedText(mouse)})`);
  // The keys change from the mouse to the keyboard: the window was the automatic one, so it follows.
  await page.click(`${row(mouse)}?.querySelector(".hotkey-assign")`, "Editor: keys of the mouse hotkey");
  await recordManual(page, ["Ctrl", "Alt"], "F9", "Editor: mouse to keyboard");
  check(await savedText("^!F9") === "CloseWindow()" || await savedText("!^F9") === "CloseWindow()", `Editor: with keyboard keys the action uses the active window (${JSON.stringify(await allTexts())})`);

  // Add hotkey for an action with a required value: the value is asked before the first save.
  const count = await page.eval<number>(`document.querySelectorAll(".shortcut-row").length`);
  await page.click(`[...document.querySelectorAll(".hotkeys-toolbar button")].find(button => button.textContent.trim() === "Add hotkey")`, "Editor: Add hotkey");
  await page.click(`document.querySelector(".hotkeys-new .ui-dropdown")`, "Editor: action for the new hotkey");
  await chooseOption(page, ": Go to desktop", "Editor: new action with a required value");
  await recordManual(page, ["Ctrl"], "F8", "Editor: new hotkey with a required value");
  check(await page.eval<boolean>(`!!document.querySelector(".hotkey-editor-dialog .staged-note") && !!document.querySelector(".hotkey-editor-dialog .shortcut-editor") && document.querySelectorAll(".shortcut-row").length === ${count}`), "Editor: a new hotkey with a missing value is not saved yet");
  await type(`document.querySelector('.hotkey-editor-dialog [data-field-key="desktopNumber"] input')`, "4", "Editor: the required value");
  await save("the new hotkey");
  check(await savedText("^F8") === "GoToDesktop(desktopNumber=4)" && !(await isOpen()), `Editor: the new hotkey is saved with its value (${await savedText("^F8")})`);
}

/** Helpers for one open action editor. root is its CSS selector. */
function editorTools(page: Page, root: string, where: string) {
  const button = (text: string) => `[...document.querySelectorAll('${root} button')].find(button => button.textContent.trim() === "${text}")`;
  const field = (key: string, rest: string) => `document.querySelector('${root} [data-field-key="${key}"] ${rest}')`;
  return {
    button, field,
    isOpen: () => page.eval<boolean>(`!!document.querySelector('${root}')`),
    save: async () => { await page.click(button("Save"), `${where}: Save`); await sleep(400); },
    type: async (key: string, text: string) => {
      await page.click(field(key, "input"), `${where}: ${key}`);
      await page.eval(`${field(key, "input")}.select()`);
      await page.send("Input.insertText", { text });
      await press(page, "Tab");
      await sleep(120);
    },
    answer: async (text: string) => { await page.click(`[...document.querySelectorAll("button")].find(button => button.textContent.trim() === "${text}" && !button.closest('${root}'))`, `${where}: answer ${text}`); await sleep(250); },
    asks: () => page.eval<boolean>(`/changes that are not saved/.test(document.body.textContent)`),
    problemAt: (key: string) => page.eval<boolean>(`!!${field(key, '[role="alert"]')} || !!${field(key, ".setting-error")}`),
  };
}

/** A plugin page: each hotkey of an action has its own values, and the action stays the same. */
async function checkPluginEditor(page: Page): Promise<void> {
  const where = "Plugin editor";
  if (!(await openPage(page, "Virtual Desktop Manager"))) return;
  const tools = editorTools(page, ".hotkey-editor-dialog", where);
  const row = `document.querySelector('.action-row[data-action-name="GoToDesktop"]')`;
  const words = (hotkey: string) => page.eval<string>(`${row}?.querySelector('[data-edit-hotkey="${hotkey}"] .hotkey-words')?.textContent ?? ""`);
  const values = (hotkey: string) => `${row}?.querySelector('[data-edit-hotkey="${hotkey}"] .hotkey-values')`;
  const add = async (key: string, desktop: string) => {
    await page.click(`[...${row}?.querySelectorAll(".hotkey-control:not([data-hotkey]) .hotkey-assign") ?? []].at(-1)`, `${where}: + hotkey`);
    await recordManual(page, ["Ctrl"], key, where);
    check(await tools.isOpen() && !(await page.eval<boolean>(`!!${row}?.querySelector('[data-edit-hotkey="^${key}"]')`)), `${where}: ^${key} waits for its desktop number and is not saved yet`);
    if (desktop === "5") { await tools.save(); check(await tools.isOpen() && await tools.problemAt("desktopNumber"), `${where}: a missing value shows at its field`); }
    await tools.type("desktopNumber", desktop);
    await tools.save();
  };
  await add("F6", "5");
  await add("F7", "6");
  check(/5/.test(await words("^F6")) && /6/.test(await words("^F7")), `${where}: each key shows its own value (${await words("^F6")} | ${await words("^F7")})`);
  await page.click(values("^F6"), `${where}: values of Ctrl+F6`);
  check(await page.eval<boolean>(`!document.querySelector('.hotkey-editor-dialog .ui-dropdown[aria-label="Action"]') && !!document.querySelector(".hotkey-editor-dialog .exclusions")`), `${where}: the action is fixed, and the windows are there`);
  await tools.type("desktopNumber", "7");
  await page.click(`[...document.querySelectorAll(".nav-item")].find(node => node.textContent.trim() === "General")`, `${where}: another page`);
  await sleep(200);
  if (await tools.asks()) await tools.answer("Cancel");
  check(await tools.isOpen() && await page.eval<boolean>(`document.querySelector(".settings-content h1")?.textContent !== "General"`), `${where}: with changes, the page and the editor stay`);
  await page.click(tools.field("desktopNumber", "input"), `${where}: back in the editor`);
  await press(page, "Escape");
  await sleep(200);
  check(await tools.asks(), `${where}: Escape with changes asks`);
  await tools.answer("Cancel");
  await page.click(tools.button("Edit as text"), `${where}: Edit as text`);
  const area = `document.querySelector(".hotkey-editor-dialog textarea")`;
  const setText = async (text: string) => { await page.click(area, `${where}: text`); await page.eval(`${area}.select()`); await page.send("Input.insertText", { text }); await sleep(100); };
  await setText("CloseWindow()");
  await tools.save();
  check(await tools.isOpen() && await page.eval<boolean>(`/Hotkeys page/.test(document.querySelector(".hotkey-editor-dialog .action-problems")?.textContent ?? "")`), `${where}: another action in the text is not saved and the reason shows`);
  await setText("GoToDesktop(desktopNumber=7)");
  await tools.save();
  check(!(await tools.isOpen()) && /7/.test(await words("^F6")) && /6/.test(await words("^F7")), `${where}: only the edited key changes (${await words("^F6")} | ${await words("^F7")})`);
  check(await page.eval<boolean>(`document.activeElement === ${values("^F6")}`), `${where}: after Save the focus is on the button of the key`);
}

/** The tray section on General: an action with a required value, its words, the question before changes are lost, and choices without values. */
async function checkTrayEditor(page: Page): Promise<void> {
  const where = "Tray";
  const tools = editorTools(page, ".tray-editor", where);
  const row = `document.querySelector('.tray-row[data-tray-key="TrayMiddleClick"]')`;
  const list = `${row}?.querySelector(".ui-dropdown")`;
  const shown = () => page.eval<string>(`${row}?.textContent ?? ""`);
  await page.click(list, `${where}: action of the middle click`);
  await chooseOption(page, ": Go to desktop\\s*$", `${where}: Go to desktop`);
  check(await tools.isOpen(), `${where}: an action with a required value opens the editor`);
  check(await page.eval<boolean>(`!document.querySelector(".tray-editor .exclusions")`), `${where}: there are no excluded windows`);
  await tools.save();
  check(await tools.isOpen() && await tools.problemAt("desktopNumber"), `${where}: a missing value shows at its field`);
  await tools.type("desktopNumber", "2");
  await page.click(`[...document.querySelectorAll(".tray-modifier button")].find(button => button.textContent.trim() === "Ctrl")`, `${where}: another held key`);
  check(await tools.asks(), `${where}: another held key asks before changes are lost`);
  await tools.answer("Cancel");
  await tools.save();
  check(!(await tools.isOpen()) && /desktop 2/i.test(await shown()), `${where}: the row shows the saved value (${(await shown()).trim().slice(0, 80)})`);
  await openPage(page, "Hotkeys");
  await openPage(page, "General");
  check(/desktop 2/i.test(await shown()), `${where}: the value is still there after another page`);
  await page.click(`${row}?.querySelector(".tray-edit")`, `${where}: pencil`);
  check(await page.eval<string>(`${tools.field("desktopNumber", "input")}?.value ?? ""`) === "2", `${where}: the pencil opens the saved value`);
  await press(page, "Escape");
  await sleep(200);
  check(!(await tools.isOpen()), `${where}: Escape without changes closes the editor`);
  await page.click(list, `${where}: action again`);
  await chooseOption(page, ": Minimize window\\s*$", `${where}: Minimize window`);
  check(!(await tools.isOpen()) && await page.eval<boolean>(`!!${row}?.querySelector(".tray-edit")`), `${where}: an action whose values have defaults saves at once and keeps the pencil`);
  await page.click(list, `${where}: action to Nothing`);
  await chooseOption(page, "^\\s*Nothing", `${where}: Nothing`);
  check(await page.eval<boolean>(`!${row}?.querySelector(".tray-edit")`), `${where}: a choice without values has no pencil`);
}

/** The page of the hot corners: the picture of the screen and the action of each corner. */
async function checkCorners(page: Page): Promise<void> {
  const where = "Hot corners";
  if (!(await openPage(page, "Hot Corners"))) return;
  const corner = (key: string) => `document.querySelector('.corner[data-corner="${key}"]')`;
  const row = (key: string) => `document.querySelector('.tray-row[data-tray-key="${key}"]')`;
  // The check of all lists above has given each corner an action.
  for (const key of ["TopLeft", "TopRight", "BottomLeft", "BottomRight"]) {
    await page.click(`${row(key)}?.querySelector(".ui-dropdown")`, `${where}: action of ${key}`);
    await chooseOption(page, "^\\s*Nothing", `${where}: Nothing`);
  }
  await sleep(200);
  check(await page.eval<boolean>(`document.querySelectorAll(".corner-screen .corner").length === 4 && !document.querySelector(".corner-screen .on")`), `${where}: four corners, all off`);
  await page.click(corner("BottomRight"), `${where}: the corner in the picture`);
  check(await page.eval<boolean>(`${row("BottomRight")}?.contains(document.activeElement) ?? false`), `${where}: a click on a corner goes to its row`);
  await page.click(`${row("TopLeft")}?.querySelector(".ui-dropdown")`, `${where}: action of the top left corner`);
  await chooseOption(page, "^\\s*Show the workspace overview", `${where}: the overview`);
  await page.click(`${row("BottomRight")}?.querySelector(".ui-dropdown")`, `${where}: action of the bottom right corner`);
  await chooseOption(page, ": Minimize window\\s*$", `${where}: Minimize window`);
  await sleep(200);
  check(await page.eval<boolean>(`${corner("TopLeft")}.matches(".on") && /overview/i.test(${corner("TopLeft")}.textContent) && /^\\s*Minimize window\\s*$/.test(${corner("BottomRight")}.textContent) && document.querySelectorAll(".corner-screen .on").length === 2`), `${where}: the picture shows the actions`);
  check(await page.eval<boolean>(`!!${row("BottomRight")}?.querySelector(".tray-edit") && !${row("TopLeft")}?.querySelector(".tray-edit")`), `${where}: only an action with values has a pencil`);
  check(await page.eval<boolean>(`[...document.querySelectorAll(".corner-screen .corner")].every(item => { const own = item.getBoundingClientRect(), all = item.parentElement.getBoundingClientRect(); return own.left >= all.left && own.right <= all.right && own.top >= all.top && own.bottom <= all.bottom; })`), `${where}: the corners stay in the picture`);
}

/** The page of the feedback for actions: the rule of the default, a new rule with an action, a sound and a text, the test button and the end of a rule. */
async function checkFeedback(page: Page): Promise<void> {
  const where = "Action feedback";
  if (!(await openPage(page, "Action Feedback"))) return;
  const row = (idx: number) => `document.querySelector('.feedback-rules [data-rule="${idx}"]')`;
  const words = (idx: number) => page.eval<string>(`[...${row(idx)}?.querySelectorAll(".rule-when, .rule-gives") ?? []].map(part => part.textContent.trim()).join(" | ")`);
  const field = (key: string, rest: string) => `${row(1)}?.querySelector('[data-field-key="${key}"] ${rest}')`;
  check(await words(0) === "Any action, failed | sound failed, tip", `${where}: the default rule (${await words(0)})`);
  await page.click(`document.querySelector(".rule-add")`, `${where}: Add a rule`);
  await sleep(200);
  check(await page.eval<boolean>(`${row(1)}?.querySelector(".rule-fields")?.contains(document.activeElement) ?? false`), `${where}: a new rule opens with the focus in it`);
  check(await words(1) === "Any action, done | nothing" && await page.eval<boolean>(`!${field("text", "input")}`), `${where}: a new rule does nothing yet (${await words(1)})`);
  await page.click(field("name", ".ui-dropdown"), `${where}: the action list`);
  await chooseOption(page, ": Minimize window\\s*$", `${where}: Minimize window`);
  await page.click(field("sound", ".ui-dropdown"), `${where}: the sound list`);
  await chooseOption(page, "^\\s*high\\s*", `${where}: the sound high`);
  await page.click(`[...${row(1)}.querySelectorAll('[data-field-key="show"] button')].find(button => button.textContent.trim() === "at the mouse")`, `${where}: a text at the mouse`);
  await sleep(200);
  check(await words(1) === "Minimize window, done | sound high, tip" && await page.eval<boolean>(`!!${field("text", "input")}`), `${where}: the row says what the rule gives (${await words(1)})`);
  await page.click(`${row(1)}?.querySelector(".rule-test")`, `${where}: Test`);
  await sleep(100);
  check(await page.eval<boolean>(`!document.querySelector('.feedback-rules [role="alert"]')`), `${where}: the test tells no problem`);
  check(await page.eval<boolean>(`(() => { const box = document.querySelector(".feedback-rules").getBoundingClientRect(); return [...document.querySelectorAll(".feedback-rules button, .feedback-rules input")].every(item => item.getBoundingClientRect().right <= box.right + 1); })()`), `${where}: nothing goes over the edge`);
  await page.click(`${row(1)}?.querySelector(".rule-remove")`, `${where}: Remove`);
  await sleep(200);
  check(await page.eval<boolean>(`!${row(1)} && ${row(0)}?.querySelector(".rule-edit") === document.activeElement`), `${where}: the rule is gone and the focus is on the next one`);
}

/** The action of an automation rule: the shared editor with its problems, and a saved rule that is only opened stays the same. */
async function checkAutomationAction(page: Page): Promise<void> {
  const where = "Automations";
  const tools = editorTools(page, ".automation-editor", where);
  if (!(await openPage(page, where))) return;
  const card = (id: string) => `document.querySelector('.card[data-automation-id="${id}"]')`;
  const open = async (id: string) => { await waitFor(() => page.eval<boolean>(`!!${card(id)}`), `rule ${id}`); await page.click(`${card(id)}?.querySelector(".card-open")`, `${where}: open ${id}`); };
  await open("work-hours");
  check(await page.eval<boolean>(`!!document.querySelector(".automation-editor .action-editor") && !document.querySelector(".automation-editor .unsaved") && !document.querySelector(".automation-editor .exclusions")`), `${where}: opening a rule changes nothing and shows no excluded windows`);
  await page.click(tools.button("Close"), `${where}: Close`);
  await open("battery");
  await page.click(`document.querySelector('.automation-editor .ui-dropdown[aria-label="Action"]')`, `${where}: action`);
  await chooseOption(page, ": Dismiss matching windows\\s*$", `${where}: Dismiss matching windows`);
  check(!(await tools.problemAt("windowSelector")), `${where}: an empty value is no error before Save`);
  await tools.save();
  check(await tools.isOpen() && await tools.problemAt("windowSelector"), `${where}: Save shows the missing value at its field`);
  await tools.type("windowSelector", "ahk_exe notepad.exe");
  check(!(await tools.problemAt("windowSelector")), `${where}: the problem goes away with a value`);
  await tools.save();
  await waitFor(() => page.eval<boolean>(`!!${card("battery")}`), "saved rule");
  const text = await page.eval<string>(`${card("battery")}?.textContent ?? ""`);
  check(/Dismiss matching windows/.test(text) && /ahk_exe notepad\.exe/.test(text), `${where}: the card shows the action with its value (${text.replace(/\s+/g, " ").slice(0, 160)})`);
}

/** "Off in these windows" of a hotkey: chips, open windows, typed names, conditions, shared lists, notes, and what is saved. */
async function checkExclusions(page: Page, row: (hotkey: string) => string, editorButton: (text: string) => string): Promise<void> {
  const pencil = (hotkey: string) => page.click(`${row(hotkey)}?.querySelector(".shortcut-change-action")`, `Exclusions: pencil of ${hotkey}`);
  const offWords = (hotkey: string) => page.eval<string>(`${row(hotkey)}?.querySelector(".shortcut-off")?.textContent ?? ""`);
  const chips = () => page.eval<string[]>(`[...document.querySelectorAll(".exclusions .window-chip")].map(chip => chip.dataset.value)`);
  const text = () => page.eval<string>(`document.querySelector(".exclusions")?.textContent ?? ""`);
  const save = async () => { await page.click(editorButton("Save"), "Exclusions: Save"); await sleep(400); };
  const typeIn = async (selector: string, value: string) => { await page.click(selector, `Exclusions: ${selector}`); await page.send("Input.insertText", { text: value }); await press(page, "Enter"); await sleep(150); };
  const target = "#!Up";

  check(await offWords("^XButton2") === "Off in: list NoRightClickGesture", `Exclusions: the row names the windows (${await offWords("^XButton2")})`);
  await pencil("^XButton2");
  check(/here the window under the cursor/.test(await text()), "Exclusions: Auto of a mouse hotkey is the window under the cursor");
  await press(page, "Escape");
  await sleep(150);

  await pencil(target);
  check((await chips()).length === 0, "Exclusions: a hotkey starts without windows");
  await page.click(editorButton("+ Add open window"), "Exclusions: Add open window");
  await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".open-window").length > 2`), "open windows").then(() => check(true, ""), () => check(false, "Exclusions: the open windows are listed"));
  check(await page.eval<boolean>(`!!document.activeElement?.matches(".open-windows-filter")`), "Exclusions: the filter has the focus");
  check(await page.eval<boolean>(`(() => { const button = ${editorButton("+ Add open window")}.getBoundingClientRect(), list = document.querySelector(".open-windows").getBoundingClientRect(); return list.left < button.right && list.right > button.left && Math.min(Math.abs(list.top - button.bottom), Math.abs(button.top - list.bottom)) < 40; })()`), "Exclusions: the window list opens at its button");
  await page.send("Input.insertText", { text: "song" });
  await sleep(150);
  check(await page.eval<number>(`document.querySelectorAll(".open-window").length`) === 1, "Exclusions: the filter finds a program by its title");
  await press(page, "Escape");
  await sleep(200);
  check(await page.eval<boolean>(`!document.querySelector(".open-windows-list") && !!document.querySelector(".shortcut-editor")`), "Exclusions: Escape closes only the window list");
  await page.click(editorButton("+ Add open window"), "Exclusions: Add open window again");
  await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".open-window").length > 2`), "open windows again").catch(() => undefined);
  await page.click(`[...document.querySelectorAll(".open-window")].find(item => /REAPER/.test(item.textContent))`, "Exclusions: choose REAPER");
  await typeIn(`document.querySelector(".program-name")`, "notepad");
  await typeIn(`document.querySelector(".program-name")`, "NOTEPAD.exe");
  check((await chips()).join("|") === "exe:REAPER.exe|exe:notepad.exe", `Exclusions: a chosen and a typed program, each once (${await chips()})`);
  await typeIn(`document.querySelector(".program-name")`, "a*b");
  check(await page.eval<boolean>(`/cannot have these characters/.test(document.querySelector(".picker-error")?.textContent ?? "")`), "Exclusions: a wrong program name says why");
  await page.click(editorButton("More conditions"), "Exclusions: More conditions");
  await typeIn(`document.querySelector(".condition-text")`, "My notes");
  await page.click(`document.querySelector('.exclusions .ui-dropdown[aria-label="Add list"]')`, "Exclusions: Add list");
  await chooseOption(page, "^\\s*NoMoveResize", "Exclusions: list");
  await page.click(`document.querySelector('.exclusions .ui-dropdown[aria-label="Add list"]')`, "Exclusions: Add a built-in list");
  await chooseOption(page, "^\\s*Taskbar", "Exclusions: built-in list");
  await page.click(`[...document.querySelectorAll(".exclusions [role='radio'], .exclusions button")].find(button => button.getAttribute("aria-label") === "Either")`, "Exclusions: Either");
  await page.click(`document.querySelector('.window-chip[data-value="exe:notepad.exe"] button')`, "Exclusions: remove a program");
  await save();
  check(await offWords(target) === "Off in: REAPER.exe, title \"My notes\", list NoMoveResize, list Taskbar", `Exclusions: the saved row names everything (${await offWords(target)})`);
  const saved = await page.eval<string>(`(() => { const key = Object.keys(localStorage).find(key => key.startsWith("haribol.ui.preview")); return JSON.stringify(JSON.parse(localStorage.getItem(key)).state.hotkeys.find(entry => entry.hotKey === "${target}").exclusions); })()`);
  check(saved === JSON.stringify({ check: "either", lists: ["NoMoveResize", "Taskbar"], windows: ["exe:REAPER.exe", "title:My notes"] }), `Exclusions: the host gets the check, the lists and the windows (${saved})`);

  await pencil(target);
  await page.click(`document.querySelector('.window-chip[data-value="NoMoveResize"] button')`, "Exclusions: remove the list");
  await press(page, "Escape");
  await sleep(200);
  check(await page.eval<boolean>(`/changes that are not saved/.test(document.body.textContent)`), "Exclusions: changed windows count as unsaved changes");
  await page.click(`[...document.querySelectorAll("button")].find(button => button.textContent.trim() === "Discard" && !button.closest(".shortcut-editor"))`, "Exclusions: Discard");
  await sleep(250);
  check(/NoMoveResize/.test(await offWords(target)), "Exclusions: Discard keeps the saved windows");

  await pencil("F24");
  check(/works in every window/.test(await text()) && await page.eval<boolean>(`!document.querySelector(".exclusions .window-picker")`), "Exclusions: a hotkey of the input router says that it has none");
  await press(page, "Escape");
  await pencil("CapsLock & F6");
  check(/first key can stay taken/.test(await text()), "Exclusions: A & B has the note about the first key");
  await press(page, "Escape");
  await sleep(150);
}

/** The Exclusions page: add, rename (hotkeys follow), lists of plugins, delete with the names of the hotkeys, unsaved changes, and search from this page. The editor of a list is a window. */
async function checkWindowLists(page: Page, row: (hotkey: string) => string): Promise<void> {
  const tab = (name: string) => openPage(page, name === "Window lists" ? "Exclusions" : name);
  const list = (name: string) => `document.querySelector('.shortcut-row[data-window-list="${name}"]')`;
  const listText = (name: string) => page.eval<string>(`${list(name)}?.textContent ?? ""`);
  const button = (text: string) => `[...document.querySelectorAll(".window-lists button, .list-dialog button")].find(button => button.textContent.trim() === "${text}")`;
  const answer = async (text: string) => { await page.click(`[...document.querySelectorAll("button")].find(button => button.textContent.trim() === "${text}" && !button.closest(".window-lists, .list-dialog"))`, `Lists: answer ${text}`); await sleep(300); };
  const name = `document.querySelector(".list-name input")`;
  const typeName = async (text: string) => { await page.click(name, "Lists: name"); await page.eval(`${name}.select()`); await page.send("Input.insertText", { text }); await sleep(80); };
  const gesture = "^XButton2";

  await tab("Window lists");
  check(/Window Stash/.test(await listText("NoMoveResize")) && await page.eval<boolean>(`!${list("NoMoveResize")}.querySelector(".list-delete")`), "Lists: a list of a plugin says what uses it and has no delete button");
  check(/Hotkeys: .*Mouse Button 5/.test(await listText("NoRightClickGesture")), `Lists: a list names its hotkeys (${await listText("NoRightClickGesture")})`);
  await page.click(`${list("NoMoveResize")}?.querySelector(".shortcut-change-action")`, "Lists: edit a list of a plugin");
  check(await page.eval<boolean>(`${name}?.disabled === true && document.querySelectorAll(".list-dialog .window-chip").length === 2`), "Lists: the name of a plugin list stays, its windows can change");
  await press(page, "Escape");
  await sleep(150);

  check(/Built in:/.test(await listText("Taskbar")) && /Hotkeys: .*Up/.test(await listText("Taskbar")) && await page.eval<boolean>(`!${list("Taskbar")}.querySelector("button, input")`), "Lists: a built-in list has its note and hotkeys, and no controls");

  await page.click(button("Add list"), "Lists: Add list");
  await sleep(150);
  await typeName("taskbar");
  await page.click(button("Save"), "Lists: Save a built-in name");
  check(await page.eval<boolean>(`/built-in list has this name/.test(document.querySelector(".list-error")?.textContent ?? "")`), "Lists: a built-in name says why");
  await typeName("nomoveresize");
  await page.click(button("Save"), "Lists: Save a used name");
  check(await page.eval<boolean>(`/already a list/.test(document.querySelector(".list-error")?.textContent ?? "")`), "Lists: a used name says why");
  await typeName("Games");
  await page.click(`document.querySelector(".list-dialog .program-name")`, "Lists: program");
  await page.send("Input.insertText", { text: "game.exe" });
  await press(page, "Enter");
  await page.click(button("Save"), "Lists: Save a new list");
  await sleep(300);
  check(/game\.exe/.test(await listText("Games")), `Lists: the new list is in the page (${await listText("Games")})`);

  await page.click(`${list("NoRightClickGesture")}?.querySelector(".shortcut-change-action")`, "Lists: edit");
  await sleep(150);
  await typeName("Audio programs");
  // The editor is a modal window, so the page behind it cannot be used; Escape asks about the changed list.
  await press(page, "Escape");
  await sleep(200);
  check(await page.eval<boolean>(`/changes that are not saved/.test(document.body.textContent) && !!document.querySelector(".list-dialog")`), "Lists: closing the window asks about a changed list");
  await answer("Save");
  await sleep(200);
  await tab("Hotkeys");
  check(await page.eval<string>(`${row(gesture)}?.querySelector(".shortcut-off")?.textContent ?? ""`) === "Off in: list Audio programs", "Lists: after a rename the hotkey has the new name");

  await tab("Window lists");
  await page.click(`${list("Audio programs")}?.querySelector(".list-delete")`, "Lists: delete");
  await sleep(200);
  check(await page.eval<boolean>(`/will work there again: .*Mouse Button 5/.test(document.querySelector(".ui-confirm-popover")?.textContent ?? "")`), "Lists: deleting a used list names its hotkeys");
  await answer("Delete list");
  check(await page.eval<boolean>(`!${list("Audio programs")}`), "Lists: the deleted list is gone");
  // A search result that is only on the Hotkeys page opens the hotkeys again and shows its row.
  await page.click(`document.querySelector('input[type="search"][aria-label^="Search settings"], input[role="combobox"][type="search"]')`, "Lists: search box");
  await page.send("Input.insertText", { text: "ShowAppInfo" });
  await sleep(300);
  await press(page, "Enter");
  await sleep(400);
  check(await page.eval<boolean>(`!document.querySelector(".window-lists") && !!document.querySelector('.setting-highlight .shortcut-label, .setting-highlight.shortcut-row, .shortcut-row .setting-highlight, .shortcut-row:has(:focus)')`), "Lists: a search result of a hotkey opens the hotkeys and shows the row");
  check(await page.eval<string>(`${row(gesture)}?.querySelector(".shortcut-off")?.textContent ?? "none"`) === "none", "Lists: the hotkey of a deleted list works in every window");
}

/** Window colors: Auto, From window and Custom per program, a program without a window, and the search. The examples of the preview, in memory. */
async function checkWindowColors(page: Page): Promise<void> {
  const where = "Window colors";
  if (!(await openPage(page, where))) return;
  const row = (program: string) => `document.querySelector('[data-window-color="${program}"]')`;
  const segment = (program: string, text: string) => `[...${row(program)}?.querySelectorAll("button") ?? []].find(button => (button.getAttribute("aria-label") ?? button.textContent.trim()) === "${text}")`;
  const source = (program: string) => page.eval<string>(`[...${row(program)}?.querySelectorAll("button") ?? []].find(button => ["Auto", "From window", "Custom"].includes(button.getAttribute("aria-label") ?? "") && (button.getAttribute("aria-pressed") === "true" || button.getAttribute("aria-checked") === "true" || button.getAttribute("aria-selected") === "true"))?.getAttribute("aria-label") ?? ""`);
  await waitFor(() => page.eval<boolean>(`document.querySelectorAll("[data-window-color]").length === 5`), `${where}: rows`);
  check(await page.eval<boolean>(`(() => { const rows = [...document.querySelectorAll(".window-colors .setting-row")]; return rows.length === 5 && getComputedStyle(rows[0]).backgroundColor !== getComputedStyle(rows[1]).backgroundColor; })()`), `${where}: one card, the first row has the zebra shade`);
  check(await source("code.exe") === "Auto" && await source("firefox.exe") === "From window" && await source("slack.exe") === "Custom", `${where}: each row shows its source (${await source("code.exe")}, ${await source("firefox.exe")}, ${await source("slack.exe")})`);
  check(await page.eval<boolean>(`!!${segment("explorer.exe", "From window")}?.disabled && !!${row("explorer.exe")}?.querySelector(".color-pick")?.disabled && /minimized/.test(${row("explorer.exe")}?.querySelector(".color-pick-wrap")?.title ?? "")`), `${where}: a minimized program cannot pick, and says why`);
  check(await page.eval<boolean>(`!!${row("slack.exe")}?.querySelector(".color-pick")?.disabled && /No window/.test(${row("slack.exe")}?.querySelector(".color-pick-wrap")?.title ?? "")`), `${where}: a program without a window cannot pick, and says why`);

  await page.click(segment("code.exe", "Custom"), `${where}: Custom for code.exe`);
  await sleep(300);
  check(await source("code.exe") === "Custom" && /#3A96DD/i.test(await page.eval<string>(`${row("code.exe")}?.querySelector(".ui-color-picker")?.getAttribute("aria-label") ?? ""`)), `${where}: Custom keeps the color that the program had`);
  await page.click(segment("code.exe", "Auto"), `${where}: Auto for code.exe`);
  await sleep(300);
  check(await source("code.exe") === "Auto", `${where}: Auto brings back the color of the icon`);
  await page.click(`${row("code.exe")}?.querySelector(".color-pick")`, `${where}: pick for code.exe`);
  await sleep(300);
  check(/only in the app/.test(await page.eval<string>(`${row("code.exe")}?.querySelector(".color-error")?.textContent ?? ""`)), `${where}: in the preview the eyedropper says that it works only in the app`);
  await page.click(segment("slack.exe", "Auto"), `${where}: Auto for slack.exe`);
  await sleep(300);
  check(await page.eval<boolean>(`!${row("slack.exe")}`), `${where}: Auto removes a program that has no window`);

  // A typed program without a window: it gets a row, and Custom saves it.
  await page.click(`document.querySelector(".window-colors .program-name")`, `${where}: program name`);
  await page.send("Input.insertText", { text: "Obsidian.exe" });
  await press(page, "Enter");
  await sleep(300);
  check(await page.eval<boolean>(`!!${row("obsidian.exe")} && /No open window/.test(${row("obsidian.exe")}.textContent) && !!${row("obsidian.exe")}.querySelector(".color-unknown")`), `${where}: a typed program gets a row without a color`);
  await page.click(segment("obsidian.exe", "Custom"), `${where}: Custom for obsidian.exe`);
  await sleep(300);
  check(await source("obsidian.exe") === "Custom" && !!(await page.eval<boolean>(`!!${row("obsidian.exe")}?.querySelector(".ui-color-picker")`)), `${where}: Custom saves a program without a window`);
  await page.click(`document.querySelector(".window-colors .program-name")`, `${where}: program name again`);
  await page.send("Input.insertText", { text: "a=b" });
  await press(page, "Enter");
  await sleep(200);
  check(/Cannot use/.test(await page.eval<string>(`document.querySelector(".colors-add .color-error")?.textContent ?? ""`)), `${where}: a wrong program name says why`);

  // The search finds the programs once they were read.
  await page.click(`document.querySelector(".settings-search input")`, `${where}: search`);
  await page.eval(`document.querySelector(".settings-search input")?.select()`);
  await page.send("Input.insertText", { text: "firefox" });
  await sleep(300);
  const found = await page.eval<string>(`(document.querySelector(".settings-search input")?.value ?? "") + " | " + (document.querySelector('.settings-search [role="listbox"]')?.textContent ?? "")`);
  check(/firefox\.exe/.test(found.split(" | ")[1] ?? ""), `${where}: the search finds a program (${found.slice(0, 120)})`);
  await press(page, "Escape");
  await page.eval(`document.activeElement?.blur()`);
}

/** Few choices are segments when they fit in the control column, more stay dropdowns; obvious ones are icons with a name; the control stays the same after a choice. */
async function checkChoices(page: Page): Promise<void> {
  const where = "Choices";
  if (!(await openPage(page, "General"))) return;
  const kind = (key: string) => page.eval<string>(`(() => { const box = document.querySelector('[data-field-key="${key}"] .choice-control'); return !box ? "none" : box.classList.contains("is-segments") ? "segments" : "dropdown"; })()`);
  check(await kind("SettingsUi") === "segments" && await kind("NotificationPosition") === "segments", `${where}: Settings window and Position are segments (${await kind("SettingsUi")}, ${await kind("NotificationPosition")})`);
  check(await kind("UIScalingPercent") === "dropdown" && await kind("DebugLevel") === "dropdown", `${where}: UI Scale and Debug Level with many choices stay dropdowns`);
  // The real segments; the hidden copy for the measure is beside them.
  const position = `document.querySelector('[data-field-key="NotificationPosition"] .choice-control > .ui-segmented-control')`;
  check(await page.eval<boolean>(`(() => { const buttons = [...${position}.querySelectorAll('[role="radio"]')]; return buttons.length === 7 && buttons.every(button => button.querySelector("svg") && !button.textContent.trim() && button.getAttribute("aria-label")); })()`), `${where}: Position shows icons with a name for each place`);
  check(await page.eval<boolean>(`[...document.querySelectorAll(".choice-control.is-segments")].every(box => box.scrollWidth <= box.clientWidth + 1 && box.getBoundingClientRect().right <= box.closest(".setting-control").getBoundingClientRect().right + 1)`), `${where}: segments are not cut and stay inside the control column`);
  await page.click(`${position}.querySelector('[role="radio"][aria-label="Top left"]')`, `${where}: Position top left`);
  await sleep(300);
  check(await kind("NotificationPosition") === "segments" && await page.eval<boolean>(`${position}.querySelector('[aria-label="Top left"]').getAttribute("aria-checked") === "true"`), `${where}: after a choice Position is still segments and shows the choice`);
  await page.eval(`${position}.querySelector('[role="radio"][aria-checked="true"]').focus()`);
  await page.key("ArrowRight", "ArrowRight", 39);
  await sleep(300);
  check(await page.eval<boolean>(`${position}.querySelector('[aria-label="Top center"]').getAttribute("aria-checked") === "true" && document.activeElement?.getAttribute("aria-label") === "Top center"`), `${where}: the arrow key chooses the next place and keeps the focus`);
  await page.send("Emulation.setDeviceMetricsOverride", { width: 560, height: 800, deviceScaleFactor: 1, mobile: false });
  await sleep(400);
  check(await page.eval<boolean>(`[...document.querySelectorAll(".choice-control.is-segments")].every(box => box.scrollWidth <= box.clientWidth + 1 && box.getBoundingClientRect().right <= document.documentElement.clientWidth)`), `${where}: in a narrow window no segment is cut`);
  await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 800, deviceScaleFactor: 1, mobile: false });
  await sleep(300);
}
/** Text Locale Manager: the rows of the layout rules. A typed program and an open one get a row, a row changes its layout and goes away, and nothing is cut. */
async function checkLayoutRules(page: Page): Promise<void> {
  const where = "Layout rules";
  if (!(await openPage(page, "Text Locale Manager"))) return;
  const box = `document.querySelector('[data-field-key="LayoutRules"]')`;
  const rows = () => page.eval<string>(`[...${box}.querySelectorAll("li")].map(row => row.dataset.window + "=" + row.querySelector(".ui-dropdown").textContent.trim()).join(";")`);
  await page.click(`${box}.querySelector(".program-name")`, `${where}: program`);
  await page.send("Input.insertText", { text: "Telegram" });
  await press(page, "Enter");
  await sleep(200);
  check(await rows() === "exe:Telegram.exe=Russian (RUS)", `${where}: a typed program gets a row (${await rows()})`);
  await page.click(`${box}.querySelector(".picker-open button")`, `${where}: Add open window`);
  await sleep(200);
  await page.click(`document.querySelector(".open-windows-list .open-window")`, `${where}: an open window`);
  await sleep(200);
  check((await rows()).split(";").length === 2, `${where}: an open window gets a row (${await rows()})`);
  await page.click(`${box}.querySelector("li:last-child .ui-dropdown")`, `${where}: layout`);
  await page.click(`[...document.querySelectorAll('[role="listbox"] [role="option"]')].find(option => option.textContent.includes("ENG"))`, `${where}: English`);
  await sleep(200);
  check(/=Russian \(RUS\);.*=English \(ENG\)$/.test(await rows()), `${where}: only the changed row has the new layout (${await rows()})`);
  for (const width of [560, 1100]) {
    await page.send("Emulation.setDeviceMetricsOverride", { width, height: 800, deviceScaleFactor: 1, mobile: false });
    await sleep(300);
    check(await page.eval<boolean>(`[...${box}.querySelectorAll("li, li > *, .picker-line > *")].every(item => item.getBoundingClientRect().right <= ${box}.getBoundingClientRect().right + 1)`), `${where}: at the width ${width} nothing is cut`);
  }
  await page.click(`${box}.querySelector('button[aria-label="Remove Telegram.exe"]')`, `${where}: remove`);
  await sleep(200);
  check(!/Telegram/.test(await rows()) && (await rows()) !== "", `${where}: the removed row is gone (${await rows()})`);
}

async function openPage(page: Page, name: string): Promise<boolean> {
  const selector = `[...document.querySelectorAll(".nav-item")].find(item => item.textContent.trim() === ${JSON.stringify(name)})`;
  if (!(await page.click(selector, `navigation ${name}`))) return false;
  await sleep(250);
  return true;
}

async function main(): Promise<void> {
  await inEdge(PORT, DEBUG_PORT, async page => {
    // A fresh preview: the example data of the mock bridge, no stored changes.
    // The examples, not the snapshot of the running app: the checks need the same data on every machine.
    await page.send("Page.navigate", { url: `http://127.0.0.1:${PORT}/?scenario=default` });
    await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".nav-item").length > 3`), "settings page");
    await page.eval(`Object.keys(localStorage).filter(key => key.startsWith("haribol.ui.preview")).forEach(key => localStorage.removeItem(key)); location.reload()`).catch(() => undefined);
    await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".nav-item").length > 3`), "settings page after reset");
    if (ZOOM !== 1) {
      // UI Scale on the General page, as the user sets it.
      await page.click(`document.querySelector('.ui-dropdown[aria-label="UI Scale"]')`, "UI Scale");
      await page.click(`[...document.querySelectorAll('[role="listbox"] [role="option"]')].find(option => option.textContent.replace("✓", "").trim() === "${Math.round(ZOOM * 100)}%")`, `UI Scale ${Math.round(ZOOM * 100)}%`);
      await sleep(300);
      check(await page.eval<string>(`document.documentElement.style.zoom`) === `${ZOOM}`, `UI Scale ${ZOOM} is applied`);
    }

    const pages = await page.eval<string[]>(`[...document.querySelectorAll(".nav-item")].map(item => item.textContent.trim())`);
    for (const name of pages) {
      if (!(await openPage(page, name))) continue;
      const heading = await page.eval<string>(`document.querySelector("h1, h2")?.textContent?.trim() ?? ""`);
      check(heading.length > 0, `${name}: the page shows a heading`);
      await checkDropdowns(page, name);
      const icon = await page.eval<{ width: number; height: number } | null>(`(() => { const node = [...document.querySelectorAll(".nav-item")].find(item => item.textContent.trim() === ${JSON.stringify(name)})?.querySelector(".settings-icon"); if (!node) return null; const box = node.getBoundingClientRect(); return { width: box.width, height: box.height }; })()`);
      if (icon) {
        const devicePixels = icon.width; // Edge gives the box with the zoom applied, and the test runs at device scale 1.
        check(Math.abs(devicePixels - Math.round(devicePixels)) < 0.01, `${name}: the navigation icon has whole device pixels (${devicePixels.toFixed(2)})`);
      }
    }

    // Numbers: General has number fields with a unit. ArrowUp adds one step, the value is saved after Tab.
    await openPage(page, "General");
    const stepper = `document.querySelector(".ui-number-stepper input")`;
    const sliders = await page.eval<number>(`document.querySelectorAll('input[type="range"]').length`);
    check(sliders === 0, `General: no sliders (${sliders})`);
    const startValue = await page.eval<string>(`${stepper}?.value ?? ""`);
    if (await page.click(stepper, "General: number field")) {
      await press(page, "ArrowUp");
      await press(page, "Tab");
      await sleep(400);
      const nextValue = await page.eval<string>(`${stepper}?.value ?? ""`);
      check(nextValue !== startValue, `General: ArrowUp changes the number ("${startValue}" to "${nextValue}")`);
    }

    // Hotkeys: assign a key to an action through Manual Setup, then remove it.
    await openPage(page, "Workspaces");
    // Switch keys hold modifier keys only: keycaps open the recorder without the key choice, and Save stores "!+" style text.
    const switchKeys = `document.querySelector('.setting-row[data-field-key="SwitchModifier"] .hotkey-assign')`;
    const switchShown = await page.eval<string>(`${switchKeys}?.getAttribute("aria-label") ?? ""`);
    check(/Alt/.test(switchShown) && /Shift/.test(switchShown) && !(await page.eval<boolean>(`!!document.querySelector('.setting-row[data-field-key="SwitchModifier"] input')`)), `Workspaces: Switch keys are keycaps, not a text field (${switchShown})`);
    if (await page.click(switchKeys, "Workspaces: Switch keys")) {
      await waitFor(() => page.eval<boolean>(`!!document.querySelector(".recorder")`), "recorder for Switch keys");
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.getAttribute("aria-label") === "Manual Setup")`, "Switch keys: Manual Setup tab");
      check(await page.eval<boolean>(`![...document.querySelectorAll(".recorder button")].some(button => /More options|Custom modifier/.test(button.textContent))`), "Switch keys: the recorder has no hotkey options");
      await page.click(`[...document.querySelectorAll(".recorder-manual button")].find(button => button.textContent.trim() === "Shift")`, "Switch keys: Shift off");
      await page.click(`[...document.querySelectorAll(".recorder-manual button")].find(button => button.textContent.trim() === "Ctrl")`, "Switch keys: Ctrl on");
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.textContent.trim() === "Save")`, "Switch keys: Save");
      await sleep(400);
      const value = await page.eval<string>(`document.querySelector('.setting-row[data-field-key="SwitchModifier"] .hotkey-control')?.dataset.hotkey ?? ""`);
      check(value === "^!" && await page.eval<boolean>(`!document.querySelector(".recorder")`), `Switch keys: Ctrl + Alt is saved as "^!" (${value})`);
    }
    // A held key of WinDrag: one key, a modifier with its side counts, and it saves without the risky check.
    await openPage(page, "WinDrag");
    const stickyKey = `document.querySelector('.setting-row[data-field-key="StickyResizeModifier"] .hotkey-assign')`;
    if (await page.click(stickyKey, "WinDrag: Sticky resize modifier")) {
      await waitFor(() => page.eval<boolean>(`!!document.querySelector(".recorder")`), "recorder for the held key");
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.getAttribute("aria-label") === "Manual Setup")`, "Held key: Manual Setup tab");
      await page.click(`document.querySelector('.recorder-manual button[data-key="RCtrl"]')`, "Held key: RCtrl");
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.textContent.trim() === "Save")`, "Held key: Save");
      await sleep(400);
      const value = await page.eval<string>(`document.querySelector('.setting-row[data-field-key="StickyResizeModifier"] .hotkey-control')?.dataset.hotkey ?? ""`);
      check(value === "RCtrl" && await page.eval<boolean>(`!document.querySelector(".recorder")`), `Held key: Right Ctrl alone is saved as "RCtrl" (${value})`);
    }
    await openPage(page, "Workspaces");
    const assign = `document.querySelector(".action-row .hotkey-control .hotkey-assign")`;
    if (await page.click(assign, "Workspaces: hotkey button")) {
      await recordManual(page, ["Ctrl", "Alt"], "K", "Workspaces");
      const saved = await page.eval<string[]>(`[...document.querySelectorAll(".hotkey-control .hotkey-assign")].map(button => button.getAttribute("aria-label") ?? "")`);
      check(saved.some(text => /Ctrl/.test(text) && /Alt/.test(text) && /\bK\b/.test(text)), `the action shows Ctrl + Alt + K (${saved.join(" | ")})`);
    }
    // Risky keys: the left button alone is blocked with the reason. Mouse buttons 4 and 5 alone save without Allow risky keys in the mini keyboard checks below.
    if (await page.click(assign, "Risky keys: hotkey button for LButton")) {
      await waitFor(() => page.eval<boolean>(`!!document.querySelector(".recorder")`), "hotkey recorder");
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.getAttribute("aria-label") === "Manual Setup")`, "Risky keys: Manual Setup tab");
      // The action already has Ctrl + Alt + K, so its modifiers are on: turn them off for the key alone.
      for (const name of ["Shift", "Ctrl", "Win", "Alt"]) {
        const button = `[...document.querySelectorAll(".recorder-manual button")].find(button => button.textContent.trim() === "${name}")`;
        if (await page.eval<boolean>(`${button}?.getAttribute("aria-pressed") === "true" || ${button}?.getAttribute("aria-checked") === "true"`)) await page.click(button, `Risky keys: ${name} off`);
      }
      await pickKey(page, "LButton", "Risky keys");
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => /^(Save|Replace)$/.test(button.textContent.trim()))`, "Risky keys: Save LButton");
      await sleep(300);
      const error = await page.eval<string>(`document.querySelector(".recorder")?.textContent ?? ""`);
      check(/Risky hotkey blocked: LButton alone/.test(error), "Risky keys: the left button alone is blocked and the recorder says why");
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.textContent.trim() === "Cancel")`, "Risky keys: Cancel");
      await sleep(200);
    }

    // Hotkeys page: change the action of a binding, remove a binding, add a new one, and the top stays in place while the list scrolls.
    await openPage(page, "Hotkeys");
    const row = (hotkey: string) => `document.querySelector('.shortcut-row[data-hotkey="${hotkey}"]')`;
    const editorAction = `document.querySelector('.shortcut-editor .ui-dropdown[aria-label="Action"]')`;
    const editorButton = (text: string) => `[...document.querySelectorAll(".shortcut-editor button")].find(button => button.textContent.trim() === "${text}")`;
    const savedText = (hotkey: string) => page.eval<string>(`${row(hotkey)}?.querySelector(".shortcut-label")?.title ?? ""`);
    const target = "#!Up";
    const actionBefore = await page.eval<string>(`${row(target)}?.dataset.actionName ?? ""`);
    if (await page.click(`${row(target)}?.querySelector(".shortcut-change-action")`, "Hotkeys: pencil of Win+Alt+Up")) {
      check(await page.eval<boolean>(`!!${row(target)}?.querySelector(".hotkey-assign") && !!document.querySelector(".window-content .shortcut-editor")`), "Hotkeys: the editor opens in a window and the row stays");
      await page.click(editorAction, "Hotkeys: action dropdown");
      const chosen = await chooseOption(page, "Restore all", "Hotkeys: action");
      await page.click(editorButton("Save"), "Hotkeys: Save action");
      await sleep(400);
      const actionAfter = await page.eval<string>(`${row(target)}?.dataset.actionName ?? ""`);
      check(actionAfter && actionAfter !== actionBefore && !(await page.eval<boolean>(`!!document.querySelector(".shortcut-item.is-editing")`)), `Hotkeys: Win+Alt+Up gets another action (${actionBefore} to ${actionAfter}, chosen "${chosen}")`);
    }
    await checkExclusions(page, row, editorButton);
    await checkWindowLists(page, row);
    await checkActionEditor(page, row, savedText, editorAction, editorButton);
    const removed = "^!+F12";
    if (await page.click(`${row(removed)}?.querySelector(".hotkey-remove")`, "Hotkeys: remove Ctrl+Alt+Shift+F12")) {
      await page.click(`[...document.querySelectorAll("button")].find(button => button.textContent.trim() === "Remove hotkey")`, "Hotkeys: confirm removal");
      await sleep(400);
      check(await page.eval<boolean>(`!${row(removed)}`), "Hotkeys: the removed binding leaves the list");
      check(await page.eval<boolean>(`!!document.activeElement?.matches(".shortcut-row .hotkey-assign")`), `Hotkeys: after a removal the focus is on a neighbor row (${await page.eval<string>(`document.activeElement?.getAttribute("aria-label") ?? document.activeElement?.tagName`)})`);
    }
    const countBefore = await page.eval<number>(`document.querySelectorAll(".shortcut-row").length`);
    if (await page.click(`[...document.querySelectorAll(".hotkeys-toolbar button")].find(button => button.textContent.trim() === "Add hotkey")`, "Hotkeys: Add hotkey")) {
      await page.click(`document.querySelector(".hotkeys-new .ui-dropdown")`, "Hotkeys: action for the new hotkey");
      await chooseOption(page, "Toggle always on top\\s*$", "Hotkeys: new action");
      await recordManual(page, ["Ctrl", "Shift"], "J", "Hotkeys: new hotkey");
      check(await page.eval<boolean>(`!!document.querySelector(".shortcut-item.is-editing") && !!document.activeElement?.closest(".shortcut-editor")`), "Hotkeys: the editor of the new hotkey opens and takes the focus");
      await page.click(editorButton("Cancel"), "Hotkeys: close the editor of the new hotkey");
      const added = await page.eval<number>(`document.querySelectorAll(".shortcut-row").length`);
      check(added === countBefore + 1 && await page.eval<boolean>(`[...document.querySelectorAll(".shortcut-row")].some(row => /^[\\^+]{2}j$/i.test(row.dataset.hotkey ?? "") && row.dataset.actionName === "ToggleWindowOnTop")`), `Hotkeys: Add hotkey adds one binding (${countBefore} to ${added})`);
    }
    // Plugin page: "+ hotkey" after the hotkeys of an action adds one more and keeps the others; after a removal the focus stays on that action.
    await openPage(page, "Window Manager");
    const actionRow = `document.querySelector('.action-row[data-action-name="ToggleWindowOnTop"]')`;
    const keysOf = () => page.eval<string[]>(`[...${actionRow}?.querySelectorAll(".hotkey-control[data-hotkey]") ?? []].map(control => control.dataset.hotkey)`);
    const keysBefore = await keysOf();
    if (await page.click(`[...${actionRow}?.querySelectorAll(".hotkey-control:not([data-hotkey]) .hotkey-assign") ?? []].at(-1)`, "Window Manager: + hotkey")) {
      await recordManual(page, ["Ctrl", "Shift"], "L", "Window Manager: another hotkey");
      const keysAfter = await keysOf();
      check(keysAfter.length === keysBefore.length + 1 && keysBefore.every(key => keysAfter.includes(key)), `Window Manager: + hotkey adds one and keeps the others (${keysBefore.join(", ")} to ${keysAfter.join(", ")})`);
      const added = keysAfter.find(key => !keysBefore.includes(key)) ?? "";
      // As in Rachana, the crosses show after the pencil of the action.
      check(!(await page.eval<boolean>(`!!${actionRow}?.querySelector(".hotkey-remove")`)), "Window Manager: the remove crosses are hidden until the pencil is pressed");
      await page.click(`${actionRow}?.querySelector(".action-remove-mode")`, "Window Manager: pencil");
      if (added && await page.click(`${actionRow}?.querySelector('.hotkey-control[data-hotkey="${added}"] .hotkey-remove')`, "Window Manager: remove the added hotkey")) {
        await page.click(`[...document.querySelectorAll("button")].find(button => button.textContent.trim() === "Remove hotkey")`, "Window Manager: confirm removal");
        await sleep(400);
        check(await page.eval<boolean>(`!!document.activeElement?.closest('.action-row[data-action-name="ToggleWindowOnTop"]')`), "Window Manager: after a removal the focus stays on the action");
      }
    }
    await checkPluginEditor(page);
    await checkAutomationAction(page);
    await checkWindowColors(page);
    await checkChoices(page);
    await checkLayoutRules(page);
    // A long page in a short window: the page title stays at the top.
    await checkCorners(page);
    await checkFeedback(page);
    await openPage(page, "General");
    await checkTrayEditor(page);
    await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 240, deviceScaleFactor: 1, mobile: false });
    await sleep(200);
    const title = await page.eval<{ scrolled: number; top: number; content: number }>(`(() => { const content = document.querySelector(".settings-content"); content.scrollTop = content.scrollHeight; const top = content.querySelector(":scope > .page-header").getBoundingClientRect().top; return { scrolled: content.scrollTop, top, content: content.getBoundingClientRect().top }; })()`);
    check(title.scrolled > 0 && Math.abs(title.top - title.content) < 2, `General: the page title stays at the top while the page scrolls (scrolled ${title.scrolled}, top ${title.top.toFixed(1)}, content ${title.content.toFixed(1)})`);
    await page.eval(`document.querySelector(".settings-content").scrollTop = 0`);
    await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 800, deviceScaleFactor: 1, mobile: false });
    await openPage(page, "Hotkeys");

    // A short window, so the list scrolls under the fixed top.
    await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 240, deviceScaleFactor: 1, mobile: false });
    await sleep(200);
    const pinned = await page.eval<{ scrolled: number; top: number; content: number }>(`(() => { const content = document.querySelector(".settings-content"); content.scrollTop = content.scrollHeight; const top = document.querySelector(".hotkeys-top").getBoundingClientRect().top; return { scrolled: content.scrollTop, top, content: content.getBoundingClientRect().top }; })()`);
    check(pinned.scrolled > 0 && Math.abs(pinned.top - pinned.content) < 2, `Hotkeys: the top stays in place while the list scrolls (scrolled ${pinned.scrolled}, top ${pinned.top.toFixed(1)}, content ${pinned.content.toFixed(1)})`);
    await page.eval(`document.querySelector(".settings-content").scrollTop = 0`);
    await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 800, deviceScaleFactor: 1, mobile: false });
    await sleep(200);

    // Mini keyboard in Manual Setup: mouse buttons 4 and 5, F24 and NumPad keys with NumLock off; arrow keys move between keys; a custom combination.
    await openPage(page, "Window Manager");
    const pickerRow = `document.querySelector(".action-row")`;
    const addOn = `[...${pickerRow}?.querySelectorAll(".hotkey-control:not([data-hotkey]) .hotkey-assign") ?? []].at(-1)`;
    for (const [modifiers, key, expected] of [[["Ctrl"], "XButton1", "^XButton1"], [[], "XButton2", "XButton2"], [["Shift"], "F24", "+F24"], [[], "NumpadEnd", "NumpadEnd"], [[], "XButton1", "XButton1"]] as [string[], string, string][]) {
      if (!(await page.click(addOn, `Mini keyboard: + hotkey for ${expected}`))) continue;
      await recordManual(page, modifiers, key, `Mini keyboard ${expected}`);
      check(await page.eval<boolean>(`!!${pickerRow}?.querySelector('.hotkey-control[data-hotkey="${expected}"]')`), `Mini keyboard: ${expected} is saved on the action`);
    }
    if (await page.click(addOn, "Mini keyboard: + hotkey for keyboard checks")) {
      await waitFor(() => page.eval<boolean>(`!!document.querySelector(".recorder")`), "hotkey recorder").catch(() => undefined);
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.getAttribute("aria-label") === "Manual Setup")`, "Mini keyboard: Manual Setup tab");
      await pickKey(page, "G", "Mini keyboard arrows");
      for (const [arrow, code, expected] of [["ArrowRight", 39, "H"], ["ArrowUp", 38, "Y"], ["ArrowLeft", 37, "T"], ["ArrowDown", 40, "G"]] as [string, number, string][]) {
        await page.send("Input.dispatchKeyEvent", { type: "rawKeyDown", key: arrow, code: arrow, windowsVirtualKeyCode: code });
        await page.send("Input.dispatchKeyEvent", { type: "keyUp", key: arrow, code: arrow, windowsVirtualKeyCode: code });
        await sleep(80);
        const focused = await page.eval<string>(`document.activeElement?.dataset?.key ?? ""`);
        check(focused === expected, `Mini keyboard: ${arrow} moves to ${expected} (${focused})`);
      }
      const label = await page.eval<string>(`document.querySelector('[data-key-picker] button[data-key="XButton1"]')?.getAttribute("aria-label") ?? (document.querySelector('[data-key-picker] button[data-key="G"]')?.getAttribute("aria-label") ?? "")`);
      check(label !== "", `Mini keyboard: keys have names for screen readers (${label})`);
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.textContent.trim() === "Custom modifier")`, "Mini keyboard: Custom modifier");
      await pickKey(page, "CapsLock", "Mini keyboard held key", false);
      await pickKey(page, "W", "Mini keyboard second key");
      const shown = await page.eval<string>(`document.querySelector(".display-keys")?.getAttribute("aria-label") ?? ""`);
      check(/Caps\s?Lock & W/i.test(shown), `Mini keyboard: a custom combination shows CapsLock & W ("${shown}")`);
      await page.click(`[...document.querySelectorAll(".recorder button")].find(button => button.textContent.trim() === "Cancel")`, "Mini keyboard: Cancel");
      await sleep(300);
    }

    // Search by key: the title bar button reads a combination; the exact one comes first, then the same key with other modifiers.
    const pressF24 = async (modifiers: number) => {
      await page.send("Input.dispatchKeyEvent", { type: "rawKeyDown", key: "F24", code: "F24", windowsVirtualKeyCode: 135, modifiers });
      await page.send("Input.dispatchKeyEvent", { type: "keyUp", key: "F24", code: "F24", windowsVirtualKeyCode: 135, modifiers });
      await sleep(200);
    };
    if (await page.click(`document.querySelector('button[aria-label="Search by key"]')`, "Search by key button")) {
      check(await page.eval<boolean>(`!!document.querySelector("[data-key-search]")`), "Search by key: the popup opens and waits for keys");
      await pressF24(0);
      const first = await page.eval<{ match: string; text: string } | null>(`(() => { const row = document.querySelector(".key-search-result"); return row ? { match: row.dataset.match, text: row.textContent } : null; })()`);
      check(first?.match === "3" && /Switch workspace/i.test(first.text), `Search by key: F24 lists the exact binding first (${JSON.stringify(first)})`);
      await page.click(`[...document.querySelectorAll("[data-key-search] button")].find(button => button.textContent.trim() === "Press other keys")`, "Search by key: Press other keys");
      await pressF24(2);
      const other = await page.eval<string>(`document.querySelector(".key-search-result")?.dataset.match ?? ""`);
      check(other === "2", `Search by key: Ctrl+F24 finds F24 as the same key with other modifiers (match ${other})`);
      const resultText = await page.eval<string>(`document.querySelector(".key-search-result")?.textContent ?? ""`);
      await page.click(`document.querySelector(".key-search-result")`, "Search by key: open the result");
      await sleep(300);
      check(await page.eval<boolean>(`!document.querySelector("[data-key-search]") && !!document.querySelector(".settings-content h1")?.textContent?.trim() && ${JSON.stringify(resultText)}.includes(document.querySelector(".settings-content h1").textContent.trim())`), "Search by key: a click on a result closes the popup and opens its page");
    }

    // Swap Buttons Handler rules: a preset, a rule from the mini keyboard, an error that blocks Save, the left/right preset behind a confirmation, and Save.
    if (await openPage(page, "Swap Buttons Handler")) {
      const rows = `document.querySelectorAll(".swap-rule")`;
      const tool = (pattern: string) => `[...document.querySelectorAll(".swap-tools button")].find(button => /${pattern}/.test(button.textContent))`;
      await waitFor(() => page.eval<boolean>(`!!document.querySelector(".swap-panel") && !document.querySelector(".swap-panel[aria-busy=true]")`), "swap rules panel");
      check(await page.eval<boolean>(`/No rules/.test(document.querySelector(".swap-panel .empty")?.textContent ?? "")`), "Swap rules: no rules by default");
      await page.click(tool("4 and 5"), "Swap rules: preset buttons 4 and 5");
      check(await page.eval<string>(`[...document.querySelectorAll(".swap-rule .key-button")].map(button => button.textContent.trim()).join(" ")`) === "Mouse Button 4 Mouse Button 5", "Swap rules: the preset swaps mouse buttons 4 and 5");
      await page.click(tool("Add rule"), "Swap rules: add a rule");
      check(await page.eval<boolean>(`!!document.querySelector('.swap-rule[data-rule="1"] [data-key-picker]')`), "Swap rules: a new rule opens the mini keyboard for its first key");
      const pickSwapKey = async (key: string, group: string) => {
        await page.click(`[...document.querySelectorAll('.swap-rule [data-key-picker] button')].find(button => button.textContent.trim() === "${group}" && !button.dataset.key)`, `Swap rules: key group ${group}`);
        await page.click(`document.querySelector('.swap-rule [data-key-picker] button[data-key="${key}"]')`, `Swap rules: key ${key}`);
        await sleep(150);
      };
      await pickSwapKey("XButton1", "Mouse");
      check(await page.eval<boolean>(`/Choose what the key sends/.test(document.querySelector('.swap-rule[data-rule="1"]')?.textContent ?? "")`), "Swap rules: a rule without its second key says what is missing");
      await pickSwapKey("F13", "F1-F24");
      check(await page.eval<boolean>(`!document.querySelector('.swap-rule[data-rule="1"] [data-key-picker]')`), "Swap rules: the keyboard closes after the second key");
      check(await page.eval<boolean>(`/already changed by rule 1/.test(document.querySelector('.swap-rule[data-rule="1"]')?.textContent ?? "")`), "Swap rules: a second rule on button 4 shows a conflict");
      await page.click(`document.querySelector(".swap-footer .save-button")`, "Swap rules: Save with a conflict");
      await sleep(200);
      check(await page.eval<boolean>(`/Nothing was saved/.test(document.querySelector(".swap-message")?.textContent ?? "")`), "Swap rules: Save with an error saves nothing and says why");
      await page.click(`document.querySelector('[aria-label="Remove rule 2"]')`, "Swap rules: remove the conflicting rule");
      await page.click(tool("left and right"), "Swap rules: preset left and right");
      check(await page.eval<number>(`${rows}.length`) === 1, "Swap rules: the left/right preset waits for the confirmation");
      await page.click(`[...document.querySelectorAll("button")].find(button => button.textContent.trim() === "Cancel" && !button.closest(".swap-panel"))`, "Swap rules: cancel the left/right confirmation");
      await sleep(150);
      check(await page.eval<number>(`${rows}.length`) === 1, "Swap rules: Cancel adds no left/right rule");
      await page.click(`document.querySelector(".swap-footer .save-button")`, "Swap rules: Save");
      await waitFor(() => page.eval<boolean>(`/Rules saved/.test(document.querySelector(".swap-message")?.textContent ?? "")`), "swap rules saved");
      check(await page.eval<boolean>(`document.querySelector(".swap-footer .save-button")?.disabled === true`), "Swap rules: Save is off after a save without changes");
    }
    // Metrics history on the Metrics Logger page, with the example history of src/metrics/examples.ts (a 10 hour gap 20 to 30 hours ago).
    if (await openPage(page, "Metrics Logger")) {
      await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".metrics-panel .metrics-chart").length === 2 && !document.querySelector(".metrics-panel [aria-busy=true]")`), "metrics overview charts");
      check(await page.eval<boolean>(`document.querySelector('.metrics-panel [role="tab"][aria-selected="true"]')?.textContent.trim() === "Overview"`), "Metrics: Overview is the first tab");
      check(await page.eval<boolean>(`[...document.querySelectorAll(".period-step button")].at(-1).disabled`), "Metrics: Next is off for the current day");
      const topWriter = await page.eval<string>(`document.querySelectorAll(".top-list")[1]?.querySelector(".app-link")?.textContent.trim() ?? ""`);
      check(topWriter === "backup-agent.exe", `Metrics: the program that writes most is first in Most written (${topWriter})`);
      // Gaps: an hour without data is a break in the line, never a point at zero.
      const today = await page.eval<string>(`document.querySelector(".chart-summary").textContent`);
      await page.click(`document.querySelector('.period-step button[aria-label="Previous day"]')`, "Metrics: Previous day");
      await waitFor(() => page.eval<boolean>(`!document.querySelector(".metrics-panel [aria-busy=true]")`), "metrics of the previous day");
      const yesterday = await page.eval<string>(`document.querySelector(".chart-summary").textContent`);
      const hoursOf = (text: string) => (/(\d+) of (\d+) hours have data/.exec(text) ?? []).slice(1).map(Number);
      const [todayKnown = 0] = hoursOf(today);
      const [yesterdayKnown = 0, yesterdayAll = 0] = hoursOf(yesterday);
      const hoursSinceMidnight = new Date().getHours() + 1;
      check(todayKnown < hoursSinceMidnight || yesterdayKnown < yesterdayAll, `Metrics: the hours of the gap have no data (today ${today}; yesterday ${yesterday})`);
      const zeroPoints = await page.eval<number>(`(() => { const svg = document.querySelector(".metrics-chart svg"); const base = Number(svg.querySelector("line.grid").getAttribute("y1")); return [...svg.querySelectorAll("path.line")].flatMap(path => [...(path.getAttribute("d") ?? "").matchAll(/[ML][0-9.]+,([0-9.]+)/g)]).filter(match => Math.abs(Number(match[1]) - base) < 0.5).length; })()`);
      check(zeroPoints === 0, `Metrics: no line drops to zero in a gap (${zeroPoints})`);
      check(await page.eval<boolean>(`[...document.querySelectorAll(".period-step button")].some(button => button.textContent.trim() === "Today")`), "Metrics: Today shows after Previous");
      await page.click(`[...document.querySelectorAll(".period-step button")].find(button => button.textContent.trim() === "Today")`, "Metrics: Today");
      // The hour cursor from the keyboard: the status line reads the values of the hour.
      await page.eval(`document.querySelector(".metrics-chart svg").focus()`);
      await page.key("End", "End", 35);
      // The values go to the tooltip, one line each, and to the hidden status line; the summary under the chart stays.
      const tip = await page.eval<string>(`document.querySelector(".metrics-chart .hidden-live").textContent`);
      const tipLines = await page.eval<number>(`document.querySelectorAll(".chart-tip .tip-row").length`);
      const summaryNow = await page.eval<string>(`document.querySelector(".chart-summary").textContent`);
      check(/Average/.test(tip) && /Peak/.test(tip) && tipLines === 2 && summaryNow === today && !/Peak/.test(summaryNow), `Metrics: End moves the hour cursor and shows the values in the tooltip only (${tip}; ${tipLines} lines)`);
      check(await page.eval<boolean>(`document.querySelectorAll(".chart-summary b").length >= 2`), "Metrics: the values in the summary are bold");
      await page.key("Escape", "Escape", 27);
      // Programs: sort, filter, and the history of one program.
      await page.click(`[...document.querySelectorAll('.metrics-panel [role="tab"]')].find(tab => tab.textContent.trim() === "Programs")`, "Metrics: Programs tab");
      await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".programs-table .ui-table-row").length === 5`), "programs table rows");
      await page.click(`[...document.querySelectorAll(".programs-table .ui-table-header button")].find(button => /Write I\\/O/.test(button.textContent))`, "Metrics: sort by Write I/O");
      await sleep(400);
      const firstProgram = await page.eval<string>(`document.querySelector(".programs-table .ui-table-row .app-link")?.textContent.trim() ?? ""`);
      check(firstProgram === "backup-agent.exe", `Metrics: sorting by Write I/O puts the biggest writer first (${firstProgram})`);
      await page.click(`document.querySelector(".program-search")`, "Metrics: program filter");
      await page.send("Input.insertText", { text: "edge" });
      await sleep(200);
      const filtered = await page.eval<string[]>(`[...document.querySelectorAll(".programs-table .ui-table-row .app-link")].map(link => link.textContent.trim())`);
      check(filtered.length === 1 && filtered[0] === "msedge.exe", `Metrics: the filter matches the path (${filtered.join(", ")})`);
      await page.click(`document.querySelector(".programs-table .ui-table-row .app-link")`, "Metrics: open msedge.exe");
      await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".metrics-panel .metrics-chart").length === 3 && /msedge\\.exe$/.test(document.querySelector(".app-title")?.textContent ?? "")`), "program history charts");
      check(await page.eval<boolean>(`/written in this period/.test(document.querySelectorAll(".chart-summary")[2].textContent)`), "Metrics: the program history shows its writes");
      await page.click(`[...document.querySelectorAll(".app-head button")].find(button => /All programs/.test(button.textContent))`, "Metrics: back to all programs");
      // Drives: one card per drive with wear, spare, temperature and writes.
      await page.click(`[...document.querySelectorAll('.metrics-panel [role="tab"]')].find(tab => tab.textContent.trim() === "Drives")`, "Metrics: Drives tab");
      // Two drives with history and the USB stick of src/metrics/examples.ts that has none; the volumes come by serial number.
      await waitFor(() => page.eval<boolean>(`document.querySelectorAll(".drive-card").length === 3 && !!document.querySelector(".drive-card .volume")`), "drive cards");
      const titles = await page.eval<string[]>(`[...document.querySelectorAll(".drive-card .drive-title")].map(title => title.textContent.trim())`);
      check(titles[0] === "C:" && titles[1] === "D:  E:" && titles[2] === "F:" && /System/.test(await page.eval<string>(`document.querySelector(".drive-card .volume-label")?.textContent ?? ""`)), `Metrics: drive cards are named by their volumes (${titles.join(" | ")})`);
      const volume = await page.eval<string>(`document.querySelector(".drive-card .volume-numbers")?.textContent ?? ""`);
      check(volume === "312 GB free of 999 GB", `Metrics: a volume shows free and total space (${volume})`);
      check(await page.eval<boolean>(`document.querySelector(".drive-card .volume-bar")?.getAttribute("aria-valuenow") === "69" && /Disk 1 TB · NVMe · Example NVMe 1TB · EX0001/.test(document.querySelector(".drive-card .drive-line")?.textContent ?? "")`), "Metrics: the used bar and the disk line with size, bus, model and serial");
      check(await page.eval<boolean>(`/partition without a letter/.test(document.querySelector(".drive-card").textContent) && /No SMART history/.test(document.querySelectorAll(".drive-card")[2].textContent) && /G:/.test(document.querySelector(".program-volumes")?.textContent ?? "")`), "Metrics: hidden partitions, a disk without history and drives of programs are shown");
      const drive = await page.eval<Record<string, string>>(`Object.fromEntries([...document.querySelector(".drive-card").querySelectorAll("dl > div")].map(row => [row.querySelector("dt").textContent, row.querySelector("dd").textContent]))`);
      check(drive["Wear"] === "3 % used" && drive["Spare"] === "99 % left" && drive["Written per day"] !== "-" && /TB/.test(drive["Written in total"] ?? ""), `Metrics: a drive card shows wear, spare and writes (${JSON.stringify(drive)})`);
      // The tabs work from the keyboard.
      await page.eval(`document.querySelector('.metrics-panel [role="tab"][aria-selected="true"]').focus()`);
      await page.key("ArrowRight", "ArrowRight", 39);
      check(await page.eval<boolean>(`document.activeElement?.getAttribute("role") === "tab" && document.activeElement.textContent.trim() === "Overview" && document.activeElement.getAttribute("aria-selected") === "true"`), "Metrics: ArrowRight on the last tab goes to Overview");
      const overflow = await page.eval<number>(`document.querySelector(".metrics-panel").scrollWidth - document.querySelector(".metrics-panel").clientWidth`);
      check(overflow <= 1, `Metrics: the panel fits the window width (overflow ${overflow}px)`);
    }

    // Search: Ctrl+K focuses the search box.
    await page.send("Input.dispatchKeyEvent", { type: "rawKeyDown", key: "k", code: "KeyK", windowsVirtualKeyCode: 75, modifiers: 2 });
    await page.send("Input.dispatchKeyEvent", { type: "keyUp", key: "k", code: "KeyK", windowsVirtualKeyCode: 75, modifiers: 2 });
    await sleep(150);
    check(await page.eval<boolean>(`document.activeElement?.matches("input") && /search/i.test(document.activeElement.getAttribute("placeholder") ?? document.activeElement.getAttribute("aria-label") ?? "")`), "Ctrl+K focuses the search box");
    await press(page, "Escape");

    const fill = await page.eval<{ window: number; viewport: number }>(`({ window: document.querySelector(".settings-window").getBoundingClientRect().height, viewport: innerHeight })`);
    check(Math.abs(fill.window - fill.viewport) < 2, `the window fills the WebView height (${fill.window.toFixed(1)} of ${fill.viewport})`);
    check(consoleErrors.length === 0, `no console errors (${consoleErrors.length}): ${consoleErrors.slice(0, 5).join(" | ")}`);
  });
}

main().catch(error => { console.error(error); process.exit(1); });
