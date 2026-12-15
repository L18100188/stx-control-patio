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
