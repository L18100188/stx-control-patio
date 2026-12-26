# Modelo de datos — STX Control de Patio

Base de datos en **Supabase (PostgreSQL)**. Todo el SQL está en `supabase/migrations/` y se aplica en orden.

| Archivo | Contenido |
|---|---|
| `20261201000001_esquema.sql` | Tipos, tablas, restricciones e índices |
| `20261201000002_funciones.sql` | Funciones de operación (RPC) y vistas del panel |
| `20261201000003_seguridad_rls.sql` | Permisos por rol (RLS) y bucket de fotos |
| `20261201000004_datos_base.sql` | Checklists CTPAT (7 y 10 puntos) y cliente INTERNO STX |
| `20261202000005_caja_cargada_o_vacia.sql` | La caja solo puede ser cargada o vacía |
| `20261202000006_ctpat_intercambio_firmas_correo.sql` | Formato CTPAT 17 puntos, intercambio con folio, firmas y cola de correos |
| `20261203000007_rechazar_movimiento.sql` | Rechazar entradas o salidas con anomalía |
| `20261203000008_reportes.sql` | Vistas de reportes: movimientos, accesos, asistencia y anomalías |
| `20261203000009_roles_guardia_despachador.sql` | Tres tipos de usuario: admin, guardia y despachador |
| `20261203000010_correo_trompos.sql` | Correo también para los trompos |
| `20261203000011_borrar_firmas.sql` | Borra las imágenes de firmas cuando ya no se necesitan |
| `20261203000012_mejoras.sql` | Taller para despachador, correo de decisiones, alerta de días, historial, gráficas y tiempo real |
| `20261204000013_inventario_por_correo.sql` | Inventario del patio por correo a horas programadas |
| `20261204000014_fallas_de_entrada.sql` | Fallas de entrada visibles mientras la unidad está en patio |
| `20261204000015_salida_retenidas.sql` | La salida de una unidad retenida o en taller requiere autorización |
| `20261204000016_controles.sql` | Pase de salida, recordatorio de pendientes y conteo físico del patio |
| `20261205000017_bloqueo_caseta.sql` | Caseta bloqueada mientras una unidad espera autorización |
| `20261215000018_correcciones_caseta.sql` | Caja por número + línea, bloqueos de entrada/salida, incidencias y conteo diario |
| `20261216000019_fotos_push_estadias_ubicacion_turno.sql` | Fotos de evidencia, notificaciones en el teléfono, estadías por línea, ubicación en patio (fila/cajón) y entrega de turno |
| `20261217000020_sello_rondin_diagnostico_push.sql` | Sello no íntegro en caja cargada = anomalía, rondín de instalaciones (STX-FO-014) dentro del conteo y diagnóstico de notificaciones |
| `20261218000021_roles_taller.sql` | Taller Fase 0: roles nuevos (taller, dirección, gerencia, mecánico) |
| `20261220000025_ordenes_trabajo.sql` | Taller Fase 1A: órdenes de trabajo (folio, estados, autorización por monto) y tareas de mecánicos con tiempos |
| `20261221000026_personal_taller.sql` | Mecánicos sin app: catálogo de personal de taller; taller marca las tareas a su nombre y cada tramo guarda quién lo registró |
| `20261222000027_mecanico_solo_consulta.sql` | El usuario de mecánico (opcional) solo consulta; taller liga el usuario a su registro de personal |
| `20261223000028_mecanico_sin_costos.sql` | El mecánico no lee costos ni tiempos: solo recibe sus tareas y las OT abiertas por dos funciones |
| `20261224000029_correcciones_ot.sql` | Ninguna tarea empieza sin OT autorizada; terminar la OT pide una tarea aprobada; historial con los avances de cada tarea |
| `20261225000030_terminar_ot.sql` | La OT ya no se termina sola: taller la termina capturando el costo final; el costo final solo con la OT autorizada |
| `20261226000031_diesel.sql` | Fase 2: cargas de diésel (totalizador contra pantalla, rendimiento, alertas, folio D-), pipas, módulo de diésel, reporte por unidad |
| `20261227000032_diesel_tanque.sql` | El administrador o la directora corrigen el totalizador de la bomba; mediciones y nivel aproximado del tanque, aviso de tanque bajo |
| `20261228000033_diesel_captura_minima.sql` | Relleno con solo km y galones (totalizador opcional, km inicial del primer relleno), correo de diésel y destinatarios por tipo (caseta / diésel) |
| `20261229000034_retencion_diesel.sql` | Rendimiento bajo retiene la unidad: caseta no registra su salida hasta que taller, la directora o el admin la liberen |
| `20261230000035_documentos_ot.sql` | Cotizaciones, facturas (lectura del XML del CFDI) y fotos de las OT; almacenamiento `taller` y reporte de gastos |
| `20261231000036_correcciones_1b.sql` | Diésel retenido sin revisar ni anular hasta liberar; OT de otras líneas con cobro; editar cotizaciones y facturas |
| `20270101000037_factura_tardia.sql` | Facturas agregadas o quitadas con la OT terminada ajustan el costo final |
| `20270102000038_caseta_taller_reportes.sql` | Solicitud de OT desde caseta, bloqueo de salida con OT abierta, aviso de 30 días, reportes y expediente de taller |
| `20270103000039_taller_patio_operadores.sql` | Se quita el totalizador de diésel (columnas, ajustes y auditoría); operador asignado a cada tracto; despacho pide OT y taller la acepta o rechaza; la OT abierta pone la unidad en taller; entrada al patio registrada por taller; caseta reconoce las unidades que dio de alta taller; OT de caja sin km |
| `20270104000040_reportes_avanzados.sql` | Análisis de taller y diésel (rendimiento, fallas, sistemas, disponibilidad, costos por mes) y espacio usado del plan gratis |
| `20270105000041_permiso_operador_de.sql` | Corrección: permiso para las funciones que usan las vistas de OT y de unidades (`_operador_de`, `_ot_abierta`) |
| `20270106000042_sin_anular_cargas.sql` | Las cargas de diésel ya no se anulan; la app pide confirmar el resumen antes de guardar |
| `20270107000043_lineas_documentos_entrada.sql` | Líneas del grupo (STX, MILLENNIAL, JIGSAW); solicitud de OT para cualquier unidad (otras líneas = servicio); documentos de operadores por tipo y de unidades por servicio; entrada de taller con fecha; reporte avanzado sin datos dudosos |
| `20270108000044_caseta_listas_preguntar_taller.sql` | OT visible en patio (también rechazada); la solicitud no se cancela; listas de caseta (líneas elegidas, operadores y unidades de taller, OTRA a mano); el guardia decide si la anomalía va a taller |
| `20270109000045_lineas_taller_autoriza_linea.sql` | Taller administra las líneas de caseta (propias, excepciones, permisionarios); solo taller registra unidades (se quitan las marcadas solas); primero se autoriza y al autorizar se decide si va a taller; la línea transportista del viaje decide quién autoriza la reparación (`ordenes_trabajo.autoriza_empresa_id`) |
| `20261219000024_avisos_caseta_director.sql` | La directora elige si recibe los avisos de caseta en su teléfono (apagados de inicio) |
| `20261219000023_director_admin.sql` | Director(a) con los mismos permisos que el admin (`mi_rol()` la cuenta como admin) |
| `20261218000022_taller_base.sql` | Taller Fase 0: permisos por módulo, unidades propias con documentos, operadores de STX, proveedores y ajustes de taller |

