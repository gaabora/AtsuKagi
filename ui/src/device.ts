// The Device Input page of the Rust core. In a browser it shows invented devices (?scenario=default, k20 or empty).
import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "@karatala/ui-theme/tokens.css";
import "./styles.css";
import DeviceApp from "./devices/DeviceApp.svelte";
import { ExampleDeviceHost, isDeviceScenario } from "./devices/ExampleDeviceHost";
import { CoreDeviceHost } from "./devices/host";
import { DeviceStore, type PageLook } from "./devices/store.svelte";
import { hasWebViewHost } from "./host/HostBridge";
import { createSettingsDevData } from "./host/fixtures";

const isExample = !hasWebViewHost(), scenario = new URLSearchParams(location.search).get("scenario");
const store: DeviceStore = new DeviceStore(isExample ? new ExampleDeviceHost(isDeviceScenario(scenario) ? scenario : "default", () => store.catalog) : new CoreDeviceHost());
// The bridge of the settings window with the two functions that this page needs. It is there before mount, so an early state is kept.
Object.assign(window, { SettingsPageBridge: { applyState: (look: PageLook) => { store.look = look; }, requestClose: () => { void store.close(); } } });
if (isExample) store.look = createSettingsDevData("default");
const target = document.getElementById("root");
if (!target) throw new Error("The window could not start. Open it again.");
mount(DeviceApp, { target, props: { store } });
