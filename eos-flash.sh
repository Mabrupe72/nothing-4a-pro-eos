#!/usr/bin/env bash
# Instala la compilacion NO OFICIAL de /e/OS (Android 17) en Nothing Phone (4a) Pro (FroggerPro).
# Usa el recovery oficial AERA R1.0 para FroggerPro (aera-recovery.com).
# Uso: ./eos-flash.sh [--check]
#   --check  solo comprueba requisitos, movil, espacio y URLs; no flashea ni borra nada.
# Requiere en el movil: Opciones de desarrollador activadas, Depuracion USB activada
# y "Desbloqueo OEM" activado en Opciones de desarrollador.
set -euo pipefail

BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$BASE/eos-work"
IMAGES="$WORK/images"
TOOLS="$BASE/tools"
LOG="$WORK/instalacion.log"

ROM_ID="1PF5o7HcJPfLlvqHwJvMZ_UghZboNspJg"
ROM_NAME="e-4.4.2-a17-20261108-UNOFFICIAL-FroggerPro.zip"
ROM="$WORK/$ROM_NAME"
ROM_EXPECTED_SIZE=4616624467
ROM_URL="https://drive.usercontent.google.com/download?id=${ROM_ID}&export=download&confirm=t"
DEVICE_CODENAME="FroggerPro"
PARTITIONS="boot,dtbo,vendor_boot"

# Recovery oficial AERA para Nothing Phone (4a) Pro (froggerpro).
AERA_URL="https://aera-recovery.com/downloads/stable/froggerpro/AERA-R1.0-Beta-Official-froggerpro.zip"
AERA_NAME="AERA-R1.0-Beta-Official-froggerpro.zip"
AERA_ZIP="$WORK/$AERA_NAME"
AERA_SHA256="96e8f8328eb32d2b6c13d371ee814c864769ab0ab49f8a75564b0c98cc7eccf8"

usage() {
  echo "Uso: ./eos-flash.sh [--check]"
  echo "  (sin opciones)  instala /e/OS no oficial (borra todos los datos)."
  echo "  --check         solo comprueba requisitos, movil, espacio y URLs; no flashea ni borra nada."
}

CHECK_MODE=0
if [ "$#" -gt 1 ]; then
  usage >&2
  exit 2
fi
case "${1:-}" in
  --check) CHECK_MODE=1 ;;
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) echo "Opcion no reconocida: $1" >&2; usage >&2; exit 2 ;;
esac

say()  { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33mAVISO: %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

on_error() {
  local code=$?
  printf '\n\033[1;31mHa fallado un paso (codigo %s).\033[0m\n' "$code" >&2
  printf 'El movil no esta roto por esto. Conectalo en modo bootloader\n' >&2
  printf '(apagado: manten pulsado Encendido + Volumen abajo) y ejecuta:\n' >&2
  printf '  %s/restore-stock.sh\n' "$BASE" >&2
  exit "$code"
}
trap on_error ERR

confirm() {
  # Uso: confirm "pregunta" -> devuelve 0 si el usuario escribe s o si
  local r=""
  read -r -p "$1 [s/N]: " r || true
  case "${r,,}" in s|si|sí|y|yes) return 0 ;; *) return 1 ;; esac
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Falta el programa '$1'. Instalalo (por ejemplo: sudo apt install $2) y vuelve a ejecutar."
}

sha256_of() {
  sha256sum "$1" | awk '{print $1}'
}

# ---------- Herramientas adb / fastboot ----------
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

wait_adb() {
  # Espera a que el movil aparezca como "device" en adb.
  local tries=0 state=""
  say "Esperando al movil por USB (con Depuracion USB activada)..."
  while true; do
    state="$(adb get-state 2>/dev/null | tr -d '\r' || true)"
    if [ "$state" = "device" ]; then
      return 0
    fi
    if adb devices 2>/dev/null | grep -q "unauthorized"; then
      warn "El movil pide autorizacion. Desbloquealo y pulsa 'Permitir' en el aviso de Depuracion USB."
    fi
    tries=$((tries + 1))
    if [ "$tries" -ge 240 ]; then
      die "No se detecta el movil. Revisa el cable, el puerto USB, los drivers y que la Depuracion USB este activada."
    fi
    sleep 2
  done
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
      die "No se detecta el movil en fastboot. Entra en bootloader con Encendido + Volumen abajo y reintenta."
    fi
    sleep 2
  done
}

fastboot_state() {
  fastboot getvar "$1" 2>&1 | tr -d '\r' | sed -n "s/^$1: *//p" | head -n1
}