## Decisiones de arquitectura

1. **En línea primero, con cola local.** El servidor es la única fuente de verdad. Si no hay señal, la app guarda el registro en una cola local y lo envía al regresar la conexión. Cualquier usuario puede seguir operando desde cualquier teléfono.
2. **Los movimientos son eventos.** Cada entrada, salida o cambio es un registro nuevo. Lo único que cambia de un movimiento es su `estado` (pendiente → confirmado, conflicto → descartado), y cada cambio queda en `auditoria`.
3. **El estado del patio lo calcula el servidor** (`estado_actual`) a partir de los movimientos confirmados. La app no lo puede modificar directamente.
4. **La app no escribe directo en las tablas de operación.** Usa funciones RPC que validan rol y reglas en una sola transacción.
5. **IDs generados en el teléfono (UUID).** Si un registro se envía dos veces, el servidor lo reconoce y no lo duplica.
6. **Conflictos sin pérdida.** Algunos registros no cuadran con el estado actual: una caja que entra cuando ya está dentro, una salida de algo que no está o un registro que llega con hora anterior al último movimiento. Esos se guardan como `conflicto` y el despachador los aplica o descarta.
7. **Anomalías.** Si cualquier punto de una inspección tiene anomalía, el movimiento queda `pendiente_autorizacion` y la unidad no se da por movida. Solo puede autorizar el administrador o un despachador con `puede_autorizar = true`. La autorización se guarda aparte, y la inspección original no cambia.
8. **Personas y vehículos particulares** usan la tabla `accesos` con una verificación simple (`verificado = true` + observaciones). El vehículo particular registra empresa, conductor y acompañantes.

## Diagrama de relaciones

```mermaid
erDiagram
  perfiles ||--o{ movimientos : registra
  unidades ||--o| estado_actual : "estado de"
  unidades ||--o{ movimientos : "caja / tractocamión"
  empresas ||--o{ unidades : ""
  empresas ||--o{ operadores : ""
  clientes ||--o{ movimientos : ""
  operadores ||--o{ movimientos : ""
  movimientos ||--o{ sellos : ""
  movimientos ||--o{ inspecciones : "1 por elemento"
  movimientos ||--o| autorizaciones : "si hubo anomalía"
  plantillas_inspeccion ||--o{ plantilla_puntos : ""
  inspecciones ||--o{ inspeccion_puntos : ""
  plantilla_puntos ||--o{ inspeccion_puntos : ""
  inspeccion_puntos ||--o{ evidencias : fotos
  empleados ||--o{ accesos : ""
  accesos ||--o| accesos : "salida -> entrada"
  dispositivos ||--o{ movimientos : ""
```

## Funciones que usa la app (RPC)

