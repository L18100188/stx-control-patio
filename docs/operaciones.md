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

## 3.2.0 · Fase 2: nacional y órdenes de servicio

Migración `20270126000062_operaciones_nacional_ordenes.sql`. Pruebas OPS-47 a OPS-66.

**Orden de servicio** (`OS-000001`). Servicio a cliente captura lo que pidió el cliente
(cliente, referencia, contacto, caja y de quién es, cargada o vacía, origen, destino final,
cita e instrucciones) y la arma con **tramos**. Las rutas típicas solo ahorran captura; los
tramos se agregan, quitan y reordenan porque la operación no está escrita. Cada tramo es un
movimiento que cae en el tablero de su área. Mientras el tramo anterior no termina, el
siguiente aparece como "Espera el tramo anterior" (se puede asignar, con aviso).
Estado de la orden: solicitada → confirmada → en proceso → terminada (o cancelada; cancelar
la orden cancela los tramos que no han salido).

**Tipos de tramo nuevos** (área nacional):

| Tipo | Qué es | Cómo se marca |
|---|---|---|
| Recepción de transfer externo | Millennial u otro deja una impo en STX | Sola, con la **entrada** de la caja en caseta |
| Entrega a transfer externo | Se lleva una expo de STX | Sola, con la **salida** de la caja en caseta |

No llevan tracto ni operador de STX. Se compara por número de caja, aunque la caja venga
con otra línea.

**Viaje nacional**
- **Corto** (mismo día: NLD–MTY, NLD–Ramos Arizpe, NLD–Celaya…): un operador hace varios
  en un día y cada uno cuenta en la bitácora.
- **Redondo**: al guardarlo se crea el regreso como su propio tramo (vacío, por asignar).
- **Paradas** en varias bodegas, en orden, con llegada y salida.
- **Hitos**: sale del patio (caseta), llegó a cargar, salió cargado, llegó a destino,
  descargado (lo da por entregado). **POD recibido**.
- **Carta porte**: folio y casilla "lista". Si se asigna sin ella aparece un aviso (no bloquea).
- **Cita en riesgo**: si no ha salido y ya no alcanza a llegar. Usa las **horas de traslado**
  del lugar (se capturan en Lugares; 1 hora si no tiene).

**Seguimiento con un toque** (también en cruces): reporta ubicación, en ruta, fila, baño,
comida, cargando, descargando, verde, rojo (marca inspeccionada) e imprevisto (pide nota).
Guarda la hora, se ve en el tablero y entra al mensaje "Estatus al cliente".

**Permisionarios**: en sus rutas contratadas se asignan como los propios. Fuera de ruta se
les **ofrece** el viaje desde el detalle; despacho captura si aceptó (queda asignado con su
tracto) o rechazó (con motivo). Queda el registro de cada oferta.

**TSI**: en el tablero nacional, menú → "Unidades libres / para TSI" arma el mensaje para
Teams. Sus asignaciones se capturan con **Pegar lista** (columna "No. viaje" se guarda como
número de viaje de TSI).

**Unidades libres por ciudad**: el tracto que entregó en otra ciudad y no ha regresado
aparece como "libre en …".

**Entrega de turno de despacho** (nacional e internacional): resumen automático de lo que
queda por asignar, en ruta, con cita en las próximas 12 horas e imprevistos/rojos de 12
horas, más las notas. Quien recibe lo confirma.

**Funciones nuevas**: `ops_guardar_orden`, `ops_estado_orden`, `ops_ordenar_tramos`,
`ops_ordenes`, `ops_orden`, `ops_seguimiento`, `ops_hito`, `ops_ofrecer`,
`ops_responder_oferta`, `ops_resumen_turno`, `ops_entregar_turno`, `ops_recibir_turno`.

**En la app**: Operaciones → Tablero nacional, Órdenes de servicio y Entrega de turno.

Para publicar: correr la migración 62 (después de la 59, 60 y 61). No hay que volver a
desplegar ninguna función.

## 3.3.0 · Ajustes después de la primera revisión

Migración `20270127000063_operaciones_ajustes.sql`. Pruebas OPS-41 (cambia) y OPS-67 a OPS-73.

**Usuarios**
- Al crear un **despachador** es obligatorio elegir su tipo (americano, nacional, supervisor,
  manager o servicio a cliente).
