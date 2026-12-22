# IBrowse 2.0 — compilación automática

IPA para **iPad mini 1 / iOS 9.3.6 (armv7)** compilado con Theos, el toolchain
LLVM de L1ghtmann, el SDK iPhoneOS9.3 y `ldid`.

## Novedades de la versión 2.0.0

- **Modo Remoto (nuevo)**: un Chrome/Edge del PC renderiza las páginas con
  `remote/server.js` y el iPad recibe la imagen y envía toques, scroll y texto.
  Pensado para webs actuales que el WebKit de iOS 9 ya no puede ejecutar.
  Se activa en **Ajustes → Modo Remoto** (desactivado por defecto).
- El Modo Relay, el modo lector y el resto de funciones siguen disponibles.
- El servidor remoto (`remote/`) incluye prueba de humo automática en CI.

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

- Si una web no carga, activa **Modo Relay** en Ajustes y arranca el servidor
  de `relay/` en el PC (misma red local).
- Para webs que ni siquiera cargan con Relay, activa **Ajustes → Modo Remoto**,
  arranca `remote/start-server.bat` (o `npm start` en `remote/`) en el PC y
  escribe su dirección (por ejemplo `192.168.0.198:8099`). El PC debe estar
  encendido y en la misma WiFi.
- El IPA no está firmado con un certificado de Apple. No se instala en un
  dispositivo sin jailbreak.
- Esta compilación no incluye telemetría.
