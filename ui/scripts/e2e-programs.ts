// End-to-end check of the Programs page with invented programs: the marks of a move along the column, Esc, Shift, Ctrl+Z, the filter, the short names, the use, the rules and the folders.
// Run: bun scripts/e2e-programs.ts. HARIBOL_UI_E2E_SHOTS=<folder> writes pictures, HARIBOL_UI_E2E_ZOOM=0.85 runs it at that UI Scale.
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { check, consoleErrors, inEdge, press, sleep, waitFor, type Page } from "./edge-page.ts";

const PORT = Number(process.env.HARIBOL_UI_E2E_PROGRAMS_PORT || 3234);
const DEBUG_PORT = Number(process.env.HARIBOL_UI_E2E_PROGRAMS_DEBUG_PORT || 9344);
const ZOOM = Number(process.env.HARIBOL_UI_E2E_ZOOM || 1);
const SHOTS = process.env.HARIBOL_UI_E2E_SHOTS;

async function shot(page: Page, name: string): Promise<void> {
  if (!SHOTS) return;
  mkdirSync(SHOTS, { recursive: true });
  const { data } = await page.send("Page.captureScreenshot", { format: "png" });
  writeFileSync(join(SHOTS, `${name}.png`), Buffer.from(data, "base64"));
}