- La lista se ve en **lista o mosaico**, agrupada por tipo de usuario, con filtro por rol y búsqueda.

**Menú principal**: "Nuevo movimiento" y "Pegar lista" se quitaron; se crean desde el tablero
de cada área (cruces o nacional). "Órdenes de servicio" ahora se llama **Servicios armados** y
sirve para ver los servicios con sus tramos. **Lugares** y **Jornada** están para las dos áreas
(Lugares también para servicio a cliente).

**Lugares de lista**: origen, destino y stops se eligen del catálogo de Lugares. Si no existe,
se da de alta ahí mismo ("Agregar … como lugar nuevo"). Tipo nuevo: **Patio de otra línea**
(de donde se engancha la caja, por ejemplo el patio de un agente).

**Cada área usa lo suyo**: cruces (transfer, B1) solo ve tractos B1/transfer o de Millennial y
operadores transfer/B1. Nacional solo ve tractos nacionales (y de permisionarios) y operadores
nacionales o permisionarios. Asignar uno de la otra área bloquea.

**Colocación nacional**: movimiento local dentro de México (no cruza; se paga distinto).
Ninguna colocación lleva AVC (el AVC solo aparece en cruce transfer y B1).

**Línea**: la lista es la misma de **Líneas de caseta**.

**Un solo formulario con secciones que se combinan** (alta nueva):
- **Servicio completo (+ nacional)** en cruce transfer o B1: abajo de los datos del cruce
  aparece la sección Nacional. En expo el nacional va antes del cruce (llega a STX); en impo,
  después (sale de STX).
- **Redondo (+ regreso)** en un viaje nacional (o en la sección nacional): sección Regreso con la
  ruta al revés, vacía, y la misma asignación propuesta.
- **Stops** en cualquier viaje nacional.
- **Transfer externo** en un viaje nacional: "otro transfer deja la caja en STX (impo)" o
  "se la lleva de STX (expo)".
- Cada sección trae su ruta, fecha, cita y **asignación** (tracto y operadores de su área) con
  su propia revisión de disponibilidad. Al guardar se crea un servicio armado con un tramo por
  sección, y cada tramo cae en el tablero de su área.
- **Servicio a cliente** también asigna tracto y operador desde el formulario (no puede forzar
  un bloqueo).

**Pegar lista / subir Excel**
- Botón **Subir Excel** (xlsx, csv o txt): lee la primera hoja.
- Sin encabezado, el orden del correo de asignaciones es: tracto, team, caja, placas, VIN,
  referencia, **patio** donde está la caja (origen), destino, cliente.
- **PEND** en la columna del tracto: se crea sin tracto.
- **Nombres incompletos**: "JORGE PEREZ" encuentra "JORGE ALBERTO PEREZ AMADOR" (sin acentos, en
  cualquier orden; si faltan palabras, al menos dos coinciden). Si se parece a varios, el renglón
  dice "¿cuál?" y se elige ahí.
- **Tractos con el mismo número**: "401" con 401M y 401STX registrados pregunta cuál. "401S"
  encuentra 401STX.
- Lo que se elige se **recuerda** (tabla `ops_alias`) y la siguiente lista ya lo encuentra.

## 3.4.0 · Nacional igual que cruces, lugares con estado

Migración `20270128000064_operaciones_lugares_estado.sql`. Prueba OPS-74.

- **Servicios armados → Nuevo servicio** deja elegir Internacional o Nacional (también admin).
- **Viaje nacional con "Servicio completo (+ cruce)"**: abajo del nacional aparece la sección
  del cruce (transfer o B1) con su asignación de tractos y operadores de cruce, AVC y
  autorización. En impo el cruce va primero (llega a STX); en expo, después (sale de STX).
  Se combina con stops y redondo.
- **Tableros por área**: el despacho americano ya no ve el tablero nacional ni el nacional el de
  cruces. Supervisor, manager, admin, servicio a cliente y consulta ven los dos.
- **Entrega de turno** para las dos áreas: quien opera ambas (admin, supervisor, manager) ve
  "Entrega de turno · Internacional" y "Entrega de turno · Nacional".
- **Lugares**: país, **estado** (lista con buscador de estados de México o EE.UU.), ciudad (a mano)
  y dirección. Al elegir origen, destino o stop se busca por nombre, estado, ciudad o dirección y
  se ve "País · Estado · Ciudad · Dirección". El lugar nuevo desde el formulario también los pide.

