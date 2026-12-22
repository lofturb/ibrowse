'use strict';

/*
 * IBrowse Remote 2.0
 * ------------------
 * Servidor de "navegador remoto" para el iPad mini 1 (iOS 9, armv7).
 *
 * Un Chrome moderno (via Playwright) renderiza las paginas en el PC y el
 * servidor envia fotogramas JPEG por TCP al iPad. El iPad solo dibuja las
 * imagenes y devuelve toques, desplazamientos y texto. Asi el iPad puede ver
 * webs actuales (JavaScript moderno, modulos, WebAssembly, TLS nuevo, CSS
 * nuevo...) aunque su WebKit sea de 2015.
 *
 * Un solo puerto (8099 por defecto) atiende:
 *   - HTTP:  GET /health, GET / (pagina de estado)
 *   - IBRP:  protocolo binario propio por TCP para la app IBrowse
 *
 * Formato de trama IBRP (big endian):
 *   [uint32 longitud][uint8 tipo][carga]
 *     tipo 1 = JSON UTF-8 (en ambas direcciones)
 *     tipo 2 = fotograma JPEG (servidor -> iPad)
 *              carga = [uint32 largoMetadatos][JSON metadatos][bytes JPEG]
 */

const http = require('node:http');
const net = require('node:net');
const os = require('node:os');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright-core');

const VERSION = '2.0.0';
const PORT = Number(process.env.PORT || process.env.REMOTE_PORT || 8099);
const HOST = process.env.HOST || '0.0.0.0';
const PROFILE_DIR = path.resolve(process.env.REMOTE_PROFILE_DIR ||
  path.join(__dirname, '.chrome-profile'));
const HEADLESS = process.env.REMOTE_HEADLESS !== '0';
const JPEG_QUALITY = clampInt(Number(process.env.REMOTE_QUALITY || 62), 20, 95);
const MAX_FPS = clampInt(Number(process.env.REMOTE_MAX_FPS || 15), 1, 30);
const FRAME_INTERVAL_MS = Math.floor(1000 / MAX_FPS);
const VERBOSE = process.env.REMOTE_VERBOSE !== '0';
const NAV_TIMEOUT_MS = Number(process.env.REMOTE_NAV_TIMEOUT_MS || 45000);
const DEFAULT_WIDTH = 768;
const DEFAULT_HEIGHT = 920;
const MAX_JSON_BYTES = 4 * 1024 * 1024;
const MAX_FRAME_BYTES = 4 * 1024 * 1024;
const MAX_PENDING_WRITE = 2 * 1024 * 1024;
const FRAME_JSON = 1;
const FRAME_JPEG = 2;

function clampInt(value, min, max) {
  const n = Math.round(Number(value));
  if (!Number.isFinite(n)) { return min; }
  return Math.min(max, Math.max(min, n));
}

function log() {
  if (!VERBOSE) { return; }
  const args = Array.prototype.slice.call(arguments);
  console.log('[remote]', new Date().toISOString().slice(11, 19), ...args);
}

function nowMs() { return Date.now(); }

function lanAddresses() {
  const out = [];
  const ifaces = os.networkInterfaces();
  for (const name of Object.keys(ifaces)) {
    for (const entry of ifaces[name] || []) {
      if (entry.family === 'IPv4' && !entry.internal) {
        out.push({ name, address: entry.address });
      }
    }
  }
  return out;
}

function findChrome() {
  const env = process.env.CHROME_PATH;
  if (env && fs.existsSync(env)) { return env; }
  const candidates = [];
  if (process.platform === 'win32') {
    const roots = [process.env.PROGRAMFILES, process.env['PROGRAMFILES(X86)'],
      process.env.LOCALAPPDATA].filter(Boolean);
    for (const root of roots) {
      candidates.push(path.join(root, 'Google', 'Chrome', 'Application', 'chrome.exe'));
    }
    for (const root of [process.env['PROGRAMFILES(X86)'], process.env.PROGRAMFILES].filter(Boolean)) {
      candidates.push(path.join(root, 'Microsoft', 'Edge', 'Application', 'msedge.exe'));
    }
  } else if (process.platform === 'darwin') {
    candidates.push('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome');
    candidates.push('/Applications/Chromium.app/Contents/MacOS/Chromium');
    candidates.push('/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge');
  } else {
    candidates.push('/usr/bin/google-chrome', '/usr/bin/google-chrome-stable',
      '/usr/bin/chromium', '/usr/bin/chromium-browser', '/opt/google/chrome/chrome',
      '/snap/bin/chromium');
  }
  for (const candidate of candidates) {
    try { if (fs.existsSync(candidate)) { return candidate; } } catch (e) { /* ignorar */ }
  }
  return '';
}

/* ------------------------------------------------------------------------- */
/*  Protocolo                                                                 */
/* ------------------------------------------------------------------------- */

function encodeJSON(obj) {
  const body = Buffer.from(JSON.stringify(obj), 'utf8');
  const out = Buffer.allocUnsafe(5 + body.length);
  out.writeUInt32BE(body.length + 1, 0);
  out.writeUInt8(FRAME_JSON, 4);
  body.copy(out, 5);
  return out;
}

function encodeFrame(meta, jpeg) {
  const metaBuf = Buffer.from(JSON.stringify(meta), 'utf8');
  const total = 1 + 4 + metaBuf.length + jpeg.length;
  const out = Buffer.allocUnsafe(4 + total);
  out.writeUInt32BE(total, 0);
  out.writeUInt8(FRAME_JPEG, 4);
  out.writeUInt32BE(metaBuf.length, 5);
  metaBuf.copy(out, 9);
  jpeg.copy(out, 9 + metaBuf.length);
  return out;
}

/* ------------------------------------------------------------------------- */
/*  Navegador                                                                 */
/* ------------------------------------------------------------------------- */

let context = null;
let browserPromise = null;
let browserVersion = '';
const clients = new Set();
const pageToTab = new Map();
let tabSeq = 0;

