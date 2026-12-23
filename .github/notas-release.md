# IBrowse 2.1 — compilación automática

IPA para **iPad mini 1 / iOS 9.3.6 (armv7)** compilado con Theos, el toolchain
LLVM de L1ghtmann, el SDK iPhoneOS9.3 y `ldid`.

## Novedades de la versión 2.1.0

- **Asistente IA (nuevo)**: chat a pantalla completa dentro de IBrowse con
  **DeepSeek** y **Gemini**. Se abre desde **menú ☰ → Asistente IA** o desde el
  acceso rápido de la página de inicio. La interfaz es local y la red se hace
  con `NSURLSession` directamente contra las APIs oficiales (streaming SSE),
  sin PC ni servidor propio.
- Las claves API se guardan en el **Llavero** del iPad y nunca vuelven a la
  interfaz; las conversaciones se guardan en `Documents/ai-chats.json`.
- Incluye detener respuesta, razonamiento plegable, Markdown saneado, copiar
  respuestas/código, historial local y enlaces que abren en una pestaña nueva.
- El Modo Remoto, el Modo Relay, el modo lector y el resto de funciones siguen
  disponibles.
- El servidor remoto (`remote/`) mantiene su prueba de humo automática en CI.

## Instalación

1. Descarga `IBrowse-ipa-armv7` desde los artefactos de la ejecución (o el `.ipa` del Release).
2. Con el iPad conectado por USB y `ideviceinstaller` instalado en el PC:

   ```bash
   ideviceinstaller -i IBrowse.ipa
   ```

3. Alternativa sin cable: copia el `.ipa` al iPad con Filza/AFC y ábrelo con AppSync Unified.

## Requisitos en el iPad

- Jailbreak con **AppSync Unified** (para aceptar la firma de `ldid`).
- iOS 9.x, armv7.

## Notas

- **Asistente IA**: necesita Internet y una clave API propia. DeepSeek se crea
  en `https://platform.deepseek.com/api_keys` (pago por uso) y Gemini en
  `https://aistudio.google.com/apikey` (nivel gratuito con límites). Si el
  proveedor falla por TLS en iOS 9, instala el perfil de certificados modernos
  en el iPad.
- Si una web no carga, activa **Modo Relay** en Ajustes y arranca el servidor
  de `relay/` en el PC (misma red local).
- Para webs que ni siquiera cargan con Relay, activa **Ajustes → Modo Remoto**,
  arranca `remote/start-server.bat` (o `npm start` en `remote/`) en el PC y
  escribe su dirección (por ejemplo `192.168.0.198:8099`). El PC debe estar
  encendido y en la misma WiFi.
- El IPA no está firmado con un certificado de Apple. No se instala en un
  dispositivo sin jailbreak.
- Esta compilación no incluye telemetría.