## 3.5.0 · Servicio a cliente completo

Migración `20270129000065_servicio_cliente_completo.sql` (crea también el bucket privado
`operaciones` para POD y documentos, 5 MB, PDF o imagen). Pruebas OPS-75 a OPS-86.

Quién hace qué:

| | Servicio a cliente (ops_servicio) | Facturación (ops_consulta) | Supervisor / manager / admin |
|---|---|---|---|
| Clientes, tarifas, plantillas, precio | Sí | Solo ve | Sí |
| Subir POD y documentos | Sí (también el despacho del área) | — | Sí |
| Listo para facturar | Sí (entregado y con POD) | — | Sí |
| Facturado con folio | — | Sí | Sí |

- **Clientes y tarifas** (menú): catálogo de clientes dado de alta uno a uno: nombre, razón
  social, RFC, WhatsApp, correos para estatus, dirección, **contactos** (puesto, teléfono,
  WhatsApp, correo y si recibe el estatus), **lugares habituales** e **instrucciones fijas**.
  La ficha tiene pestañas de Datos, Tarifas, Plantillas y Llamadas.
- **Tarifas**: se importa el Excel que comparte Facturación (Cliente, Origen, Edo. Origen,
  Destino, Edo. Destino, Carrier, Cruce; con o sin encabezado; importes como "$1,750.00").
  Si la tarifa ya existe (mismo cliente, origen y destino) se actualiza; si el cliente no está
  en el catálogo se crea. Se elige si los importes son USD o MXN. También se capturan a mano.
- **Formulario**: al escribir el cliente salen sus **instrucciones**; el **precio al cliente**
  se sugiere con la tarifa de la ruta (carrier, más el cruce si el servicio cruza) y se aplica
  con un toque. Menú de **plantillas**: "Usar plantilla" llena tipo, ruta, stops, servicio
  completo y redondo; "Guardar como plantilla" guarda lo capturado para el cliente.
- **Mi tablero de servicio**: cada servicio de los últimos 7 días (o hoy, o 30 días) con su
  **semáforo**: Atención (rojo, imprevisto, cita vencida o en riesgo), Por asignar, En ruta,
  Entregado sin POD, Por cerrar, Listo para facturar y Facturado. Filtros por semáforo y por
  cliente. Se actualiza cada minuto y **avisa en la app** cuando un servicio entra a Atención.
  Facturación lo ve como **Por facturar**.
- **Estatus al cliente** con un toque (botón de megáfono): elige el cliente y arma el mensaje con
  todos sus servicios abiertos o entregados hoy; botones de **WhatsApp** por cada contacto que
  recibe estatus, **Correo** a sus correos, o Copiar.
- **Cierre en el detalle**: precio, documentos (subir, ver y borrar POD, carta porte, factura,
  evidencias), **Listo para facturar** y **Facturado** con folio.
- **Llamadas de clientes**: bitácora de pedidos, reclamos y consultas, ligada al servicio
  (botón de teléfono en el detalle) y al cliente; se marcan como resueltas.
- **Indicadores por cliente**: servicios, % a tiempo contra la cita (tolerancia 15 min),
  rojos, imprevistos, espera promedio en carga, sin POD, por facturar, facturados, importes y
  reclamos. Excel con hoja de indicadores y servicios por semana.

## 3.5.1 · Formato de tarifas

- **Tarifas → menú de Excel**: **Descargar formato** (hoja "Tarifas" con las columnas
  Cliente, Origen, Edo. Origen, Destino, Edo. Destino, Carrier, Cruce, Moneda, y hoja
  "Instrucciones" con un ejemplo) y **Subir formato lleno**. La descarga es en el panel web (PC).
- Se arregló el error "Reached Max (16384) or (XFD) columns" al subir un Excel con formato
  aplicado a columnas o filas enteras: si el lector normal no puede, se usa uno de respaldo.
  Aplica también a "Subir Excel" de Pegar lista.

## 3.5.2 · Sin bitácora de llamadas

- Se quitó **Llamadas de clientes** de la app (menú, botón en el detalle, pestaña en la ficha
  del cliente y columnas de llamadas/reclamos en los indicadores). La tabla `ops_llamadas` y
  sus funciones quedan en la base sin uso; no hace falta migración.

## 3.6.0 · Permisos de alta, jornada por días, amarre y tableros nuevos

