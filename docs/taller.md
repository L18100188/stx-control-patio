# Taller

Diseño completo (Fases 0 y 1): documento "Taller STX: diseño de la Fase 0 y 1".

## Fase 0: base común (versión 1.8.0)

| Qué | Dónde | Quién |
|---|---|---|
| Roles nuevos: taller (jefe y asistente), director(a) (mismos permisos que admin), mecánico | Usuarios | Admin |
| Unidades de STX: alta una por una, expediente y documentos con vencimiento | Menú → Unidades de STX | Taller y admin (los demás con el módulo solo consultan) |
| Operadores de STX: alta, edición, baja y reactivación | Menú → Operadores | Taller y admin |
| Proveedores | Menú → Proveedores | Taller y admin |
| Monto de autorización (8,000 MXN), días de aviso, rendimiento mínimo (2.8 km/L), línea de STX | Menú → Ajustes de taller | Admin |
| Respaldo semanal cifrado | GitHub Actions (ver `docs/respaldos.md`) | Automático |

Reglas:

- Una unidad que ya pasó por caseta se reutiliza al darla de alta con el mismo número; queda marcada como **propia**.
- Documentos: tarjeta de circulación, verificación de contaminantes, verificación físico-mecánica, póliza de seguro, permiso SCT y "otro". Uno por tipo: al renovarlo se edita el mismo.
- Un documento está **por vencer** cuando faltan 30 días o menos (configurable).
- La baja de unidades y operadores pide motivo y conserva el historial. Un operador dado de baja deja de aparecer en caseta.
- Unidades y operadores nuevos quedan en la **línea de STX** elegida en Ajustes, para que caseta los encuentre al registrar.
- En la web, el módulo de taller se descarga solo cuando alguien lo abre.

## Instalar la Fase 0 en Supabase

1. **SQL Editor:** ejecuta, en orden y cada uno por separado: `supabase/migrations/20261218000021_roles_taller.sql`, `20261218000022_taller_base.sql`, `20261219000023_director_admin.sql` y `20261219000024_avisos_caseta_director.sql`.
2. **Edge Functions → admin-usuarios:** pega el código nuevo de `supabase/functions/admin-usuarios/index.ts` y despliega.
3. Genera el APK y la web nuevos (versión 1.8.0).
4. En la app, como admin: *Ajustes de taller* → elige la **línea de STX**.
5. Crea los usuarios de taller (rol *Taller (jefe o asistente)*) y de la directora (rol *Director(a)*).

## Fase 1A: órdenes de trabajo y tareas de mecánicos (versión 1.9.0)

| Qué | Dónde | Quién |
|---|---|---|
| Crear OT (folio OT-000001 en adelante), diagnóstico, costos, taller externo | Taller → Órdenes de trabajo | Jefe de taller, Alexis, admin, directora |
| Autorizar hasta 8,000 MXN en taller interno | Detalle de la OT → Autorizar | Jefe de taller y Alexis |
| Autorizar arriba del monto o taller externo | Taller → Por autorizar | Directora (y admin) |
| Tareas: asignar a alguien del taller o dejarlas sin asignar, reasignar, empezar, pausar, terminada y aprobada | Detalle de la OT → Tareas | Jefe de taller y Alexis |
| Tablero en vivo: quién trabaja en qué con su contador; botones Empezar, Pausar y Terminada; ordenar la cola | Taller → Tablero de taller | Jefe de taller y Alexis |
| Personal de taller: mecánicos y ayudantes, sin usuario | Taller → Personal de taller | Jefe de taller y Alexis |

Reglas:

- Una sola OT abierta por unidad; lo nuevo se agrega como tarea.
- Estados de la OT: solicitud → diagnóstico → (por autorizar) → autorizada → en reparación → terminada → liberada. También rechazada o cancelada, con motivo.
- Si el costo sube por encima de lo autorizado y le toca a la directora, la OT vuelve a *Por autorizar*.
- Las tareas se pueden agregar y asignar antes de autorizar, pero **ninguna empieza hasta que la OT está autorizada** (por taller o por la directora).
- **La OT la termina taller**, no se termina sola: cuando todas las tareas están terminadas, taller recibe un aviso, revisa la unidad y pulsa *Terminar OT*. Si salió algo más, agrega otra tarea.
- Para terminarla se captura el **costo final** (lo que se gastó). Si pasa de lo autorizado y le toca a la directora, primero va a *Por autorizar*; ya autorizada, taller la termina.
- El costo final solo se captura con la OT autorizada.
- Una OT solo se termina con al menos una tarea terminada.
- La espera de refacción es **por tarea** (pausa con motivo *Esperando refacción*); las demás tareas de la OT siguen.
- El historial de la OT guarda los cambios de estado y los avances de cada tarea (agregada, asignada, empezó, pausa, terminada, regresada, cancelada) con quién los marcó.
- *Trabajo realizado* se arma solo con las tareas terminadas: qué se hizo, quién y cuánto tiempo.
- **Los mecánicos no usan la app** (versión 1.9.5). Son *personal de taller*: una lista sin usuario ni contraseña. El jefe de taller o Alexis marcan sus tareas desde el tablero: **Empezar**, **Pausar** (con motivo) y **Terminada** (ya revisada; se aprueba en el mismo paso). Cada tramo guarda quién lo marcó.
- **Usuario de mecánico (opcional)**: si un mecánico quiere, se le crea un usuario con rol *Mecánico* y taller lo liga a su registro en *Personal de taller → Editar → Usuario de la app*. Con él **solo consulta**: *Mis tareas* (lo que le asignaron y su cola) y *Órdenes abiertas* (unidad, falla, diagnóstico y tareas). No puede empezar, pausar, terminar ni tomar tareas.
- **Costos y tiempos son internos de taller.** El mecánico no ve montos, proveedor, contador ni tiempo estimado; el servidor no se los manda aunque consulte la base de datos directamente.
- Si algún día se pone una terminal o tableta en el taller, se puede usar la misma cuenta.
- Cada mecánico tiene solo una tarea en curso. No se da de baja a quien tiene tareas pendientes: primero se reasignan.
- El tiempo se guarda en el servidor por tramos (iniciar/reanudar → pausar/terminar): **trabajado** sin pausas y **total** desde que se asignó.
- La OT pasa a *Terminada* sola cuando todas sus tareas están aprobadas (o canceladas). Liberarla avisa al despachador.
- Avisos push: OT autorizada o rechazada (a taller), OT por autorizar (a la directora), unidad liberada (a despachador y taller).

Pendiente para las siguientes partes de la Fase 1: cotizaciones y facturas (1B), conexión con caseta (1C), app de operadores (1D), avisos y reportes (1E).

### Instalar la Fase 1A en Supabase

1. **SQL Editor:** ejecuta `supabase/migrations/20261220000025_ordenes_trabajo.sql`.
2. Ejecuta también, en orden: `supabase/migrations/20261221000026_personal_taller.sql` (mecánicos sin app) `20261222000027_mecanico_solo_consulta.sql` (el usuario de mecánico solo consulta) `20261223000028_mecanico_sin_costos.sql` (sin costos ni tiempos para el mecánico) `20261224000029_correcciones_ot.sql` (autorización antes de trabajar, historial de tareas) y `20261225000030_terminar_ot.sql` (taller termina la OT con el costo final). Los usuarios mecánico que ya existían pasan a la lista de personal, ya ligados, con sus tareas y tiempos.
3. Genera el APK y la web nuevos (versión 1.9.5).
4. En la app, como jefe de taller o Alexis: *Personal de taller* → agrega a los mecánicos y ayudantes.
