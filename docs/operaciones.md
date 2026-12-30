# Operaciones

Plan completo: documento "Plan de Operaciones STX" (fases 1 a 6).

## Fase 1 · Tablero de cruces

Versión 3.0.0. Migraciones `20270123000059_operaciones_base.sql` y `20270124000060_operaciones_reportes.sql`.

### Puestos (módulos del usuario)

| Módulo | Puesto | Puede |
| --- | --- | --- |
| `ops_americano` | Despachador americano | Operar cruces, colocaciones y trompos (STX, Millennial, Jigsaw) |
| `ops_nacional` | Despachador nacional | Operar movimientos nacionales |
| `ops_supervisor` | Supervisor | Ambas áreas; forzar una asignación bloqueada con motivo |
| `ops_manager` | Manager de operaciones | Igual que supervisor |
| `ops_servicio` | Servicio a cliente (3.1.0) | Solo STX: da de alta solicitudes (transfer, colocación, trompo) sin asignar; las corrige o cancela mientras están por asignar. No asigna ni mueve estatus |
| `ops_consulta` | Facturación | Solo consulta |

Admin y director(a) tienen todo. Los módulos se dan en **Usuarios** (requiere volver a
desplegar la función `admin-usuarios`).

### Movimiento

Tipos: `cruce_transfer`, `cruce_b1`, `colocacion`, `trompo` (y `viaje_nacional` para la Fase 2).

- **Estatus de documentos** (solo cruces): LAYOUT PENDING → LAYOUT EMAIL → PAPER PENDING →
  PAPER EMAIL → PRINTED DOCUMENTS → DOCS IN PROCESS → PAPER READY → READY → CROSSING → CLOSED.
- **Estatus de operación**: pendiente → asignado → en camino → en aduana → cruzando → entregado
  (o cancelado con motivo).
- Cada cambio queda en `ops_historial` con su hora y quién lo hizo.
- **AVC**: normal vence a los 3 días; remesa/consolidado el domingo de esa semana. Marcas de
  rectificación e inspeccionada.

### Disponibilidad (`ops_disponibilidad`)

Bloquea (no deja asignar): OT abierta o retención de taller, caja retenida en caseta o con sello
roto, documentos vencidos de la unidad o de cualquier operador del team, operador dado de baja o
con jornada no disponible (guardia, descanso, pidió el día, falta, incapacidad, vacaciones).

Avisa (deja asignar): caja que no está en patio cuando sale de STX, unidad fuera del patio,
unidad u operador en otro movimiento, documento por vencer en 7 días, B1 con un solo operador.

Solo supervisor, manager o admin pueden forzar un bloqueo, escribiendo el motivo.

### Conexión con caseta

- La **salida** en caseta del tracto asignado pone el movimiento *en camino* con la hora.
- La **entrada** en caseta de un tracto en movimiento con destino STX lo pone *entregado*.

### Funciones

`ops_tablero(desde, hasta, area)`, `ops_movimiento(id)`, `ops_recursos(fecha, area)`,
`ops_disponibilidad(p)`, `ops_guardar_movimiento(p)`, `ops_cambiar_estado(id, 'docs'|'op', estado, nota)`,
`ops_marcar(id, p)`, `ops_cancelar(id, motivo)`, `ops_guardar_lugar(p)`,
`ops_guardar_jornada(operador, fecha, estado, nota)`.

Pruebas: OPS-1 a OPS-31.

### Reportes (`ops_reporte(desde, hasta, area)`, máximo 3 meses)

- **Movimientos**: lista completa con horas; Excel para facturación (sin dinero).
- **Bitácora por tracto**: cargados, vacíos, trompos, colocaciones, días, salidas/entradas en caseta,
  litros de diésel de taller y el detalle de cada movimiento.
- **Operadores**: movimientos y asistencia por día (T trabajó, G guardia, D descanso, P pidió el día,
  F falta, I incapacidad, V vacaciones). Con movimientos ese día cuenta como trabajado.
- **Tiempos**: horas promedio esperando CCP, documentos de cruce, hasta docs listos y esperando al
  operador, por cliente y por línea.

Pruebas OPS-32 a OPS-37.

## App (sección Operaciones)

| Pantalla | Qué hace |
| --- | --- |
| Tablero de cruces | Hoy/ayer/mañana/semana, resumen, búsqueda, filtros (activos, por asignar, docs pendientes, terminados), avanzar estatus de documentos con un toque, tiempo real |
| Nuevo movimiento | Tipo, expo/impo, cargada/vacía, línea, cliente, caja, guía, origen/destino, cita, tracto y operador(es) con disponibilidad en vivo, AVC, autorización |
| Detalle | Pasos de documentos con hora, botones de estatus de operación, AVC, inspeccionada, horas, historial, copiar, cancelar |
| Pegar lista | Pega la tabla del correo o de Excel; reconoce columnas, busca tracto y operadores (team) y crea todo. Lo bloqueado se crea sin asignar |
| Mensajes | Docs listos, asignación y estatus al cliente, listos para copiar al grupo de WhatsApp o mandar por correo |
| Jornada de operadores | Estado del día de cada operador |
| Lugares | Catálogo de bodegas, patios y aduanas |
| Reportes de operaciones | Movimientos, bitácora, operadores con asistencia, tiempos y Excel |

Facturación (`ops_consulta`) ve el tablero y los reportes sin botones para operar.

## Para publicar 3.0.0

1. Correr las migraciones 59 y 60 en Supabase (SQL Editor).
2. Volver a desplegar la función `admin-usuarios` (acepta los puestos de operaciones).
3. En **Usuarios**, dar el puesto a cada persona de operaciones.
4. Dar de alta los lugares que más se usan (el patio STX ya viene).

## 3.1.0 · Servicio a cliente

Migración `20270125000061_servicio_cliente.sql`. Una sola persona, solo clientes de STX.
Da de alta la solicitud y despacho la ve en el tablero como "Por asignar"; despacho asigna y
lleva todos los estatus. Ve el tablero (filtrado a STX), los mensajes de estatus y los reportes.
En la Fase 2 será quien capture las órdenes de servicio. Pruebas OPS-38 a OPS-46.

Para publicar: correr la migración 61 y volver a desplegar `admin-usuarios`.
