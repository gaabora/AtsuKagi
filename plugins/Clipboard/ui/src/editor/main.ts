import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "../styles.css";
import { applyTheme } from "../../../../../ui/src/theme.ts";
import Editor from "./Editor.svelte";

applyTheme("komandir");
mount(Editor, { target: document.getElementById("root")! });
