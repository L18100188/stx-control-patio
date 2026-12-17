# Taller

Diseño completo (Fases 0 y 1): documento "Taller STX: diseño de la Fase 0 y 1".

## Fase 0: base común (versión 1.8.0)

| Qué | Dónde | Quién |
|---|---|---|
| Roles nuevos: taller (jefe y asistente), director(a) (mismos permisos que admin), mecánico | Usuarios | Admin |
| Usuarios de mecánicos | Menú → Mecánicos | Taller |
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
| Tareas: asignar a un mecánico o dejarlas libres, reasignar, revisar (aprobar o regresar) | Detalle de la OT → Tareas | Jefe de taller y Alexis |
| Tablero en vivo: quién trabaja en qué, colas, libres y por revisar; ordenar la cola | Taller → Tablero de taller | Jefe de taller y Alexis |
| Mis tareas: en curso con contador, cola, tareas disponibles | Taller → Mis tareas | Mecánico |

Reglas:

- Una sola OT abierta por unidad; lo nuevo se agrega como tarea.
- Estados de la OT: solicitud → diagnóstico → (por autorizar) → autorizada → en reparación ⇄ espera de refacción → terminada → liberada. También rechazada o cancelada, con motivo.
- Si el costo sube por encima de lo autorizado y le toca a la directora, la OT vuelve a *Por autorizar*.
- Mientras la OT espera a la directora no se pueden iniciar tareas (la revisión sí puede empezar antes de autorizar).
- Un mecánico tiene solo una tarea en curso. No rechaza tareas: si hay un problema, habla con taller y ellos la reasignan.
- El tiempo se guarda en el servidor por tramos (iniciar/reanudar → pausar/terminar): **trabajado** sin pausas y **total** desde que se asignó.
- La OT pasa a *Terminada* sola cuando todas sus tareas están aprobadas (o canceladas). Liberarla avisa al despachador.
- Avisos push: tarea asignada (al mecánico), tarea libre (a todos los mecánicos), tarea por revisar y OT autorizada o rechazada (a taller), OT por autorizar (a la directora), unidad liberada (a despachador y taller).

Pendiente para las siguientes partes de la Fase 1: cotizaciones y facturas (1B), conexión con caseta (1C), app de operadores (1D), avisos y reportes (1E).

### Instalar la Fase 1A en Supabase

1. **SQL Editor:** ejecuta `supabase/migrations/20261220000025_ordenes_trabajo.sql`.
2. Genera el APK y la web nuevos (versión 1.9.0).
