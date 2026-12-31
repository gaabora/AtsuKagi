// Icons for the settings navigation and the action categories of plugin pages. All icons are 16 px.
// Papirus "apps" files are colored artwork and keep their colors. Lucide files and the symbolic Papirus file are one-color shapes, drawn in a palette color of theme.ts.
// The SVG files are imported as text, so the bundle contains them and dist/ needs no extra file. Sources and licenses: LICENSES/THIRD-PARTY.md.
import { EXCLUSIONS_PAGE, GENERAL_PAGE, HOTKEYS_PAGE, LOGS_PAGE, PLUGINS_PAGE, PROGRAMS_PAGE, WINDOW_COLORS_PAGE, pluginPageKey } from "./settings/store.svelte";
import applicationsOther from "./assets/icons/papirus/apps/applications-other.svg" with { type: "text" };
import ark from "./assets/icons/papirus/apps/ark.svg" with { type: "text" };
import gesturesApp from "./assets/icons/papirus/apps/com.gitlab.cunidev.Gestures.svg" with { type: "text" };
import csOverview from "./assets/icons/papirus/apps/cs-overview.svg" with { type: "text" };
import powerStatistics from "./assets/icons/papirus/apps/gnome-power-statistics.svg" with { type: "text" };
import kmouth from "./assets/icons/papirus/apps/kmouth.svg" with { type: "text" };
import krdc from "./assets/icons/papirus/apps/krdc.svg" with { type: "text" };
import kruler from "./assets/icons/papirus/apps/kruler.svg" with { type: "text" };
import libinputGestures from "./assets/icons/papirus/apps/libinput-gestures.svg" with { type: "text" };
import mouseActions from "./assets/icons/papirus/apps/mouse-actions.svg" with { type: "text" };
import cosmicWorkspaces from "./assets/icons/papirus/apps/pop-cosmic-workspaces.svg" with { type: "text" };
import keyboardShortcuts from "./assets/icons/papirus/apps/preferences-desktop-keyboard-shortcuts.svg" with { type: "text" };
import desktopLocale from "./assets/icons/papirus/apps/preferences-desktop-locale.svg" with { type: "text" };
import desktopPeripherals from "./assets/icons/papirus/apps/preferences-desktop-peripherals.svg" with { type: "text" };
import desktopTheme from "./assets/icons/papirus/apps/preferences-desktop-theme.svg" with { type: "text" };
import preferencesPlugin from "./assets/icons/papirus/apps/preferences-plugin.svg" with { type: "text" };
import systemNotifications from "./assets/icons/papirus/apps/preferences-system-notifications.svg" with { type: "text" };
import systemTime from "./assets/icons/papirus/apps/preferences-system-time.svg" with { type: "text" };
import windowsMove from "./assets/icons/papirus/apps/preferences-system-windows-move.svg" with { type: "text" };
import logViewer from "./assets/icons/papirus/apps/utilities-log-viewer.svg" with { type: "text" };
import systemMonitor from "./assets/icons/papirus/apps/utilities-system-monitor.svg" with { type: "text" };
import tweakTool from "./assets/icons/papirus/apps/utilities-tweak-tool.svg" with { type: "text" };
import switcherLeftBottom from "./assets/icons/papirus/apps/workspace-switcher-left-bottom.svg" with { type: "text" };
import switcherTopLeft from "./assets/icons/papirus/apps/workspace-switcher-top-left.svg" with { type: "text" };
import xfwm4 from "./assets/icons/papirus/apps/xfwm4.svg" with { type: "text" };
import windowKeepAbove from "./assets/icons/papirus/actions/window-keep-above.svg" with { type: "text" };
import appWindow from "./assets/icons/lucide/app-window.svg" with { type: "text" };
import clipboardType from "./assets/icons/lucide/clipboard-type.svg" with { type: "text" };
import eye from "./assets/icons/lucide/eye.svg" with { type: "text" };
import list from "./assets/icons/lucide/list.svg" with { type: "text" };
import palette from "./assets/icons/lucide/palette.svg" with { type: "text" };
import rotateCcw from "./assets/icons/lucide/rotate-ccw.svg" with { type: "text" };
import squareMousePointer from "./assets/icons/lucide/square-mouse-pointer.svg" with { type: "text" };

/** key names the icon for the icon service. color is set only for a one-color shape: a CSS color that the shape is drawn in. */
export type SettingsIcon = { key: string; url: string; color?: string };

const byKey = new Map<string, SettingsIcon>();

function icon(key: string, svg: string, color?: string): SettingsIcon {
  const entry = { key, url: `data:image/svg+xml,${encodeURIComponent(svg)}`, color };
  byKey.set(key, entry);
  return entry;
}

// Palette colors (theme.ts) for one-color shapes. Both palettes have each role with good contrast on their background.
const BLUE = "var(--theme-status-left)";
const PURPLE = "var(--theme-status-right)";
const ORANGE = "var(--theme-status-changed)";
const GREEN = "var(--theme-status-newer)";
const TEAL = "var(--theme-syntax-type)";

