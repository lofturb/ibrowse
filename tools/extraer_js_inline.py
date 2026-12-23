# -*- coding: utf-8 -*-
"""
Extrae el JavaScript inline de app/Resources/start.html y app/Resources/ai.html
y lo imprime en stdout. Sirve para pasarlo a `node --check` en el CI.

Uso:
    python tools/extraer_js_inline.py > /tmp/ibrowse-inline.js
"""

import os
import re
import sys

_BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAIZ = _BASE
if "--raiz" in sys.argv:
    i = sys.argv.index("--raiz")
    if i + 1 < len(sys.argv):
        RAIZ = os.path.abspath(sys.argv[i + 1])

ARCHIVOS = [
    os.path.join(RAIZ, "app", "Resources", "start.html"),
    os.path.join(RAIZ, "app", "Resources", "ai.html"),
]

patron = re.compile(r"<script(?![^>]*\bsrc=)[^>]*>(.*?)</script>",
                    re.IGNORECASE | re.DOTALL)

salida = []
for ruta in ARCHIVOS:
    nombre = os.path.basename(ruta)
    if not os.path.isfile(ruta):
        sys.stderr.write("No existe %s\n" % nombre)
        continue
    with open(ruta, encoding="utf-8") as f:
        html = f.read()
    bloques = patron.findall(html)
    if not bloques:
        sys.stderr.write("No se encontro JavaScript inline en %s\n" % nombre)
        continue
    salida.append("/* %s */\n" % nombre)
    for bloque in bloques:
        salida.append(bloque)
        salida.append("\n;\n")

# Siempre UTF-8, tambien en consolas Windows con cp1252.
sys.stdout.buffer.write("".join(salida).encode("utf-8"))
