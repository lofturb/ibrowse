'use strict';

/*
 * Prueba de humo de extremo a extremo contra un sitio local.
 * No necesita iPad ni Internet: arranca el servidor con un perfil temporal,
 * habla IBRP como la app y comprueba fotogramas, toques, texto, popups,
 * scroll, redimensionado, historial, errores y reconexion.
 */

const assert = require('node:assert');
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const net = require('node:net');
const os = require('node:os');
const path = require('node:path');
const { TestClient, sleep } = require('./helpers');
const { startFixture } = require('./fixture');

const REMOTE_DIR = path.resolve(__dirname, '..');
const OUT_DIR = path.join(__dirname, 'out');

function freePort() {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const port = server.address().port;
      server.close(() => resolve(port));
    });
  });
}

async function waitUntil(check, timeoutMs, label, interval) {
  const start = Date.now();
  for (;;) {
    let value = false;
    try { value = check(); } catch (e) { value = false; }
    if (value) { return value; }
    if (Date.now() - start > timeoutMs) { throw new Error('Timeout esperando: ' + label); }
    await sleep(interval || 80);
  }
}

async function waitHealth(port, timeoutMs) {
  const start = Date.now();
  for (;;) {
    try {
      const response = await fetch('http://127.0.0.1:' + port + '/health');
      const data = await response.json();
      if (data.ok && data.chrome) { return data; }
    } catch (e) { /* aun arrancando */ }
    if (Date.now() - start > timeoutMs) { throw new Error('El servidor no respondio /health a tiempo'); }
    await sleep(250);
  }
}

function step(name) { console.log('\n== ' + name); }