const ICONS = {
  general: icon("utilities-tweak-tool", tweakTool),
  plugins: icon("preferences-plugin", preferencesPlugin),
  hotkeys: icon("preferences-desktop-keyboard-shortcuts", keyboardShortcuts),
  logs: icon("utilities-log-viewer", logViewer),
  // The Exclusions page: the list shape in orange, apart from the blue list of the Info categories.
  exclusions: icon("list-exclusions", list, ORANGE),
  windowColors: icon("palette-window-colors", palette, PURPLE),
  otherPlugin: icon("applications-other", applicationsOther),
  schedule: icon("preferences-system-time", systemTime),
  metrics: icon("utilities-system-monitor", systemMonitor),
  workspaces: icon("workspace-switcher-top-left", switcherTopLeft),
  workspacesOld: icon("workspace-switcher-left-bottom", switcherLeftBottom),
  virtualDesktops: icon("pop-cosmic-workspaces", cosmicWorkspaces),
  overview: icon("cs-overview", csOverview),
  windowMove: icon("preferences-system-windows-move", windowsMove),
  windowManager: icon("xfwm4", xfwm4),
  windowFrame: icon("preferences-desktop-theme", desktopTheme),
  resize: icon("kruler", kruler),
  stash: icon("ark", ark),
  speech: icon("kmouth", kmouth),
  locale: icon("preferences-desktop-locale", desktopLocale),
  deviceInput: icon("mouse-actions", mouseActions),
  mouse: icon("preferences-desktop-peripherals", desktopPeripherals),
  gestures: icon("libinput-gestures", libinputGestures),
  gestureSettings: icon("com.gitlab.cunidev.Gestures", gesturesApp),
  remoteDesktop: icon("krdc", krdc),
  events: icon("preferences-system-notifications", systemNotifications),
  power: icon("gnome-power-statistics", powerStatistics),
  onTop: icon("window-keep-above", windowKeepAbove, ORANGE),
  windowState: icon("app-window", appWindow, BLUE),
  info: icon("list", list, BLUE),
  detection: icon("square-mouse-pointer", squareMousePointer, PURPLE),
  transparency: icon("eye", eye, TEAL),
  recovery: icon("rotate-ccw", rotateCcw, GREEN),
  textConversion: icon("clipboard-type", clipboardType, ORANGE),
};

/** Plugin IDs as the plugins send them (plugins/*.ahk). */
const PLUGIN_ICONS: Record<string, SettingsIcon> = {
  ActionFeedback: ICONS.events,
  Automations: ICONS.schedule,
  Brightness: ICONS.power,
  Clipboard: ICONS.textConversion,
  ControlSurface: ICONS.gestureSettings,
  DeviceInput: ICONS.deviceInput,
  HotCorners: ICONS.detection,
  // A menu of keys: the list icon in the color of the next-level keys.
  HotkeyModes: icon("list", list, PURPLE),
  Islands: ICONS.schedule,
  KeyHints: ICONS.hotkeys,
  KeyHistory: ICONS.hotkeys,
  MetricsLogger: ICONS.metrics,
  Rachana: ICONS.windowState,
  RDPWindowHandler: ICONS.remoteDesktop,
  ShellMessageHook: ICONS.events,
  SwapButtonsHandler: ICONS.mouse,
  TextLocaleManager: ICONS.locale,
  TextToSpeech: ICONS.speech,
  TouchGesturesSimulator: ICONS.gestures,
  VirtualDesktopManager: ICONS.virtualDesktops,
  WinDrag: ICONS.windowMove,
  WindowManager: ICONS.windowManager,
  WindowResizeDialog: ICONS.resize,
  WindowStash: ICONS.stash,
  Workspaces: ICONS.workspacesOld,
};

/** Action categories as the plugins send them (PluginAction.category). A category that is not here has no icon. */
const CATEGORY_ICONS: Record<string, SettingsIcon> = {
  Speech: ICONS.speech,
  Sound: ICONS.events,
  "Automations": ICONS.schedule,
  "Clipboard": ICONS.textConversion,
  "Power": ICONS.power,
  "Rachana": ICONS.windowState,
  "Windows": ICONS.windowManager,
  "Window Management": ICONS.windowManager,
  "Window Movement": ICONS.windowMove,
  "Window Events": ICONS.events,
  "Workspace Navigation": ICONS.workspaces,
  "Workspace Overview": ICONS.overview,
  "Desktop Navigation": ICONS.workspaces,
  "Desktop Management": ICONS.workspaces,
  "Desktop Info": ICONS.info,
  "Recovery": ICONS.recovery,
  "RDP Sessions": ICONS.remoteDesktop,
  "Layout Management": ICONS.locale,
  "Text Conversion": ICONS.textConversion,
  "Touch Gestures": ICONS.gestures,
  "Touch Configuration": ICONS.gestureSettings,
  "Info": ICONS.info,
  "State": ICONS.windowState,
  "On Top": ICONS.onTop,
  "Frame": ICONS.windowFrame,
  "Transparency": ICONS.transparency,
  "System": ICONS.general,
  "Detection": ICONS.detection,
  "Resize": ICONS.resize,
  "Stash": ICONS.stash,
};

const PAGE_ICONS: Record<string, SettingsIcon> = { [GENERAL_PAGE]: ICONS.general, [PLUGINS_PAGE]: ICONS.plugins, [HOTKEYS_PAGE]: ICONS.hotkeys, [EXCLUSIONS_PAGE]: ICONS.exclusions, [WINDOW_COLORS_PAGE]: ICONS.windowColors, [PROGRAMS_PAGE]: ICONS.otherPlugin, [LOGS_PAGE]: ICONS.logs };

/** The icon of a navigation item. A plugin page that is not known gets the generic icon. */
export function pageIcon(pageKey: string): SettingsIcon {
  const fixed = PAGE_ICONS[pageKey];
  if (fixed) return fixed;
  const prefix = pluginPageKey("");
  const pluginId = pageKey.startsWith(prefix) ? pageKey.slice(prefix.length) : pageKey;
  return PLUGIN_ICONS[pluginId] ?? ICONS.otherPlugin;
}

export function categoryIcon(category: string): SettingsIcon | undefined {
  return CATEGORY_ICONS[category];
}

/** For the icon service (themedIcon): the image of a key. */
export function iconByKey(key: string | undefined): SettingsIcon | undefined {
  return key ? byKey.get(key) : undefined;
}