# ---------- Modo --check (solo lectura, no flashea ni borra) ----------
CHECK_FAILS=0
CHECK_WARNS=0
ok()     { printf '  [OK]    %s\n' "$*"; }
fail()   { printf '  [FALLO] %s\n' "$*"; CHECK_FAILS=$((CHECK_FAILS + 1)); }
c_warn() { printf '  [AVISO] %s\n' "$*"; CHECK_WARNS=$((CHECK_WARNS + 1)); }

url_code() {
  local url="$1" code=""
  code="$(curl -sIL --max-time 25 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true)"
  printf '%s' "${code:-000}"
}

url_length() {
  local url="$1"
  curl -sIL --max-time 25 "$url" 2>/dev/null | tr -d '\r' \
    | awk 'tolower($1)=="content-length:" {len=$2} END {print len}'
}

check_url() {
  local label="$1" url="$2" code
  code="$(url_code "$url")"
  if [ "$code" = "200" ] || [ "$code" = "206" ]; then
    ok "$label (HTTP $code)"
  else
    fail "$label no responde (HTTP ${code:-000}): $url"
  fi
}

check_tool() {
  local cmd="$1" pkg="$2" optional="${3:-0}"
  if command -v "$cmd" >/dev/null 2>&1; then
    ok "Programa '$cmd' disponible"
  elif [ "$optional" = "1" ]; then
    c_warn "Programa '$cmd' no instalado; el script lo descargara al ejecutarse"
  else
    fail "Falta el programa '$cmd' (instala con: sudo apt install $pkg)"
  fi
}

check_mobile_eos() {
  local state="" code="" prod="" unlocked="" locked="" verified="" build=""
  if command -v adb >/dev/null 2>&1; then
    state="$(adb get-state 2>/dev/null | tr -d '\r' || true)"
  fi
  if [ "$state" = "device" ]; then
    code="$(adb shell getprop ro.product.device 2>/dev/null | tr -d '\r' || true)"
    if [ "$code" = "$DEVICE_CODENAME" ]; then
      ok "Movil conectado por ADB: dispositivo $code"
    else
      fail "Movil conectado por ADB con dispositivo '$code'; se esperaba '$DEVICE_CODENAME'"
    fi
    build="$(adb shell getprop ro.build.display.id 2>/dev/null | tr -d '\r' || true)"
    [ -n "$build" ] && ok "Version actual: $build"
    locked="$(adb shell getprop ro.boot.flash.locked 2>/dev/null | tr -d '\r' || true)"
    verified="$(adb shell getprop ro.boot.verifiedbootstate 2>/dev/null | tr -d '\r' || true)"
    case "$locked" in
      1) ok "Bootloader bloqueado (se desbloqueara al ejecutar; borra todos los datos)" ;;
      0) ok "Bootloader desbloqueado" ;;
      *) c_warn "No se pudo leer el estado del bootloader por ADB" ;;
    esac
    case "$verified" in
      green|orange) ok "Estado verifiedboot: $verified" ;;
    esac
  elif command -v fastboot >/dev/null 2>&1 && fastboot devices 2>/dev/null | grep -qE 'fastboot|update'; then
    prod="$(fastboot_state product || true)"
    unlocked="$(fastboot_state unlocked || true)"
    case "${prod,,}" in
      *frogger*) ok "Movil conectado en fastboot (producto: $prod)" ;;
      "") c_warn "Movil conectado en fastboot, pero no se pudo leer el producto" ;;
      *) fail "Movil en fastboot con producto '$prod'; se esperaba FroggerPro" ;;
    esac
    case "$unlocked" in
      yes) ok "Bootloader desbloqueado" ;;
      no) c_warn "Bootloader bloqueado; al ejecutar se intentara desbloquear (borra todos los datos)" ;;
      *) c_warn "No se pudo leer el estado del bootloader en fastboot" ;;
    esac
  elif command -v adb >/dev/null 2>&1 && adb devices 2>/dev/null | grep -q "unauthorized"; then
    fail "Movil conectado pero sin autorizar. Desbloquealo y pulsa 'Permitir' en el aviso de Depuracion USB."
  else
    fail "No se detecta el movil por ADB ni en fastboot. Conecta el cable, activa la Depuracion USB y autoriza el PC."
  fi
}

