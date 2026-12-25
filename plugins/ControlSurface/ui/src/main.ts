import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "./styles.css";
import { applyTheme } from "../../../../ui/src/theme.ts";
import App from "./App.svelte";

applyTheme("komandir");
mount(App, { target: document.getElementById("root")! });
