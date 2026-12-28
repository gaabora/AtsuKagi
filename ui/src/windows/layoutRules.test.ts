import { describe, expect, test } from "bun:test";
import { addLayoutRule, readLayoutRules, writeLayoutRules } from "./layoutRules";

const telegram = { window: "exe:Telegram.exe", layout: "RUS" };

describe("layout rules", () => {
  test("only complete rules are read", () => {
    expect(readLayoutRules('[{"window":"exe:Telegram.exe","layout":"RUS"},{"window":"exe:a.exe"},7,null]')).toEqual([telegram]);
    expect(["", undefined, "{", "{}", "[]"].map(readLayoutRules)).toEqual([[], [], [], [], []]);
  });

  test("the saved text has only ASCII letters and reads back the same", () => {
    const rules = [telegram, { window: "title:Чат", layout: "RUS" }];
    expect(writeLayoutRules(rules)).toBe('[{"window":"exe:Telegram.exe","layout":"RUS"},{"window":"title:\\u0427\\u0430\\u0442","layout":"RUS"}]');
    expect(readLayoutRules(writeLayoutRules(rules))).toEqual(rules);
  });

  test("a window gets one rule", () => {
    expect(addLayoutRule([], "exe:Telegram.exe", ["ENG", "RUS"])).toEqual([telegram]);
    expect(addLayoutRule([{ window: "exe:Code.exe", layout: "ENG" }], "exe:a.exe", ["ENG", "RUS"])[1]).toEqual({ window: "exe:a.exe", layout: "ENG" });
    expect(addLayoutRule([telegram], "exe:telegram.exe", ["ENG"])).toEqual([telegram]);
    expect(addLayoutRule([], "exe:a.exe", [])).toEqual([]);
  });
});