run_checks() {
  local free_kb="" code="" len="" dumper_url=""
  say "=== Comprobacion previa (--check): no se flashea ni se borra nada ==="

  say "1/4 Requisitos del PC"
  check_tool curl curl
  check_tool unzip unzip
  check_tool tar tar
  check_tool sha256sum coreutils
  check_tool adb android-tools-adb 1
  check_tool fastboot android-tools-fastboot 1

  say "2/4 Espacio libre en disco"
  free_kb="$(df -Pk "$BASE" | awk 'NR==2 {print $4}')"
  if [ "${free_kb:-0}" -ge 18000000 ]; then
    ok "Espacio libre: $((free_kb / 1048576)) GB (minimo recomendado: 18 GB)"
  else
    fail "Espacio libre insuficiente: $((free_kb / 1048576)) GB; se recomiendan 18 GB (unos 20 GB)"
  fi

  say "3/4 URLs de descarga"
  if command -v curl >/dev/null 2>&1; then
    code="$(url_code "$ROM_URL")"
    if [ "$code" = "200" ]; then
      len="$(url_length "$ROM_URL")"
      if [ "$len" = "$ROM_EXPECTED_SIZE" ]; then
        ok "ROM /e/OS: HTTP 200, tamano esperado ($len bytes)"
      elif [ -n "$len" ]; then
        fail "ROM /e/OS: el servidor anuncia $len bytes; se esperaban $ROM_EXPECTED_SIZE"
      else
        ok "ROM /e/OS: HTTP 200 (el servidor no envia Content-Length)"
      fi
    else
      fail "ROM /e/OS no responde (HTTP ${code:-000})"
    fi
    check_url "Recovery AERA R1.0" "$AERA_URL"
    dumper_url="$(curl -fsSL --max-time 25 https://api.github.com/repos/ssut/payload-dumper-go/releases/latest 2>/dev/null \
      | grep -oE 'https://[^\"]*_linux_amd64\.tar\.gz' | head -n1 || true)"
    if [ -n "$dumper_url" ]; then
      check_url "payload-dumper-go ($(basename "$dumper_url"))" "$dumper_url"
    else
      fail "No se encontro la descarga linux_amd64 de payload-dumper-go en GitHub"
    fi
    if ! command -v adb >/dev/null 2>&1 || ! command -v fastboot >/dev/null 2>&1; then
      check_url "Android Platform Tools (adb/fastboot)" "https://dl.google.com/android/repository/platform-tools-latest-linux.zip"
    fi
  else
    fail "No se pueden comprobar las URLs: falta curl"
  fi

  say "4/4 Conexion del movil"
  check_mobile_eos

  printf '\nResultado: %s fallo(s), %s aviso(s).\n' "$CHECK_FAILS" "$CHECK_WARNS"
  if [ "$CHECK_FAILS" -eq 0 ]; then
    printf 'Todo listo para ejecutar ./eos-flash.sh en serio.\n'
    return 0
  fi
  printf 'Corrige los fallos antes de ejecutar ./eos-flash.sh en serio.\n'
  return 1
}

# ---------- 1. Aviso y comprobaciones ----------
if [ "$CHECK_MODE" = "1" ]; then
  trap - ERR
  set +e
  run_checks
  exit $?
fi

mkdir -p "$WORK" "$IMAGES" "$TOOLS"
say "=== /e/OS no oficial para Nothing Phone (4a) Pro (FroggerPro) ==="
cat <<'EOF'
Esto instala una compilacion NO OFICIAL y experimental de /e/OS (Android 17).
- Se borran TODOS los datos del movil.
- Se desbloquea el bootloader y se anula la garantia.
- No funciona el desbloqueo facial. SELinux queda permisivo y VoLTE no esta probado.
- Si algo falla, podras volver a Nothing OS con restore-stock.sh.
EOF
confirm "Has hecho copia de seguridad y quieres continuar" || die "Cancelado por el usuario."

need_cmd curl curl
need_cmd unzip unzip
need_cmd tar tar
need_cmd sha256sum coreutils
ensure_adb

wait_adb

CODENAME="$(adb shell getprop ro.product.device 2>/dev/null | tr -d '\r')"
if [ "$CODENAME" != "$DEVICE_CODENAME" ]; then
  warn "El movil responde con el nombre de dispositivo '$CODENAME', no 'FroggerPro'."
  confirm "Seguro que es un Nothing Phone (4a) Pro y quieres seguir" || die "Cancelado: este script es solo para FroggerPro."
fi

BUILD="$(adb shell getprop ro.build.display.id 2>/dev/null | tr -d '\r' || true)"
FINGERPRINT="$(adb shell getprop ro.build.fingerprint 2>/dev/null | tr -d '\r' || true)"
{
  echo "fecha=$(date -Iseconds)"
  echo "dispositivo=$CODENAME"
  echo "compilacion=$BUILD"
  echo "fingerprint=$FINGERPRINT"
} > "$WORK/info-movil-antes.txt"
say "Version actual anotada: $BUILD"
echo "Guardada en $WORK/info-movil-antes.txt"

