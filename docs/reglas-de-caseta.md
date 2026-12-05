# Reglas de caseta y controles

## Regla de oro
**Ninguna unidad sale ni entra sin el PASE VERDE en la app.**

Al registrar una entrada o salida, la app muestra en pantalla completa:
- 🟢 **PUEDE SALIR / PUEDE ENTRAR**: se libera.
- 🔴 **NO LIBERAR**: está esperando autorización (anomalía, unidad retenida o en taller) o en revisión. **No se abre la pluma.** La pantalla **cambia sola a verde** cuando la autorizan.
- 🔴 **RECHAZADA**: no sale o no entra.

### Caseta en espera (bloqueo)
Mientras una entrada o salida **espera autorización** (anomalía, unidad retenida o en taller):
- El **pase rojo no se puede cerrar** y muestra cuánto tiempo lleva esperando.
- **No se registran otras entradas ni salidas de unidades** en ningún teléfono. Lo valida el servidor.
- **Personal, visitantes y vehículos particulares sí** se siguen registrando.
- En cuanto el despachador autoriza o rechaza, el pase cambia solo y la caseta se libera.

Si el despachador no está disponible, el **admin** puede apagar el bloqueo en **Correos y avisos**. Queda registrado quién lo cambió.

En el menú principal, **"Unidades esperando autorización"** muestra en vivo las que esperan y las decididas en las últimas 3 horas. Al tocar una se abre su pase.

## Quién hace qué
| Acción | Guardia | Despachador | Admin |
|---|---|---|---|
| Registrar entradas, salidas y accesos | ✅ | ❌ | ✅ |
| Autorizar o rechazar pendientes | ❌ | ✅ con permiso | ✅ |
| Conteo físico del patio | ✅ | Solo consulta | ✅ |

Quien registra **no puede** autorizar su propio pendiente. Cada quien entra con **su propio usuario**: nunca compartir contraseñas.

## Controles automáticos
- **Recordatorio de pendientes:** si un pendiente no se decide en 30 minutos, llega un correo a los destinatarios, y se repite cada hora. Se configura en **Correos y avisos**.
- **Conteo físico (una vez por turno):** el guardia recorre el patio y marca cada unidad: **Está** o **No está**. Las que ve y no están en la lista se agregan como **"No está en la lista"**. Al terminar llega un correo con las diferencias:
  - **En el sistema, pero NO se encontraron:** posible salida sin registrar.
  - **Encontradas SIN registro:** posible entrada sin registrar.
- **Correos** de cada entrada, salida, autorización y rechazo.
- **Nada se borra:** todo queda con usuario, fecha y hora.

## Revisión recomendada para gerencia (semanal)
1. **Reportes → Anomalías:** quién autorizó o rechazó cada una y su motivo.
2. Correos de **conteo con diferencias:** aclarar cada caso, con cámaras si hace falta.
3. **Reportes → Movimientos:** buscar conflictos y salidas que estuvieron pendientes.
