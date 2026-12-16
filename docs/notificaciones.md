# Notificaciones en el teléfono

Avisos que llegan al teléfono aunque la app esté cerrada:

| Quién | Cuándo |
|---|---|
| Despachador y admin | Una unidad espera autorización (anomalía, retenida, taller o conflicto) |
| Despachador y admin | La caseta reporta una incidencia |
| Guardia que registró | Su entrada o salida se autorizó o se rechazó |

Funcionan en la **app Android**. El panel web no recibe notificaciones; ahí las listas se actualizan solas.

Usan **Firebase Cloud Messaging** de Google, que es **gratis**. Si no se configura, la app funciona igual pero sin notificaciones.

---

## Configuración (una sola vez)

### 1. Crear el proyecto de Firebase
1. Entra a **console.firebase.google.com** con una cuenta de Google de la empresa (puede ser stxcaseta@gmail.com).
2. **Crear un proyecto** → nombre `stx-control-patio`. Google Analytics: **no** hace falta.

### 2. Registrar la app Android
1. En el proyecto: ícono de **Android** ("Agregar app").
2. **Nombre del paquete:** `com.stxfreight.stx_control_patio` (exacto).
3. Descarga **google-services.json**.
4. Cópialo en `app/android/app/google-services.json` (junto a `build.gradle.kts`).
   Este archivo **no se sube a GitHub** (está en `.gitignore`).
5. Los demás pasos que muestra Firebase (agregar el SDK) **ya están hechos**: da *Siguiente* hasta terminar.

### 3. Llave para que el servidor envíe los avisos
1. En Firebase: engrane ⚙ → **Configuración del proyecto** → pestaña **Cuentas de servicio**.
2. **Generar nueva clave privada** → se descarga un archivo `.json`.
3. En Supabase: **Edge Functions → Secrets** → *Add new secret*:
   - Nombre: `FCM_SERVICE_ACCOUNT`
   - Valor: **todo el contenido** del archivo `.json` (ábrelo con el Bloc de notas, copia y pega).
4. Guarda. Después **borra el archivo .json de tu computadora** (o guárdalo en un lugar seguro): es una llave.

> Nunca pegues esa llave en un chat, correo o en GitHub.

### 4. Generar el APK nuevo
Con `google-services.json` en su lugar:

```bash
flutter build apk --release --dart-define-from-file=config.json
```

Instálalo en los teléfonos. Al abrir la app y entrar, pide permiso de notificaciones: **Permitir**.

### 5. Probar
En el menú principal, arriba a la derecha, aparece la **campana** 🔔. Tócala: en unos segundos debe llegar "Prueba de notificación".

Si no llega:
- Revisa que el teléfono haya dado permiso (Ajustes → Apps → STX Patio → Notificaciones).
- En Supabase, **SQL Editor**:
  ```sql
  select creado_en, titulo, enviado_en, intentos, ultimo_error from push_cola order by id desc limit 10;
  ```
  - `ultimo_error` = "falta FCM_SERVICE_ACCOUNT" → revisa el paso 3.
  - Sin filas → el teléfono no está registrado: cierra sesión y vuelve a entrar.

### Apagar las notificaciones
```sql
update configuracion set valor = '{"activo": false}' where clave = 'push';
```