const mouse = (page: Page, type: string, point: { x: number; y: number }, more: Record<string, unknown> = {}) => page.send("Input.dispatchMouseEvent", { type, x: point.x, y: point.y, button: "left", buttons: type === "mouseReleased" ? 0 : 1, clickCount: 1, ...more });
const checkbox = (row: number) => `document.querySelector('[data-row="${row}"] [data-mark]')`;
/** The marks of the first rows, "1" for shown. */
const marks = (page: Page, count: number) => page.eval<string>(`[...Array(${count}).keys()].map(row => ${"document.querySelector(`[data-row=\"${row}\"] [data-mark]`)"}?.getAttribute("aria-checked") === "true" ? "1" : "0").join("")`);
const point = (page: Page, row: number) => page.eval<{ x: number; y: number }>(`(() => { const box = ${checkbox(row)}.getBoundingClientRect(); return { x: box.left + box.width / 2, y: box.top + box.height / 2 }; })()`);
const countText = (page: Page) => page.eval<string>(`document.querySelector(".table-count").textContent.trim()`);
const byText = (text: string) => `[...document.querySelectorAll("main button")].find(item => item.textContent.trim() === ${JSON.stringify(text)})`;
const type = async (page: Page, selector: string, text: string) => {
  await page.eval(`(() => { const input = document.querySelector(${JSON.stringify(selector)}); input.focus(); input.value = ${JSON.stringify(text)}; input.dispatchEvent(new Event("input", { bubbles: true })); })()`);
  await sleep(350);
};
const undo = async (page: Page) => {
  await page.eval(`document.activeElement?.blur()`);
  await page.send("Input.dispatchKeyEvent", { type: "rawKeyDown", key: "z", code: "KeyZ", windowsVirtualKeyCode: 90, modifiers: 2 });
  await page.send("Input.dispatchKeyEvent", { type: "keyUp", key: "z", code: "KeyZ", windowsVirtualKeyCode: 90, modifiers: 2 });
  await sleep(150);
};

await inEdge(PORT, DEBUG_PORT, async page => {
  await page.send("Page.navigate", { url: `http://127.0.0.1:${PORT}/?scenario=default` });
  await waitFor(() => page.eval<boolean>(`!!document.querySelector(".nav-item")`), "the settings page");
  if (ZOOM !== 1) await page.eval(`(() => { const root = document.documentElement; root.style.zoom = "${ZOOM}"; root.style.setProperty("--settings-zoom", "${ZOOM}"); })()`);
  await page.click(`[...document.querySelectorAll(".nav-item")].find(item => item.textContent.trim() === "Programs")`, "Programs in the navigation");
  await waitFor(() => page.eval<boolean>(`!!document.querySelector("[data-row]")`), "the rows");
  check(/reading/.test(await countText(page)), "the page says that it reads");
  await waitFor(async () => !/reading/.test(await countText(page)), "the end of the reading");
  await shot(page, "programs-1-top");
  const drawn = await page.eval<{ rows: number; all: number }>(`({ rows: document.querySelectorAll("[data-row]").length, all: Number(document.querySelector(".table-view").getAttribute("aria-rowcount")) })`);
  check(drawn.all > 1200 && drawn.rows < 60, `only the rows on the screen are drawn (${drawn.rows} of ${drawn.all})`);
  await page.eval(`document.querySelector(".table-view").scrollIntoView({ block: "end" })`);
  await sleep(300);
  check(await page.eval<boolean>(`document.querySelectorAll(".program-icon img").length > 5`), "the rows on the screen have icons");
  check(await page.eval<boolean>(`[...document.querySelectorAll("[data-mark]")].every(mark => !mark.textContent.trim() && mark.getAttribute("aria-label"))`), "a checkbox draws no text and has a name");
  await shot(page, "programs-2-table");

  // One click, then a move over five rows and back over one.
  const first = await marks(page, 8);
  check(first === "11111111", `the first rows show (${first})`);
  await page.click(checkbox(1), "one checkbox");
  check(await marks(page, 8) === "10111111", `one click changes one row (${await marks(page, 8)})`);
  await undo(page);
  check(await marks(page, 8) === first, "Ctrl+Z takes the click back");
  await mouse(page, "mousePressed", await point(page, 1));
  for (const row of [2, 4, 6, 5]) await mouse(page, "mouseMoved", await point(page, row));
  await sleep(60);
  check(await marks(page, 8) === "10000011", `the marks follow the move (${await marks(page, 8)})`);
  await shot(page, "programs-3-drag");
  await mouse(page, "mouseReleased", await point(page, 5));
  await sleep(150);
  check(await marks(page, 8) === "10000011", `the move is saved (${await marks(page, 8)})`);
  await undo(page);
  check(await marks(page, 8) === first, `Ctrl+Z takes the whole move back (${await marks(page, 8)})`);

  // Esc in the middle of a move.
  await mouse(page, "mousePressed", await point(page, 0));
  await mouse(page, "mouseMoved", await point(page, 3));
  await press(page, "Escape");
  check(await marks(page, 8) === first, `Esc cancels the move (${await marks(page, 8)})`);
  await mouse(page, "mouseReleased", await point(page, 3));
  await sleep(100);
  check(await marks(page, 8) === first, "a release after Esc changes nothing");

  // Shift + click gives the rows between the value of the last one.
  await page.click(checkbox(2), "the first row of the range");
  const end = await point(page, 5);
  await mouse(page, "mousePressed", end, { modifiers: 8 });
  await mouse(page, "mouseReleased", end, { modifiers: 8 });
  await sleep(150);
  check(await marks(page, 8) === "11000011", `Shift + click marks a range (${await marks(page, 8)})`);
  await undo(page);
  await undo(page);
  check(await marks(page, 8) === first, "two steps back");

  // At the edge the table scrolls, and the rows that passed are marked too.
  await mouse(page, "mousePressed", await point(page, 1));
  const bottom = await page.eval<{ x: number; y: number }>(`(() => { const box = document.querySelector(".table-view").getBoundingClientRect(); return { x: box.left + 30, y: box.bottom - 3 }; })()`);
  await mouse(page, "mouseMoved", bottom);
  await sleep(700);
  await mouse(page, "mouseReleased", bottom);
  await sleep(200);
  const scrolled = await page.eval<number>(`document.querySelector(".table-view").scrollTop`);
  check(scrolled > 200, `the table scrolls at its edge (${scrolled})`);
  const lastRow = await page.eval<string>(`[...document.querySelectorAll("[data-row]")].filter(row => row.getBoundingClientRect().bottom <= document.querySelector(".table-view").getBoundingClientRect().bottom - 40).at(-1).querySelector(".program-why").textContent.trim()`);
  check(lastRow === "your mark", `the rows that scrolled in are marked (${lastRow})`);
  await undo(page);

  // The keyboard.
  await page.eval(`document.querySelector(".table-view").scrollTop = 0`);
  await sleep(100);
  await page.eval(`${checkbox(0)}.focus()`);
  await press(page, "ArrowDown");
  await page.send("Input.dispatchKeyEvent", { type: "keyDown", key: " ", code: "Space", windowsVirtualKeyCode: 32, text: " " });
  await page.send("Input.dispatchKeyEvent", { type: "keyUp", key: " ", code: "Space", windowsVirtualKeyCode: 32 });
  await sleep(150);
  check(await marks(page, 4) === "1011", `the arrow and Space change the next row (${await marks(page, 4)})`);
  await page.click(`document.querySelector('[data-row="1"] .program-why button')`, "remove the mark");
  check(await marks(page, 4) === "1111" && await page.eval<boolean>(`!document.querySelector('[data-row="1"] .program-why button')`), "without the mark the rules decide again");

  // Only the found rows change.
  await type(page, ".table-search input", "tools unins");
  const found = await countText(page);
  check(/^30 found/.test(found) && /^0+$/.test(await marks(page, 5)), `the search finds the hidden uninstallers (${found})`);
  await page.click(byText("shown"), "the filter shown");
  check(await page.eval<boolean>(`!document.querySelector("[data-row]")`), "the filter shown has none of them");
  await page.click(byText("all"), "the filter all");
  await type(page, ".table-search input", "");

  // Short names: Enter saves, a taken name says whose it is, Esc brings the saved ones back, a row that leaves the screen is saved.
  await page.eval(`document.querySelector(".table-view").scrollTop = 0`);
  await sleep(150);
  const names = (row: number) => page.eval<string>(`document.querySelector('[data-row="${row}"] [data-names]').value`);
  const write = async (row: number, text: string) => {
    await page.click(`document.querySelector('[data-row="${row}"] [data-names]')`, "the short names");
    await page.eval(`document.activeElement.select()`);
    await page.send("Input.insertText", { text });
  };
  const nameProblem = () => page.eval<string>(`document.querySelector(".programs-table .programs-error")?.textContent ?? ""`);
  await write(1, "no  nt");
  await press(page, "Enter");
  await sleep(150);
  check(await names(1) === "no, nt", `Enter saves the names (${await names(1)})`);
  await write(2, "pt");
  await press(page, "Enter");
  await sleep(150);
  check(/^pt is a short name of Paint already/.test(await nameProblem()) && await names(2) === "pt", `a taken name says whose it is (${await nameProblem()})`);
  await shot(page, "programs-9-names");
  await page.eval(`document.querySelector('[data-row="2"] [data-names]').focus()`);
  await press(page, "Escape");
  check(await names(2) === "" && await nameProblem() === "", "Esc brings the saved names back");
  await write(3, "view");
  await page.eval(`document.querySelector(".table-view").scrollTop = 4000`);
  await sleep(250);
  await page.eval(`document.querySelector(".table-view").scrollTop = 0`);
  await sleep(250);
  check(await names(3) === "view", "names in a row that leaves the screen are saved");
  await type(page, ".table-search input", "view");
  check(/^\d+ found/.test(await countText(page)) && await names(0) === "view", "the search of the table finds a short name");
  await type(page, ".table-search input", "");

  // The use.
  const use = (row: number) => page.eval<string>(`document.querySelector('[data-row="${row}"] .program-use').textContent.trim()`);
  check(await use(0) === "3" && await use(4) === "128", "the table shows how often a program was chosen");
  await page.click(`document.querySelector('[data-row="0"] .program-use button')`, "forget one");
  check(await use(0) === "" && await use(4) === "128", "the use of one program is forgotten");
  const forget = `document.querySelector('.table-top button[aria-label^="Forget"]')`;
  await page.click(forget, "forget all");
  check(await use(4) === "128", "forget all asks first");
  await shot(page, "programs-10-forget");
  await page.click(`[...document.querySelectorAll("button")].find(item => item.textContent.trim() === "Forget")`, "Forget");
  await sleep(150);
  check(await use(4) === "" && await page.eval<boolean>(`${forget}.disabled`), "the use of all programs is forgotten");

  // Rules.
  await page.click(byText("hide help, readme"), "a ready rule");
  await waitFor(() => page.eval<boolean>(`/programs change/.test(document.querySelector(".rule-result")?.textContent ?? "")`), "the preview");
  check(await page.eval<boolean>(`document.querySelectorAll(".rule-rows li").length > 5`), "the preview lists the programs");
  await page.eval(`document.querySelector(".program-rules").scrollIntoView({ block: "start" })`);
  await shot(page, "programs-4-rule");
  await type(page, ".rule-pattern input", "help");
  check(await page.eval<boolean>(`/needs a kind/.test(document.querySelector(".rule-result").textContent) && ${byText("Save")}.disabled`), "a wrong rule shows its problem and cannot be saved");
  await shot(page, "programs-5-problem");
  await type(page, ".rule-pattern input", "name:help");
  await page.click(byText("Save"), "Save");
  const rules = () => page.eval<string>(`[...document.querySelectorAll(".rule-text")].map(rule => rule.textContent).join("|")`);
  check(await rules() === "hide name:unins|hide name:help", `the rule is in the list (${await rules()})`);
  await page.click(`document.querySelector('[data-rule="1"] .rule-up')`, "Move up");
  check(await rules() === "hide name:help|hide name:unins", `the rule moves up (${await rules()})`);

  // Folders.
  await page.click(byText("hide all"), "hide all");
  const [, shown, all] = /(\d+) of (\d+) shown/.exec(await countText(page)) ?? [];
  check(Number(shown) < 20 && Number(all) > 1200, `a folder hides all its programs (${shown} of ${all})`);
  await page.click(byText("Add folder"), "Add folder");
  check(await page.eval<number>(`document.querySelectorAll("[data-folder]").length`) === 2, "a new folder is in the list");
  await page.eval(`document.querySelector("main").scrollTop = 0`);
  await page.send("Emulation.setDeviceMetricsOverride", { width: 820, height: 560, deviceScaleFactor: 1, mobile: false });
  await sleep(300);
  await shot(page, "programs-6-default-size");
  await page.eval(`document.querySelector(".table-view").scrollIntoView({ block: "end" })`);
  await sleep(300);
  await shot(page, "programs-7-default-table");
  check(await page.eval<boolean>(`document.querySelector("main").scrollWidth <= document.querySelector("main").clientWidth`), "nothing is wider than the page at the default size");
  await page.send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "light" }] });
  await sleep(500);
  await shot(page, "programs-8-light");
  check(consoleErrors.length === 0, `no console errors: ${consoleErrors.slice(0, 5).join(" | ")}`);
}).catch(error => { console.error(error); process.exit(1); });
