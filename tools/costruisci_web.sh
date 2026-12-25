#!/bin/bash
# Esporta il gioco per il Web in build/web e ci copia accanto quello che la
# pagina carica da sola: il ponte di rete (web/js) e i due caratteri della
# schermata di caricamento.
# Uso: tools/costruisci_web.sh [comando godot]
set -e
cd "$(dirname "$0")/.."
GODOT=${1:-godot}
rm -rf build/web
mkdir -p build/web
# Il primo avvio genera la cartella .godot: senza, l'export non trova niente
# da esportare e riesce producendo una pagina vuota.
$GODOT --headless --path . --import >/dev/null 2>&1 || true
$GODOT --headless --path . --export-release "Web" build/web/index.html
test -s build/web/index.html
test -f build/web/index.pck
cp -r web/js build/web/
mkdir -p build/web/font
cp assets/fonts/StardosStencil-Bold.ttf assets/fonts/Barlow-Medium.ttf build/web/font/
# Ogni pubblicazione ha il suo numero: il browser non riusa pagina, gioco e
# moduli di una versione precedente.
V=$(date -u +%Y%m%d%H%M)
sed -i "s/__VERSIONE__/$V/g" build/web/index.html
sed -i -E "s#from '\./rete\.js'#from './rete.js?v=$V'#g" build/web/js/ponte.js
touch build/web/.nojekyll
echo "Pronto in build/web (versione $V)"
