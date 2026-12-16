import { describe, expect, test } from 'bun:test';
import { menuPoint, panelLayout, parseState, toolbarRows, type ToolbarItem } from './panel-model';

const window = (id: string, extra: Record<string, unknown> = {}) => ({ runtimeRecordId: id, title: 'Title ' + id, appName: 'app', icon: '', color: '#112233', isActive: false, minimized: false, notResponding: false, ...extra });
const raw = (settings: Record<string, unknown> = {}) => ({
  revision: 3, activeWorkspaceId: 'workspace-1', activeWindowId: 'runtime-2', switchingEnabled: true,
  settings: { edge: 'bottom', size: 40, showTitles: true, otherWorkspaces: 'groups', buttonWidth: 200, ...settings },
  workspaces: [
    { id: 'workspace-1', slot: 'n', badge: 'N', label: 'Top', color: '#49A84A', isActive: true, windows: [window('runtime-1'), window('runtime-2', { isActive: true })] },
    { id: 'workspace-2', slot: 'ne', badge: 'NE', label: 'Top Right', color: '#8DA63E', isActive: false, windows: [window('runtime-3'), window('runtime-4')] },
    { id: 'workspace-3', slot: 'e', badge: 'E', label: 'Right', color: '#D48A33', isActive: false, windows: [] }
  ]
});

describe('panel state', () => {
  test('rejects a packet without workspaces and drops a bad icon or color', () => {
    expect(parseState({ settings: {} })).toBeNull();
    const state = parseState({ ...raw(), workspaces: [{ id: 'workspace-1', slot: 'n', color: 'red', isActive: true, windows: [window('runtime-1', { icon: 'javascript:alert(1)' })] }] })!;
    expect(state.workspaces[0].color).toBe('#808080');
    expect(state.workspaces[0].windows[0].icon).toBe('');
  });

  test('clamps settings and falls back to known values', () => {
    const state = parseState(raw({ edge: 'middle', size: 500, otherWorkspaces: 'everything' }))!;
    expect(state.settings).toEqual({ edge: 'bottom', size: 120, showTitles: true, otherWorkspaces: 'groups', buttonWidth: 200 });
  });
});

describe('panel layout', () => {
  test('shows the active windows and one group for each other workspace that has windows', () => {
    const layout = panelLayout(parseState(raw())!);
    expect(layout.windows.map(item => item.runtimeRecordId)).toEqual(['runtime-1', 'runtime-2']);
    expect(layout.groups.map(item => item.id)).toEqual(['workspace-2']);
    expect(layout.otherWindows).toEqual([]);
  });

  test('can show the other windows in the bar or hide them', () => {
    expect(panelLayout(parseState(raw({ otherWorkspaces: 'windows' }))!).otherWindows.map(item => item.window.runtimeRecordId)).toEqual(['runtime-3', 'runtime-4']);
    const hidden = panelLayout(parseState(raw({ otherWorkspaces: 'hidden' }))!);
    expect(hidden.groups).toEqual([]);
    expect(hidden.otherWindows).toEqual([]);
  });

  test('a vertical panel has no titles', () => {
    expect(panelLayout(parseState(raw({ edge: 'left' }))!).showTitles).toBe(false);
    expect(panelLayout(parseState(raw({ edge: 'top' }))!).showTitles).toBe(true);
  });

  test('toolbar items keep a safe icon and go to a second row only in a thick horizontal panel', () => {
    const state = parseState({ ...raw(), toolbar: [
      { kind: 'command', id: 'overview', label: 'Overview', tooltip: 'Overview', icon: { text: '▦' }, display: 'icons', row: '' },
      { kind: 'command', id: 'notepad', label: 'Notepad', tooltip: '', icon: { image: 'javascript:1' }, display: 'odd', row: 'bottom' },
      { kind: 'script', id: 'bad' }
    ] })!;
    expect(state.toolbar.map(item => item.id)).toEqual(['overview', 'notepad']);
    expect(state.toolbar[1].icon).toBeNull();
    expect(state.toolbar[1].display).toBe('icons');
    const items: ToolbarItem[] = state.toolbar;
    expect(toolbarRows(items, false, 40).length).toBe(1);
    expect(toolbarRows(items, false, 64).map(row => row.map(item => item.id))).toEqual([['overview'], ['notepad']]);
    expect(toolbarRows(items, true, 64).length).toBe(1);
    expect(toolbarRows([], false, 64)).toEqual([]);
    const many = ['a', 'b', 'c', 'd', 'e'].map(id => ({ ...items[0], id }));
    expect(toolbarRows(many, false, 64).map(row => row.map(item => item.id))).toEqual([['a', 'b', 'c'], ['d', 'e']]);
  });

  test('tray icons keep only a safe image', () => {
    const state = parseState({ ...raw(), tray: [{ id: 'tray-1', tip: 'Telegram', icon: 'data:image/png;base64,AAAA' }, { id: 'tray-2', tip: 'x', icon: 'http://x' }, { tip: 'no id' }] })!;
    expect(state.tray).toEqual([{ id: 'tray-1', tip: 'Telegram', icon: 'data:image/png;base64,AAAA' }, { id: 'tray-2', tip: 'x', icon: '' }]);
  });

  test('a menu opens on the side of the button that faces the screen, in screen pixels', () => {
    const rect = { left: 10, top: 2, right: 40, bottom: 38 };
    expect(menuPoint('bottom', rect, 1.5)).toEqual({ x: 15, y: 3 });
    expect(menuPoint('top', rect, 1)).toEqual({ x: 10, y: 38 });
    expect(menuPoint('left', rect, 1)).toEqual({ x: 40, y: 2 });
  });
});