| Función | Quién | Para qué |
|---|---|---|
| `registrar_movimiento(payload)` | caseta, despachador, admin | Entrada/salida de caja o trompo con sellos e inspecciones |
| `registrar_cambio(payload)` | caseta, despachador, admin | Patio ↔ taller; aclarar condición o cliente. Cambiar situación: solo despachador/admin |
| `registrar_acceso(payload)` | caseta, despachador, admin | Empleados, visitantes/mecánicos y vehículos particulares |
| `autorizar_movimiento(id, motivo)` | admin, despachador autorizado | Liberar un movimiento con anomalía |
| `resolver_conflicto(id, accion, motivo)` | despachador, admin | `aplicar` o `descartar` un conflicto |
| `registrar_dispositivo(id, nombre)` | caseta, despachador, admin | Alta del teléfono la primera vez |
| `reportar_error_sync(...)` | cualquier usuario activo | La app reporta envíos fallidos |

Los ejemplos de payload están comentados en `20261201000002_funciones.sql`.

## Panel, flota y baja (2.12.0)

- `unidades.baja_tipo`: venta, siniestro, robo, chatarra, devolucion u otro (con `baja_en` y `baja_motivo`).
- `panel_taller()`, `flota_taller()` y `reporte_diesel(desde, hasta)` devuelven JSON; los ven admin, taller
  y dirección con el módulo de taller.

## Preventivo (2.13.0)

- `servicios_preventivos`: plan (nombre, tipo de unidad, cada km, cada días, sistema, tareas, activo).
- `preventivo_unidad`: último servicio por unidad (km, fecha, OT), si aplica y si ya se avisó el vencido.
- `ot_servicios`: servicios de cada OT preventiva, cuándo tocaba (km/fecha) y cuándo se hizo; `a_tiempo`.
- Trigger `preventivo_al_terminar` en `ordenes_trabajo`: al pasar a terminada o liberada reinicia el contador.

## Inventario de refacciones (2.14.0)

- `refacciones`: catálogo con existencia, costo promedio, último costo, mínimo, máximo, ubicación y proveedor.
  La clave (`codigo`) es única sin importar mayúsculas.
- `inventario_movimientos`: entrada, salida, devolución y ajuste; cantidad con signo (+ entra, − sale),
  costo unitario, existencia después, OT, proveedor, factura y motivo. Las salidas y devoluciones con OT
  forman el costo de refacciones de la OT.
- 2.15.0: `inventario_movimientos.folio` (los renglones de una compra, vale o conteo comparten folio;
  se muestra como E-, S-, D- o A- con 6 dígitos) y `recibe`; `refacciones.ultimo_conteo`.
- 2.16.0: `inventario_facturas` (factura con XML de cada entrada de compra, UUID único) y
  `refaccion_equivalencias` (proveedor + clave del concepto → refacción y factor). En
  `inventario_movimientos`, `documento_id` + `concepto` marcan lo que entró desde una factura de OT e
  `importe_ot` lo que eso descuenta al costo de la OT (con IVA). Un folio fiscal no puede estar en una OT y en
  una entrada de compra a la vez.

## Vistas para el panel del despachador

- `v_resumen_patio`: cajas en patio (cargadas y vacías), tractos, taller, retenidas, pendientes y conflictos.
- `v_unidades`: cada unidad con ubicación, condición, cliente, tiempo en patio y último movimiento.
- `v_personas_dentro`: empleados, visitantes y vehículos particulares dentro ahora.
- `v_pendientes`: movimientos por autorizar o en conflicto.

## Roles

| Rol | Puede |
|---|---|
| `admin` | Todo: usuarios, catálogos, autorizar, resolver conflictos, ver auditoría |
| `despachador` | Consultar, resolver conflictos, cambiar situación operativa; autorizar anomalías **solo** con `puede_autorizar` |
| `caseta` | Registrar movimientos, inspecciones y accesos; dar de alta clientes, empresas y operadores nuevos |
| `consulta` | Solo lectura |

Los usuarios nuevos nacen **desactivados** (`activo = false`) y no ven nada. El administrador los activa y les asigna su rol en la tabla `perfiles`.

## Cómo aplicarlo en Supabase

1. Crea el proyecto en supabase.com (plan Free).
2. En **SQL Editor**, ejecuta los archivos de `supabase/migrations/` **en orden**.
3. En **Authentication → Users**, crea tu usuario. Después, en **SQL Editor**:
   ```sql
   update perfiles set rol = 'admin', activo = true, nombre = 'Tu nombre' where id = (select id from auth.users where email = 'tu@correo');
   ```

## Pruebas

`supabase/tests/correr_pruebas.sh` crea una base local, aplica las migraciones y corre 485 pruebas. Esas pruebas cubren todos los escenarios de aceptación de la sección 10 del plan, además de los de seguridad.

## Pendiente antes de producción

- **Inventario inicial:** el día de arranque hay que registrar como entrada todo lo que ya está en patio. Si no, las primeras salidas quedarán en conflicto.
- Validar los textos de los checklists con el responsable de CTPAT.
- Definir la retención de fotos y respaldos (el plan Pro incluye respaldos diarios).
