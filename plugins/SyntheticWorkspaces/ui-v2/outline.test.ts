import { expect, test } from 'bun:test';
import { Controller } from './controller';
import { fixtureOptions, makeFixture } from './dev-fixture';
import { iconAccent, loadedIconAccent, outlineSpaces, windowOutline } from './outline';
import { parseSnapshot, type Command } from './protocol';

const sample = () => makeFixture(fixtureOptions(new URL('http://127.0.0.1/')));

test('outline uses the custom color, explicit border, icon color, then a readable neutral', () => {
  const raw = sample().state;
  const card = raw.workspaces.find(space => space.slot === 'n')!.windows[0];
  const outline = (accent: string) => windowOutline(parseSnapshot(raw)!.spaces.find(space => space.slot === 'n')!.cards[0], accent);
  expect(outline('#07A020')).toEqual({ color: '#85BBF2', source: 'Window border' });
  card.outlineOverride = '#120043';
  expect(outline('#07A020')).toEqual({ color: '#120043', source: 'Custom color' });
  card.outlineOverride = 'var(--not-a-color)';
  card.borderColor = 'url(https://example.test/)';
  expect(outline('#07A020')).toEqual({ color: '#07A020', source: 'App icon' });
  expect(outline('')).toEqual({ color: '#DDEBFF', source: 'Default color' });
});

test('icon swatch ignores transparent pixels, prefers visible color and works for a gray icon', () => {
  expect(iconAccent(new Uint8ClampedArray([255, 0, 0, 0]))).toBe('');
  expect(iconAccent(new Uint8ClampedArray([126, 126, 126, 255, 126, 126, 126, 255, 16, 105, 235, 255, 250, 0, 0, 20]))).toBe('#1069EB');
  expect(iconAccent(new Uint8ClampedArray([255, 255, 255, 255]))).toBe('#FFFFFF');
});

test('only a loaded icon is sampled and repeated sources reuse the small swatch cache', () => {
  let samples = 0;
  const brush = { clearRect() {}, drawImage() { samples++; }, getImageData: () => ({ data: new Uint8ClampedArray([16, 105, 235, 255]) }) };
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'document');
  Object.defineProperty(globalThis, 'document', { configurable: true, value: { createElement: () => ({ getContext: () => brush }) } });
  const image = (source: string, complete = true) => ({ getAttribute: () => source, complete, naturalWidth: 48 }) as unknown as HTMLImageElement;
  try {
    expect(loadedIconAccent(image('sample', false))).toBe('');
    expect(samples).toBe(0);
    expect(loadedIconAccent(image('sample'))).toBe('#1069EB');
    expect(loadedIconAccent(image('sample'))).toBe('#1069EB');
    expect(samples).toBe(1);
    for (let idx = 0; idx < 32; idx++) loadedIconAccent(image('sample-' + idx));
    loadedIconAccent(image('sample'));
    expect(samples).toBe(34);
  } finally {
    if (previous) Object.defineProperty(globalThis, 'document', previous);
    else Reflect.deleteProperty(globalThis, 'document');
  }
});

test('outline set and reset keep the overview, draft, focus, command revision and desktop intact', () => {
  const fixture = sample();
  const source = fixture.state.workspaces.find(space => space.slot === 'n')!.windows[0];
  const draft = fixture.model({ name: 'MoveWorkspaceWindow', payload: { requestId: 'draft', basedOnRevision: 1, overviewSessionId: 1, runtimeRecordId: source.runtimeRecordId,
    workspaceId: 'preview-e', placement: { ...source.geometry, left: 250, monitorKey: fixture.state.previewMonitor.key } } });
  expect(draft.ok).toBe(true);
  const edit = (runtimeRecordId: string, color: string, overviewSessionId = 1): Command => ({ name: 'SetWindowOutlineColor', payload: {
    requestId: 'outline', basedOnRevision: draft.state.commandRevision, overviewSessionId, runtimeRecordId, color } });
  const previous = fixture.applied();
  const after = fixture.model(edit(source.runtimeRecordId, '#8912ac'));
  expect(after.ok).toBe(true);
  const target = () => fixture.state.workspaces.find(space => space.slot === 'e')!.windows.find(card => card.runtimeRecordId === source.runtimeRecordId)!;
  expect(target().outlineOverride).toBe('#8912AC');
  expect(after.state.isOpen).toBe(true);
  expect(after.state.activeWindowRuntimeId).toBe(draft.state.activeWindowRuntimeId);
  expect(after.state.commandRevision).toBe(draft.state.commandRevision);
  expect(after.state.draftCount).toBe(draft.state.draftCount);
  for (const invalid of [edit(source.runtimeRecordId, 'red'), edit(source.runtimeRecordId, '', 3), edit('unknown', ''), edit('sample-browser', '')])
    expect(fixture.model(invalid).ok).toBe(false);
  expect(target().outlineOverride).toBe('#8912AC');
  expect(fixture.model(edit(source.runtimeRecordId, '')).ok).toBe(true);
  expect(target().outlineOverride).toBe('');
  expect(fixture.applied()).toEqual(previous);
  expect(fixture.model(edit('sample-tool', '#000000')).state.workspaces.find(space => space.slot === 'ne')!.windows[0].outlineSessionOnly).toBe(true);
});

