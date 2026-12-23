import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "./styles.css";
import App from "./App.svelte";

const target = document.getElementById("root");
if (!target) throw new Error("The prototype page could not start. Reload the page.");
mount(App, { target });
