#!/bin/bash
# Abre Scripting (editor de guiones) en macOS. Doble clic o: ./Scripting.command
# Necesita Python 3 (viene con las Command Line Tools) y, para ventana propia/PDF, Chrome, Edge o Brave.
cd "$(dirname "$0")" || exit 1
PY="python3"
[ -x ".venv/bin/python3" ] && PY=".venv/bin/python3"
if ! command -v "$PY" >/dev/null 2>&1; then
  osascript -e 'display alert "Scripting necesita Python 3" message "Instalalo con: xcode-select --install"' >/dev/null 2>&1
  echo "Falta python3. Instalalo con: xcode-select --install"; exit 1
fi
nohup "$PY" server.py >/dev/null 2>&1 &