const INIT_SCRIPT = String.raw`(function () {
  if (window.top !== window) { return; }
  try { Object.defineProperty(navigator, 'webdriver', { get: function () { return undefined; } }); } catch (e) {}
  var send = window.__ibrowseEvent;
  if (typeof send !== 'function') { return; }

  function emit(payload) {
    try { var p = send(payload); if (p && p.catch) { p.catch(function () {}); } } catch (e) {}
  }

  var stateTimer = null;
  var lastHref = '';
  var lastTitle = '';
  function snapshot(reason, force) {
    var href = '';
    try { href = location.href; } catch (e) {}
    var title = '';
    try { title = document.title || ''; } catch (e) {}
    if (!force && href === lastHref && title === lastTitle) { return; }
    lastHref = href; lastTitle = title;
    emit({ kind: 'state', url: href, title: title, reason: reason });
  }
  function scheduleState(reason) {
    clearTimeout(stateTimer);
    stateTimer = setTimeout(function () { snapshot(reason, false); }, 100);
  }

  try {
    ['pushState', 'replaceState'].forEach(function (name) {
      var original = history[name];
      if (typeof original !== 'function') { return; }
      history[name] = function () {
        var result = original.apply(this, arguments);
        scheduleState('history');
        return result;
      };
    });
  } catch (e) {}
  window.addEventListener('popstate', function () { scheduleState('popstate'); });
  window.addEventListener('hashchange', function () { scheduleState('hash'); });
  window.addEventListener('DOMContentLoaded', function () { snapshot('dcl', true); });
  window.addEventListener('load', function () { snapshot('load', true); });
  // Al arrancar el script (document-start) aun no existe <head>; observar
  // el documento entero funciona siempre y snapshot() descarta lo que no
  // sean cambios reales de URL o titulo (SPA que actualizan document.title).
  try {
    new MutationObserver(function () { scheduleState('title'); })
      .observe(document, { subtree: true, childList: true, characterData: true });
  } catch (e) {}

  function isEditable(el) {
    if (!el || el.nodeType !== 1) { return false; }
    var tag = el.tagName;
    if (tag === 'TEXTAREA') { return true; }
    if (tag === 'INPUT') {
      var type = String(el.getAttribute('type') || 'text').toLowerCase();
      return ['button', 'submit', 'reset', 'checkbox', 'radio', 'file', 'image',
        'hidden', 'range', 'color'].indexOf(type) === -1;
    }
    return !!el.isContentEditable;
  }

  function describe(el) {
    var tag = el.tagName;
    var type = tag === 'INPUT'
      ? String(el.getAttribute('type') || 'text').toLowerCase()
      : (tag === 'TEXTAREA' ? 'textarea' : 'contenteditable');
    var value = '';
    try { value = el.isContentEditable ? (el.innerText || '') : (el.value || ''); } catch (e) {}
    var placeholder = '';
    try {
      placeholder = el.getAttribute('placeholder') || el.getAttribute('aria-label') ||
        el.getAttribute('aria-placeholder') || el.getAttribute('title') || '';
    } catch (e) {}
    var label = '';
    try {
      var id = el.getAttribute('id');
      if (id) {
        var lab = document.querySelector('label[for="' + id.replace(/"/g, '\\"') + '"]');
        if (lab) { label = (lab.innerText || lab.textContent || '').trim(); }
      }
      if (!label) {
        var closest = el.closest ? el.closest('label') : null;
        if (closest) { label = (closest.innerText || closest.textContent || '').trim(); }
      }
    } catch (e) {}
    return {
      tag: tag,
      type: type,
      multiline: tag === 'TEXTAREA' || !!el.isContentEditable,
      value: String(value || ''),
      placeholder: String(placeholder || ''),
      label: String(label || '').slice(0, 80),
      maxLength: (typeof el.maxLength === 'number' && el.maxLength > 0) ? el.maxLength : 0,
      name: String(el.getAttribute('name') || '')
    };
  }

  window.addEventListener('focusin', function (event) {
    var el = event.target;
    if (!isEditable(el)) { return; }
    emit({ kind: 'focus', field: describe(el) });
  }, true);

  window.addEventListener('focusout', function (event) {
    var el = event.target;
    if (!isEditable(el)) { return; }
    emit({ kind: 'blur' });
  }, true);

  snapshot('init', true);
})();`;

async function ensureBrowser() {
  if (context) { return context; }
  if (browserPromise) { return browserPromise; }

  browserPromise = (async function () {
    fs.mkdirSync(PROFILE_DIR, { recursive: true });
    const executablePath = findChrome();
    const options = {
      headless: HEADLESS,
      viewport: { width: DEFAULT_WIDTH, height: DEFAULT_HEIGHT },
      deviceScaleFactor: 1,
      locale: 'es-ES',
      timezoneId: 'America/Caracas',
      acceptDownloads: true,
      args: [
        '--disable-blink-features=AutomationControlled',
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-background-timer-throttling',
        '--disable-backgrounding-occluded-windows',
        '--disable-renderer-backgrounding',
        '--autoplay-policy=no-user-gesture-required',
        '--hide-crash-restore-bubble'
      ]
    };
    if (process.env.REMOTE_NO_SANDBOX === '1' ||
        (typeof process.getuid === 'function' && process.getuid() === 0)) {
      options.args.push('--no-sandbox');
    }
    if (executablePath) { options.executablePath = executablePath; }

    const ctx = await chromium.launchPersistentContext(PROFILE_DIR, options);
    try {
      browserVersion = ctx.browser() ? ctx.browser().version() : '';
    } catch (e) { browserVersion = ''; }

    try {
      await ctx.addInitScript({ content: INIT_SCRIPT });
    } catch (e) {
      log('addInitScript:', e.message);
    }
    try {
      await ctx.exposeBinding('__ibrowseEvent', onPageBinding);
    } catch (e) {
      log('exposeBinding:', e.message);
    }

    ctx.on('close', function () {
      log('navegador cerrado');
      context = null;
      browserPromise = null;
      for (const client of clients) { client.close('El navegador del servidor se cerró.'); }
    });

    // La primera pestaña que abre el contexto persistente es un about:blank
    // que no necesitamos.
    try {
      for (const page of ctx.pages()) {
        await page.close().catch(function () {});
      }
    } catch (e) {}

    context = ctx;
    log('Chrome listo:', browserVersion || '(version desconocida)', 'perfil:', PROFILE_DIR);
    return ctx;
  })();

  try {
    return await browserPromise;
  } catch (error) {
    browserPromise = null;
    throw new Error('No se pudo iniciar Chrome/Edge: ' + (error && error.message || error) +
      ' (define CHROME_PATH si hace falta)');
  }
}

