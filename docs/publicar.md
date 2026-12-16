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

Para que lleguen **notificaciones**, antes copia `google-services.json` en `app\android\app\` (ver `docs/notificaciones.md`). Sin ese archivo el APK se genera igual, pero sin notificaciones.

Si falla con *"Gradle build daemon disappeared"*, cierra programas pesados, pausa OneDrive y ejecuta `cd android; .\gradlew --stop; cd ..` antes de reintentar.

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

**Si dice "conflicto con un paquete existente":** en ese teléfono quedó la versión de prueba (la de `flutter run`), firmada con otra llave. Quítala desde la PC con el teléfono conectado:
```
& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" uninstall com.stxfreight.stx_control_patio
```
Luego instala el APK. No se pierden datos: todo está en Supabase. En los teléfonos de caseta usa **solo el APK**; para probar en tu teléfono sin chocar, usa `flutter run --release`.

### Actualizaciones
Cuando haya cambios:
1. Sube el número de versión en `app\pubspec.yaml`, por ejemplo de `version: 1.0.0+1` a `version: 1.0.1+2`. **El número después del `+` siempre debe subir.**
2. Repite el paso **A3** e instala encima. No se pierden la sesión ni los datos.

---

## B. Panel web para la PC del despachador

Se publica gratis en **Cloudflare**. El despachador solo abre una dirección en Chrome desde cualquier lugar con internet; no instala nada.

### B1. Generar el panel
```
cd C:\dev\stx-control-patio\app
flutter build web --release --pwa-strategy=none --dart-define-from-file=config.json
```
`--pwa-strategy=none` evita que el navegador muestre una versión vieja guardada. El archivo `web/_headers` le indica a Cloudflare que no guarde en caché los archivos principales.
Queda en la carpeta `app\build\web`. Para abrirla: `explorer build`.

### B2. Publicarlo (primera vez)
1. Crea una cuenta gratis en **https://dash.cloudflare.com/sign-up**.
2. Ve a **Workers & Pages → Create** → **Upload assets** (subir archivos).
3. Ponle nombre (por ejemplo `stx-patio`) y **arrastra la carpeta `web`** completa.
4. **Deploy**. Te da una dirección `https://....workers.dev` o `https://....pages.dev`.
5. La primera vez, el candado de seguridad tarda entre **5 y 15 minutos** en activarse. Mientras tanto, Chrome puede mostrar `ERR_SSL_VERSION_OR_CIPHER_MISMATCH`: solo hay que esperar.

### B3. Actualizarlo
1. Repite el paso **B1** (con `--pwa-strategy=none`).
2. En Cloudflare entra al proyecto → **Create deployment** o **Upload** → arrastra otra vez la carpeta `web`.

### Notas
- Funciona desde **cualquier lugar con internet**: oficina, casa o celular. Sin usuario y contraseña no se ve nada.
- En la PC aparece el botón **Excel** en Reportes.
- En Chrome se puede **instalar como aplicación**: menú ⋮ → *Transmitir, guardar y compartir* → *Instalar página como aplicación*.
- Netlify suspendió la cuenta nueva automáticamente; por eso se usa Cloudflare.
