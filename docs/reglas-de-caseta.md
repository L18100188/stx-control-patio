# Reglas de caseta y controles

## Regla de oro
**Ninguna unidad sale ni entra sin el PASE VERDE en la app.**

Al registrar una entrada o salida, la app muestra en pantalla completa:
- 🟢 **PUEDE SALIR / PUEDE ENTRAR**: se libera.
- 🔴 **NO LIBERAR**: está esperando autorización (anomalía, unidad retenida o en taller) o en revisión. **No se abre la pluma.** La pantalla **cambia sola a verde** cuando la autorizan.
- 🔴 **RECHAZADA**: no sale o no entra.

### Caseta en espera (bloqueo)
Mientras una entrada o salida **espera autorización** (anomalía, unidad retenida o en taller):
- Para el **guardia**, el **pase rojo no se puede cerrar** y muestra cuánto tiempo lleva esperando. El despachador y el admin sí pueden cerrarlo (botón **Listo**).
- Si el guardia tiene su cuenta abierta en otro teléfono o navegador, **ahí también se bloquea** (se avisa en vivo).
- **No se registran otras entradas ni salidas de unidades** en ningún teléfono. Lo valida el servidor.
- **Personal, visitantes y vehículos particulares sí** se siguen registrando.
- En cuanto el despachador autoriza o rechaza, el pase cambia solo y la caseta se libera.

Si el despachador no está disponible, el **admin** puede apagar el bloqueo en **Correos y avisos**. Queda registrado quién lo cambió.

En el menú principal, **"Unidades esperando autorización"** muestra en vivo las que esperan y las decididas en las últimas 3 horas. Al tocar una se abre su pase.

## Identidad de las cajas: número + línea
Una caja se identifica por su **número y su línea (dueña)**. La caja 1001 de STX y la 1001 de PURE son **dos cajas distintas**.
- Al registrar una entrada, la **línea es obligatoria**.
- Si esa misma caja (número + línea) **ya está dentro**: 🔴 **REGISTRO BLOQUEADO**. No se puede registrar.
- Si hay una caja con el mismo número pero **de otra línea**: aparece un **aviso** para confirmar, pero se deja continuar.

## Salidas: solo unidades que están en patio
- La caja y el tracto de una salida **se eligen de la lista** del patio; no se escriben a mano.
- Si la unidad **no está registrada en patio**: 🔴 **REGISTRO BLOQUEADO**. Primero se registra su entrada y después su salida.

### ¿Qué hacer si una unidad está saliendo físicamente y no aparece en el sistema?
1. **Guardia:** no la libera. Toca **"¿Está saliendo y no aparece en la lista? Reportar al despachador"**. Se crea una **incidencia** y llega un correo.
2. **Despachador / admin:** revisa la incidencia en **Pendientes → Incidencias**. Aclara el caso: cámaras, documentos y la línea.
3. Si la unidad **sí estaba en el patio** y faltó registrar su entrada: se registra la entrada (regularización) y después la salida normal. Al terminar se marca la incidencia como **atendida** con una nota.
4. Si **no** debe salir: no se libera y se anota el motivo en la incidencia.

El **conteo diario** ayuda a encontrar estos casos antes: muestra las unidades **no encontradas** y las **encontradas sin registro**.

## Sellos de caja cargada
Una **caja cargada que entra** solo pasa directo si **todos sus sellos están ÍNTEGROS**.
Si algún sello viene **dañado, violado o falta** (sin sello), es **anomalía**:
- La app lo marca en rojo en el formulario y pide **foto del sello**.
- La entrada queda **en espera de autorización** (pase rojo) aunque la inspección esté bien.
- En **Pendientes** el despachador ve "Sello no íntegro" con el detalle; el correo lo lista en las anomalías.

Una caja vacía sin sello no es anomalía.

## Fotos de evidencia
- Si la inspección tiene una **anomalía**, un sello no está **íntegro**, o el intercambio marca **daños o llantas**, la app pide **al menos una foto** (hasta 6).
- Las fotos van en el correo y el despachador las ve en **Pendientes** antes de decidir.
- Al reportar un **daño** como incidencia también se pide foto.
- Después del correo y de la decisión, las fotos se borran del sistema: **el correo es la copia oficial**.

