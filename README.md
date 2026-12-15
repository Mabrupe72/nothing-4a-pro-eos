# /e/OS no oficial en Nothing Phone (4a) Pro (FroggerPro)

Scripts para Linux. Se ejecutan en tu PC con el movil conectado por USB.

## Requisitos en el movil

1. Ultima version de Nothing OS instalada (Ajustes > Informacion del telefono).
2. Opciones de desarrollador activadas: pulsa "Numero de compilacion" 7 veces.
3. En Opciones de desarrollador: activa **Depuracion USB** y **Desbloqueo OEM**.

## Requisitos en el PC

- Linux con `curl`, `unzip`, `tar`, `python3` y `7z` (`sudo apt install p7zip-full python3 unzip curl tar`).
- Unos 20 GB libres en disco.
- Cable de datos USB.

Si no tienes `adb` y `fastboot`, el script los descarga solo.

## Comprobar antes de empezar (modo seguro)

```bash
./eos-flash.sh --check
./restore-stock.sh --check
```

No flashea ni borra nada. Comprueba los programas necesarios, el espacio libre,
que las URLs de descarga responden y la conexion del movil. Si algo falla, lo
indica antes de ejecutar los scripts en serio.

## Instalar /e/OS no oficial

```bash
chmod +x eos-flash.sh restore-stock.sh
./eos-flash.sh
```

El script:

1. Comprueba que el movil es un FroggerPro y guarda su version actual.
2. Descarga la ROM no oficial (4,6 GB) y saca de ella `boot`, `vendor_boot` y `dtbo`.
3. Descarga el **recovery oficial AERA R1.0** para FroggerPro desde aera-recovery.com,
   comprueba su SHA-256 y saca `recovery.img` de su ZIP.
4. Desbloquea el bootloader (te pide confirmar con los botones del movil).
5. Flashea `boot`, `vendor_boot`, `dtbo` y `recovery` en ese orden.
6. Te guia para que en AERA hagas **Format Data** y **ADB Sideload**, y hace el sideload.
7. Al final, reinicia a /e/OS desde el recovery AERA.

Nota: el procedimiento del autor de la ROM usa el recovery de /e/OS, pero no se
publica una imagen suelta. La unica imagen de recovery oficial para FroggerPro es
la de AERA. Si AERA rechazara el ZIP de /e/OS, se puede volver a extraer el
recovery de la ROM con `payload-dumper-go` (la particion `recovery` existe en el
`payload.bin`).

## Volver a Nothing OS

Con el movil en bootloader (apagado: manten pulsado Encendido + Volumen abajo):

```bash
./restore-stock.sh
```

Descarga el firmware oficial de Nothing Archive, extrae los `.7z` (tambien los
volumenes `.7z.001`), comprueba los hashes SHA-256, descarga Nothing Flasher y lo
ejecuta. Responde: `Wipe Data?` = Y, `Reboot to system?` = Y.

## Avisos

- La compilacion de /e/OS es no oficial y experimental. Se pierden los datos y la garantia.
- No funciona el desbloqueo facial. SELinux queda permisivo. VoLTE no esta probado.
- No bloquees el bootloader mientras tengas /e/OS. Solo despues de volver a Nothing OS.
- Los scripts no se han probado en un movil real. Revisa lo que hacen antes de usarlos.
