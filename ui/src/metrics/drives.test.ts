import { expect, test } from "bun:test";
import { driveCards, otherVolumes, sameSerial, statusText, volumeView, type DriveVolumesReply } from "./drives";
import { formatSize } from "./format";

const GB = 1e9;
const reply: DriveVolumesReply = {
  ok: true,
  disks: [
    { number: 0, model: "Example NVMe 256", serial: "EX0001ABCD", bus: "NVMe", size: 256 * GB, removable: false },
    { number: 1, model: "Example SSD 2TB", serial: "EX0002", bus: "NVMe", size: 2000 * GB, removable: false },
    { number: 2, model: "Example HDD", serial: "XE3000", bus: "SATA", size: 4000 * GB, removable: false },
    { number: 3, model: "Example HDD", serial: "EX9999", bus: "SATA", size: 4000 * GB, removable: false },
  ],
  volumes: [
    { letters: ["C:\\"], label: "System", fileSystem: "NTFS", size: 255 * GB, free: 72 * GB, disks: [0], virtual: false },
    { letters: [], label: "", fileSystem: "FAT32", size: 0.1 * GB, free: 0.06 * GB, disks: [0], virtual: false },
    { letters: ["T:\\", "C:\\Mount\\Data\\"], label: "Data", fileSystem: "NTFS", size: 1871 * GB, free: 1184 * GB, disks: [1], virtual: false },
    { letters: ["S:\\"], label: "Span", fileSystem: "NTFS", size: 7000 * GB, free: 1000 * GB, disks: [2, 3], virtual: false },
    { letters: ["G:\\"], label: "Google Drive", fileSystem: "FAT32", size: 16 * GB, free: 6 * GB, disks: [], virtual: true },
  ],
};

test("serial numbers match without separators and with swapped pairs, never by model alone", () => {
  expect(sameSerial("2440_E98D E2CA", "2440e98de2ca")).toBe(true);
  expect(sameSerial("AB12CD", "BA21DC")).toBe(true);
  expect(sameSerial("AB12CD", "AB12CE")).toBe(false);
  expect(sameSerial("", "")).toBe(false);
});

test("history drives get their disk and volumes by serial number", () => {
  const cards = driveCards(["Example SSD 2TB [EX0002]", "Example NVMe 256 [EX0001ABCD]", "Old Disk [OLD1]", "Example HDD [EX0300]", "No Serial"], reply);
  expect(cards.map(card => [card.model, card.status])).toEqual([
    ["Example SSD 2TB", "connected"], ["Example NVMe 256", "connected"], ["Old Disk", "not-connected"], ["Example HDD", "connected"], ["No Serial", "no-serial"], ["Example HDD", "connected"],
  ]);
  // The HDD history has EX0300; its ATA driver reports XE3000, the same serial with swapped pairs. Disk 3 has no history and gets its own card.
  expect(cards[3]!.disk?.number).toBe(2);
  const ssd = cards[0]!;
  expect(ssd.disk?.number).toBe(1);
  expect(ssd.volumes.map(volume => volume.name)).toEqual(["T:"]);
  const system = cards[1]!;
  expect(system.volumes.map(volume => [volume.name, volume.label])).toEqual([["C:", "System"]]);
  expect(system.hidden.length).toBe(1);
  expect(statusText(cards[2]!)).toContain("Not connected");
});

test("a model that is connected with another serial number shows no volumes and says why", () => {
  const cards = driveCards(["Example HDD [EX0007]"], { ...reply, disks: reply.disks!.slice(0, 2).concat({ ...reply.disks![3]!, serial: "EX9998" }) });
  expect(cards[0]!.status).toBe("serial-mismatch");
  expect(cards[0]!.volumes).toEqual([]);
  expect(statusText(cards[0]!)).toContain("serial number is different");
});

test("a volume on two disks shows on both with the other disk named; program volumes are apart", () => {
  const cards = driveCards([], reply);
  const spanned = cards.filter(card => card.volumes.some(volume => volume.name === "S:"));
  expect(spanned.map(card => card.disk?.number)).toEqual([2, 3]);
  expect(spanned[0]!.volumes[0]!.otherDisks).toEqual([3]);
  expect(otherVolumes(reply).map(volume => volume.name)).toEqual(["G:"]);
  expect(cards.some(card => card.volumes.some(volume => volume.name === "G:"))).toBe(false);
});

test("used space and sizes", () => {
  const view = volumeView(reply.volumes![0]!, 0);
  expect(view.used).toBe(183 * GB);
  expect(Math.round(view.usedShare * 100)).toBe(72);
  expect(formatSize(view.size, "en")).toBe("255 GB");
  expect(formatSize(1871 * GB, "en")).toBe("1.87 TB");
  expect(volumeView({ ...reply.volumes![0]!, free: 999 * GB }, 0).used).toBe(0);
  expect(driveCards(["Example SSD 2TB [EX0002]"], { ok: false, error: "x" })[0]!.status).toBe("unknown");
});
