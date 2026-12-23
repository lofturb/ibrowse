# IBrowse

Navegador para **iPad mini 1 (armv7) con iOS 9.3.6**, pensado para seguir usando
un iPad de 2012 con webs actuales. Está construido sobre **WKWebView** (el motor
que trae iOS 9) y añade lo que se puede añadir desde la app: polyfills, bloqueo
de anuncios, modo lector, descargas, un **Modo Relay** opcional que adapta el
JavaScript moderno desde un PC de la red local, un **Modo Remoto** opcional
que renderiza las webs en un Chrome del PC y envía la imagen al iPad, y un
**Asistente IA** integrado (DeepSeek y Gemini) que funciona sin servidor propio.

> **Honestidad primero:** iOS 9 no permite sustituir WebKit. Ningún navegador
> de la App Store puede hacerlo y compilar un motor nuevo para armv7 no es
> viable. IBrowse reduce los fallos con polyfills, con el Relay y, para webs
> que el WebKit de 2015 ya no puede ejecutar (módulos ES, WebAssembly, TLS
> moderno…), con el Modo Remoto: en ese modo el que trabaja es un Chrome
> moderno del PC y el iPad actúa como pantalla táctil. El Modo Remoto necesita
> el PC encendido y en la misma red WiFi; no es magia dentro del iPad.

## Qué incluye

- **Pestañas** con tira superior, restauración de sesión y modo privado.
- **Barra de direcciones** con búsqueda (DuckDuckGo, Google, Bing, Startpage,
  Brave o Wikipedia), botones atrás/adelante/recargar y estrella de marcadores.
- **Historial, marcadores y descargas** persistentes.
- **Bloqueo de anuncios y rastreadores** con listas propias inyectadas antes de
  cargar la página.
- **Compatibilidad JS**: polyfills ES5 para `Promise`, `fetch` parcial,
  `URLSearchParams`, `IntersectionObserver`, `matchMedia`, `requestAnimationFrame`,
  `TextEncoder`, `ResizeObserver`, etc.
- **Modo lector** que extrae el texto del artículo y lo muestra con tipografía
  de lectura.
- **Descargas** interceptadas y guardadas en
  `/var/mobile/Media/IBrowse/Downloads` (visibles desde Filza/AFC).
- **Modo Relay opcional**: un servidor Node 18 en el PC descarga la web,
  reescribe HTML/CSS, transpila JavaScript moderno con esbuild a `safari9` y
  mantiene las cookies de sesión.
- **Modo Remoto opcional (nuevo en 2.0)**: un Chrome/Edge moderno del PC
  renderiza la página con Playwright y el servidor (`remote/server.js`) envía
  fotogramas JPEG por TCP; el iPad los muestra y devuelve toques, scroll,
  texto y teclas. Permite ver webs con módulos ES, WebAssembly, CSS nuevo o
  TLS actual aunque iOS 9 no pueda ejecutarlas.
- **Asistente IA (nuevo en 2.1)**: chat a pantalla completa dentro de IBrowse
  con DeepSeek y Gemini. La interfaz es local (HTML/JS compatible con iOS 9) y
  la red se hace con `NSURLSession` directamente contra las APIs oficiales,
  con streaming SSE. No necesita PC ni servidor propio: solo Internet y una
  clave API del proveedor. La clave se guarda en el Llavero del iPad y el
  historial de conversaciones en `Documents/ai-chats.json`.
- **Sin telemetría, sin cuentas, sin publicidad**.

## Requisitos

| | |
|---|---|
| Dispositivo | iPad mini 1 (iPad2,5) u otro armv7 |
| Sistema | iOS 9.x (probado como objetivo 9.3.6) |
| Jailbreak | Sí, con **AppSync Unified** |
| Compilación | Theos + toolchain LLVM de L1ghtmann + SDK `iPhoneOS9.3` + `ldid` |
| Relay (opcional) | Node.js 18+ en el PC |
| Remoto (opcional) | Node.js 18+ y Chrome o Edge en el PC |
| Asistente IA (opcional) | Internet y una clave API de DeepSeek (pago por uso) o Gemini (Google AI Studio) |

El proyecto está preparado para compilarse **sin Mac** mediante GitHub Actions,
igual que la guía `Guia-IPA-iOS9`.

## Compilar

