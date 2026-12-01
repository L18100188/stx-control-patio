# App STX Control de Patio (Flutter)

Una sola app con dos usos:
- **Android:** la usa caseta para registrar entradas, salidas e inspecciones.
- **Web (Chrome):** la usa el despachador para el panel de supervisión.

## Configuración (una sola vez)

1. Copia `config.example.json` como `config.json`, en esta misma carpeta `app/`.
2. Llena los valores con los datos de **Supabase → Project Settings → API Keys / Data API**:
   - `SUPABASE_URL`: la *Project URL*
   - `SUPABASE_PUBLISHABLE_KEY`: la *Publishable key*, o la *anon* si tu proyecto usa claves anteriores
3. **Nunca** pongas la clave *secret* / *service_role*.

`config.json` está en `.gitignore`, así que no se sube a GitHub.

## Correr la app

Desde VS Code: **Run and Debug** (`Ctrl+Shift+D`) → **"App STX (teléfono / Chrome)"** → ▶.
Abajo a la derecha eliges el dispositivo (tu teléfono o Chrome).

Desde la terminal, dentro de `app/`:
```
flutter pub get
flutter run --dart-define-from-file=config.json
```
