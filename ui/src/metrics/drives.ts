// Disks and volumes now, for the drive cards of the Metrics Logger page. The host reads them with plugins/MetricsLogger/WindowsDriveVolumes.ahk
// (GetDriveVolumes); the browser preview reads the same through scripts/dev.ts. A history drive ("Model [Serial]") is matched to a disk only by
// its serial number, never by size or order: when no serial matches, the card says so and shows no volumes.
import { driveName } from "./history";

export interface DiskInfo { number: number; model: string; serial: string; bus: string; size: number; removable: boolean }
export interface VolumeInfo { letters: string[]; label: string; fileSystem: string; size: number; free: number; disks: number[]; virtual: boolean }
export interface DriveVolumesReply { ok: boolean; error?: string; readAt?: string; disks?: DiskInfo[]; volumes?: VolumeInfo[] }

export interface VolumeView {
  /** "C:" for a drive letter, else the folder where it is mounted, else "". */
  name: string;
  label: string;
  fileSystem: string;
  size: number;
  free: number;
  used: number;
  /** 0 to 1. */
  usedShare: number;
  /** Other disks of a volume that spans more than one disk. */
  otherDisks: number[];
}

export type DiskStatus = "connected" | "not-connected" | "serial-mismatch" | "no-serial" | "unknown";
export interface DriveCard {
  /** The history name "Model [Serial]", or "" for a connected disk without history. */
  historyName: string;
  model: string;
  serial: string;
  status: DiskStatus;
  disk: DiskInfo | null;
  /** Volumes with a letter or a mount folder, by letter. */
  volumes: VolumeView[];
  /** Volumes without a letter (boot and recovery partitions). */
  hidden: VolumeView[];
}

/** Upper case letters and digits only: "2440_E98D E2CA" and "2440e98de2ca" are the same serial number. */
export const normalizeSerial = (serial: string) => `${serial ?? ""}`.toUpperCase().replace(/[^0-9A-Z]/g, "");

/** Older ATA drivers swap the two characters of every pair; such a serial number is the same disk. */
function swapPairs(text: string): string {
  let result = "";
  for (let idx = 0; idx + 1 < text.length; idx += 2) result += text[idx + 1]! + text[idx]!;
  return text.length % 2 ? result + text.at(-1)! : result;
}

export function sameSerial(first: string, second: string): boolean {
  const one = normalizeSerial(first);
  const two = normalizeSerial(second);
  return one.length >= 4 && (one === two || one === swapPairs(two));
}

const normalizeModel = (model: string) => `${model ?? ""}`.toUpperCase().replace(/\s+/g, " ").trim();

export function volumeView(volume: VolumeInfo, diskNumber: number | null): VolumeView {
  const size = Math.max(0, Number(volume.size) || 0);
  const free = Math.min(size, Math.max(0, Number(volume.free) || 0));
  const first = volume.letters.find(path => /^[A-Z]:\\$/i.test(path)) ?? volume.letters[0] ?? "";
  return {
    name: /^[A-Z]:\\$/i.test(first) ? first.slice(0, 2).toUpperCase() : first, label: volume.label, fileSystem: volume.fileSystem,
    size, free, used: size - free, usedShare: size > 0 ? (size - free) / size : 0,
    otherDisks: volume.disks.filter(other => other !== diskNumber),
  };
}

const byName = (first: VolumeView, second: VolumeView) => (first.name || "~").localeCompare(second.name || "~");

/** The volumes on one disk: with a letter or folder first, then the ones without. Volumes of programs (virtual) are never on a disk. */
export function volumesOf(diskNumber: number, volumes: VolumeInfo[]): { volumes: VolumeView[]; hidden: VolumeView[] } {
  const views = volumes.filter(volume => !volume.virtual && volume.disks.includes(diskNumber)).map(volume => volumeView(volume, diskNumber)).sort(byName);
  return { volumes: views.filter(view => view.name), hidden: views.filter(view => !view.name) };
}

/**
 * One card per history drive, in history order, then one per connected disk that has no history. A history drive gets the disk with the same
 * serial number; a disk is used once.
 */
export function driveCards(historyNames: string[], reply: DriveVolumesReply | null): DriveCard[] {
  const known = !!reply?.ok;
  const disks = known ? reply!.disks ?? [] : [];
  const volumes = known ? reply!.volumes ?? [] : [];
  const used = new Set<number>();
  const cards: DriveCard[] = historyNames.map(historyName => {
    const { model, serial } = driveName(historyName);
    const card: DriveCard = { historyName, model, serial, status: "unknown", disk: null, volumes: [], hidden: [] };
    if (!known) return card;
    if (!normalizeSerial(serial)) { card.status = "no-serial"; return card; }
    const disk = disks.find(entry => !used.has(entry.number) && sameSerial(serial, entry.serial));
    if (!disk) {
      card.status = disks.some(entry => !used.has(entry.number) && normalizeModel(entry.model) === normalizeModel(model)) ? "serial-mismatch" : "not-connected";
      return card;
    }
    used.add(disk.number);
    return { ...card, status: "connected", disk, ...volumesOf(disk.number, volumes) };
  });
  for (const disk of disks) {
    if (used.has(disk.number)) continue;
    cards.push({ historyName: "", model: disk.model || `Disk ${disk.number}`, serial: disk.serial, status: "connected", disk, ...volumesOf(disk.number, volumes) });
  }
  return cards;
}

/** Volumes of programs (for example Google Drive) and volumes on no listed disk, with a letter. */
export function otherVolumes(reply: DriveVolumesReply | null): VolumeView[] {
  if (!reply?.ok) return [];
  const numbers = new Set((reply.disks ?? []).map(disk => disk.number));
  return (reply.volumes ?? []).filter(volume => volume.virtual || !volume.disks.some(diskNumber => numbers.has(diskNumber))).map(volume => volumeView(volume, null)).filter(view => view.name).sort(byName);
}

/** The text under a card without volumes. */
export function statusText(card: DriveCard): string {
  switch (card.status) {
    case "not-connected": return "Not connected now. The history below is from when it was connected.";
    case "serial-mismatch": return "A disk with this model is connected, but its serial number is different, so its volumes are not shown here.";
    case "no-serial": return "The history has no serial number for this drive, so its volumes cannot be found.";
    case "unknown": return "Volumes are not known: the disks could not be read.";
    default: return "";
  }
}