### GitHub Actions (recomendado en Windows)

1. Sube el repositorio a GitHub.
2. Ve a **Actions → Construir IPA (IBrowse / iOS 9 armv7) → Run workflow**.
3. Al terminar, descarga el artefacto **`IBrowse-ipa-armv7`**.
4. El workflow también crea un Release con el `.ipa` si se ejecuta a mano o se
   sube a `main`.

El flujo comprueba fuentes, metadatos, recursos y sintaxis JavaScript, ejecuta
la prueba de humo del servidor remoto (`remote/test/smoke.js` con Chrome
headless contra un sitio local), compila con Theos, verifica que el binario sea
armv7 y revisa la estructura del IPA.

### Local (macOS o Linux)

```bash
export THEOS=/ruta/a/theos
make -C app clean
make -C app package FINALPACKAGE=1 PACKAGE_FORMAT=ipa
```

Necesitas el SDK 9.3 y el toolchain en `$THEOS`. El `Makefile` ya declara
`TARGET = iphone:clang:9.3:9.0`, `ARCHS = armv7` y los entitlements para escribir
en `/var/mobile/Media`.

## Instalar en el iPad

Descarga el IPA ya compilado desde
[**Releases → último build**](https://github.com/lofturb/ibrowse/releases/latest):

```text
https://github.com/lofturb/ibrowse/releases/latest
```

El nombre exacto del archivo depende de la versión (`com.lofturb.ibrowse_2.1.0.ipa`
en la 2.1.0).

Con el iPad conectado por USB y `ideviceinstaller` en el PC:

```bash
ideviceinstaller -i IBrowse.ipa
```

Alternativas:

- Copiar el `.ipa` al iPad con Filza/AFC y abrirlo (AppSync Unified debe estar
  instalado).
- Usar `entrega-web/servir.py` y abrir la página desde Safari en el iPad.

El IPA va firmado con `ldid`, **no** con un certificado de Apple: no se instala
en un dispositivo sin jailbreak.

## Asistente IA (DeepSeek y Gemini)

Disponible en **menú ☰ → Asistente IA** y en el acceso rápido **Asistente IA**
de la página de inicio. No depende del PC ni de ningún servidor propio: el
iPad llama directamente a `api.deepseek.com` o
`generativelanguage.googleapis.com` con `NSURLSession`.

1. Toca **Clave** (o el aviso amarillo), elige **DeepSeek** o **Gemini** y pega
   una clave API:
   - DeepSeek: se crea en `https://platform.deepseek.com/api_keys` (pago por uso,
     requiere saldo).
   - Gemini: se crea en `https://aistudio.google.com/apikey` (nivel gratuito con
     límites; en ese nivel Google puede usar los datos para mejorar sus productos).
2. La clave se guarda en el **Llavero** del iPad (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`),
   no vuelve a JavaScript y nunca se muestra de nuevo en pantalla.
3. Elige modelo (por ejemplo `deepseek-chat`, `deepseek-reasoner`,
   `gemini-2.5-flash` o `gemini-2.5-pro`). Al guardar la clave, IBrowse consulta
   la lista real de modelos disponibles del proveedor. El botón **Detener**
   corta la respuesta en curso; el razonamiento de los modelos que lo exponen se
   muestra plegable; las respuestas admiten Markdown básico saneado, código con
   botón de copiar y enlaces que se abren en una pestaña nueva de IBrowse.
4. **Historial** guarda las conversaciones en el propio iPad y permite abrirlas o
   borrarlas.
5. También se puede abrir con el enlace `ibrowse://ai` (o `ibrowse://assistant`)
   y, para pruebas automatizadas, lanzando la app con el argumento `-IBOpenAI`.

Límites y avisos:

- Necesita conexión a Internet y el iPad debe confiar en la cadena TLS del
  proveedor. iOS 9 trae raíces de 2016; si aparece un error TLS, instala el
  perfil de certificados modernos en el iPad.
- Las conversaciones viajan al proveedor que elijas (`deepseek.com` o
  `googleapis.com`). No hay ningún servidor intermedio de IBrowse.
- Los modelos y precios/límites dependen del proveedor y pueden cambiar.

## Modo Relay

El relay es opcional. Sin él, IBrowse funciona como un navegador WKWebView con
polyfills. Con él, las webs que usan sintaxis moderna (`async/await`, optional
chaining, clases, módulos sin imports…) tienen una segunda oportunidad.

```bash
cd relay
npm install
npm start
```

Abre en el PC `http://IP-DEL-PC:8099/` para ver la dirección que debes escribir
en **IBrowse → Ajustes → Modo Relay**. El botón **Probar conexión** consulta
`/health`.

El servidor:

- descarga el HTML y reescribe enlaces, formularios, imágenes, CSS y scripts;
- transpila JavaScript con esbuild (`target: safari9`);
- conserva cookies de sesión en memoria por host;
- limita el tamaño de respuesta (12 MB por defecto) y bloquea direcciones
  privadas salvo que arranques con `RELAY_ALLOW_PRIVATE=1`;
- **ve todo el tráfico que pasa por él**. Úsalo solo en una red de confianza.

Detalles y variables de entorno en [`relay/README.md`](relay/README.md).

## Modo Remoto (Chrome en el PC)

El Modo Remoto sirve para las webs que ni siquiera el Relay puede arreglar: el
PC abre la página en un Chrome real y el iPad solo muestra la imagen.

1. En el PC, con Chrome o Edge instalado y Node.js 18+:

   ```bat
   cd remote
   npm install
   start-server.bat
   ```

   La consola muestra la dirección que debe escribir el iPad, por ejemplo
   `192.168.0.198:8099`. Deja la ventana abierta y permite Node.js en el
   firewall (red privada).

2. En el iPad: **Ajustes → Modo Remoto**, activa **Activar Modo Remoto**,
   escribe la dirección del PC y pulsa **Probar conexión**.
3. Navega con IBrowse: la página se ve en el iPad, pero se ejecuta en el PC.
   Toca para pulsar, arrastra para desplazarte y escribe en la barra nativa
   que aparece al tocar un campo. Los enlaces con `target=_blank` abren una
   pestaña nueva remota.

Qué hace el servidor:

- lanza Chrome/Edge en modo headless con un perfil persistente
  (`remote/.chrome-profile`);
- transmite un screencast JPEG (calidad 62, hasta 15 fps) con
  `Page.startScreencast` por CDP;
- traduce toques, rueda, texto y teclas a eventos reales de Chrome;
- mantiene una pestaña remota por pestaña de IBrowse y la cierra al salir;
- expone `GET /health` y una página de estado en `http://IP-DEL-PC:8099/`.

Detalles, variables de entorno, protocolo IBRP y pruebas en
[`remote/README.md`](remote/README.md).

> **Seguridad:** IBRP viaja **sin TLS ni autenticación** por la red local. El
> servidor controla un Chrome real del PC y ve las páginas y el texto que
> pasan por él. Úsalo solo en una WiFi de confianza, no redirijas el puerto
> 8099 en el router y no inicies sesión en banca ni cuentas sensibles dentro
> del Modo Remoto.

## Estructura

```
app/
  Makefile                 fuentes, frameworks y entitlements
  control                  metadatos del paquete
  main.m / AppDelegate.m
  IBBrowserViewController  interfaz principal, pestañas, barra y menú
  IBWebTab                 WKWebView, navegación, puente JS, descargas y modo remoto
  IBRemoteSession          cliente TCP del protocolo IBRP (CFStream, iOS 9)
  IBRemoteView             vista de fotogramas JPEG, gestos y barra de texto
  IBSettings               preferencias y user agents
  IBContentBlocker         inyección de polyfills/bloqueador/puente
  IBHistoryStore           historial en plist
  IBBookmarkStore          marcadores en plist
  IBDownloadManager        descargas con NSURLSession
  IBListViewController     marcadores e historial
  IBDownloadsViewController
  IBReaderViewController   modo lector
  IBAIKeyStore             claves API en el Llavero (Keychain)
  IBAIClient               cliente SSE directo a DeepSeek y Gemini (NSURLSession)
  IBAIChatViewController   modal del asistente, puente JS y historial de chats
  IBSettingsViewController
  IBAboutViewController
  IBTheme / IBStore / IBURLNormalizer / IBTabChipView / IBErrorView
  Resources/
    Info.plist
    start.html
    ai.html                interfaz del Asistente IA (HTML/CSS/JS ES5)
    ibrowse-polyfills.js
    ibrowse-blocker.js
    ibrowse-bridge.js
    ibrowse-reader.js
    iconos y LaunchImage-*.png
tools/
  generar_recursos.py      iconos y arranque sin dependencias
  comprobar_fuentes.py     coherencia Makefile/Info.plist/control
  verificar_recursos.py    PNG, JS y referencias de Info.plist
  extraer_js_inline.py     JS inline para node --check
  afc_*.py, servir.py, verificar_ipa.py, simbolizar*.py
relay/
  server.js                proxy/transpilador para el iPad
  package.json
remote/
  server.js                servidor IBrowse Remote 2.0 (HTTP + IBRP + Playwright)
  start-server.bat         arranque con doble clic en Windows
  test/smoke.js            prueba de humo de extremo a extremo (sin iPad)
  test/fixture.js          sitio local de pruebas
  test/helpers.js          cliente IBRP de pruebas
  README.md                protocolo, variables y seguridad
entrega-web/
  index.html               página de instalación local
  servir.py                servidor con MIME correcto para .ipa
.github/workflows/
  build-ipa.yml
```

## Limitaciones conocidas

- **WebKit es el de iOS 9**. Safari 9 no tiene módulos ES, `async/await`,
  service workers, `IntersectionObserver` nativo, `fetch` nativo ni buena parte
  de CSS moderno. Los polyfills cubren APIs, no sintaxis.
- **TLS**: el almacén de certificados de iOS 9 es de 2016. Instala el perfil
  `CertificadosModernos.mobileconfig` de la guía si ves errores HTTPS. IBrowse
  permite HTTP plano (`NSAllowsArbitraryLoads`), pero eso no valida certificados.
- **Vídeo**: H.264 básico funciona; códecs modernos, DRM y algunas webs de
  streaming no.
- **Relay**: no proxyfica WebSockets, no resuelve módulos ES con imports, no
  ejecuta WebAssembly y no arregla TLS del lado del iPad. Tampoco es un
  navegador remoto: el HTML sigue renderizándose en el iPad.
- **Modo Remoto**: depende de un PC encendido con Chrome y el servidor remoto
  en marcha, y de que iPad y PC estén en la misma red WiFi. La imagen llega a
  hasta 15 fps JPEG (no es vídeo fluido), el scroll y el zoom nativo de iOS no
  existen, el vídeo con DRM puede no reproducirse y las descargas/lector
  funcionan de forma distinta (el lector extrae el texto en el PC). No uses
  banca ni contraseñas importantes: el tráfico va sin cifrar por la red local.
- **Asistente IA**: requiere Internet y una clave API propia; sin clave no
  responde. En iOS 9 la validación TLS puede fallar si el proveedor cambia de
  raíz y el iPad no la tiene instalada. El nivel gratuito de Gemini puede usar
  los datos para mejorar productos; revisa las condiciones de cada proveedor.
- **Rendimiento**: 512 MB de RAM y un A5. Muchas pestañas abiertas se notan.
  IBrowse descarga las pestañas no visibles cuando hay poca memoria.
- **App Store**: no es instalable desde la App Store; requiere jailbreak.

## Privacidad

IBrowse no envía telemetría. El historial, los marcadores, la sesión y las
descargas se guardan en el iPad (`Documents` y `/var/mobile/Media/IBrowse`).
El Modo Relay es un servidor tuyo y solo se usa si lo activas; aun así, ve las
páginas y las cookies que pasan por él. El Modo Remoto también es tu propio
servidor, desactivado por defecto: cuando lo activas, el Chrome del PC ve las
páginas y el texto que escribes y la imagen viaja sin cifrar por la red local.
Las conversaciones del Asistente IA se guardan en `Documents/ai-chats.json` en
el iPad y se envían directamente al proveedor elegido (DeepSeek o Google);
las claves API quedan en el Llavero del dispositivo.

## Créditos

- Estructura de compilación basada en **Guia-IPA-iOS9**.
- Theos, toolchain LLVM de **L1ghtmann**, SDK `iPhoneOS9.3`, `ldid`.
- **esbuild** y **cheerio** para el relay.
- **playwright-core** para controlar Chrome/Edge en el servidor remoto.
- WebKit es propiedad de Apple.

Licencia MIT. Proyecto personal, sin afiliación con Apple, Brave ni DuckDuckGo.
