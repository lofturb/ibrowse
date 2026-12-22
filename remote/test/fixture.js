'use strict';

/*
 * Sitio local de pruebas. Usa sintaxis y APIs modernas que el WebKit de
 * iOS 9 no soporta (modulos ES, class fields, static blocks, etc.). Si el
 * iPad recibe estos fotogramas es porque quien los renderiza es Chrome moderno.
 */

const http = require('node:http');

const FORM_HTML = `<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><title>Form</title>
<style>
  html, body { margin: 0; background: #fff; font: 16px -apple-system, Segoe UI, sans-serif; }
  .box { position: absolute; width: 220px; height: 48px; border: 1px solid #334; background: #eef3ff;
    display: flex; align-items: center; justify-content: center; font-size: 15px; box-sizing: border-box; }
  #btn { left: 20px; top: 20px; }
  #name { position: absolute; left: 20px; top: 100px; width: 320px; height: 44px; font-size: 16px; }
  #popup { left: 20px; top: 180px; text-decoration: none; color: #123; }
  #jsopen { left: 20px; top: 250px; }
  #out { position: absolute; left: 20px; top: 330px; width: 520px; height: 90px; background: #fff6cc;
    border: 1px solid #cc9; padding: 8px; box-sizing: border-box; }
</style></head>
<body>
  <button id="btn" class="box">CLICK</button>
  <input id="name" form="f" placeholder="Nombre" autocomplete="off">
  <a id="popup" class="box" href="/popup" target="_blank">POPUP LINK</a>
  <button id="jsopen" class="box">POPUP JS</button>
  <div id="out">listo</div>
  <form id="f"></form>
<script>
  const out = document.getElementById('out');
  const name = document.getElementById('name');
  class Demo { #secret = 'moderno'; get value() { return this.#secret?.toUpperCase() ?? ''; } }
  document.getElementById('btn').addEventListener('click', async () => {
    const info = { ok: true, label: new Demo().value };
    out.textContent = 'CLICK:' + info.label;
    document.title = 'CLICK OK';
    history.pushState({ info }, '', '/modern?clicked=1');
  });
  name.addEventListener('input', () => {
    out.textContent = 'TEXT:' + name.value;
    document.title = 'TEXT:' + name.value;
  });
  document.getElementById('f').addEventListener('submit', (event) => {
    event.preventDefault();
    out.textContent = 'SUBMIT:' + name.value;
    document.title = 'SUBMIT:' + name.value;
    history.pushState({}, '', '/modern?q=' + encodeURIComponent(name.value));
  });
  document.getElementById('jsopen').addEventListener('click', () => {
    window.open('/popup2', '_blank');
  });
  window.addEventListener('popstate', () => { out.textContent = 'POPSTATE ' + location.search; });
</script>
</body></html>`;

const MODERN_HTML = `<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><title>Modern</title>
<style>html,body{margin:0;font:18px -apple-system,Segoe UI,sans-serif;background:#101820;color:#e8f4ff}
header{padding:28px 24px}h1{margin:0 0 10px;font-size:30px}#out{font-size:26px;color:#6ee7a8;font-weight:700}
canvas{margin:18px 24px;border-radius:12px;display:block}.tall{height:3200px;margin-top:24px;
background:linear-gradient(#101820,#1d4e6b,#6ee7a8)}</style></head>
<body>
  <header><h1>Prueba de web moderna</h1><div id="out">cargando modulo…</div></header>
  <canvas id="c" width="320" height="90"></canvas>
  <div class="tall"></div>
<script type="module">
  import { message, sum } from './dep.mjs';
  class Greeter {
    static { this.prefix = 'MODULE'; }
    #word = message;
    greet() { return \`\${this.prefix} \${this.#word} (\${sum(20, 22)})\`; }
  }
  const value = new Greeter().greet?.() ?? 'sin valor';
  document.getElementById('out').textContent = value;
  document.title = 'Modern OK';
  const ctx = document.getElementById('c').getContext('2d');
  const gradient = ctx.createLinearGradient(0, 0, 320, 0);
  gradient.addColorStop(0, '#6ee7a8'); gradient.addColorStop(1, '#4ea8ff');
  ctx.fillStyle = gradient; ctx.fillRect(0, 0, 320, 90);
  ctx.fillStyle = '#101820'; ctx.font = 'bold 28px sans-serif'; ctx.fillText('Canvas OK', 70, 57);
</script>
</body></html>`;

