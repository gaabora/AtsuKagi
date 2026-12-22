import { expect, test } from "bun:test";
import { MAX_HOURS, appStats, pathHints, periodAverage, driveName, driveStats, fileOf, hourKey, hourSeries, hourValues, periodOf, requestError, sumTotals, writtenPerDay } from "./history";

test("the hour key is whole UTC hours since 1970, as the plugin stores it", () => {
  expect(hourKey(new Date(Date.UTC(2026, 11, 22, 9, 59)))).toBe(499425);
  expect(hourKey(new Date(Date.UTC(2026, 10, 7, 16, 0)))).toBe(498352);
});

test("a day, a week and a month are local and move by whole periods", () => {
  const noon = new Date(2026, 11, 22, 12, 0);
  const day = periodOf("day", noon);
  expect(day.start).toEqual(new Date(2026, 11, 22));
  expect(day.end).toEqual(new Date(2026, 11, 23));
  expect(day.endHour - day.startHour).toBe(24);
  // 22 December 2026 is a Tuesday: the week starts on Monday the 21st.
  const week = periodOf("week", noon);
  expect(week.start).toEqual(new Date(2026, 11, 21));
  expect(week.end).toEqual(new Date(2026, 11, 28));
  expect(periodOf("week", noon, -1).start).toEqual(new Date(2026, 11, 14));
  const month = periodOf("month", noon);
  expect(month.start).toEqual(new Date(2026, 11, 1));
  expect(month.end).toEqual(new Date(2027, 0, 1));
  // Across the year and into a short month.
  expect(periodOf("month", noon, 2).start).toEqual(new Date(2027, 1, 1));
  expect(periodOf("month", noon, 2).end).toEqual(new Date(2027, 2, 1));
  expect(periodOf("day", new Date(2026, 11, 31, 23, 30), 1).start).toEqual(new Date(2027, 0, 1));
  // The longest month still fits one request.
  expect(month.endHour - month.startHour).toBeLessThanOrEqual(MAX_HOURS);
});

test("requests are checked before they reach the database", () => {
  expect(requestError({ kind: "system", startHour: 10, endHour: 34 })).toBe("");
  expect(requestError({ kind: "system", startHour: 10, endHour: 10 })).not.toBe("");
  expect(requestError({ kind: "system", startHour: 0, endHour: MAX_HOURS + 1 })).not.toBe("");
  expect(requestError({ kind: "app", startHour: 0, endHour: 24 })).not.toBe("");
  expect(requestError({ kind: "drop table" as never, startHour: 0, endHour: 24 })).not.toBe("");
});

test("an hour average is total / samples, and an hour without data is a gap, not a zero", () => {
  const rows = [[100, "RAM", 60, 600, 15, 9], [102, "RAM", 30, 600, 30, 20], [100, "Page file", 60, 60, 1, 1]];
  const series = hourSeries(hourValues(rows, "RAM"), 100, 103);
  expect(series).toEqual([{ hour: 100, average: 10, peak: 15, samples: 60, total: 600 }, { hour: 101, average: null, peak: null, samples: 0, total: 0 }, { hour: 102, average: 20, peak: 30, samples: 30, total: 600 }]);
  // The period average is total / samples (1200 / 90), as in the report window, not the mean of the hour averages (15).
  expect(periodAverage(series)).toBeCloseTo(13.333, 3);
  expect(periodAverage(hourSeries(new Map(), 0, 3))).toBeNull();
});

test("written bytes add up and are not averaged", () => {
  const values = hourValues([[1, "Write I/O", 60, 1000, 50, 5], [2, "Write I/O", 10, 500, 90, 9]], "Write I/O");
  expect(sumTotals(values.values())).toBe(1500);
});

test("programs: memory is total / samples over the period, written bytes are the sum", () => {
  const apps = appStats([
    ["c:\\apps\\editor\\editor.exe", "Private RAM", 120, 1200, 30, 5],
    ["c:\\apps\\editor\\editor.exe", "Commit", 120, 2400, 40, 5],
    ["c:\\apps\\editor\\editor.exe", "Write I/O", 118, 5000, 900, 5],
    ["c:\\tools\\quiet.exe", "Private RAM", 10, 50, 7, 1],
  ]);
  expect(apps).toEqual([
    { name: "c:\\apps\\editor\\editor.exe", file: "editor.exe", privateAverage: 10, privatePeak: 30, commitAverage: 20, commitPeak: 40, written: 5000, hours: 5 },
    { name: "c:\\tools\\quiet.exe", file: "quiet.exe", privateAverage: 5, privatePeak: 7, commitAverage: null, commitPeak: null, written: 0, hours: 1 },
  ]);
  expect(fileOf("c:/a/b.exe")).toBe("b.exe");
  const hints = pathHints(["c:\\apps\\claude_1.1\\app\\claude.exe", "c:\\apps\\claude_1.7\\app\\claude.exe", "c:\\tools\\other.exe"]);
  expect(hints.get("c:\\apps\\claude_1.1\\app\\claude.exe")).toBe("claude_1.1\\app");
  expect(hints.get("c:\\apps\\claude_1.7\\app\\claude.exe")).toBe("claude_1.7\\app");
  expect(hints.has("c:\\tools\\other.exe")).toBe(false);
});

test("drives: temperature by hour, written bytes summed, the last state of each metric, and written per day", () => {
  const drives = driveStats(
    [["Disk A [S1]", 10, "Temperature", 12, 480, 45, 41], ["Disk A [S1]", 10, "Host writes", 12, 2400, 400, 100], ["Disk A [S1]", 11, "Host writes", 12, 1200, 300, 50]],
    [["Disk A [S1]", "Endurance used", 22, 11], ["Disk A [S1]", "Spare available", 100, 11]],
  );
  expect(drives.length).toBe(1);
  expect(drives[0]!.temperature.get(10)!.total / drives[0]!.temperature.get(10)!.samples).toBe(40);
  expect(drives[0]!.written).toBe(3600);
  expect(drives[0]!.state.get("Endurance used")).toEqual({ value: 22, hour: 11 });
  expect(writtenPerDay(drives[0]!.writtenHours)).toBe(3600 / 2 * 24);
  expect(writtenPerDay(new Map())).toBeNull();
  expect(driveName("RPFTJ256PDD2MWX [SS0R27339Z1CD95Z27N7]")).toEqual({ model: "RPFTJ256PDD2MWX", serial: "SS0R27339Z1CD95Z27N7" });
});
