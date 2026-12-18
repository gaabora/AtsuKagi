import { expect, test } from 'bun:test';
import { reducedMotion, setMotion } from './zoom';

test('OverviewMotion=off turns every animation off, and on keeps them on', () => {
  const root = { on: new Set<string>(), classList: { toggle(name: string, value: boolean) { value ? root.on.add(name) : root.on.delete(name); } } };
  const saved = globalThis.document;
  (globalThis as any).document = { documentElement: root };
  try {
    setMotion('off');
    expect(reducedMotion()).toBe(true);
    expect(root.on.has('no-motion')).toBe(true);
    setMotion(true);
    expect(reducedMotion()).toBe(false);
    expect(root.on.has('no-motion')).toBe(false);
  } finally {
    (globalThis as any).document = saved;
  }
});