const TALL_HTML = `<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><title>Tall</title>
<style>html,body{margin:0}.tall{height:6400px;background:linear-gradient(#ffffff,#9cc9ff,#2b5f9e)}
h1{position:absolute;top:30px;left:30px;font:28px sans-serif;color:#123}</style></head>
<body><h1>Página larga para desplazamiento</h1><div class="tall"></div>
<script>
  window.addEventListener('scroll', () => {
    document.title = 'SCROLL:' + Math.round(window.scrollY);
  }, { passive: true });
</script></body></html>`;

const ARTICLE_HTML = `<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><title>Artículo de prueba</title>
<meta name="author" content="Ana Prueba">
<style>body{margin:0;font:18px/1.6 Georgia,serif;background:#fbf8f1;color:#222}
article{max-width:640px;margin:0 auto;padding:28px}h1{font-size:30px;line-height:1.2}</style></head>
<body><article>
  <h1>Artículo de prueba</h1>
  <p>Este es el primer párrafo de un artículo largo creado para comprobar que el modo lector del servidor remoto extrae el texto principal de la página y lo devuelve con el título, el autor y la dirección.</p>
  <p>El segundo párrafo añade más contenido para que el algoritmo de extracción considere este elemento como el artículo principal. Habla de módulos ES, de hojas de estilo modernas y de todo lo que el WebKit de iOS 9 ya no puede ejecutar por sí solo.</p>
  <p>El tercer párrafo sirve para superar con holgura el mínimo de caracteres que la aplicación iOS exige antes de abrir el lector. También comprueba que los párrafos quedan separados por una línea en blanco, igual que ocurre con el lector local.</p>
  <p>Y este cuarto párrafo cierra el texto de prueba con una frase final: el lector remoto debe devolver el título «Artículo de prueba», el autor «Ana Prueba» y la dirección completa de esta página.</p>
</article></body></html>`;

function page(title, heading, color) {
  return `<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><title>${title}</title>
<style>html,body{margin:0;height:100%;background:${color};font:22px -apple-system,Segoe UI,sans-serif;
display:flex;align-items:center;justify-content:center}</style></head><body><h1>${heading}</h1></body></html>`;
}

function startFixture() {
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const send = (status, type, body, extra) => {
      res.writeHead(status, Object.assign({ 'Content-Type': type, 'Cache-Control': 'no-store' }, extra || {}));
      res.end(body);
    };
    switch (url.pathname) {
      case '/form': return send(200, 'text/html; charset=utf-8', FORM_HTML);
      case '/modern': return send(200, 'text/html; charset=utf-8', MODERN_HTML);
      case '/dep.mjs': return send(200, 'text/javascript; charset=utf-8',
        'export const message = "OK";\nexport function sum(a, b) { return a + b; }\n');
      case '/tall': return send(200, 'text/html; charset=utf-8', TALL_HTML);
      case '/popup': return send(200, 'text/html; charset=utf-8', page('Popup OK', 'Popup OK', '#ffd6d6'));
      case '/popup2': return send(200, 'text/html; charset=utf-8', page('Popup JS OK', 'Popup JS OK', '#d6ffd9'));
      case '/second': return send(200, 'text/html; charset=utf-8', page('Second Page', 'Second Page', '#e6dcff'));
      case '/a': return send(200, 'text/html; charset=utf-8', page('Page A', 'Page A', '#e8f4ff'));
      case '/b': return send(200, 'text/html; charset=utf-8', page('Page B', 'Page B', '#ffe9c7'));
      case '/article': return send(200, 'text/html; charset=utf-8', ARTICLE_HTML);
      case '/redirect':
        res.writeHead(302, { Location: '/form' });
        return res.end();
      default: return send(404, 'text/html; charset=utf-8', page('404', 'No encontrado', '#eee'));
    }
  });
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const port = server.address().port;
      const sockets = new Set();
      server.on('connection', (socket) => {
        sockets.add(socket);
        socket.on('close', () => sockets.delete(socket));
      });
      resolve({
        port,
        url: 'http://127.0.0.1:' + port,
        close: () => new Promise((r) => {
          for (const socket of sockets) { try { socket.destroy(); } catch (e) {} }
          server.close(() => r());
        })
      });
    });
  });
}

module.exports = { startFixture };

if (require.main === module) {
  startFixture().then((f) => {
    console.log('Fixture en ' + f.url);
  });
}