function normalizeURL(raw) {
  const value = String(raw == null ? '' : raw).trim();
  if (!value || value === 'about:blank') { return ''; }
  return value;
}

function onPageBinding(source, payload) {
  const page = source && source.page;
  if (!page || !payload || typeof payload !== 'object') { return; }
  const tab = pageToTab.get(page);
  if (!tab || tab.client.closed) { return; }
  const state = tab.state;

  if (payload.kind === 'state') {
    const url = normalizeURL(payload.url);
    const title = String(payload.title == null ? '' : payload.title).trim();
    if (url) { state.url = url; }
    if (title) { state.title = title; }
    const reason = String(payload.reason || '');
    if (reason === 'dcl') {
      state.progress = Math.max(state.progress, 0.8);
    } else if (reason === 'load') {
      state.loading = false;
      state.progress = 1;
    } else if (reason === 'history' || reason === 'popstate' || reason === 'hash') {
      if (!state.loading) { state.progress = 1; }
      refreshHistory(tab).then(function () { sendState(tab); });
    } else if (reason === 'title' && !state.loading) {
      state.progress = 1;
    }
    sendState(tab);
  } else if (payload.kind === 'focus') {
    const field = payload.field || {};
    tab.client.sendJSON({
      t: 'focus',
      tabId: tab.id,
      field: {
        tag: String(field.tag || 'INPUT'),
        type: String(field.type || 'text'),
        multiline: !!field.multiline,
        value: String(field.value || ''),
        placeholder: String(field.placeholder || ''),
        label: String(field.label || ''),
        maxLength: Number(field.maxLength || 0),
        name: String(field.name || '')
      }
    });
  } else if (payload.kind === 'blur') {
    tab.client.sendJSON({ t: 'blur', tabId: tab.id });
  }
}

async function ensureCDP(tab) {
  if (!tab.cdp) {
    const ctx = await (tab.client.context || ensureBrowser());
    tab.cdp = await ctx.newCDPSession(tab.page);
    tab.cdpWired = false;
  }
  if (!tab.cdpWired) {
    tab.cdpWired = true;
    tab.cdp.on('Page.screencastFrame', function (event) {
      onScreencastFrame(tab, event);
    });
  }
  return tab.cdp;
}

function onScreencastFrame(tab, event) {
  const client = tab.client;
  const cdp = tab.cdp;
  if (cdp && event.sessionId != null) {
    cdp.send('Page.screencastFrameAck', { sessionId: event.sessionId }).catch(function () {});
  }
  if (!tab.screencastOn || client.closed || !event.data) { return; }

  let jpeg;
  try { jpeg = Buffer.from(event.data, 'base64'); } catch (e) { return; }
  if (!jpeg.length) { return; }
  const md = event.metadata || {};
  const meta = {
    tabId: tab.id,
    w: Number(md.deviceWidth) || client.width,
    h: Number(md.deviceHeight) || client.height
  };

  const now = nowMs();
  const elapsed = now - tab.lastFrameSentAt;
  if (elapsed >= FRAME_INTERVAL_MS && !tab.pendingFrame) {
    tab.lastFrameSentAt = now;
    client.sendFrame(meta, jpeg);
    return;
  }

  // Llegan fotogramas mas rapido de lo que interesa al iPad: nos quedamos
  // solo con el mas reciente y lo emitimos cuando toca.
  tab.pendingFrame = { meta: meta, jpeg: jpeg };
  if (!tab.flushTimer) {
    const wait = Math.max(4, FRAME_INTERVAL_MS - elapsed);
    tab.flushTimer = setTimeout(function () {
      tab.flushTimer = null;
      const pending = tab.pendingFrame;
      tab.pendingFrame = null;
      if (!pending || !tab.screencastOn || client.closed) { return; }
      tab.lastFrameSentAt = nowMs();
      client.sendFrame(pending.meta, pending.jpeg);
    }, wait);
  }
}

function delay(ms) {
  return new Promise(function (resolve) { setTimeout(resolve, ms); });
}

async function bringTabToFront(tab) {
  try {
    await tab.page.bringToFront();
    return true;
  } catch (e) {
    log('bringToFront:', tab.id, e.message);
    return false;
  }
}

async function startScreencast(tab) {
  const client = tab.client;
  if (client.closed || tab.screencastOn) { return; }
  let cdp;
  try { cdp = await ensureCDP(tab); } catch (e) { log('CDP:', e.message); return; }
  if (client.closed || tab.screencastOn || client.activeTabId !== tab.id || tab.closed) { return; }
  tab.screencastOn = true;
  tab.lastFrameSentAt = 0;
  for (let attempt = 0; attempt < 6; attempt += 1) {
    if (client.closed || tab.closed || client.activeTabId !== tab.id) {
      tab.screencastOn = false;
      return;
    }
    // En Chrome headless (sobre todo en Linux) una pestaña recien creada o
    // tras cerrar otras puede tardar unos ms en ser la pagina activa.
    await bringTabToFront(tab);
    try {
      await cdp.send('Page.startScreencast', {
        format: 'jpeg',
        quality: JPEG_QUALITY,
        maxWidth: client.width,
        maxHeight: client.height,
        everyNthFrame: 1
      });
      log('screencast ON', tab.id, client.width + 'x' + client.height);
      return;
    } catch (e) {
      if (attempt >= 5) {
        log('startScreencast:', e.message);
      } else {
        await delay(100 + attempt * 100);
      }
    }
  }
  tab.screencastOn = false;
}

async function stopScreencast(tab) {
  if (tab.flushTimer) { clearTimeout(tab.flushTimer); tab.flushTimer = null; }
  tab.pendingFrame = null;
  if (!tab.screencastOn) { return; }
  tab.screencastOn = false;
  try {
    if (tab.cdp) { await tab.cdp.send('Page.stopScreencast'); }
  } catch (e) { /* ignorar */ }
}