cat <<'EOF'

Antes de seguir, comprueba en el movil:
  Ajustes > Informacion del telefono > pulsa el banner de Nothing OS:
  debe ser la ultima version de Nothing OS disponible (sin actualizaciones pendientes).
  Ajustes > Sistema > Opciones de desarrollador:
  - Depuracion USB: activada
  - Desbloqueo OEM: activado
EOF
confirm "Todo eso esta listo" || die "Activalo y vuelve a ejecutar el script."

# ---------- 2. Descargar /e/OS y extraer imagenes ----------
if [ -f "$ROM" ]; then
  SIZE="$(stat -c%s "$ROM" 2>/dev/null || echo 0)"
  if [ "$SIZE" -ne "$ROM_EXPECTED_SIZE" ]; then
    warn "La ROM descargada tiene un tamano distinto al esperado ($SIZE bytes). Se reanudara o reemplazara."
  fi
fi

if [ ! -f "$ROM" ] || [ "$(stat -c%s "$ROM" 2>/dev/null || echo 0)" -ne "$ROM_EXPECTED_SIZE" ]; then
  say "Descargando /e/OS ($ROM_NAME, unos 4,6 GB). Se puede reanudar si se corta..."
  curl -fL --retry 5 -C - -o "$ROM" "$ROM_URL" \
    || die "Fallo la descarga de la ROM. Revisa la conexion y vuelve a ejecutar el script."
fi

SIZE="$(stat -c%s "$ROM" 2>/dev/null || echo 0)"
[ "$SIZE" -eq "$ROM_EXPECTED_SIZE" ] || die "La ROM no tiene el tamano esperado ($SIZE). Borra $ROM y reintenta."
unzip -tq "$ROM" >/dev/null || die "El archivo de la ROM esta danado. Borra $ROM y reintenta."
say "ROM descargada y verificada."

DUMPER="$WORK/bin/payload-dumper-go"
if [ ! -x "$DUMPER" ]; then
  say "Descargando payload-dumper-go (para sacar boot, vendor_boot y dtbo de la ROM)..."
  DUMPER_URL="$(curl -fsSL https://api.github.com/repos/ssut/payload-dumper-go/releases/latest \
    | grep -oE 'https://[^\"]*_linux_amd64\.tar\.gz' | head -n1 || true)"
  [ -n "$DUMPER_URL" ] || die "No se pudo encontrar la descarga de payload-dumper-go."
  curl -fL --retry 3 -o "$WORK/payload-dumper-go.tar.gz" "$DUMPER_URL"
  mkdir -p "$WORK/bin"
  tar -xzf "$WORK/payload-dumper-go.tar.gz" -C "$WORK/bin" payload-dumper-go \
    || tar -xzf "$WORK/payload-dumper-go.tar.gz" -C "$WORK/bin"
  [ -x "$DUMPER" ] || die "No se pudo extraer payload-dumper-go."
fi

say "Extrayendo boot, dtbo y vendor_boot de la ROM..."
"$DUMPER" -p "$PARTITIONS" -o "$IMAGES" "$ROM" > "$WORK/dumper.log" 2>&1 \
  || { tail -n 30 "$WORK/dumper.log"; die "Fallo la extraccion de imagenes de la ROM."; }

for img in boot vendor_boot dtbo; do
  [ -s "$IMAGES/$img.img" ] || die "Falta $IMAGES/$img.img despues de extraer. No se puede continuar."
done

# Recovery oficial AERA R1.0 (mismo archivo que publica aera-recovery.com para froggerpro).
if [ -f "$AERA_ZIP" ] && [ "$(sha256_of "$AERA_ZIP" 2>/dev/null || true)" != "$AERA_SHA256" ]; then
  rm -f "$AERA_ZIP"
fi
if [ ! -f "$AERA_ZIP" ]; then
  say "Descargando el recovery oficial AERA R1.0 para FroggerPro..."
  curl -fL --retry 5 -C - -o "$AERA_ZIP" "$AERA_URL" \
    || die "Fallo la descarga del recovery oficial AERA. Revisa la conexion y reintenta."
fi
[ "$(sha256_of "$AERA_ZIP")" = "$AERA_SHA256" ] \
  || die "El recovery AERA descargado no coincide con el SHA-256 oficial. Borra $AERA_ZIP y reintenta."
unzip -tq "$AERA_ZIP" >/dev/null || die "El archivo de AERA esta danado. Borra $AERA_ZIP y reintenta."

