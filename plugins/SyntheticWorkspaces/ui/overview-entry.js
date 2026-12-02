import { flushSync, mount } from 'svelte';
import OverviewShell from './OverviewShell.svelte';
import controller from './overview-controller.js';
import '@karatala/ui-theme/komandir.css';
import './overview-shell.css';

const target = document.getElementById('overview-app');
flushSync(() => mount(OverviewShell, { target }));
controller.startOverview(window);
