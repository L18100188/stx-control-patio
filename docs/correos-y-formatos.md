# Correos automáticos y formatos PDF

Cada **entrada o salida** (de caja o de trompo) genera un correo con:
- Asunto, por ejemplo: `[STX Patio] ENTRADA caja STXU-120455 · Cargada · Sin anomalías`
- Datos: caja, tracto, condición, cliente, empresa, operador, sellos, anomalías de inspección y de sellos (o **"Sin anomalías"**), estado, folio de intercambio y quién registró.
- Adjuntos:
  - **Check List CTPAT** (17 puntos) del movimiento.
  - **Intercambio** con su folio. En la entrada solo trae el lado izquierdo; en la salida trae los dos lados.

  - **Fotos de evidencia** que tomó el guardia (obligatorias si hay anomalía o daño).

Los trompos llevan solo el Check List CTPAT (puntos 1 a 7); no generan intercambio.

Cuando una anomalía se **autoriza o rechaza**, llega otro correo con la decisión, quién la tomó y el motivo (sin PDF).

El correo lo envía el **servidor** (función `enviar-correo` de Supabase), no el teléfono.

Otros correos: **incidencias** (con sus fotos), **entrega de turno** (resumen, novedades y las dos firmas), recordatorio de pendientes, **conteo de patio** (con la tabla del rondín y el PDF del formato **STX-FO-014 Rondín instalaciones**) y aviso de conteo faltante. El inventario programado incluye la **fila/cajón** de cada unidad.

**Espacio:** los PDF no se guardan; solo viajan en el correo. Las **fotos** se borran de Supabase cuando su correo ya salió y la unidad ya no espera decisión (en incidencias, cuando ya se atendió). Las firmas de la entrega de turno se borran al enviarse su correo. Las imágenes de las firmas se borran de Supabase en cuanto ya no hacen falta: al enviarse el correo, o, en las entradas de caja, al enviarse el correo de salida. Se conservan solo los datos (quién firmó, cuándo y la inspección). **El correo es la copia oficial de los PDF: no lo borres.**

---

## Configuración (una sola vez)

### 1. Contraseña de aplicación de Gmail
En la cuenta de Gmail que envía:
1. Entra a **https://myaccount.google.com/security** y activa la **Verificación en 2 pasos**. Conviene usar el teléfono del administrador, no el de un guardia.
2. Entra a **https://myaccount.google.com/apppasswords**, crea una contraseña llamada `STX Patio` y copia las **16 letras**.

> Si alguien cambia la contraseña normal de la cuenta, Google anula esta contraseña de aplicación y hay que crear otra.

### 2. Guardar los secretos en Supabase
**Edge Functions → Secrets → Add new secret**:

| Name | Value |
|---|---|
| `GMAIL_USER` | la cuenta de Gmail que envía |
| `GMAIL_APP_PASSWORD` | las 16 letras del paso 1 |

### 3. Crear la función
1. **Edge Functions → Deploy a new function → Via Editor**.
2. Nombre: **`enviar-correo`**.
3. Borra el código de ejemplo y pega todo el contenido de `supabase/functions/enviar-correo/index.ts`.
4. **Deploy**.

### 4. Activar el aviso automático (webhook)
**Database → Webhooks → Create a new hook** (si lo pide, primero **Enable webhooks**):
- **Name:** `correo_movimiento`
- **Table:** `correos_pendientes`
- **Events:** solo ✅ **Insert**
- **Type:** **Supabase Edge Functions**
- **Edge Function:** `enviar-correo` (método POST)
- **Create webhook**

### 5. Destinatarios
En **SQL Editor**:
```sql
insert into correo_destinatarios (email) values ('correo@empresa.com');
```
Puedes agregar varios. Para dejar de enviar a alguno:
```sql
update correo_destinatarios set activo = false where email = 'correo@empresa.com';
```

---

## Inventario del patio programado

El **admin** entra a **Inventario por correo** en el menú y ahí:
- Activa o apaga el envío automático y elige **a qué horas** (horario de Nuevo Laredo).
- Usa **Enviar ahora** para un envío inmediato.
- Agrega o quita **destinatarios** (los mismos que reciben los demás correos).
- Ve los **últimos envíos** y si hubo error.

El correo trae un resumen, la tabla de cajas y tractos (resaltando retenidas y las de muchos días) y un **Excel** con el patio y las personas dentro.

### Activar el reloj (una sola vez)
1. Supabase → **Integrations → Cron** → **Enable** (activa `pg_cron`).
2. **SQL Editor**, con la URL de tu proyecto:
   ```sql
   select cron.schedule(
     'stx-correos',
     '*/5 * * * *',
     $$ select _tick_correos('https://TU-PROYECTO.supabase.co/functions/v1/enviar-correo') $$
   );
   ```
Cada 5 minutos revisa si toca enviar el inventario. Además **reintenta** cualquier correo de movimientos que haya quedado pendiente.

Para ver que corre: `select * from cron.job_run_details order by start_time desc limit 5;`

## Revisar que funciona

Correos pendientes o con error (en **SQL Editor**):
```sql
select c.creado_en, c.enviado_en, c.intentos, c.ultimo_error, u.numero as caja
from correos_pendientes c
join movimientos m on m.id = c.movimiento_id
left join unidades u on u.id = m.caja_id
order by c.creado_en desc
limit 20;
```

- `enviado_en` con fecha → se envió.
- `ultimo_error` con texto → no se envió. Cada vez que llega un movimiento nuevo, se reintenta hasta 5 veces.

Para forzar el envío de lo pendiente sin esperar al siguiente movimiento: **Edge Functions → enviar-correo → Test** (botón *Send request*). También se puede abrir la URL de la función agregando `?esperar=1` para ver el resultado.
