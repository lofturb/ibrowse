# IBrowse Remote 2.0

Servidor para el **Modo Remoto** de IBrowse. Un Chrome/Edge moderno del PC
renderiza las páginas y el servidor envía fotogramas JPEG al iPad por TCP.
El iPad solo dibuja las imágenes y devuelve toques, desplazamientos y texto.
Así un iPad mini 1 con iOS 9.3.6 puede ver webs que usan JavaScript moderno,
módulos ES, WebAssembly, CSS nuevo o TLS actual.

## Requisitos

- Node.js 18.17 o superior (probado con Node 24).
- Google Chrome o Microsoft Edge instalados en el PC.
- El PC y el iPad en la misma red WiFi.
- Puerto TCP 8099 libre (se puede cambiar con `PORT`).

## Inicio rápido en Windows

1. Doble clic en `start-server.bat` (instala dependencias la primera vez y
   arranca el servidor).
2. Si el firewall de Windows pregunta, permite el acceso en redes privadas.
3. En el iPad abre **IBrowse → Ajustes → Modo Remoto**:
   - activa **Activar Modo Remoto**;
   - escribe la dirección que muestra la consola, por ejemplo
     `192.168.0.198:8099`;
   - pulsa **Probar conexión**.
4. Navega con IBrowse: las páginas se abren en el Chrome del PC.

Desde consola:

```bash
cd remote
npm install
npm start
```

En el PC puedes abrir `http://127.0.0.1:8099/` para ver la página de estado y
`http://127.0.0.1:8099/health` para el diagnóstico en JSON.

## Variables de entorno

| Variable | Por defecto | Uso |
|---|---|---|
| `PORT` / `REMOTE_PORT` | `8099` | Puerto TCP (HTTP + IBRP) |
| `HOST` | `0.0.0.0` | Interfaz de escucha |
| `CHROME_PATH` | autodetección | Ruta a `chrome.exe` / `google-chrome` / `msedge.exe` |
| `REMOTE_HEADLESS` | `1` | `0` muestra la ventana de Chrome en el PC |
| `REMOTE_QUALITY` | `62` | Calidad JPEG (20–95) |
| `REMOTE_MAX_FPS` | `15` | Fotogramas por segundo máximos (1–30) |
| `REMOTE_PROFILE_DIR` | `remote/.chrome-profile` | Perfil persistente de Chrome |
| `REMOTE_NAV_TIMEOUT_MS` | `45000` | Tiempo máximo de carga de una página |
| `REMOTE_NO_SANDBOX` | `0` | `1` añade `--no-sandbox` (solo para CI/contenedores) |
| `REMOTE_VERBOSE` | `1` | `0` silencia el registro |

## Protocolo IBRP (resumen)

Un solo puerto atiende HTTP (`GET /`, `GET /health`) y el protocolo binario
IBRP sobre TCP. El primer paquete decide: si empieza por `GET `, `POST`, etc.
va a HTTP; si no, es IBRP.

Cada trama es `[uint32 big-endian longitud][uint8 tipo][carga]`, con
`longitud = 1 + bytes de carga`:

- `tipo 1`: JSON UTF-8 en ambas direcciones.
- `tipo 2`: fotograma JPEG del servidor al iPad; la carga es
  `[uint32 largoMetadatos][JSON {"tabId","w","h"}][bytes JPEG]`.

El cliente (`app/IBRemoteSession.m`) envía `hello` al conectar y luego
`open`, `selectTab`, `closeTab`, `navigate`, `back`, `forward`, `reload`,
`stop`, `resize`, `tap`, `scroll`, `text`, `key`, `blur`, `reader` y
`ping`. El servidor responde `welcome`, `opened`, `state`, `popup`,
`focus`, `blur`, `closed`, `error`, `notice`, `readerResult` y `pong`.

Cada conexión TCP tiene sus propias pestañas; al desconectarse se cierran.
El perfil de Chrome es persistente entre conexiones (cookies incluidas).

## Pruebas

```bash
cd remote
npm test
```

`test/smoke.js` arranca un sitio local y el servidor con un perfil temporal,
habla IBRP como la app y comprueba: web moderna con módulos ES y canvas,
formulario (foco, texto, Enter), popups (`target=_blank` y `window.open`),
scroll, redimensionado, historial atrás/adelante, error de red, reconexión y
varias pestañas. No usa el iPad ni Internet. Las capturas quedan en
`test/out/` (ignorado por git).

## Seguridad

- IBRP **no usa TLS ni autenticación**. Cualquiera en la misma red podría
  conectarse al puerto o ver el tráfico. Úsalo solo en una red WiFi de
  confianza y no lo expongas a Internet (no redirijas el puerto 8099 en el
  router).
- El servidor controla un Chrome real en el PC; las webs que abras pueden
  acceder a lo que ese perfil de Chrome tenga guardado. No inicies sesión en
  banca ni cuentas sensibles dentro del Modo Remoto.
- El servidor ve todas las páginas y el texto que escribes. Es tu propio PC y
  tu propio servidor, pero tenlo en cuenta.

## Solución de problemas

- **No conecta desde el iPad**: comprueba que el servidor muestra la IP
  correcta del PC, que ambos están en la misma WiFi, que el firewall permite
  Node.js en red privada y que el puerto no está ocupado.
- **No arranca Chrome**: define `CHROME_PATH` con la ruta completa de
  `chrome.exe` o `msedge.exe`.
- **Va lento**: baja `REMOTE_MAX_FPS` (por ejemplo a 10) o `REMOTE_QUALITY`
  (por ejemplo a 50), o usa el PC por Ethernet.
- **El servidor deja de responder**: cierra la ventana y vuelve a ejecutar
  `start-server.bat`. El perfil de Chrome está en `remote/.chrome-profile`;
  si se corrompe, bórralo con el servidor detenido.
