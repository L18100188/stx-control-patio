# Publicar la app (Android) y el panel web (PC)

Todo se hace desde tu PC, en la carpeta `C:\dev\stx-control-patio\app`, con tu `config.json` ya creado.

---

## A. App para los teléfonos de caseta (APK)

### A1. Crear la llave de firma (una sola vez)
La llave identifica a la app como "de STX". **Todas las actualizaciones futuras deben firmarse con la misma llave.** Si se pierde, los teléfonos no aceptarán actualizaciones y habrá que desinstalar y reinstalar la app.

1. En PowerShell, busca la carpeta de tu Java:
   ```
   dir "C:\Program Files\Eclipse Adoptium"
   ```
   Verás algo como `jdk-17.0.xx-hotspot`.
2. Crea la llave. Cambia la carpeta por la tuya:
   ```
   & "C:\Program Files\Eclipse Adoptium\jdk-17.0.xx-hotspot\bin\keytool.exe" -genkey -v -keystore C:\dev\stx-llave.jks -keyalg RSA -keysize 2048 -validity 10000 -alias stx
   ```
   - Te pide una **contraseña**: invéntala y **anótala**.
   - Luego pregunta nombre, organización, ciudad, etc. Puedes escribir datos de STX o solo presionar Enter.
   - Al final escribe `si` (o `yes`) para confirmar.
3. **Guarda una copia de `C:\dev\stx-llave.jks` y de la contraseña** en un lugar seguro, por ejemplo una USB o tu nube personal. **No la subas a GitHub.**

### A2. Decirle a la app dónde está la llave (una sola vez)
Crea el archivo `app\android\key.properties` con este contenido, usando tu contraseña:
```
storePassword=TU_CONTRASEÑA
keyPassword=TU_CONTRASEÑA
keyAlias=stx
storeFile=C:/dev/stx-llave.jks
```
Usa diagonales normales `/` en la ruta. Este archivo **no se sube a GitHub**: ya está excluido.

### A3. Generar el APK (cada vez que haya una versión nueva)
```
cd C:\dev\stx-control-patio\app
flutter build apk --release --dart-define-from-file=config.json
```
Tarda unos minutos. El archivo queda en:
```
app\build\app\outputs\flutter-apk\app-release.apk
```

### A4. Instalar en cada teléfono
**Opción 1, con cable:** conecta el teléfono y ejecuta:
```
flutter install --release
```

**Opción 2, sin cable:** manda el archivo `app-release.apk` al teléfono por WhatsApp, Drive o correo.
- Ábrelo en el teléfono. Android pedirá permiso para **"instalar apps de origen desconocido"**: acéptalo para esa app (WhatsApp, Archivos, etc.).
- En Xiaomi, si dice que está bloqueado, ve a **Ajustes → Privacidad → Fuentes desconocidas**.

En el teléfono la app se llama **STX Patio** y tiene el logo de STX.

### Actualizaciones
Cuando haya cambios:
1. Sube el número de versión en `app\pubspec.yaml`, por ejemplo de `version: 1.0.0+1` a `version: 1.0.1+2`. **El número después del `+` siempre debe subir.**
2. Repite el paso **A3** e instala encima. No se pierden la sesión ni los datos.

---

## B. Panel web para la PC del despachador

Se publica gratis en **Netlify**. El despachador solo abre una dirección en Chrome; no instala nada.

### B1. Generar el panel
```
cd C:\dev\stx-control-patio\app
flutter build web --release --dart-define-from-file=config.json
```
Queda en la carpeta `app\build\web`.

### B2. Publicarlo (primera vez)
1. Crea una cuenta gratis en **https://app.netlify.com/signup**. Puedes entrar con tu cuenta de GitHub.
2. Ve a **https://app.netlify.com/drop**.
3. **Arrastra la carpeta `app\build\web`** completa a la página.
4. En unos segundos te da una dirección como `https://nombre-raro-123.netlify.app`.
5. Cámbiale el nombre: **Site configuration → Change site name**, por ejemplo `stx-patio`. Queda `https://stx-patio.netlify.app`.

### B3. Actualizarlo (cada vez que haya cambios)
1. Repite el paso **B1**.
2. En Netlify, entra a tu sitio → pestaña **Deploys**.
3. Arrastra otra vez la carpeta `app\build\web` donde dice *"Drag and drop your site output folder here"*.

### Notas
- La dirección es pública, pero **sin usuario y contraseña no se ve nada**. Los datos están protegidos por los permisos de Supabase.
- En la PC aparece el botón **Excel** en Reportes.
- En Chrome se puede **instalar como aplicación**: menú ⋮ → *Transmitir, guardar y compartir* → *Instalar página como aplicación*. Así queda un ícono de STX en el escritorio.
