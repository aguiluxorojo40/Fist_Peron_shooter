# Rescate de datos privados de la app desde el propio móvil (sin PC, sin root)

**No desinstales la app ni borres sus datos** hasta haber verificado las copias (paso 6).
Requisito: la APK instalada debe ser *debuggable*; no está confirmado y se comprueba en el paso 3.

## 1. Instalar Termux y dependencias
Instala Termux desde F-Droid (no desde Play Store). Luego:
```bash
pkg update -y && pkg install -y android-tools coreutils
termux-setup-storage        # acepta el permiso
mkdir -p ~/storage/downloads/FPS
```

## 2. Depuración inalámbrica
Ajustes → Opciones de desarrollador → Depuración inalámbrica (activa, con Wi-Fi). "Vincular dispositivo con código":
```bash
adb pair localhost:<PUERTO_VINCULACION>     # pide el código de 6 dígitos
adb connect localhost:<PUERTO_DEPURACION>   # el puerto de la pantalla principal de Depuración inalámbrica
adb devices                                 # debe salir "device"
```

## 3. Comprobar run-as
```bash
P=com.aguiluxorojo.fistperon
adb shell run-as $P id && echo "run-as OK"
```
Si falla con "not debuggable" (o "package not debuggable"), **ni Shizuku ni ADB desde PC lo eluden**: `run-as` exige una app debuggable sea cual sea el cliente ADB. Sin root no hay vía de lectura del directorio privado; en ese caso la recuperación pasa por el exportador integrado en la app (que sí lee su propio almacenamiento) o por una APK debuggable con la misma firma, que hoy no existe. Para en este paso y avísame.

## 4. Inventario
```bash
adb shell run-as $P find . -type f -printf '%s\t%TY-%Tm-%Td %TH:%TM\t%p\n' | sort -k3 | tee ~/storage/downloads/FPS/inventario.txt
```
Incluye `files/visual_audit/*.zip`, `files/logs/`, partidas, `settings.cfg`, informes.

## 5. Copiar todo sin sobrescribir
```bash
D=~/storage/downloads/FPS/rescate_$(date +%Y%m%d_%H%M%S); mkdir -p "$D"
adb shell run-as $P find files -type f > "$D/lista.txt"
while IFS= read -r f; do
  out="$D/$f"; mkdir -p "$(dirname "$out")"
  [ -e "$out" ] && { echo "SKIP existe $out"; continue; }
  adb exec-out run-as $P cat "$f" > "$out"
done < "$D/lista.txt"
```

## 6. Verificar tamaño y SHA-256 (origen vs copia)
```bash
cd "$D"
while IFS= read -r f; do
  o=$(adb exec-out run-as $P sha256sum "$f" | cut -d' ' -f1)
  c=$(sha256sum "$f" | cut -d' ' -f1)
  s1=$(adb exec-out run-as $P stat -c %s "$f"); s2=$(stat -c %s "$f")
  [ "$o" = "$c" ] && [ "$s1" = "$s2" ] && echo "OK   $f" || echo "FALLO $f"
done < lista.txt | tee verificacion.txt
grep -c FALLO verificacion.txt
```
Solo si hay 0 FALLO y has abierto un ZIP de muestra, la desinstalación final queda autorizable (decisión tuya).
Sube `verificacion.txt` y los ZIP (incl. `visual_audit_2026-12-09_12-19-01.zip`).

## Riesgos
Necesita Wi-Fi; ColorOS puede matar Termux (desactiva optimización de batería para Termux); si se reinicia, hay que volver a vincular.