function sendState(tab, force) {
  const client = tab.client;
  if (client.closed) { return; }
  const state = tab.state;
  const key = [state.url, state.title, state.loading ? 1 : 0,
    Math.round(state.progress * 100), state.canGoBack ? 1 : 0,
    state.canGoForward ? 1 : 0].join('|');
  if (!force && key === tab.lastStateKey) { return; }
  tab.lastStateKey = key;
  client.sendJSON({
    t: 'state',
    tabId: tab.id,
    url: state.url,
    title: state.title,
    loading: state.loading,
    progress: state.progress,
    canGoBack: state.canGoBack,
    canGoForward: state.canGoForward
  });
}

function withTimeout(promise, ms, fallback) {
  return new Promise(function (resolve) {
    let done = false;
    const timer = setTimeout(function () {
      if (!done) { done = true; resolve(fallback); }
    }, ms);
    promise.then(function (value) {
      if (!done) { done = true; clearTimeout(timer); resolve(value); }
    }).catch(function () {
      if (!done) { done = true; clearTimeout(timer); resolve(fallback); }
    });
  });
}

async function refreshHistory(tab) {
  try {
    if (!tab.cdp) { return; }
    const history = await tab.cdp.send('Page.getNavigationHistory');
    const index = Number(history.currentIndex);
    const entries = Array.isArray(history.entries) ? history.entries : [];
    const total = entries.length;
    // Toda pestaña nueva de Chrome nace en about:blank; ese blanco inicial no
    // debe contar como "atrás" para que el botón no se active en la primera web.
    let start = 0;
    while (start < total - 1) {
      const first = String(entries[start].url || '');
      if (first === '' || first === 'about:blank') { start += 1; } else { break; }
    }
    tab.state.canGoBack = index > start;
    tab.state.canGoForward = index >= 0 && index < total - 1;
  } catch (e) { /* ignorar */ }
}

async function refreshMeta(tab) {
  try {
    const url = normalizeURL(tab.page.url());
    if (url) { tab.state.url = url; }
  } catch (e) {}
  const title = await withTimeout(tab.page.title().catch(function () { return ''; }), 1500, '');
  if (title) { tab.state.title = String(title).trim(); }
  await refreshHistory(tab);
}

function wirePage(tab) {
  const page = tab.page;
  const client = tab.client;

  page.on('framenavigated', function (frame) {
    if (client.closed || frame !== page.mainFrame()) { return; }
    const url = normalizeURL(frame.url());
    if (!url) { return; }
    tab.state.url = url;
    tab.state.loading = true;
    tab.state.progress = Math.max(tab.state.progress, 0.25);
    sendState(tab, true);
    refreshHistory(tab).then(function () { sendState(tab); });
  });

  page.on('domcontentloaded', function () {
    if (client.closed) { return; }
    tab.state.progress = Math.max(tab.state.progress, 0.8);
    sendState(tab);
    refreshHistory(tab);
  });

  page.on('load', function () {
    if (client.closed) { return; }
    tab.state.loading = false;
    tab.state.progress = 1;
    refreshMeta(tab).then(function () { sendState(tab); }).catch(function () { sendState(tab); });
  });

  page.on('close', function () {
    if (tab.closed) { return; }
    tab.closed = true;
    pageToTab.delete(page);
    if (client.tabs.get(tab.id) === tab) {
      client.tabs.delete(tab.id);
      if (client.activeTabId === tab.id) { client.activeTabId = null; }
    }
    if (tab.flushTimer) { clearTimeout(tab.flushTimer); tab.flushTimer = null; }
    tab.screencastOn = false;
    if (!client.closed) { client.sendJSON({ t: 'closed', tabId: tab.id }); }
  });

  page.on('crash', function () {
    if (!client.closed) {
      client.sendJSON({ t: 'error', tabId: tab.id, message: 'La pestaña se bloqueó y se cerró.' });
    }
  });

  page.on('dialog', function (dialog) {
    dialog.accept().catch(function () {});
  });

  page.on('popup', function (popup) {
    if (client.closed) { return; }
    registerPopup(tab, popup).catch(function (error) {
      log('popup:', error.message);
    });
  });
}

async function registerTab(client, page, meta) {
  const id = 't' + (++tabSeq);
  const tab = {
    id: id,
    client: client,
    page: page,
    cdp: null,
    cdpWired: false,
    screencastOn: false,
    lastFrameSentAt: 0,
    pendingFrame: null,
    flushTimer: null,
    closed: false,
    needsViewport: true,
    viewportW: 0,
    viewportH: 0,
    navSeq: 0,
    lastStateKey: '',
    meta: meta || {},
    state: {
      url: '', title: '', loading: false, progress: 0,
      canGoBack: false, canGoForward: false
    }
  };
  client.tabs.set(id, tab);
  pageToTab.set(page, tab);
  wirePage(tab);
  try { await ensureCDP(tab); } catch (e) { log('CDP init:', e.message); }
  return tab;
}

async function registerPopup(openerTab, popupPage) {
  const client = openerTab.client;
  if (client.closed) { try { await popupPage.close(); } catch (e) {} return; }
  const tab = await registerTab(client, popupPage, { popup: true, openerTabId: openerTab.id });
  let url = '';
  try { url = normalizeURL(popupPage.url()); } catch (e) {}
  if (url) { tab.state.url = url; }
  client.sendJSON({ t: 'popup', tabId: tab.id, openerTabId: openerTab.id, url: url });
  tab.state.loading = true;
  tab.state.progress = 0.2;
  sendState(tab, true);
  log('popup', tab.id, 'desde', openerTab.id, url);
}

function friendlyError(message) {
  const text = String(message || '');
  if (/ERR_NAME_NOT_RESOLVED/i.test(text)) { return 'No se encontró el servidor (DNS). Revisa que la dirección esté bien escrita.'; }
  if (/ERR_CONNECTION_REFUSED/i.test(text)) { return 'El servidor rechazó la conexión.'; }
  if (/ERR_CONNECTION_TIMED_OUT|ERR_TIMED_OUT/i.test(text)) { return 'La conexión tardó demasiado.'; }
  if (/ERR_INTERNET_DISCONNECTED/i.test(text)) { return 'El PC no tiene conexión a Internet.'; }
  if (/ERR_CERT_|ERR_SSL_/i.test(text)) { return 'La web tiene un problema de certificado HTTPS.'; }
  if (/ERR_TOO_MANY_REDIRECTS/i.test(text)) { return 'La web redirige demasiadas veces.'; }
  if (/ERR_ABORTED/i.test(text)) { return 'Carga interrumpida.'; }
  if (/Timeout \d+ms exceeded/i.test(text)) { return 'La web tardó demasiado en responder.'; }
  if (/Target (page, context or browser )?(has been )?closed/i.test(text)) { return 'La pestaña se cerró.'; }
  return 'No se pudo cargar la página.';
}

