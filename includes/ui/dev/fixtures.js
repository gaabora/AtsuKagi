window.createSettingsDevData = (scenario) => {
  const createAutomation = (id, name, action, triggers, conditions = []) => ({
    id, name, action, triggers, conditions, enabled: true,
    options: { catchUp: false, conditionMode: 'each-trigger', logRuns: true, notifyOnError: false, showInTray: false }
  });
  const automations = [
    createAutomation('work-hours', 'Keep awake during work hours', 'PreventSleep()', [{ type: 'schedule', value: '* 8-17 * * 1-5' }], [{ type: 'idle', value: 10000 }]),
    createAutomation('battery', 'Low battery warning', 'ShowLowBatteryOsd()', [{ type: 'interval', value: 30000 }], [{ type: 'battery-percent-at-most', value: 15 }]),
    createAutomation('night', 'Start fake screensaver at night', 'StartFakeScreensaver()', [{ type: 'schedule', value: '0 23 * * *' }])
  ];
  automations[1].options.conditionMode = 'on-enter';
  automations[2].enabled = false;
  if (scenario === 'long') {
    automations[0].name = 'Keep the computer awake during a long work session with several applications and remote windows';
    automations[0].action = 'DismissMatchingWindows(ahk_exe ExampleApplicationWithAVeryLongName.exe, {Escape})';
  }
  if (scenario === 'invalid') {
    automations[0].enabled = false;
    automations[0].triggers[0].value = 'invalid schedule';
    automations[0].validationErrors = ['Schedule must contain five fields.'];
  }
  const field = (key, label, type, control, value) => ({ key, label, type, control, value, default: value });
  const page = {
    id: 'Automations', title: 'Automations', description: 'Run actions on a schedule or when conditions match.', enabled: true,
    sections: [{ id: 'scheduler', title: 'Scheduler', fields: [
      field('SchedulerEnabled', 'Enable scheduler', 'boolean', 'switch', true),
      { ...field('PollingIntervalMs', 'Polling interval, ms', 'integer', 'number', 1000), validation: { min: 1000 } }
    ] }], actions: []
  };
  const pages = [page];
  const workspaceDefaults = [
    ['n', '⬆️', 'Top', '#49A84A'], ['ne', '↗️', 'Top Right', '#8DA63E'],
    ['e', '➡️', 'Right', '#D48A33'], ['se', '↘️', 'Bottom Right', '#D25B42'],
    ['s', '⬇️', 'Bottom', '#C84C61'], ['sw', '↙️', 'Bottom Left', '#8556B4'],
    ['w', '⬅️', 'Left', '#3D70C4'], ['nw', '↖️', 'Top Left', '#3F97A2']
  ];
  const workspaceDisabled = scenario === 'workspaces-disabled';
  const workspaceFailed = scenario === 'workspaces-error';
  const workspaceLoading = scenario === 'workspaces-loading';
  const workspaceRunning = !workspaceDisabled && !workspaceFailed && !workspaceLoading;
  const syntheticWorkspaces = {
    enabled: !workspaceDisabled, loaded: workspaceRunning, running: workspaceRunning, switchingEnabled: workspaceRunning,
    status: workspaceDisabled ? 'disabled' : workspaceFailed ? 'error' : workspaceLoading ? 'loading' : 'running',
    message: workspaceDisabled ? 'The plugin is disabled. Enable it on the Plugins page, then reload the browser example.' : workspaceFailed ? 'The workspace engine could not start. Other plugins can still work.' : workspaceLoading ? 'The app is loading plugins. Wait for startup to finish.' : 'Workspace switching is running.',
    error: workspaceFailed ? 'Example startup failure. No real windows were changed.' : '', canEdit: !workspaceDisabled,
    canOpenOverview: workspaceRunning, canRestoreWindows: workspaceRunning,
    actionReason: workspaceRunning ? '' : workspaceLoading ? 'Wait for startup to finish before using window actions.' : 'Start the plugin before using window actions.',
    workspaces: workspaceDefaults.map(([slot, badge, directionLabel, defaultColor], idx) => ({
      id: `workspace-${idx + 1}`, slot, badge, directionLabel, defaultColor, customName: '', customColor: '', label: badge, color: defaultColor
    }))
  };
  pages.push({
    id: 'SyntheticWorkspaces', title: 'Synthetic Workspaces', description: 'Manage eight directional workspaces without changing Windows virtual desktops', enabled: !workspaceDisabled,
    sections: [
      { id: 'keyboard', title: 'Keyboard', fields: [
        { ...field('WorkspaceInputEnabled', 'CapsLock workspace input', 'boolean', 'switch', true), description: 'Use CapsLock with physical WASD keys for workspaces.' },
        { ...field('WorkspaceSwitchMode', 'Workspace switch timing', 'string', 'select', 'while-held'), options: [{ value: 'while-held', label: 'After 100 ms' }, { value: 'on-release', label: 'On CapsLock release' }] }
      ] },
      { id: 'overview', title: 'Overview', fields: [
        { ...field('OverviewConfirmKeys', 'Extra overview confirm keys', 'string', 'text', 'e'), description: 'Enter always confirms. Leave empty for Enter only.' },
        { ...field('OverviewBackKeys', 'Extra overview back keys', 'string', 'text', 'q'), description: 'Escape always goes back. Do not use WASD or confirm keys.' },
        field('DimOtherMonitorsInOverview', 'Dim other monitors in overview', 'boolean', 'switch', true)
      ] }
    ], actions: []
  });
  if (scenario === 'window-highlights') pages.push({
    id: 'WindowManager', title: 'Window Manager', description: 'Configure window-management behavior and action-related settings', enabled: true,
    sections: [{ id: 'window-highlights', title: 'Window highlights', fields: [
      { ...field('ActiveWindowBorderEnabled', 'Highlight active window', 'boolean', 'switch', true), description: 'Draw a border around the active window. Its previous border returns when focus changes' },
      { ...field('ActiveWindowBorderUseAccent', 'Use Windows accent color', 'boolean', 'switch', true), description: 'Use the current Windows theme accent for the active window border' },
      { ...field('ActiveWindowBorderColor', 'Custom active border color', 'color', 'color', '0x0078D7'), description: 'Used when Use Windows accent color is off' },
      { ...field('WindowOnTopBorderColor', 'On-Top Border Color', 'color', 'color', '0xAACCFF'), description: 'Border color for always-on-top window highlight' }
    ] }], actions: []
  });
  return {
    state: {
      title: 'Haribol! - Browser preview', theme: 'light',
      syntheticWorkspaces,
      generalPage: { sections: [{ title: 'Browser preview', fields: [] }] },
      plugins: { available: pages.map((entry) => entry.id), disabled: workspaceDisabled ? ['SyntheticWorkspaces'] : [], pages, debugLevels: {}, globalDebugLevel: 0 },
      hotkeys: [], defaultActionHotkeys: {}, logs: []
    },
    automations: scenario === 'empty' ? [] : automations,
    runtime: { running: true, battery: { hasBattery: true, percent: 42, charging: false, powerSource: 'battery' }, automations: {} }
  };
};
