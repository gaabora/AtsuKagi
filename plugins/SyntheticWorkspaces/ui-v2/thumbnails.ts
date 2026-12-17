import { id, natural, packet, type Snapshot } from './protocol';

type Frame = { generation: number; image: HTMLImageElement; bytes: number };
type Decode = (uri: string) => Promise<HTMLImageElement>;
const jpeg = /^data:image\/jpeg;base64,\/9j\/[A-Za-z0-9+/]*={0,2}(?![\s\S])/;
const limit = 48;
const byteLimit = 48 * 1024 * 1024;

export async function decodeImage(uri: string) {
  const image = new Image();
  image.src = uri;
  await image.decode();
  return image;
}

export class Thumbnails {
  private cache = new Map<string, Frame>();
  private order = new Set<string>();
  private active = new Map<string, Frame>();
  private images = new Map<string, HTMLImageElement>();
  private inFlight = new Map<string, { generation: number }>();
  private revoked = new Map<string, number>();
  private eligible = new Set<string>();
  private session = 0;
  private blocked = false;
  private decoded = 0;
  private reused = 0;

  constructor(private readonly decode: Decode, private readonly changed: () => void, private readonly capacity = limit) {}

  update(snapshot: Snapshot, warm?: unknown) {
    if (this.session !== snapshot.session) {
      this.session = snapshot.session;
      this.active.clear();
      this.publish();
      this.clearDecodes();
      this.blocked = false;
    }
    if (!snapshot.open) { this.clear(this.session); return; }
    this.eligible = new Set(snapshot.spaces.flatMap(space => space.cards.filter(card => card.thumbnailMode !== 'off').map(card => card.id)));
    for (const runtimeId of new Set([...this.cache.keys(), ...this.inFlight.keys(), ...this.active.keys()])) {
      if (!this.eligible.has(runtimeId)) this.revoke(runtimeId, Infinity);
    }
    // Apply host-verified references before publishing the new view. Missing images still use the normal frame channel.
    if (Array.isArray(warm) && warm.length <= limit) {
      for (const reference of warm) {
        const row = packet(reference);
        if (row && Object.keys(row).length === 2)
          this.receive({ runtimeRecordId: row.runtimeRecordId, generation: row.generation, sessionId: snapshot.session, reuse: true });
      }
    }
  }

  displayed() { return this.images; }
  // The pictures that the view shows now, for the map that the view sends before an exit command.
  forExitMap() {
    const result = new Map<string, HTMLImageElement>();
    if (this.blocked) return result;
    for (const [key, frame] of this.active) result.set(key, frame.image);
    return result;
  }

  verifiedForZoom(value: unknown) {
    const result = new Map<string, HTMLImageElement>();
    if (!Array.isArray(value) || value.length > limit || this.blocked) return result;
    for (const reference of value) {
      const row = packet(reference);
      const key = id(row?.runtimeRecordId);
      const frame = this.active.get(key);
      if (frame && frame.generation === row?.generation) result.set(key, frame.image);
    }
    return result;
  }
  stats() { return { decoded: this.decoded, reused: this.reused, cached: this.cache.size, visible: this.active.size }; }

  clear(session: unknown) {
    if (!natural(session) || !session) return false;
    if (this.session !== session) return true;
    this.blocked = true;
    this.clearDecodes();
    if (this.active.size) { this.active.clear(); this.publish(); }
    return true;
  }

  forget(value: unknown) {
    const raw = packet(value);
    const runtimeId = id(raw?.runtimeRecordId);
    if (!raw || Object.keys(raw).length !== 2 || !runtimeId || !natural(raw.generation) || !raw.generation) return false;
    this.expire(runtimeId, raw.generation);
    return true;
  }

  private clearDecodes() {
    for (const runtimeId of this.inFlight.keys()) if (!this.cache.has(runtimeId)) this.order.delete(runtimeId);
    this.inFlight.clear();
  }

  private expire(runtimeId: string, generation: number) {
    this.revoked.set(runtimeId, Math.max(generation, this.revoked.get(runtimeId) ?? 0));
    if (this.revoked.size > 4096) this.revoked.delete(this.revoked.keys().next().value!);
    this.revoke(runtimeId, generation);
  }