Migración **66** (`20270130000066_operaciones_permisos_jornada_amarre.sql`).

- **Quién crea qué**
  - Servicio a cliente, supervisor y manager crean los servicios de STX (transfer, colocaciones,
    viajes nacionales, asignaciones de TSI y servicios armados).
  - Servicio a cliente ya **no** asigna tracto ni operador ni captura trompos; la caja es opcional.
  - Despacho completa lo que falta (caja, tracto, operadores, documentos) y despacha. Solo crea
    trompos y cruces de otras líneas (Millennial, Jigsaw), a mano o con Pegar lista.
  - El servidor lo valida (`_ops_crea_stx`, `ops_guardar_movimiento`, `ops_guardar_orden`).
- **LAYOUT PENDING bloqueado**: un cruce no avanza de LAYOUT PENDING sin caja, tracto y operador
  (y el segundo operador en B1). Puede cambiar en el futuro.
- **⏭ pide confirmación** ("¿Avanzar folio? pasar de X a Y").
- **Jornada por rango**: "Varios días (vacaciones…)" marca o quita hasta 93 días seguidos
  (`ops_guardar_jornada_rango`); la jornada muestra "Del … al …".
- **Operadores de operaciones**: marca `operadores.opera_stx`. Solo los marcados salen en la
  jornada y para asignar. Se marcaron solos los que ya tenían movimientos, jornada o unidad asignada.
  El supervisor los administra en "Operadores de operaciones".
- **Altas para el supervisor/manager de operaciones**: alta y edición de operadores (tipo,
  documentos, unidad asignada, baja) y de unidades (datos y documentos), sin OT ni cosas de taller.
- **Equipo de amarre**: servicio a cliente indica si lleva bandas, gatas, cadenas, barras o lonas y
  cuántas (`ops_movimientos.amarre`, `ops_amarre`). Sale en el detalle, la tarjeta, las plantillas
  y los mensajes de Asignación y Docs listos ("Llevar: …").
- **Tableros nuevos** (cruces, nacional y Mi tablero de servicio): contadores grandes tocables
  (Por asignar, Docs pendientes, En ruta, Atención, Entregados); tarjetas con barra de color por
  etapa, caja en grande, ruta con íconos, tracto/operador y lo que falta en rojo; en PC, vista en
  columnas por etapa (Por asignar → Docs → Listos → En ruta → Entregado).

## 3.6.1 · Correcciones después de probar 3.6.0 (migración 67)

- **Operadores**: en jornada, asignación y "Operadores de operaciones" solo salen los dados de alta en taller (propios).
- **Despacho americano** crea trompos y cruces de líneas *excepción* (config `lineas_excepciones`); la lista de líneas
  del formulario y de Pegar lista muestra solo esas. `ops_recursos` manda el `grupo` de cada línea.
- **Despacho no cambia lo capturado** en servicios que no creó: `ops_guardar_movimiento` conserva tipo, área, sentido,
  carga, línea, cliente, guía, origen, destino, fecha, cita, corto, referencia externa y paradas. El cuerpo real
  quedó en `_ops_guardar_mov` (privado).
- **Stops por autorizar**: `ops_solicitar_stop` (despacho) → tabla `ops_solicitudes` → `ops_resolver_solicitud`
  (servicio a cliente o supervisor). Al autorizar se agrega como parada.
- **B1** puede ir con un solo operador (`_ops_completo` ya no pide operador 2). El operador 2 no puede repetir al 1.
- **Aduanas**: `ops_aduana(id, 'mx'|'us', resultado, liberado, nota)` guarda `aduana_mx` / `aduana_us`
  (verde, rojo, dot, rayos_x, k9, otra) y la hora de aduana; cualquier resultado distinto de verde marca inspeccionada.
- **Entrega de turno**: por asignar desde 7 días atrás sin límite hacia adelante, asignados con documentos
  pendientes (`docs`), citas de 48 h. `ops_turno_pendiente()` lo usa la app al iniciar sesión: ventana con
  "Enterado" habilitado a los 3 segundos.
- **Servicio a cliente**: sin AVC ni transfer externo en el formulario; referencia obligatoria al crear
  (también en servicios armados, donde la caja ya no es obligatoria); tarifas y últimos servicios del cliente
  (`ops_cliente` → `ultimos`). Origen y destino filtrados por país: nacional MX→MX, cruce expo MX→EE.UU., impo al revés.