async function activateTab(client, tabId) {
  const tab = client.tabs.get(tabId);
  if (!tab || client.closed) { return; }
  const previous = client.activeTabId && client.activeTabId !== tabId
    ? client.tabs.get(client.activeTabId) : null;
  if (previous) { await stopScreencast(previous); }
  client.activeTabId = tabId;

  try { await tab.page.bringToFront(); } catch (e) {}
  if (tab.needsViewport || tab.viewportW !== client.width || tab.viewportH !== client.height) {
    try {
      await tab.page.setViewportSize({ width: client.width, height: client.height });
      tab.viewportW = client.width;
      tab.viewportH = client.height;
      tab.needsViewport = false;
    } catch (e) { log('setViewportSize:', e.message); }
  }
  await refreshMeta(tab);
  sendState(tab, true);
  await startScreencast(tab);
}

function navigateTab(tab, rawUrl) {
  const client = tab.client;
  let url = String(rawUrl == null ? '' : rawUrl).trim();
  if (!url) { sendState(tab, true); return; }
  if (/^about:blank$/i.test(url)) {
    url = 'about:blank';
  } else if (!/^https?:\/\//i.test(url)) {
    client.sendJSON({ t: 'error', tabId: tab.id, message: 'Solo se permiten direcciones http y https.' });
    return;
  }

  const seq = ++tab.navSeq;
  tab.state.url = url === 'about:blank' ? '' : url;
  tab.state.title = '';
  tab.state.loading = true;
  tab.state.progress = 0.12;
  tab.lastStateKey = '';
  sendState(tab, true);

  (async function () {
    try {
      await tab.page.goto(url, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT_MS });
      if (seq !== tab.navSeq || client.closed) { return; }
      tab.state.loading = false;
      tab.state.progress = 1;
      await refreshMeta(tab);
      sendState(tab, true);
    } catch (error) {
      if (seq !== tab.navSeq || client.closed) { return; }
      const text = String(error && error.message || error);
      if (/ERR_ABORTED|interrupted by another navigation/i.test(text)) { return; }
      const timeout = /Timeout \d+ms exceeded/i.test(text);
      let currentURL = '';
      try { currentURL = normalizeURL(tab.page.url()); } catch (e) {}
      tab.state.loading = false;
      tab.state.progress = timeout ? 1 : 0;
      await refreshMeta(tab);
      sendState(tab, true);

      if (timeout && currentURL && currentURL !== 'about:blank') {
        // La pagina existe aunque no haya disparado DOMContentLoaded a tiempo.
        client.sendJSON({ t: 'notice', tabId: tab.id,
          message: 'La página sigue cargando lentamente.' });
        return;
      }
      client.sendJSON({
        t: 'error',
        tabId: tab.id,
        message: friendlyError(text),
        detail: text.slice(0, 300)
      });
    }
  })();
}

async function openTab(client, msg) {
  let ctx;
  try {
    ctx = await ensureBrowser();
  } catch (error) {
    client.sendJSON({ t: 'error', tabId: null, reqId: msg.reqId,
      message: friendlyError(error.message) + ' ' + error.message });
    return;
  }
  if (client.closed) { return; }

  let page;
  try {
    page = await ctx.newPage();
  } catch (error) {
    client.sendJSON({ t: 'error', tabId: null, reqId: msg.reqId,
      message: 'No se pudo abrir la pestaña: ' + error.message });
    return;
  }
  const tab = await registerTab(client, page, { reqId: msg.reqId });
  client.sendJSON({ t: 'opened', reqId: msg.reqId, tabId: tab.id });
  if (!client.activeTabId) {
    await activateTab(client, tab.id);
  }
  const url = typeof msg.url === 'string' ? msg.url.trim() : '';
  if (url) {
    navigateTab(tab, url);
  } else {
    tab.state.loading = false;
    tab.state.progress = 0;
    sendState(tab, true);
  }
  log('tab abierta', tab.id, url || '(vacia)');
}

async function closeTab(client, tabId) {
  const tab = client.tabs.get(tabId);
  if (!tab) { return; }
  await stopScreencast(tab);
  tab.closed = true;
  pageToTab.delete(tab.page);
  client.tabs.delete(tabId);
  if (client.activeTabId === tabId) { client.activeTabId = null; }
  try { await tab.page.close(); } catch (e) {}
  client.sendJSON({ t: 'closed', tabId: tabId });
}

async function resizeClient(client, width, height) {
  const w = clampInt(width, 320, 1600);
  const h = clampInt(height, 240, 2000);
  if (w === client.width && h === client.height) { return; }
  client.width = w;
  client.height = h;
  for (const tab of client.tabs.values()) { tab.needsViewport = true; }
  const active = client.tabs.get(client.activeTabId);
  if (!active) { return; }
  await stopScreencast(active);
  try {
    await active.page.setViewportSize({ width: w, height: h });
    active.viewportW = w;
    active.viewportH = h;
    active.needsViewport = false;
  } catch (e) { log('resize viewport:', e.message); }
  sendState(active, true);
  await startScreencast(active);
  log('resize', active.id, w + 'x' + h);
}

/* ------------------------------------------------------------------------- */
/*  Entrada remota                                                            */
/* ------------------------------------------------------------------------- */

async function tapTab(tab, x, y) {
  if (!tab.cdp) { return; }
  const px = Number(x), py = Number(y);
  if (!Number.isFinite(px) || !Number.isFinite(py)) { return; }
  const base = { x: px, y: py };
  try {
    await tab.cdp.send('Input.dispatchMouseEvent', Object.assign({ type: 'mouseMoved', button: 'none' }, base));
    await tab.cdp.send('Input.dispatchMouseEvent', Object.assign({ type: 'mousePressed', button: 'left', buttons: 1, clickCount: 1 }, base));
    await tab.cdp.send('Input.dispatchMouseEvent', Object.assign({ type: 'mouseReleased', button: 'left', buttons: 0, clickCount: 1 }, base));
  } catch (e) { log('tap:', e.message); }
}

