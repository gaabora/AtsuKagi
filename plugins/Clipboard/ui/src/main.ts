import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
// Only the UiComboButton look of Rachana. Its rules apply under [data-appearance="rachana-dark"], which index.html sets on the root.
import "@karatala/ui-rachana/combo-button.css";
import "@karatala/ui-rachana/combo-list.css";
import "@karatala/ui-rachana/menu-list.css";
import "./styles.css";
import { applyTheme } from "../../../../ui/src/theme.ts";
import App from "./App.svelte";

applyTheme("komandir");
mount(App, { target: document.getElementById("root")! });