## Ubicación en patio (fila / cajón)
- Al registrar la entrada se puede anotar la ubicación, por ejemplo **A-12**. Es opcional.
- En **Patio**, al tocar una unidad: **Poner / Cambiar ubicación**. Queda en el historial quién la cambió.
- En Patio se puede **buscar** por ubicación y **ordenar por ubicación**, útil para el conteo.
- Al salir o ir a taller, la ubicación se borra.

## Entrega de turno
Al cambiar de guardia, en **Entrega de turno**:
1. La app muestra el resumen: entradas y salidas del turno, lo que hay en patio, unidades esperando autorización, incidencias sin atender y si ya se hizo el conteo.
2. Quien entrega escribe las **novedades** (radio, pluma, documentos pendientes…).
3. Se elige al guardia que **recibe** y **firman los dos**.
4. Llega un correo con todo. El despachador y el admin ven el historial.

Cada guardia entra después con **su propio usuario**.

## Notificaciones en el teléfono
Si la app tiene configuradas las notificaciones (ver `docs/notificaciones.md`):
- **Despachador y admin:** reciben aviso cuando una unidad espera autorización y cuando la caseta reporta una incidencia. Al tocarlo se abre Pendientes.
- **Guardia:** recibe aviso cuando su entrada o salida se autoriza o rechaza.
- Con la app **abierta**, el aviso aparece abajo en la pantalla; con la app cerrada o en segundo plano, en la barra del teléfono.
- La **campana** 🔔 del menú revisa paso a paso si el teléfono puede recibir avisos y manda una prueba.

## Conteo de patio y rondín de instalaciones
El conteo diario tiene dos partes, y **no se puede terminar sin las dos**:
1. **Unidades**: marcar cada caja y tracto como "Está" o "No está".
2. **Instalaciones** (formato STX-FO-014): en cada una de las 14 áreas se revisa **buen estado, iluminación, cámara y limpieza**. "Todo bien" marca las cuatro de un toque. Si algo está **mal**, hay que escribir **qué está mal**.

Al terminar llega un correo con el resultado del conteo, la tabla del rondín y el **PDF del formato STX-FO-014** ya lleno.
Las áreas se cambian en Supabase, en la tabla `rondin_areas` (nombre, orden, activa).

## Incidencias
El guardia puede reportar en cualquier momento (menú **Reportar incidencia** o desde el conteo): unidad sin registro, falla mecánica, daño u otro. Llega un correo y queda en **Pendientes → Incidencias** hasta que el despachador o admin la marque como atendida.

## Quién hace qué
| Acción | Guardia | Despachador | Admin |
|---|---|---|---|
| Registrar entradas, salidas y accesos | ✅ | ❌ | ✅ |
| Autorizar o rechazar pendientes | ❌ | ✅ con permiso | ✅ |
| Conteo físico del patio | ✅ | Solo consulta | ✅ |

Quien registra **no puede** autorizar su propio pendiente. Cada quien entra con **su propio usuario**: nunca compartir contraseñas.

## Controles automáticos
- **Recordatorio de pendientes:** si un pendiente no se decide en 30 minutos, llega un correo a los destinatarios, y se repite cada hora. Se configura en **Correos y avisos**.
- **Conteo diario (obligatorio, sin bloquear):** mientras no se haga el conteo del día, el menú muestra un aviso naranja. Después de la **hora límite** (12:00 por defecto) el aviso se pone rojo y llega **un correo** a los destinatarios. No bloquea entradas ni salidas. Se activa y se cambia la hora en **Correos y avisos**.
- **Conteo físico:** el guardia recorre el patio y marca cada unidad: **Está** o **No está**. Las que ve y no están en la lista se agregan como **"No está en la lista"**. Si encuentra una falla mecánica o un daño, la reporta desde el mismo conteo. Al terminar llega un correo con las diferencias, y el despachador o admin ve el detalle al tocar el conteo en el historial:
  - **En el sistema, pero NO se encontraron:** posible salida sin registrar.
  - **Encontradas SIN registro:** posible entrada sin registrar.
- **Correos** de cada entrada, salida, autorización y rechazo.
- **Nada se borra:** todo queda con usuario, fecha y hora.

## Revisión recomendada para gerencia (semanal)
1. **Reportes → Anomalías:** quién autorizó o rechazó cada una y su motivo.
2. Correos de **conteo con diferencias:** aclarar cada caso, con cámaras si hace falta.
3. **Reportes → Movimientos:** buscar conflictos y salidas que estuvieron pendientes.