async function scrollTab(tab, x, y, dx, dy) {
  if (!tab.cdp) { return; }
  const px = Number(x), py = Number(y);
  const ddx = Number(dx), ddy = Number(dy);
  if (![px, py, ddx, ddy].every(Number.isFinite)) { return; }
  try {
    await tab.cdp.send('Input.dispatchMouseEvent', {
      type: 'mouseWheel', x: px, y: py, deltaX: ddx, deltaY: ddy
    });
  } catch (e) { log('scroll:', e.message); }
}

const APPLY_TEXT_JS = function (value) {
  const el = document.activeElement;
  if (!el) { return false; }
  if (el.isContentEditable) {
    el.innerText = value;
    try { el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: value })); }
    catch (e) { el.dispatchEvent(new Event('input', { bubbles: true })); }
    return true;
  }
  if (!('value' in el)) { return false; }
  const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
  const descriptor = Object.getOwnPropertyDescriptor(proto, 'value');
  if (descriptor && descriptor.set) { descriptor.set.call(el, value); } else { el.value = value; }
  el.dispatchEvent(new Event('input', { bubbles: true }));
  el.dispatchEvent(new Event('change', { bubbles: true }));
  return true;
};

async function applyText(tab, value) {
  const text = String(value == null ? '' : value);
  try {
    await tab.page.evaluate(APPLY_TEXT_JS, text);
  } catch (e) {
    // Si la pagina navegó, el elemento enfocado ya no existe.
  }
}

const ALLOWED_KEYS = {
  Enter: 'Enter', Tab: 'Tab', Escape: 'Escape', Backspace: 'Backspace',
  Delete: 'Delete', ArrowUp: 'ArrowUp', ArrowDown: 'ArrowDown',
  ArrowLeft: 'ArrowLeft', ArrowRight: 'ArrowRight', Home: 'Home', End: 'End'
};

async function pressKey(tab, key) {
  const mapped = ALLOWED_KEYS[String(key || '')];
  if (!mapped) { return; }
  try {
    await tab.page.keyboard.press(mapped);
  } catch (e) { log('key:', e.message); }
}

async function blurTab(tab) {
  try {
    await tab.page.evaluate(function () {
      const el = document.activeElement;
      if (el && typeof el.blur === 'function') { el.blur(); }
    });
  } catch (e) {}
}

/* ------------------------------------------------------------------------- */
/*  Cliente TCP                                                               */
/* ------------------------------------------------------------------------- */

class Client {
  constructor(socket) {
    this.socket = socket;
    this.buffer = Buffer.alloc(0);
    this.tabs = new Map();
    this.activeTabId = null;
    this.width = DEFAULT_WIDTH;
    this.height = DEFAULT_HEIGHT;
    this.hello = false;
    this.closed = false;
    this.context = null;
    this.queue = Promise.resolve();
    this.remoteAddress = socket.remoteAddress || '';

    try { socket.setNoDelay(true); } catch (e) {}
    socket.on('data', (chunk) => this.onData(chunk));
    socket.on('error', (error) => { log('socket error:', error.message); this.close(); });
    socket.on('close', () => this.close('La conexión se cerró.'));

    clients.add(this);
    log('cliente conectado desde', this.remoteAddress);
  }

  enqueue(fn) {
    this.queue = this.queue.then(fn).catch((error) => {
      log('cola:', error && error.stack || error);
    });
    return this.queue;
  }

  sendJSON(obj) {
    if (this.closed || this.socket.destroyed) { return; }
    try { this.socket.write(encodeJSON(obj)); } catch (e) { this.close(e.message); }
  }

  sendFrame(meta, jpeg) {
    if (this.closed || this.socket.destroyed) { return; }
    try {
      if (this.socket.writableLength > MAX_PENDING_WRITE) { return; }
      this.socket.write(encodeFrame(meta, jpeg));
    } catch (e) { this.close(e.message); }
  }

  onData(chunk) {
    if (this.closed) { return; }
    this.buffer = this.buffer.length ? Buffer.concat([this.buffer, chunk]) : chunk;
    while (this.buffer.length >= 5) {
      const length = this.buffer.readUInt32BE(0);
      const type = this.buffer.readUInt8(4);
      if (length < 1 || length > MAX_JSON_BYTES + 1) {
        log('trama invalida del cliente:', length);
        this.close('Trama inválida.');
        return;
      }
      if (this.buffer.length < 4 + length) { break; }
      const payload = this.buffer.subarray(5, 4 + length);
      this.buffer = this.buffer.subarray(4 + length);
      if (type === FRAME_JSON) {
        let msg;
        try { msg = JSON.parse(payload.toString('utf8')); } catch (e) { continue; }
        this.onMessage(msg);
      }
    }
  }

