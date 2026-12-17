# Respaldos de la base de datos

El plan gratuito de Supabase no guarda respaldos que se puedan descargar. Por eso GitHub hace uno cada domingo a las 3:17 a. m. El archivo `.github/workflows/respaldo.yml` lo programa.

- Se respalda todo el esquema `public` (tablas, datos, funciones) y las cuentas de usuario.
- Las fotos no se respaldan: se borran después de mandar el correo.
- El archivo queda **cifrado**. El repositorio es público y sin la clave nadie puede abrirlo.
- Cada respaldo dura 90 días en GitHub.

## Configurarlo (una sola vez)

1. En Supabase: **Connect** (arriba), luego **Session pooler**. Copia la cadena que empieza con `postgresql://postgres.` y cambia `[YOUR-PASSWORD]` por la contraseña de la base de datos.
   Usa *Session pooler*, no *Direct connection*: GitHub no puede llegar a la conexión directa.
2. Inventa una contraseña larga para cifrar (por ejemplo, 5 palabras al azar). **Guárdala fuera de GitHub**: sin ella el respaldo no sirve.
3. En GitHub: **Settings → Secrets and variables → Actions → New repository secret**. Crea estos dos secretos:
   - `SUPABASE_DB_URL` con la cadena del paso 1.
   - `RESPALDO_CLAVE` con la contraseña del paso 2.
4. En la pestaña **Actions**, abre **Respaldo semanal** y toca **Run workflow** para probarlo. Debe terminar en verde.

**Importante:** GitHub solo ejecuta las tareas programadas que están en la rama principal (`main`). Mientras el trabajo siga en la rama `modelo-de-datos`, el respaldo solo corre a mano: en *Run workflow* elige la rama `modelo-de-datos`. Cuando el código pase a `main`, se hace solo cada domingo.

## Descargar un respaldo

En **Actions → Respaldo semanal**, abre una ejecución en verde. Abajo, en *Artifacts*, descarga el archivo `respaldo_stx_AAAA-MM-DD.tar.gz.enc`. GitHub lo entrega dentro de un .zip.

## Restaurar

Se necesita una computadora con PostgreSQL 17 (`pg_restore`) y `openssl`:

```bash
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in respaldo_stx_AAAA-MM-DD.tar.gz.enc -out respaldo.tar.gz
```

```bash
mkdir respaldo && tar -xzf respaldo.tar.gz -C respaldo
```

En un proyecto de Supabase **nuevo y vacío** (para no borrar nada por error):

```bash
pg_restore --no-owner --no-privileges -d "CADENA_DEL_PROYECTO_NUEVO" respaldo/usuarios.dump
```

```bash
pg_restore --no-owner --no-privileges -d "CADENA_DEL_PROYECTO_NUEVO" respaldo/public.dump
```

Después hay que volver a publicar las funciones (`enviar-correo`, `admin-usuarios`) y sus secretos, y cambiar `config.json` de la app a la dirección del proyecto nuevo.