  private revoke(runtimeId: string, generation: number) {
    const frame = this.cache.get(runtimeId);
    const pending = this.inFlight.get(runtimeId);
    if (frame && frame.generation <= generation) this.cache.delete(runtimeId);
    if (pending && pending.generation <= generation) this.inFlight.delete(runtimeId);
    if (!this.cache.has(runtimeId) && !this.inFlight.has(runtimeId)) this.order.delete(runtimeId);
    const active = this.active.get(runtimeId);
    if (active && active.generation <= generation) { this.active.delete(runtimeId); this.publish(); }
  }

  private publish() {
    this.images = new Map([...this.active].map(([runtimeId, frame]) => [runtimeId, frame.image]));
    this.changed();
  }

  private activate(runtimeId: string, frame: Frame) {
    this.active.set(runtimeId, frame);
    let bytes = [...this.active.values()].reduce((total, item) => total + item.bytes, 0);
    while (this.active.size > limit || bytes > byteLimit) {
      const first = this.active.keys().next().value!;
      bytes -= this.active.get(first)!.bytes;
      this.active.delete(first);
    }
    this.publish();
  }

  receive(value: unknown) {
    const raw = packet(value);
    const runtimeId = id(raw?.runtimeRecordId);
    if (!raw || Object.keys(raw).length !== 4 || !runtimeId || !natural(raw.sessionId) || !raw.sessionId || !natural(raw.generation) || !raw.generation) return false;
    const reuse = raw.reuse === true || raw.reuse === 1;
    const uri = raw.dataUri;
    if (reuse ? Object.hasOwn(raw, 'dataUri') : typeof uri !== 'string' || (uri !== '' && (uri.length > 349551 || !jpeg.test(uri)))) return false;
    if (raw.sessionId !== this.session) return true;
    const generation = raw.generation;
    if (uri === '') { this.expire(runtimeId, generation); return true; }
    if (this.blocked || !this.eligible.has(runtimeId)) return true;
    if ((this.revoked.get(runtimeId) ?? 0) >= generation) return reuse ? false : true;
    const previous = this.active.get(runtimeId) || this.cache.get(runtimeId);
    const pending = this.inFlight.get(runtimeId);
    if (reuse && (Math.max(previous?.generation ?? 0, pending?.generation ?? 0) > generation)) return true;
    if (previous?.generation === generation) {
      if (this.active.get(runtimeId)?.generation !== generation) {
        if (reuse) this.reused += 1;
        this.activate(runtimeId, previous);
      }
      return true;
    }
    if (pending?.generation === generation) return true;
    if (reuse) return false;
    if (Math.max(previous?.generation ?? 0, pending?.generation ?? 0) > generation) return true;
    const marker = { generation };
    this.inFlight.set(runtimeId, marker);
    while (this.inFlight.size > limit) this.inFlight.delete(this.inFlight.keys().next().value!);
    this.order.delete(runtimeId);
    this.order.add(runtimeId);
    while (this.order.size > this.capacity) {
      const first = this.order.values().next().value!;
      this.order.delete(first);
      this.cache.delete(first);
    }
    const session = this.session;
    void this.decode(uri as string).then(image => {
      if (this.inFlight.get(runtimeId) !== marker || this.session !== session || this.blocked || !this.eligible.has(runtimeId)) return;
      this.inFlight.delete(runtimeId);
      if (image.naturalWidth <= 0 || image.naturalWidth > 1280 || image.naturalHeight <= 0 || image.naturalHeight > 720) return;
      const frame = { generation, image, bytes: image.naturalWidth * image.naturalHeight * 4 };
      if (this.order.has(runtimeId)) {
        this.cache.set(runtimeId, frame);
        let bytes = [...this.cache.values()].reduce((total, item) => total + item.bytes, 0);
        for (const key of this.order) {
          if (bytes <= byteLimit) break;
          const parked = this.cache.get(key);
          if (!parked) continue;
          bytes -= parked.bytes;
          this.cache.delete(key);
          this.order.delete(key);
        }
      }
      this.decoded += 1;
      this.activate(runtimeId, frame);
    }, () => {
      if (this.inFlight.get(runtimeId) !== marker) return;
      this.inFlight.delete(runtimeId);
      if (!this.cache.has(runtimeId)) this.order.delete(runtimeId);
    });
    return true;
  }
}
