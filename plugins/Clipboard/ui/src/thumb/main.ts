import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "../styles.css";
import { applyTheme } from "../../../../../ui/src/theme.ts";
import Thumb from "./Thumb.svelte";

applyTheme("komandir");
mount(Thumb, { target: document.getElementById("root")! });