- Encabezado y puesto por rol en el menú de Operaciones.

## 3.7.0 · Tarifas con lugar, clientes, documentos obligatorios y jornada automática (migración 68)

- **Tarifas**: `origen_lugar_id` / `destino_lugar_id`. `ops_guardar_tarifa` recibe `pais_*`, `estado_*`, `ciudad_*`;
  si el lugar no existe lo crea (tipo cliente) y país, estado y ciudad son obligatorios. `ops_importar_tarifas`
  cuenta `sin_lugar` y devuelve hasta 20 `errores`. El formato de Excel tiene 12 columnas (sigue leyendo el viejo).
  Las tarifas sin lugar no llenan la ruta en el formulario.
- **Clientes**: `ops_borrar_cliente` (servicio a cliente / supervisor) marca `eliminado_en`, renombra con sufijo
  "(borrado …)" para liberar el nombre e inactiva sus tarifas. Los movimientos guardan el cliente como texto.
  En PC la lista es maestro-detalle. Al guardar un servicio con un cliente fuera del catálogo se pregunta si se agrega.
- **Cliente obligatorio** en solicitudes de STX (servicio a cliente / supervisor), salvo trompos y transfer externo.
- **Documentos obligatorios** (`_documentos_requeridos`, `_ops_revisar_unidad`, `_ops_revisar_operador`):
  tracto: placas y aseguranza; B1/transfer además tarjeta de circulación, aseguranza USA, TAG Laredo expo/impo y TAG ANAM.
  Operador: licencia y examen médico; B1/transfer además visa y gafete ANAM. Faltante o vencido bloquea.
  TAG Puente Colombia y FAST ya no son obligatorios. El rendimiento de diésel bajo ya retenía la unidad
  (retención de taller), así que también bloquea.
- **Jornada automática**: `ops_recursos` → `jornada_auto` (`en_viaje` / `unidad_taller`) y `unidad_asignada`.
  Sin marca se ve lo automático; lo marcado a mano manda (unidad en taller pero se reportó = Trabajando).
- **Tramos con sentido** en servicios armados (`siguienteTramo`): falta uno (impo: cruce antes del nacional;
  expo: nacional antes del cruce), luego el regreso en orden inverso; máximo 4.
- Desde un tablero, la solicitud se queda en el área de ese tablero; Servicios armados deja elegir.
- Lugares con filtros por país, tipo e inactivos.

## 3.8.0 · Aviso de caja, revisión de documentos en la salida y vista de tabla (migración 69)

- **Avisarme cuando llegue la caja**: `ops_movimientos.avisar_caja` / `caja_llego_en`. Se marca en el formulario
  (`avisar_caja` en `ops_guardar_movimiento`). El trigger `ops_caja_llego` (entrada confirmada de la caja en caseta)
  pone la hora y manda push a quien capturó y a despacho del área (`_ops_avisar`).
- **Documentos de salida**: tipo `salida` en `ops_documentos`; los sube operaciones desde el detalle (cámara o archivo).
  Caseta puede verlos (política `operaciones_ver_caseta`).
- **Revisión en caseta** (`revision_salida`: null = pendiente, `ok`, `detenida`, `autorizada`): aplica a viajes
  nacionales y cruces que salen de un patio STX (`_ops_revision_requerida`). `ops_revision_salida(tracto, caja)`,
  `ops_salidas_por_revisar()`, `ops_revisar_salida(mov, {cliente, linea, caja, placas, nota})`.
  Sin fotos o con algo que no coincide → `detenida` y push a operaciones. `ops_resolver_salida(mov, 'autorizar'|'revisar', motivo)`.
  `registrar_movimiento` rechaza la salida del tracto mientras no esté `ok` o `autorizada` (se revisa antes de
  registrar, porque la salida pone el movimiento en camino). Si cambian cliente, línea, caja o tracto se reinicia.
  Se apaga con `configuracion.ops_revision_salida = {"activo": false}`.
  Nota: una salida guardada sin señal que no tenga revisión será rechazada al sincronizar.
- **Vista de tabla** en tablero de cruces, nacional y servicio a cliente (`TablaOps`); la vista se recuerda por equipo.
- Notificaciones: `pantalla` = `revision_salida` (caseta) y `ops_movimiento` (abre el detalle).