test('a temporary color and reset stay temporary until Save to profile sends the existing value once', async () => {
  const fixture = makeFixture(fixtureOptions(new URL('http://127.0.0.1/?outline=profile')));
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'requestAnimationFrame');
  Object.defineProperty(globalThis, 'requestAnimationFrame', { configurable: true, value: () => 1 });
  try {
    const controller = new Controller(async command => fixture.model(command));
    controller.receiveState(fixture.state);
    controller.receiveActivity({ sequence: 1, busy: 0, switchingEnabled: 1 });
    controller.setOutlineColor('sample-tool', '', true);
    controller.setOutlineColor('sample-offline', '#180740');
    for (const [runtimeRecordId, color] of [['sample-terminal', '#D585F2'], ['sample-reader', '']]) {
      const card = () => fixture.state.workspaces.flatMap(space => space.windows).find(item => item.runtimeRecordId === runtimeRecordId)!;
      const before = fixture.history.length;
      expect(card().outlineSessionOnly && card().outlineSaveEligible).toBe(true);
      controller.setOutlineColor(runtimeRecordId, color);
      expect(fixture.history).toHaveLength(before);
      controller.setOutlineColor(runtimeRecordId, color, true);
      await Promise.resolve();
      expect(card().outlineSessionOnly).toBe(false);
      expect(card().outlineOverride).toBe(color);
      controller.setOutlineColor(runtimeRecordId, color, true);
      expect(fixture.history).toHaveLength(before + 1);
    }
    expect(fixture.history.map(command => command.name)).toEqual(['SetWindowOutlineColor', 'SetWindowOutlineColor']);
    expect(fixture.applied().commits).toBe(0);
  } finally {
    if (previous) Object.defineProperty(globalThis, 'requestAnimationFrame', previous);
    else Reflect.deleteProperty(globalThis, 'requestAnimationFrame');
  }
});

test('unsupported cards remain on the map but cannot own an outline or appear in the color picker', () => {
  const fixture = makeFixture(fixtureOptions(new URL('http://127.0.0.1/?outline=profile')));
  const raw = fixture.state;
  const unsupportedCard = raw.workspaces.find(space => space.slot === 'sw')!.windows[0];
  const editor = raw.workspaces.find(space => space.slot === 'n')!;
  editor.windows.unshift({ ...unsupportedCard, runtimeRecordId: 'mixed-unsupported', isActive: true, focusRank: 1 });
  const snapshot = parseSnapshot(raw)!;
  expect(snapshot.spaces.find(space => space.slot === 'sw')!.cards[0].unsupported).toBe(true);
  expect(snapshot.spaces.find(space => space.slot === 'n')!.focusedWindow).toBe('sample-editor');
  const options = outlineSpaces(snapshot.spaces);
  expect(options.some(space => space.slot === 'sw')).toBe(false);
  expect(options.flatMap(space => space.cards).some(card => card.unsupported)).toBe(false);
  expect(snapshot.spaces.find(space => space.slot === 'n')!.cards.some(card => card.id === 'mixed-unsupported')).toBe(true);
  expect(fixture.model({ name: 'SetWindowOutlineColor', payload: { runtimeRecordId: unsupportedCard.runtimeRecordId, overviewSessionId: 1,
    basedOnRevision: 1, color: '#180740', requestId: 'bad-outline' } }).ok).toBe(false);
});
