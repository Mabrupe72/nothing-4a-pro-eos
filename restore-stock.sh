#!/usr/bin/env bash
# Restaura Nothing OS (firmware de fabrica) en Nothing Phone (4a) Pro (FroggerPro).
# Descarga el firmware de Nothing Archive y usa el script oficial Nothing Flasher.
# Uso: ./restore-stock.sh
set -euo pipefail

BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS="$BASE/tools"
STOCK_ROOT="$BASE/stock"
FLASHER_URL="https://raw.githubusercontent.com/spike0en/nothing_fastboot_flasher/froggerpro/bash/flash_all.sh"
API_RELEASES="https://api.github.com/repos/spike0en/nothing_archive/releases?per_page=100"

mkdir -p "$TOOLS" "$STOCK_ROOT"

say()  { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33mAVISO: %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

confirm() {
  local r=""
  read -r -p "$1 [s/N]: " r || true
  case "${r,,}" in s|si|sí|y|yes) return 0 ;; *) return 1 ;; esac
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Falta el programa '$1'. Instalalo (por ejemplo: sudo apt install $2) y vuelve a ejecutar."
}

ensure_adb() {
  if command -v adb >/dev/null 2>&1 && command -v fastboot >/dev/null 2>&1; then
    return 0
  fi
  say "adb/fastboot no estan en el PATH. Descargando Android Platform Tools en $TOOLS ..."
  need_cmd curl curl
  need_cmd unzip unzip
  local zip="$TOOLS/platform-tools-latest-linux.zip"
  curl -fL --retry 3 -C - -o "$zip" "https://dl.google.com/android/repository/platform-tools-latest-linux.zip"
  unzip -oq "$zip" -d "$TOOLS"
  export PATH="$TOOLS/platform-tools:$PATH"
  command -v adb >/dev/null 2>&1 || die "No se pudo descargar adb."
}

wait_fastboot() {
  local tries=0
  say "Esperando al movil en modo bootloader (fastboot)..."
  while true; do
    if fastboot devices 2>/dev/null | grep -qE 'fastboot|update'; then
      return 0
    fi
    tries=$((tries + 1))
    if [ "$tries" -ge 120 ]; then
      die "No se detecta el movil en fastboot. Apagalo y entra en bootloader con Encendido + Volumen abajo."
    fi
    sleep 2
  done
}

say "=== Restaurar Nothing OS en Nothing Phone (4a) Pro (FroggerPro) ==="
cat <<'EOF'
Esto descarga el firmware oficial de Nothing OS (unos 7 GB), lo flashea y borra
todos los datos del movil. Deja el movil con el bootloader desbloqueado.
Solo vuelve a bloquear el bootloader cuando Nothing OS arranque y funcione.
EOF
confirm "Quieres continuar" || die "Cancelado por el usuario."

need_cmd curl curl
need_cmd unzip unzip
need_cmd python3 python3
need_cmd 7z p7zip-full
need_cmd sha256sum coreutils
ensure_adb

# Conectar en bootloader
STATE="$(adb get-state 2>/dev/null | tr -d '\r' || true)"
if [ "$STATE" = "device" ]; then
  say "Reiniciando el movil al bootloader..."
  adb reboot bootloader >/dev/null 2>&1 || true
elif [ "$STATE" = "sideload" ] || [ "$STATE" = "recovery" ]; then
  say "Reiniciando el recovery al bootloader..."
  adb reboot bootloader >/dev/null 2>&1 || true
else
  say "Si el movil esta encendido, apagalo y entra en bootloader con Encendido + Volumen abajo (o usa: adb reboot bootloader)."
fi
wait_fastboot

# Espacio libre: hacen falta unos 18 GB (descarga + extraccion)
FREE_KB="$(df -Pk "$BASE" | awk 'NR==2 {print $4}')"
if [ "${FREE_KB:-0}" -lt 18000000 ]; then
  warn "Quedan menos de 18 GB libres en $BASE. La descarga y la extraccion pueden fallar."
  confirm "Continuar igualmente" || die "Libera espacio y vuelve a ejecutar."
fi

