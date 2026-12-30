# Operaciones

Plan completo: documento "Plan de Operaciones STX" (fases 1 a 6).

## Fase 1 · Tablero de cruces

Migración `20270123000059_operaciones_base.sql`.

### Puestos (módulos del usuario)

| Módulo | Puesto | Puede |
| --- | --- | --- |
| `ops_americano` | Despachador americano | Operar cruces, colocaciones y trompos (STX, Millennial, Jigsaw) |
| `ops_nacional` | Despachador nacional | Operar movimientos nacionales |
| `ops_supervisor` | Supervisor | Ambas áreas; forzar una asignación bloqueada con motivo |
| `ops_manager` | Manager de operaciones | Igual que supervisor |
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
