import { describe, expect, test } from "bun:test";
import PAGE from "../host/action-feedback-example.json";
import { givesWords, isCovered, NEW_RULE, OWN_SOUNDS, readRules, whenWords, writeRule, writeRules, type FeedbackRule } from "./rules";

const label = (name: string) => `<${name}>`;
const rule = (change: Partial<FeedbackRule>): FeedbackRule => ({ ...NEW_RULE, ...change });

describe("feedback rules", () => {
  test("the default of the core reads and writes the same", () => {
    const fields = PAGE.sections.flatMap(section => section.fields as { key: string; default: unknown }[]);
    const text = `${fields.find(field => field.key === "Rules")!.default}`;
    expect(readRules(text)).toEqual([rule({ result: "failed", sound: "failed", show: "tip" })]);
    expect(writeRules(readRules(text))).toBe(text);
    // An empty line in the config means the default, an empty list means no rules.
    expect(readRules("", text)).toHaveLength(1);
    expect(readRules("[]", text)).toEqual([]);
  });

  test("entries that are no rules are left out", () => {
    expect(readRules('[1,null,[],{"result":"maybe"},{"show":"wall"},{"when":"moon"},{"name":"Run"}]')).toEqual([rule({ name: "Run" })]);
    expect(["{", "{}", undefined].map(text => readRules(text))).toEqual([[], [], []]);
  });

  test("the saved text has only ASCII letters and reads back the same", () => {
    const rules = [rule({ name: "Run", sound: "C:\\a\\звук.wav", show: "card", text: "Готово", speak: "{name}" }), rule({ when: "layout", name: "RUS", sound: "low" })];
    expect(writeRules(rules)).toMatch(/^[\x20-\x7e]+$/);
    expect(readRules(writeRules(rules))).toEqual(rules);
    expect(writeRule(rules[1]!)).toBe('{"when":"layout","name":"RUS","sound":"low"}');
  });

  test("a rule has short words for the list", () => {
    expect(whenWords(rule({ result: "failed" }), label)).toBe("Any action, failed");
    expect(whenWords(rule({ name: "Run", result: "on" }), label)).toBe("<Run>, on");
    expect([rule({ when: "layout" }), rule({ when: "layout", name: "RUS" })].map(entry => whenWords(entry, label))).toEqual(["Any layout", "Layout RUS"]);
    expect(givesWords(rule({ sound: "C:\\My Sounds\\bell.wav", show: "tip", speak: "x" }))).toBe("sound bell.wav, tip, voice");
    expect(givesWords(NEW_RULE)).toBe("nothing");
  });

  test("a second rule for the same event never works", () => {
    const rules = [rule({ name: "Run" }), rule({ name: "run" }), rule({ name: "Run", result: "failed" }), rule({ when: "layout", name: "Run" })];
    expect(rules.map((_, idx) => isCovered(rules, idx))).toEqual([false, true, false, false]);
  });

  test("the page and the core know the same sounds", async () => {
    const source = await Bun.file(new URL("../../../native/core/src/sounds.rs", import.meta.url)).text();
    const list = /OWN_SOUNDS: \[&str; \d+\] = \[([^\]]+)\]/.exec(source)![1]!;
    expect(list.split(",").map(name => name.trim().replaceAll('"', ""))).toEqual(OWN_SOUNDS);
  });
});
