// Example metrics history for the browser preview and e2e: the shape of metrics-history.sqlite3, made from the hour number, so every run is the same.
// Data exists for the last 9 days up to now, with a gap of 10 hours (Haribol not running) that starts 30 hours ago.
import type { DriveVolumesReply } from "./drives";
import { METRICS_SQL, hourKey, requestError, type MetricsReply, type MetricsRequest } from "./history";

const GB = 1_000_000_000;
const APPS = [
  ["c:\\program files\\microsoft\\edge\\application\\msedge.exe", 1.9, 2.6, 0.9],
  ["c:\\users\\example\\appdata\\local\\programs\\microsoft vs code\\code.exe", 1.2, 1.6, 0.4],
  ["c:\\apps\\desktopenv\\haribol!\\autohotkey64.exe", 0.08, 0.1, 0.002],
  ["c:\\windows\\explorer.exe", 0.15, 0.2, 0.05],
  ["c:\\program files\\backup\\backup-agent.exe", 0.3, 0.35, 6],
] as const;
const DRIVES = [["Example NVMe 1TB [EX0001]", 41, 3, 99, 512_000_000], ["Example SATA 2TB [EX0002]", 33, 1, 100, 90_000_000]] as const;

/** True for the hours that have data: the last 9 days, without the gap. */
export function exampleHasData(hour: number, now = hourKey(new Date())): boolean {
  return hour <= now && hour > now - 9 * 24 && !(hour <= now - 20 && hour > now - 30);
}

/** A slow wave over the day, so the charts have a shape. */
const wave = (hour: number, size: number) => 1 + size * Math.sin((hour % 24) / 24 * Math.PI * 2);

function hourRows(kind: MetricsRequest["kind"], hour: number, name = ""): unknown[][] {
  const rows: unknown[][] = [];
  if (kind === "system") {
    const ram = 18 * GB * wave(hour, 0.15);
    rows.push([hour, "RAM", 60, ram * 60, ram * 1.12, ram], [hour, "Page file", 60, 0.7 * GB * 60, 0.75 * GB, 0.7 * GB]);
  } else if (kind === "app") {
    const app = APPS.find(entry => entry[0] === name);
    if (app) {
      const ram = app[1] * GB * wave(hour, 0.2);
      rows.push([hour, "Private RAM", 60, ram * 60, ram * 1.3, ram], [hour, "Commit", 60, app[2] * GB * 60, app[2] * GB * 1.2, app[2] * GB], [hour, "Write I/O", 59, app[3] * GB / 24, app[3] * GB / 240, 0]);
    }
  } else if (kind === "drives") {
    for (const [drive, temperature, , , perHour] of DRIVES) {
      const warm = temperature * wave(hour, 0.08);
      rows.push([drive, hour, "Temperature", 12, warm * 12, Math.round(warm + 3), Math.round(warm)], [drive, hour, "Host writes", 12, perHour * wave(hour, 0.5), perHour / 4, perHour / 12]);
    }
  }
  return rows;
}

/** The rows that the host would return for the request. */
export function exampleMetrics(request: MetricsRequest, now = hourKey(new Date())): MetricsReply {
  const error = requestError(request);
  if (error) return { ok: false, error };
  const hours: number[] = [];
  for (let hour = request.startHour; hour < request.endHour; hour += 1) if (exampleHasData(hour, now)) hours.push(hour);
  if (request.kind === "apps") {
    return {
      ok: true,
      rows: hours.length ? APPS.flatMap(([name, ram, commit, written]) => [
        [name, "Private RAM", hours.length * 60, ram * GB * 60 * hours.length, ram * GB * 1.3, hours.length],
        [name, "Commit", hours.length * 60, commit * GB * 60 * hours.length, commit * GB * 1.2, hours.length],
        [name, "Write I/O", hours.length * 59, written * GB / 24 * hours.length, written * GB / 240, hours.length],
      ]) : [],
    };
  }
  if (request.kind === "driveState") {
    const last = Math.min(request.endHour - 1, now);
    return { ok: true, rows: DRIVES.flatMap(([drive, temperature, endurance, spare]) => [[drive, "Temperature", temperature, last], [drive, "Endurance used", endurance, last], [drive, "Spare available", spare, last], [drive, "Lifetime host writes", 34 * 1000 * GB, last], [drive, "Media errors", 0, last], [drive, "SMART failed", 0, last], [drive, "Critical warning", 0, last]]) };
  }
  return { ok: true, rows: hours.flatMap(hour => hourRows(request.kind, hour, request.name)) };
}

/** Keeps the SQL in view for readers of this file: the examples follow the columns of these queries. */
export const EXAMPLE_COLUMNS = METRICS_SQL;

/**
 * Example disks and volumes now: the NVMe drive holds C: and a boot partition without a letter, the SATA drive holds D: and E:,
 * one more connected disk has no history, and an example program drive has a letter but no disk.
 */
export function exampleDriveVolumes(): DriveVolumesReply {
  return {
    ok: true, readAt: new Date().toISOString(),
    disks: [
      { number: 0, model: "Example NVMe 1TB", serial: "EX0001", bus: "NVMe", size: 1000.2 * GB, removable: false },
      { number: 1, model: "Example SATA 2TB", serial: "EX0002", bus: "SATA", size: 2000.4 * GB, removable: false },
      { number: 2, model: "Example USB Stick", serial: "EX0003", bus: "USB", size: 64.1 * GB, removable: true },
    ],
    volumes: [
      { letters: ["C:\\"], label: "System", fileSystem: "NTFS", size: 999 * GB, free: 312.4 * GB, disks: [0], virtual: false },
      { letters: [], label: "", fileSystem: "FAT32", size: 0.1 * GB, free: 0.07 * GB, disks: [0], virtual: false },
      { letters: ["D:\\"], label: "Games", fileSystem: "NTFS", size: 1500 * GB, free: 96.2 * GB, disks: [1], virtual: false },
      { letters: ["E:\\"], label: "Backup", fileSystem: "NTFS", size: 500.3 * GB, free: 410 * GB, disks: [1], virtual: false },
      { letters: ["F:\\"], label: "STICK", fileSystem: "exFAT", size: 64 * GB, free: 51 * GB, disks: [2], virtual: false },
      { letters: ["G:\\"], label: "Example Cloud", fileSystem: "FAT32", size: 16 * GB, free: 9 * GB, disks: [], virtual: true },
    ],
  };
}