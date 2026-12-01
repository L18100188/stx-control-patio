# Instalación del entorno de desarrollo (Windows)

Guía desde cero para programar y probar STX Control de Patio. Todo es gratis.

> En Mac los pasos son parecidos, pero cambian los instaladores: Flutter se instala desde la extensión de VS Code y Android Studio desde su `.dmg`.

---

## Paso 1: Git

Sirve para bajar y subir el código de GitHub.

1. Descarga el instalador desde **https://git-scm.com/download/win**.
2. Instálalo con todas las opciones por defecto (Next, Next, Install).
3. Abre **PowerShell** y verifica:
   ```
   git --version
   ```
4. Configura tu nombre y correo. Son los que aparecerán en tus cambios:
   ```
   git config --global user.name "Tu Nombre"
   git config --global user.email "tu@correo.com"
   ```

---

## Paso 2: VS Code

Es el editor donde vamos a programar.

1. Descárgalo desde **https://code.visualstudio.com**.
2. Durante la instalación, marca **"Agregar a PATH"** y **"Abrir con Code"**.
3. Abre VS Code. Ve a **Extensiones** (`Ctrl+Shift+X`), busca **Flutter** (de Dart Code) e instálala. La extensión de Dart se instala sola.

---

## Paso 3: Flutter SDK (incluye Dart)

1. Crea la carpeta `C:\dev`. Debe ser una ruta **sin espacios ni acentos**. No uses `C:\Program Files` ni `Escritorio`.
2. Descarga el ZIP **estable** desde **https://docs.flutter.dev/get-started/install/windows**.
3. Descomprímelo en `C:\dev`. Debe quedar `C:\dev\flutter\bin\flutter.bat`.
4. Agrega Flutter al PATH:
   - En el menú Inicio, busca **"Editar las variables de entorno de tu cuenta"**.
   - En **Variables de usuario**, selecciona **Path** → **Editar** → **Nuevo** → escribe `C:\dev\flutter\bin` → **Aceptar** en todas las ventanas.
5. **Cierra y vuelve a abrir** PowerShell, y verifica:
   ```
   flutter --version
   ```

---

## Paso 4: Android Studio y SDK de Android

Aunque programaremos en VS Code, Android Studio instala las herramientas para compilar apps Android.

1. Descárgalo desde **https://developer.android.com/studio** e instálalo con las opciones por defecto.
2. Ábrelo y sigue el asistente **Standard**. Va a descargar el SDK; tarda unos minutos.
3. Instala las herramientas de línea de comandos:
   - En la pantalla de bienvenida: **More Actions → SDK Manager**.
   - Pestaña **SDK Tools** → marca **Android SDK Command-line Tools (latest)** → **Apply**.
4. Acepta las licencias de Android en PowerShell (responde `y` a todo):
   ```
   flutter doctor --android-licenses
   ```

---

## Paso 5: Google Chrome

El panel web se prueba en Chrome. Si ya lo tienes, no hay nada que hacer.

---

## Paso 6: Preparar el teléfono Android

1. En el teléfono: **Ajustes → Acerca del teléfono** → toca **7 veces "Número de compilación"**. Va a decir "Ya eres desarrollador".
2. Ve a **Ajustes → Sistema → Opciones de desarrollador** y activa **Depuración USB**.
3. Conecta el teléfono a la PC con un cable USB **de datos** (algunos cables solo cargan).
4. En el teléfono aparece **"¿Permitir depuración USB?"** → marca **Permitir siempre** → **Aceptar**.
5. Si Windows no reconoce el teléfono, instala el driver USB del fabricante (Samsung, Motorola, etc.).

---

## Paso 7: Verificar todo

En PowerShell:
```
flutter doctor
```

Debe salir ✓ en:
- **Flutter**
- **Windows Version**
- **Android toolchain**
- **Chrome**
- **Android Studio**
- **VS Code**
- **Connected device** (tu teléfono)

No importa si **Visual Studio** (el morado, para apps de escritorio Windows) sale con ✗. No lo necesitamos.

Para ver si Flutter detecta el teléfono:
```
flutter devices
```

---

## Paso 8: Bajar el proyecto

```
cd C:\dev
git clone https://github.com/L18100188/stx-control-patio.git
cd stx-control-patio
code .
```

Esto abre el proyecto en VS Code.

---

## Problemas comunes

| Problema | Solución |
|---|---|
| `flutter` no se reconoce | Revisa el PATH (paso 3.4) y **reabre** PowerShell |
| `cmdline-tools component is missing` | Paso 4.3 |
| `Android license status unknown` | `flutter doctor --android-licenses` |
| El teléfono no aparece | Otro cable USB, aceptar el aviso en el teléfono, revisar el driver |
| Dice `unauthorized` | Desconecta, revoca autorizaciones en Opciones de desarrollador y vuelve a conectar |
