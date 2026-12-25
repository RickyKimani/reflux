import '@fontsource/ibm-plex-sans/400.css';
import '@fontsource/ibm-plex-sans/400-italic.css';
import '@fontsource/ibm-plex-sans/500.css';
import '@fontsource/ibm-plex-sans/600.css';
import '@fontsource/ibm-plex-mono/400.css';
import '@fontsource/ibm-plex-mono/400-italic.css';
import '@fontsource/ibm-plex-mono/600.css';
import '@fontsource/noto-sans-math/400.css';
import './tokens.css';
import './app.css';
import { mount } from 'svelte';
import App from './components/App.svelte';
import { App as State, whenDrawn } from './app.svelte';
import { shell } from './shell';

const s = await shell();
const app = new State(s, window.localStorage);
// For the browser tests (criterion 10): the state, to read, never to drive.
(window as unknown as { __reflux: State }).__reflux = app;
mount(App, { target: document.getElementById('app') as HTMLElement, props: { app } });
// The editor loads beside the start (D7): the window is usable before it,
// and drawn before it (step 17).
whenDrawn(() => void import('./editor/host').then((m) => app.attach(m.createHost(app.hostApp))));
await app.start(new URLSearchParams(location.search));
