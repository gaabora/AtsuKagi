import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
// Only the UiComboButton look of Rachana. Its rules apply under [data-appearance="rachana-dark"], which App sets on the root.
import "@karatala/ui-rachana/combo-button.css";
import "@karatala/ui-rachana/combo-list.css";
import "@karatala/ui-rachana/menu-list.css";
import "./styles.css";
import App from "./App.svelte";

const target = document.getElementById("root");
if (!target) throw new Error("The prototype page could not start. Reload the page.");
mount(App, { target });