  async onMessage(msg) {
    if (!msg || typeof msg !== 'object') { return; }
    const type = String(msg.t || '');
    if (type === 'ping') {
      this.sendJSON({ t: 'pong', id: msg.id || 0, time: nowMs() });
      return;
    }
    if (type === 'hello') {
      this.width = clampInt(msg.width || DEFAULT_WIDTH, 320, 1600);
      this.height = clampInt(msg.height || DEFAULT_HEIGHT, 240, 2000);
      this.hello = true;
      this.sendJSON({
        t: 'welcome', version: VERSION, width: this.width, height: this.height,
        maxFps: MAX_FPS, quality: JPEG_QUALITY
      });
      log('hello', this.remoteAddress, this.width + 'x' + this.height);
      return;
    }
    if (!this.hello) { return; }

    switch (type) {
      case 'open':
        this.enqueue(() => openTab(this, msg));
        break;
      case 'selectTab':
        this.enqueue(() => activateTab(this, msg.tabId));
        break;
      case 'closeTab':
        this.enqueue(() => closeTab(this, msg.tabId));
        break;
      case 'resize':
        this.enqueue(() => resizeClient(this, msg.width, msg.height));
        break;
      case 'navigate': {
        const tab = this.tabs.get(msg.tabId);
        if (!tab) { break; }
        this.enqueue(() => {
          const current = this.tabs.get(msg.tabId);
          if (current) { navigateTab(current, msg.url); }
        });
        break;
      }
      case 'back': {
        const tab = this.tabs.get(msg.tabId);
        if (!tab || !tab.state.canGoBack) { break; }
        this.enqueue(async () => {
          if (!tab.state.canGoBack) { return; }
          try { await tab.page.goBack({ waitUntil: 'domcontentloaded', timeout: 20000 }); }
          catch (e) { /* la navegacion puede no existir */ }
          if (!tab.closed) { await refreshMeta(tab); sendState(tab, true); }
        });
        break;
      }
      case 'forward': {
        const tab = this.tabs.get(msg.tabId);
        if (!tab || !tab.state.canGoForward) { break; }
        this.enqueue(async () => {
          if (!tab.state.canGoForward) { return; }
          try { await tab.page.goForward({ waitUntil: 'domcontentloaded', timeout: 20000 }); }
          catch (e) { /* ignorar */ }
          if (!tab.closed) { await refreshMeta(tab); sendState(tab, true); }
        });
        break;
      }
      case 'reload': {
        const tab = this.tabs.get(msg.tabId);
        if (!tab) { break; }
        tab.state.loading = true;
        tab.state.progress = 0.15;
        sendState(tab, true);
        (async function () {
          try {
            await tab.page.reload({ waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT_MS });
            if (!tab.closed) {
              tab.state.loading = false;
              tab.state.progress = 1;
              await refreshMeta(tab);
              sendState(tab, true);
            }
          } catch (e) {
            if (!tab.closed) {
              tab.state.loading = false;
              sendState(tab, true);
              tab.client.sendJSON({ t: 'error', tabId: tab.id, message: friendlyError(e.message) });
            }
          }
        })();
        break;
      }
      case 'stop': {
        const tab = this.tabs.get(msg.tabId);
        if (!tab) { break; }
        tab.navSeq++;
        try { await tab.cdp.send('Page.stopLoading'); } catch (e) {}
        tab.state.loading = false;
        tab.state.progress = 1;
        sendState(tab, true);
        break;
      }
      case 'tap': {
        const tab = this.tabs.get(msg.tabId);
        if (tab) { tapTab(tab, msg.x, msg.y); }
        break;
      }
      case 'scroll': {
        const tab = this.tabs.get(msg.tabId);
        if (tab) { scrollTab(tab, msg.x, msg.y, msg.dx, msg.dy); }
        break;
      }
      case 'text': {
        const tab = this.tabs.get(msg.tabId);
        if (tab) { applyText(tab, msg.value); }
        break;
      }
      case 'key': {
        const tab = this.tabs.get(msg.tabId);
        if (tab) { pressKey(tab, msg.key); }
        break;
      }
      case 'blur': {
        const tab = this.tabs.get(msg.tabId);
        if (tab) { blurTab(tab); }
        break;
      }
      case 'reader': {
        const tab = this.tabs.get(msg.tabId);
        if (tab) { runReader(tab, msg.reqId); }
        break;
      }
      default:
        break;
    }
  }

  close(reason) {
    if (this.closed) { return; }
    this.closed = true;
    clients.delete(this);
    try { this.socket.destroy(); } catch (e) {}
    for (const tab of Array.from(this.tabs.values())) {
      tab.closed = true;
      try { pageToTab.delete(tab.page); } catch (e) {}
      if (tab.flushTimer) { clearTimeout(tab.flushTimer); tab.flushTimer = null; }
      try { tab.page.close().catch(function () {}); } catch (e) {}
    }
    this.tabs.clear();
    this.activeTabId = null;
    log('cliente desconectado', this.remoteAddress, reason ? '(' + reason + ')' : '');
  }
}

async function runReader(tab, reqId) {
  // Extraccion sencilla de articulo directamente en la pagina remota.
  try {
    const result = await tab.page.evaluate(function () {
      function textOf(el) { return el ? String(el.innerText || el.textContent || '').replace(/\s+\n/g, '\n').trim() : ''; }
      const candidates = ['article', 'main', '[role="main"]', '.post-content', '.entry-content', '#content', 'body'];
      let best = null, bestLen = 0;
      for (const sel of candidates) {
        document.querySelectorAll(sel).forEach(function (el) {
          const text = textOf(el);
          if (text.length > bestLen) { bestLen = text.length; best = { el: el, text: text }; }
        });
        if (best && bestLen > 1500) { break; }
      }
      if (!best) { return null; }
      const titleEl = document.querySelector('h1') || document.querySelector('title');
      const title = textOf(titleEl) || document.title || '';
      const authorEl = document.querySelector('meta[name="author"]') || document.querySelector('[rel="author"]');
      const author = authorEl ? String(authorEl.content || authorEl.innerText || authorEl.textContent || '').trim() : '';
      const clone = best.el.cloneNode(true);
      clone.querySelectorAll('script,style,noscript,iframe,svg,nav,footer,header,aside,form,button').forEach(function (n) { n.remove(); });
      const paragraphs = [];
      const blocks = clone.querySelectorAll('h1,h2,h3,p,li,blockquote,pre');
      if (blocks.length) {
        blocks.forEach(function (n) {
          const t = textOf(n);
          if (t.length >= 2) { paragraphs.push({ tag: n.tagName.toLowerCase(), text: t }); }
        });
      } else {
        best.text.split(/\n{2,}/).forEach(function (t) { if (t.trim()) { paragraphs.push({ tag: 'p', text: t.trim() }); } });
      }
      // La app iOS espera texto con parrafos separados por linea en blanco,
      // igual que el lector local (ibrowse-reader.js).
      let text = paragraphs.map(function (p) { return p.text; }).join('\n\n');
      if (!text) { text = best.text; }
      if (text.length > 140000) { text = text.slice(0, 140000) + '\n\n[Texto truncado por IBrowse]'; }
      return {
        title: title, author: author, text: text, url: location.href,
        length: text.length, paragraphs: paragraphs.slice(0, 400)
      };
    });
    tab.client.sendJSON({ t: 'readerResult', tabId: tab.id, reqId: reqId || 0, result: result || null });
  } catch (e) {
    tab.client.sendJSON({ t: 'readerResult', tabId: tab.id, reqId: reqId || 0, result: null });
  }
}