async function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });
  const fixture = await startFixture();
  const port = await freePort();
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'ibrowse-remote-smoke-'));
  const logs = [];
  const child = spawn(process.execPath, [path.join(REMOTE_DIR, 'server.js')], {
    cwd: REMOTE_DIR,
    env: Object.assign({}, process.env, {
      PORT: String(port),
      REMOTE_PROFILE_DIR: profile,
      REMOTE_VERBOSE: '1'
    }),
    stdio: ['ignore', 'pipe', 'pipe']
  });
  child.stdout.on('data', (chunk) => logs.push(String(chunk)));
  child.stderr.on('data', (chunk) => logs.push(String(chunk)));

  let client = null;
  let client2 = null;
  try {
    const health = await waitHealth(port, 30000);
    console.log('Servidor listo:', JSON.stringify(health));

    client = new TestClient({ port });
    const welcome = await client.connect();
    assert.equal(welcome.t, 'welcome');
    console.log('Bienvenida:', JSON.stringify(welcome));

    /* 1. Web con modulos ES, class fields, canvas y sintaxis moderna ------ */
    step('Web moderna (modulos ES + canvas)');
    const tabModern = await client.open(fixture.url + '/modern');
    await client.waitForState(tabModern, (m) => m.title === 'Modern OK' && !m.loading && m.progress >= 1, 30000);
    const c0 = client.frameCount(tabModern);
    await sleep(700);
    const frameModern = await client.waitForFrame(tabModern, Math.max(1, c0), 8000);
    assert.equal(frameModern.meta.w, 768);
    assert.equal(frameModern.meta.h, 920);
    assert.ok(frameModern.jpeg.length > 3000, 'JPEG demasiado pequeno: ' + frameModern.jpeg.length);
    assert.equal(frameModern.jpeg[0], 0xFF);
    assert.equal(frameModern.jpeg[1], 0xD8);
    client.saveFrame(tabModern, path.join(OUT_DIR, 'smoke-modern.jpg'));
    console.log('  OK: titulo Modern OK, frame ' + frameModern.jpeg.length + ' bytes, ' + client.frameCount(tabModern) + ' fotogramas');

    /* 2. Toque, campo de texto, Enter y blur ----------------------------- */
    step('Formulario: toque, foco, texto, Enter, blur');
    const tabForm = await client.open(fixture.url + '/form');
    client.selectTab(tabForm);
    await client.waitForState(tabForm, (m) => m.title === 'Form' && !m.loading && m.progress >= 1 && /\/form$/.test(m.url), 20000);
    await client.waitForFrame(tabForm, 1, 8000);
    await sleep(600);

    client.tap(tabForm, 130, 44);
    await client.waitForState(tabForm, (m) => m.title === 'CLICK OK' && /clicked=1/.test(m.url), 8000);
    console.log('  OK: clic en boton');

    const idxFocus = client.messages.length;
    client.tap(tabForm, 180, 122);
    const focus = await client.waitFor((m) => m.t === 'focus' && m.tabId === tabForm, 6000, idxFocus);
    assert.equal(focus.field.placeholder, 'Nombre');
    assert.equal(focus.field.type, 'text');
    console.log('  OK: foco detectado', JSON.stringify(focus.field));

    client.text(tabForm, 'Hola mundo');
    await client.waitForState(tabForm, (m) => m.title === 'TEXT:Hola mundo', 6000);
    client.key(tabForm, 'Enter');
    await client.waitForState(tabForm, (m) => m.title === 'SUBMIT:Hola mundo' && /q=Hola%20mundo/.test(m.url), 6000);
    console.log('  OK: texto sincronizado y Enter envio el formulario');

    const idxBlur = client.messages.length;
    client.blur(tabForm);
    await client.waitFor((m) => m.t === 'blur' && m.tabId === tabForm, 6000, idxBlur);
    console.log('  OK: blur notificado');
    client.saveFrame(tabForm, path.join(OUT_DIR, 'smoke-form.jpg'));

    /* 3. Popups: enlace target=_blank y window.open ----------------------- */
    step('Popups (target=_blank y window.open)');
    const idxPop1 = client.messages.length;
    client.tap(tabForm, 130, 204);
    const pop1 = await client.waitFor((m) => m.t === 'popup' && m.openerTabId === tabForm, 8000, idxPop1);
    assert.notEqual(pop1.tabId, tabForm);
    await client.waitForState(pop1.tabId, (m) => m.title === 'Popup OK' && !m.loading, 15000);
    client.selectTab(pop1.tabId);
    const popFrame1 = await client.waitForFrame(pop1.tabId, 1, 10000);
    assert.equal(popFrame1.meta.w, 768);
    client.saveFrame(pop1.tabId, path.join(OUT_DIR, 'smoke-popup.jpg'));
    console.log('  OK: popup target=_blank', pop1.tabId);

    const formFrames = client.frameCount(tabForm);
    client.selectTab(tabForm);
    await client.waitForFrame(tabForm, formFrames + 1, 8000);

    const idxPop2 = client.messages.length;
    client.tap(tabForm, 130, 274);
    const pop2 = await client.waitFor((m) => m.t === 'popup' && m.openerTabId === tabForm, 8000, idxPop2);
    await client.waitForState(pop2.tabId, (m) => m.title === 'Popup JS OK' && !m.loading, 15000);
    client.selectTab(pop2.tabId);
    await client.waitForFrame(pop2.tabId, 1, 10000);
    console.log('  OK: popup window.open', pop2.tabId);

    const idxClosed = client.messages.length;
    client.closeTab(pop1.tabId);
    client.closeTab(pop2.tabId);
    await client.waitFor((m) => m.t === 'closed' && m.tabId === pop1.tabId, 6000, idxClosed);
    await client.waitFor((m) => m.t === 'closed' && m.tabId === pop2.tabId, 6000, idxClosed);
    client.selectTab(tabForm);
    console.log('  OK: popups cerrados');

    /* 4. Scroll ------------------------------------------------------------ */
    step('Scroll');
    const tabTall = await client.open(fixture.url + '/tall');
    client.selectTab(tabTall);
    await client.waitForState(tabTall, (m) => m.title === 'Tall' && !m.loading && m.progress >= 1, 15000);
    await client.waitForFrame(tabTall, 1, 8000);
    await sleep(500);
    const tallFrames = client.frameCount(tabTall);
    for (let i = 0; i < 10; i += 1) {
      client.scroll(tabTall, 380, 500, 0, 150);
      await sleep(30);
    }
    const scrolled = await client.waitForState(tabTall, (m) => {
      const match = /^SCROLL:(\d+)$/.exec(m.title || '');
      return !!match && Number(match[1]) > 600;
    }, 10000);
    await client.waitForFrame(tabTall, tallFrames + 1, 8000);
    client.saveFrame(tabTall, path.join(OUT_DIR, 'smoke-tall.jpg'));
    console.log('  OK: ' + scrolled.title);

    /* 5. Redimensionar (rotar iPad) --------------------------------------- */
    step('Resize 1024x662 y vuelta a 768x920');
    client.resize(1024, 662);
    await waitUntil(() => {
      const frame = client.lastFrameFor(tabTall);
      return frame && frame.meta.w === 1024 && frame.meta.h === 662;
    }, 10000, 'fotograma 1024x662');
    client.saveFrame(tabTall, path.join(OUT_DIR, 'smoke-landscape.jpg'));
    client.resize(768, 920);
    await waitUntil(() => {
      const frame = client.lastFrameFor(tabTall);
      return frame && frame.meta.w === 768 && frame.meta.h === 920;
    }, 10000, 'fotograma 768x920');
    console.log('  OK: viewport remoto cambiado');

    /* 6. Historial: atras / adelante -------------------------------------- */
    step('Historial atras/adelante');
    const tabHist = await client.open(fixture.url + '/a');
    client.selectTab(tabHist);
    await client.waitForState(tabHist, (m) => /\/a$/.test(m.url) && m.title === 'Page A' && !m.loading && m.canGoBack === false, 15000);
    client.navigate(tabHist, fixture.url + '/b');
    await client.waitForState(tabHist, (m) => /\/b$/.test(m.url) && m.title === 'Page B' && !m.loading && m.canGoBack === true, 15000);
    client.back(tabHist);
    await client.waitForState(tabHist, (m) => /\/a$/.test(m.url) && m.title === 'Page A' && !m.loading && m.canGoBack === false && m.canGoForward === true, 15000);
    client.forward(tabHist);
    await client.waitForState(tabHist, (m) => /\/b$/.test(m.url) && m.title === 'Page B' && m.canGoBack === true, 15000);
    console.log('  OK: atras y adelante');

    /* 7. Modo lector ------------------------------------------------------- */
    step('Modo lector');
    const tabRead = await client.open(fixture.url + '/article');
    client.selectTab(tabRead);
    await client.waitForState(tabRead, (m) => m.title === 'Artículo de prueba' && !m.loading && m.progress >= 1, 15000);
    const idxReader = client.messages.length;
    client.send({ t: 'reader', tabId: tabRead, reqId: 'reader-1' });
    const readerMsg = await client.waitFor((m) => m.t === 'readerResult' && m.tabId === tabRead && m.reqId === 'reader-1', 10000, idxReader);
    assert.ok(readerMsg.result, 'resultado del lector vacio');
    assert.equal(readerMsg.result.title, 'Artículo de prueba');
    assert.equal(readerMsg.result.author, 'Ana Prueba');
    assert.ok(/\/article$/.test(readerMsg.result.url), 'url del lector: ' + readerMsg.result.url);
    assert.ok(readerMsg.result.text.length >= 400, 'texto del lector demasiado corto: ' + readerMsg.result.text.length);
    assert.ok(readerMsg.result.text.includes('\n\n'), 'el texto debe separar parrafos con linea en blanco');
    assert.ok(Array.isArray(readerMsg.result.paragraphs) && readerMsg.result.paragraphs.length >= 3);
    console.log('  OK: lector -> "' + readerMsg.result.title + '" (' + readerMsg.result.text.length + ' caracteres, autor ' + readerMsg.result.author + ')');

    /* 8. Error de red ----------------------------------------------------- */
    step('Error de red');
    const deadPort = await freePort();
    const tabErr = await client.open('http://127.0.0.1:' + deadPort + '/');
    const err = await client.waitFor((m) => m.t === 'error' && m.tabId === tabErr, 20000);
    console.log('  OK: error notificado ->', err.message);

    /* 9. Reconexion -------------------------------------------------------- */
    step('Reconexion');
    client.close();
    await sleep(500);
    client2 = new TestClient({ port });
    await client2.connect();
    const tabSecond = await client2.open(fixture.url + '/second');
    await client2.waitForState(tabSecond, (m) => m.title === 'Second Page' && !m.loading && m.progress >= 1, 15000);
    const secondFrame = await client2.waitForFrame(tabSecond, 1, 10000);
    assert.equal(secondFrame.meta.w, 768);
    client2.saveFrame(tabSecond, path.join(OUT_DIR, 'smoke-second.jpg'));
    client2.close();
    console.log('  OK: reconexion y nueva pestana');

    console.log('\nSMOKE OK: todas las pruebas pasaron.');
  } catch (error) {
    console.error('\nSMOKE FAIL:', error && error.stack || error);
    console.error('--- log del servidor ---');
    console.error(logs.join('').split('\n').slice(-40).join('\n'));
    process.exitCode = 1;
  } finally {
    try { if (client) { client.close(); } } catch (e) {}
    try { if (client2) { client2.close(); } } catch (e) {}
    // En Windows hay que matar el arbol (servidor + Chrome) antes de esperar
    // a que se cierren las conexiones del sitio de pruebas.
    try {
      if (process.platform === 'win32' && child.pid) {
        require('node:child_process').spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { stdio: 'ignore' });
      } else {
        child.kill('SIGTERM');
      }
    } catch (e) {}
    await fixture.close().catch(() => {});
    await sleep(700);
    try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); } catch (e) {}
  }
}

main().then(() => {
  setTimeout(() => process.exit(process.exitCode || 0), 200);
});