mkdir -p "$WORK/aera"
unzip -oq "$AERA_ZIP" recovery.img -d "$WORK/aera" || die "No se pudo extraer recovery.img del ZIP de AERA."
cp "$WORK/aera/recovery.img" "$IMAGES/recovery.img"
[ -s "$IMAGES/recovery.img" ] || die "Falta $IMAGES/recovery.img despues de extraer AERA."
say "Imagenes listas en $IMAGES (recovery: AERA R1.0 oficial, SHA-256 verificado)."

# ---------- 3. Desbloquear el bootloader ----------
say "Reiniciando el movil al bootloader..."
adb reboot bootloader >/dev/null 2>&1 || true
wait_fastboot

UNLOCKED="$(fastboot_state unlocked || true)"
if [ "$UNLOCKED" = "yes" ]; then
  say "El bootloader ya esta desbloqueado."
else
  warn "Vas a desbloquear el bootloader. Se borraran todos los datos del movil."
  confirm "Continuar con el desbloqueo" || die "Cancelado por el usuario."
  fastboot flashing unlock || die "fastboot flashing unlock fallo."
  cat <<'EOF'

En la pantalla del movil:
  - Elige "UNLOCK" (o "Yes") con los botones de Volumen.
  - Confirma con el boton de Encendido.
El movil se borra y reinicia. Puede tardar varios minutos.

Cuando el movil llegue al asistente o a la pantalla de inicio:
  1. Completa el asistente basico (no hace falta cuenta).
  2. Activa Opciones de desarrollador (Ajustes > Informacion del telefono > pulsa
     "Numero de compilacion" 7 veces).
  3. En Opciones de desarrollador activa "Depuracion USB" y "Desbloqueo OEM".
EOF
  read -r -p "Pulsa Enter cuando el movil haya arrancado, la Depuracion USB este activada y el movil conectado... " _ || true
  wait_adb
  say "Reiniciando al bootloader..."
  adb reboot bootloader >/dev/null 2>&1 || true
  wait_fastboot
  UNLOCKED="$(fastboot_state unlocked || true)"
  [ "$UNLOCKED" = "yes" ] || die "El bootloader sigue bloqueado. Activa 'Desbloqueo OEM' y repite el proceso."
fi

# ---------- 4. Flashear imagenes de /e/OS (orden del procedimiento verificado) ----------
say "Flasheando boot, vendor_boot, dtbo y recovery (AERA oficial)..."
for img in boot vendor_boot dtbo recovery; do
  echo "  -> $img"
  fastboot flash "$img" "$IMAGES/$img.img"
done

say "Reiniciando al recovery (AERA)..."
fastboot reboot recovery || fastboot reboot || true
sleep 10

cat <<'EOF'

En la pantalla del movil (recovery AERA):
  1. Entra en "Format Data" y confirma (pide escribir la confirmacion).
     (Esto borra todos los datos; es obligatorio.)
  2. Vuelve al menu principal y entra en "ADB Sideload".
  3. Desliza para confirmar. Deja el movil conectado.
   (Si no arranca en recovery, apagalo y enciendelo con Encendido + Volumen abajo;
    elige "Recovery Mode" con Volumen y confirma con Encendido.)
EOF
read -r -p "Pulsa Enter cuando AERA este en 'ADB Sideload'... " _ || true

say "Esperando a que el movil aparezca como 'sideload'..."
TRIES=0
while true; do
  if adb devices 2>/dev/null | grep -qE 'sideload$'; then
    break
  fi
  TRIES=$((TRIES + 1))
  if [ "$TRIES" -ge 180 ]; then
    die "No aparece en modo sideload. En AERA elige de nuevo 'ADB Sideload' y desliza para confirmar."
  fi
  sleep 2
done

say "Enviando /e/OS al movil. Esto tarda varios minutos. NO desconectes el cable..."
set +e
adb sideload "$ROM" 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e
if [ "$RC" -ne 0 ]; then
  warn "adb sideload devolvio codigo $RC. Mira la pantalla del movil: a veces termina bien igualmente."
fi
grep -qE 'Total xfer|Script succeeded|Step 2/2|status 0' "$LOG" \
  || warn "No se vio un mensaje claro de exito en el log. Revisa la pantalla del movil."

cat <<'EOF'

Si la pantalla de AERA dice que termino bien:
  1. Vuelve al menu y reinicia al sistema: "Reboot & slots" > "Android".
     (El sideload instala ademas el recovery de /e/OS en la ranura nueva.)
  2. El primer arranque de /e/OS tarda entre 5 y 10 minutos.
  3. Comprueba: llamadas, SMS, datos moviles, VoLTE, Wi-Fi, Bluetooth, camara y audio.

Si algo falla, con el movil en bootloader ejecuta: ./restore-stock.sh
EOF
say "Proceso terminado."