/* ------------------------------------------------------------------------- */
/*  HTTP: salud y pagina de estado                                            */
/* ------------------------------------------------------------------------- */

function statusPageHTML() {
  const lans = lanAddresses();
  const primary = lans.length ? lans[0].address : 'IP-del-PC';
  return '<!DOCTYPE html><html lang="es"><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<title>IBrowse Remote</title><style>' +
    'body{font-family:-apple-system,Segoe UI,Roboto,sans-serif;background:#10141c;color:#e8edf7;margin:0;padding:32px;line-height:1.5}' +
    '.wrap{max-width:680px;margin:0 auto}h1{margin:0 0 4px;font-size:28px}.ok{color:#5fd38d}.tag{color:#8b98b3}' +
    'code{background:#1c2433;padding:2px 7px;border-radius:6px;color:#9fd0ff}li{margin:6px 0}' +
    '.card{background:#161c28;border:1px solid #263043;border-radius:14px;padding:18px 22px;margin:18px 0}' +
    '</style></head><body><div class="wrap">' +
    '<h1>IBrowse <span class="ok">Remote</span></h1>' +
    '<p class="tag">Servidor de navegador remoto &middot; version ' + VERSION + ' &middot; <span class="ok">activo</span></p>' +
    '<div class="card"><h2>Conectar el iPad</h2><ol>' +
    '<li>En el iPad abre <b>IBrowse &rarr; Men&uacute; &rarr; Ajustes &rarr; Modo Remoto</b>.</li>' +
    '<li>Activa el interruptor y escribe la direcci&oacute;n <code>' + primary + ':' + PORT + '</code>.</li>' +
    '<li>Pulsa <b>Probar conexi&oacute;n</b>. Debe decir que el servidor responde.</li>' +
    '<li>Vuelve al navegador y escribe cualquier direcci&oacute;n o b&uacute;squeda.</li>' +
    '</ol><p class="tag">El iPad debe estar en la misma WiFi que este PC. El PC tiene que seguir encendido con este servidor en marcha.</p></div>' +
    '<div class="card"><h2>Estado</h2><ul>' +
    '<li>Clientes conectados: <b>' + clients.size + '</b></li>' +
    '<li>Chrome: <b>' + (browserVersion || 'iniciado al primer uso') + '</b></li>' +
    '<li>Calidad JPEG: <b>' + JPEG_QUALITY + '</b> &middot; FPS max: <b>' + MAX_FPS + '</b></li>' +
    '<li>Direcciones de este PC: ' + lans.map(function (l) { return '<code>' + l.address + ':' + PORT + '</code> (' + l.name + ')'; }).join(', ') + '</li>' +
    '</ul><p class="tag">Diagn&oacute;stico: <a style="color:#9fd0ff" href="/health">/health</a></p></div>' +
    '</div></body></html>';
}

const httpServer = http.createServer(function (req, res) {
  let pathname = '/';
  try { pathname = new URL(req.url, 'http://localhost').pathname; } catch (e) {}
  if (pathname === '/health') {
    const body = JSON.stringify({
      ok: true, app: 'ibrowse-remote', version: VERSION,
      chrome: browserVersion || null, clients: clients.size,
      fps: MAX_FPS, quality: JPEG_QUALITY, port: PORT,
      uptime: Math.round(process.uptime())
    });
    res.writeHead(200, {
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Length': Buffer.byteLength(body),
      'Access-Control-Allow-Origin': '*',
      'Cache-Control': 'no-store'
    });
    res.end(body);
    return;
  }
  if (pathname === '/' || pathname === '/index.html') {
    const body = statusPageHTML();
    res.writeHead(200, {
      'Content-Type': 'text/html; charset=utf-8',
      'Content-Length': Buffer.byteLength(body),
      'Cache-Control': 'no-store'
    });
    res.end(body);
    return;
  }
  const body = JSON.stringify({ ok: false, error: 'No encontrado' });
  res.writeHead(404, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(body);
});

/* ------------------------------------------------------------------------- */
/*  Arranque: un solo puerto para HTTP e IBRP                                 */
/* ------------------------------------------------------------------------- */

const tcpServer = net.createServer(function (socket) {
  socket.once('data', function (first) {
    socket.pause();
    try { socket.unshift(first); } catch (e) {}
    const head = first.subarray(0, 8).toString('latin1');
    if (/^(GET|HEAD|POST|OPTIONS|PUT|DELETE) /.test(head)) {
      httpServer.emit('connection', socket);
    } else {
      const client = new Client(socket);
      client.context = ensureBrowser().catch(function (error) {
        client.sendJSON({ t: 'error', tabId: null, message: error.message });
      });
    }
    socket.resume();
  });
  socket.on('error', function (error) {
    if (error && error.code !== 'ECONNRESET' && error.code !== 'EPIPE') {
      log('tcp error:', error.message);
    }
  });
});

tcpServer.on('error', function (error) {
  console.error('[remote] No se pudo abrir el puerto ' + PORT + ': ' + error.message);
  process.exit(1);
});

tcpServer.listen(PORT, HOST, function () {
  const lans = lanAddresses();
  console.log('');
  console.log('  IBrowse Remote ' + VERSION + ' escuchando en ' + HOST + ':' + PORT);
  console.log('  En el iPad -> IBrowse -> Ajustes -> Modo Remoto:');
  if (lans.length) {
    for (const l of lans) { console.log('    http://' + l.address + ':' + PORT + '   (' + l.name + ')'); }
  } else {
    console.log('    http://IP-DEL-PC:' + PORT);
  }
  console.log('  Pagina de estado en el PC: http://127.0.0.1:' + PORT + '/');
  console.log('');
  ensureBrowser().catch(function (error) {
    console.error('[remote] Aviso: ' + error.message);
  });
});

let shuttingDown = false;
function shutdown() {
  if (shuttingDown) { return; }
  shuttingDown = true;
  for (const client of Array.from(clients)) { client.close('Servidor detenido.'); }
  try { tcpServer.close(); } catch (e) {}
  const done = function () { process.exit(0); };
  setTimeout(done, 800).unref();
  if (context) {
    context.close().then(done).catch(done);
  } else {
    done();
  }
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