# Elegir la release FroggerPro mas reciente
say "Buscando la ultima version de Nothing OS para FroggerPro..."
RELEASE_JSON="$STOCK_ROOT/releases.json"
curl -fsSL "$API_RELEASES" -o "$RELEASE_JSON" || die "No se pudo consultar Nothing Archive en GitHub."
TAG="$(python3 - "$RELEASE_JSON" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    releases = json.load(f)
for r in releases:
    if r.get("tag_name", "").startswith("FroggerPro_") and not r.get("draft"):
        print(r["tag_name"])
        break
PY
)"
[ -n "$TAG" ] || die "No se encontro ninguna release de FroggerPro en Nothing Archive."
say "Version elegida: $TAG"

DIR="$STOCK_ROOT/$TAG"
mkdir -p "$DIR"

# Lista de URLs de los archivos de esa release
URLS="$(python3 - "$RELEASE_JSON" "$TAG" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    releases = json.load(f)
for r in releases:
    if r.get("tag_name") == sys.argv[2]:
        for a in r.get("assets", []):
            print(a["browser_download_url"])
        break
PY
)"
[ -n "$URLS" ] || die "La release $TAG no tiene archivos descargables."

say "Descargando firmware en $DIR (se puede reanudar si se corta)..."
while IFS= read -r url; do
  [ -n "$url" ] || continue
  echo "  -> $(basename "$url")"
  ( cd "$DIR" && curl -fL --retry 5 -C - -O "$url" ) || die "Fallo la descarga de $(basename "$url"). Reintenta el script."
done <<< "$URLS"

say "Extrayendo archivos .7z (tarda unos minutos)..."
# Incluye los volumenes partidos (*.7z.001); 7z los abre y junta solo.
shopt -s nullglob
ARCHIVES=("$DIR"/*.7z "$DIR"/*.7z.001)
shopt -u nullglob
[ "${#ARCHIVES[@]}" -gt 0 ] || die "No se encontraron archivos .7z en $DIR."
for a in "${ARCHIVES[@]}"; do
  echo "  -> $(basename "$a")"
  7z x -y -o"$DIR" "$a" >/dev/null || die "Fallo al extraer $(basename "$a")."
done

for img in boot.img vendor_boot.img recovery.img dtbo.img vbmeta.img; do
  [ -s "$DIR/$img" ] || die "Falta $DIR/$img despues de extraer. No se puede continuar."
done
if [ ! -s "$DIR/super.img" ] && [ ! -s "$DIR/system.img" ]; then
  die "Faltan las imagenes logicas (super.img o system.img) despues de extraer. Revisa los archivos .7z.001."
fi

HASH_FILE="$DIR/${TAG}-hash.sha256"
if [ -s "$HASH_FILE" ]; then
  say "Comprobando hashes SHA-256 del firmware..."
  ( cd "$DIR" && sha256sum -c "$HASH_FILE" ) || die "Un archivo del firmware no coincide con su hash. Vuelve a descargarlo."
else
  warn "No se encontro $HASH_FILE. No se pudieron comprobar los hashes del firmware."
fi

say "Descargando Nothing Flasher (script de flasheo para FroggerPro)..."
curl -fsSL "$FLASHER_URL" -o "$DIR/flash_all.sh" || die "No se pudo descargar el script de flasheo."
chmod +x "$DIR/flash_all.sh"
bash -n "$DIR/flash_all.sh" || die "El script de flasheo descargado tiene errores de sintaxis."

cat <<'EOF'

Ahora se ejecuta el script oficial Nothing Flasher. Solo te hara dos preguntas:
  - "Wipe Data? (Y/N)" -> escribe Y  (borra todos los datos; vienes de otra ROM)
  - "Reboot to system? ... (Y/N)" -> escribe Y
Si aparece cualquier otro aviso de error, responde N.
EOF
confirm "Empezar a flashear Nothing OS" || die "Cancelado por el usuario."

( cd "$DIR" && bash flash_all.sh )

cat <<'EOF'

Flasheo terminado. El movil deberia arrancar Nothing OS (el primer arranque tarda).
Cuando compruebes que todo funciona, puedes bloquear el bootloader otra vez.
Esto borra todos los datos:

  adb reboot bootloader
  fastboot flashing lock

En el movil confirma con los botones. No lo hagas si Nothing OS no arranca bien.
EOF
say "Proceso terminado."
