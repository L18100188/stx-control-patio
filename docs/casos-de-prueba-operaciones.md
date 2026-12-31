# Casos de prueba · Operaciones (versión 3.8.0)

Antes de empezar:

- Corre en Supabase las migraciones **63 a 69**, en orden.
- Instala la versión **3.8.0** (en el menú de la app debe decir 3.8.0).
- Usa datos inventados: cajas PRUEBA-1, PRUEBA-2…, cliente "CLIENTE PRUEBA".
- Marca cada caso: ✅ pasó · ❌ falló (anota qué pasó y, si puedes, toma una captura).

## Usuarios y datos de prueba

| Usuario | Rol / puesto en operaciones |
|---|---|
| U1 | Despachador · Despacho americano |
| U2 | Despachador · Despacho nacional |
| U3 | Despachador · Supervisor |
| U4 | Despachador · Servicio a cliente |
| U5 | Consulta (facturación) |
| U6 | Caseta |

Unidades y operadores (inventados):

- **Tractos**
  - T-A: de cruce (línea STX con servicio B1/transfer o MILLENNIAL), documentos vigentes.
  - T-A2: igual que T-A, con nombre "401STX" (para probar 401S → 401STX).
  - T-N: nacional, documentos vigentes.
  - T-OT: con una OT abierta en taller.
  - T-P: de un permisionario.
- **Operadores**
  - O-A1 y O-A2: de cruce (transfer/B1).
  - O-N: nacional.
  - O-V: con la visa vencida.
  - O-P: permisionario, asignado a T-P.

---

## 1. Usuarios, puestos y permisos

| # | Prueba | Esperado |
|---|---|---|
| 1.1 | Usuarios → nuevo despachador sin elegir puesto → Guardar | No guarda: "Elige el tipo de despachador" |
| 1.2 | Dar a U1–U4 su puesto | Se guarda |
| 1.3 | Usuarios: cambiar entre **lista** y **mosaico** | Cambia la vista |
| 1.4 | Usuarios: buscar por nombre y filtrar por rol (chips) | Agrupa y filtra bien |
| 1.5 | Menú de Operaciones (cualquiera) | Ya **no** están "Nuevo movimiento" ni "Pegar lista"; está **"Servicios armados"** |
| 1.6 | Como U1 (americano) | Ve el Tablero de cruces y **no** el Tablero nacional; una sola "Entrega de turno" |
| 1.7 | Como U2 (nacional) | Ve el Tablero nacional y **no** el Tablero de cruces; una sola "Entrega de turno" |
| 1.8 | Como U3 (supervisor) y como admin | Ve y opera los dos tableros; ve "Entrega de turno · Internacional" y "· Nacional" |
| 1.9 | Como U4 (servicio) | Ve los dos tableros, Servicios armados, Lugares, **Mi tablero de servicio**, **Clientes y tarifas** e **Indicadores por cliente** |
| 1.10 | Como U5 (consulta / facturación) | Ve los tableros en consulta (sin Nuevo, avanzar, editar ni cancelar), **Por facturar**, **Clientes y tarifas** (solo ver) e **Indicadores por cliente** |
| 1.11 | Como U6 (caseta) | No ve la sección Operaciones |
| 1.12 | Como U3 (supervisor) | Ve además **Operadores de operaciones**, **Alta de operadores** y **Alta de unidades** |
| 1.13 | Como U1, U2 o U4 | **No** ven esas tres opciones |

## 2. Lugares

| # | Prueba | Esperado |
|---|---|---|
| 2.1 | Lugares → nuevo: "Bodega prueba", tipo Bodega, País MX, Estado (buscar "nuevo" → NUEVO LEÓN), ciudad Monterrey, dirección, 3 h de traslado | Se guarda en mayúsculas |
| 2.2 | Dar de alta otro con el mismo nombre | "Ya existe un lugar…" |
| 2.3 | País EE.UU. → Estado | La lista muestra estados de EE.UU. (TEXAS…) |
| 2.4 | Tipo **Patio** | Existe y se guarda |
| 2.5 | Buscar en Lugares por estado o ciudad | Encuentra |
| 2.6 | En un movimiento, tocar **Origen** y buscar por ciudad | Sale el lugar con "País · Estado · Ciudad · Dirección" |
| 2.7 | Desde Origen/Destino → "Lugar nuevo" con estado y ciudad | Se crea y queda elegido |
| 2.8 | U1, U2 y U4 abren Lugares | Los tres pueden darlos de alta |

## 3. Jornada de operadores

| # | Prueba | Esperado |
|---|---|---|
| 3.1 | U1 abre Jornada | Solo operadores de cruce **que operan para STX** |
| 3.2 | U2 abre Jornada | Solo operadores nacionales y permisionarios que operan para STX |
| 3.3 | Poner a O-A2 en "Vacaciones" hoy y asignarlo | Bloquea: "está de vacaciones ese día" |
| 3.4 | Regresarlo a "Disponible" | Se puede asignar |
| 3.5 | Menú del operador → **Varios días (vacaciones…)** → Vacaciones, desde hoy hasta en 6 días, nota | "Vacaciones del … al …"; abajo dice "7 día(s)" antes de guardar |
| 3.6 | Cambiar el día del tablero a uno dentro del rango | El operador sale en Vacaciones con "Del … al …" |
| 3.7 | Mismo menú → Varios días → **Quitar marca de esos días** | Se quitan todos los días del rango |
| 3.8 | "Hasta" antes de "desde" / más de 93 días | No deja guardar |
| 3.9 | Un operador que solo ha pasado por caseta (de otra línea) | **No** aparece en Jornada ni para asignar |

## 4. Tablero de cruces (U1)

| # | Prueba | Esperado |
|---|---|---|
| 4.1 | Chips Ayer / Hoy / Mañana / Semana | Cambian los movimientos |
| 4.2 | Vistas Activos / Por asignar / Docs pendientes / Terminados / Todos | Filtran; "N de M" cuadra |
| 4.3 | Buscar por caja, tracto, operador o cliente | Encuentra |
| 4.4 | Botón ⏭ en una tarjeta con caja, tracto y operador | Pregunta "¿Avanzar folio? Caja …: pasar de X a Y" → Avanzar lo cambia; Cancelar no |
| 4.4b | Botón ⏭ en un cruce en LAYOUT PENDING sin tracto u operador | No pregunta: "Para avanzar de LAYOUT PENDING primero completa: caja, tracto, operador" |
| 4.7 | Arriba: contadores grandes **Por asignar, Docs pendientes, En ruta, Atención, Entregados** | Cuentan bien; tocar uno filtra la lista y se marca; tocarlo otra vez regresa a Activos |
| 4.8 | Tarjetas | Barra de color por etapa (roja si pide atención), caja en grande, ruta con íconos, tracto y operador; lo que falta en rojo: "Sin caja", "Sin tracto", "Sin operador" |
| 4.9 | En PC (pantalla ancha) → ícono de **columnas** | Columnas Por asignar → Docs pendientes → Listos para salir → En ruta → Entregado con su conteo; el ícono regresa a lista |
| 4.5 | Botón 💬 | Docs listos / Asignación / Estatus; Copiar y Correo funcionan |
| 4.6 | Con dos teléfonos: crear en uno | Aparece solo en el otro (tiempo real) |

## 5. Nuevo movimiento de cruce y disponibilidad (U1)

| # | Prueba | Esperado |
|---|---|---|
| 5.1 | U1: Cruce transfer, línea **MILLENNIAL**, caja PRUEBA-1, origen y destino de la lista, sin asignar | "Por asignar", LAYOUT PENDING |
| 5.2 | U1 guarda sin caja | Se guarda: la caja puede quedar pendiente ("Sin caja" en rojo en la tarjeta) |
| 5.2b | U1 → Nuevo: tipos | Solo Cruce transfer, Cruce B1 y Trompo (no Colocación); la línea **no** ofrece STX; no hay "Servicio completo" |
| 5.2c | U1 guarda un cruce sin línea | "Elige la línea (Millennial o Jigsaw). Los servicios de STX los crea servicio a cliente o el supervisor" |
| 5.2d | U1 abre un servicio STX que creó U4 → Editar | Puede poner caja, tracto, operadores y despacharlo |
| 5.2e | U2 → Nuevo en el tablero nacional | Solo **Trompo**; no aparece "Pegar lista" |
| 5.2f | U3 (supervisor) → Nuevo | Todos los tipos, línea STX, Servicio completo y Pegar lista de TSI |
| 5.3 | Guardar sin origen o destino | "Elige el origen y el destino" |
| 5.4 | Trompo | No pide caja ni AVC |
| 5.5 | Colocación | No aparece la sección de AVC |
| 5.6 | Lista de tractos | Solo salen tractos de cruce (no T-N) |
| 5.7 | Lista de operadores | Solo operadores de cruce (no O-N) |
| 5.8 | Asignar T-OT | Bloqueo de taller (OT abierta) |
| 5.9 | Asignar O-V | Bloqueo: visa vencida |
| 5.10 | Operador con documento que vence en ≤ 7 días | Solo aviso; sí guarda |
| 5.11 | Caja retenida o con sello dañado | Bloqueo |
| 5.12 | U1 intenta guardar con bloqueo | "Pide autorización al supervisor" |
| 5.13 | U3 con bloqueo y motivo | Guarda como "Forzado"; motivo en el historial |
| 5.14 | B1 con un solo operador / mismo operador dos veces | Aviso de team / error |
| 5.15 | Tracto con operador fijo | Propone a ese operador |
| 5.16 | Línea | Muestra las mismas de "Líneas de caseta" |

## 6. AVC y marcas

| # | Prueba | Esperado |
|---|---|---|
| 6.1 | AVC normal de hoy | Vence en 3 días (verde) |
| 6.2 | AVC remesa | Vence el domingo de esa semana |
| 6.3 | AVC que vence mañana / fecha vieja | Naranja "por vencer" / rojo "AVC vencido" |
| 6.4 | Switches "En rectificación" e "Inspeccionada" | Etiquetas morada y verde |

## 7. Flujo de documentos y estatus

| # | Prueba | Esperado |
|---|---|---|
| 7.1 | Avanzar de LAYOUT PENDING sin caja, tracto u operador (detalle o ⏭) | No se puede: dice qué falta |
| 7.2 | B1 con un solo operador | No sale de LAYOUT PENDING: falta "el segundo operador (team)" |
| 7.3 | Asignar y pasar a READY | Hora guardada en cada paso |
| 7.4 | Regresar a un estatus anterior | Pide motivo; queda en el historial |
| 7.5 | CROSSING / CLOSED | "Cruzando" con hora de aduana MX / "Entregado" |
| 7.6 | Botones En camino → En aduana → Cruzando → Entregado | Guardan horas |

## 8. Caseta conectada

| # | Prueba | Esperado |
|---|---|---|
| 8.1 | Movimiento asignado a T-A; U6 registra la salida de T-A | Pasa a "En camino" con la hora de caseta |
| 8.2 | Destino STX; U6 registra la entrada de T-A | Pasa a "Entregado" |

## 9. Editar, copiar y cancelar

| # | Prueba | Esperado |
|---|---|---|
| 9.1 | Editar: cambiar operador | Historial "Asignación: X → Y" |
| 9.2 | Copiar con otra caja | Nuevo folio sin caja ni asignación |
| 9.3 | Cancelar | Pide motivo; ya no se edita |

## 10. Pegar lista (tablero de cruces → ícono de pegar)

| # | Prueba | Esperado |
|---|---|---|
| 10.1 | Pegar desde Excel con encabezados (Unidad, Team, Caja, Placas, VIN, Guía, Destino) | Reconoce columnas |
| 10.2 | Pegar la lista **tal como viene del correo, sin encabezado** (fecha, tracto, operador, caja, …, patio) | La columna del patio queda como **origen**; no la toma como encabezado |
| 10.3 | Columna de patio con encabezado PATIO o YARD | Se usa como origen |
| 10.4 | Operador escrito como en el correo (solo nombre y primer apellido) | Lo encuentra |
| 10.5 | Operador "PEND" o "PENDIENTE" | Renglón sin operador, marcado "pendiente" (no como error) |
| 10.6 | Tracto "401S" cuando existe "401STX" | Lo resuelve; si hay varios parecidos, pregunta |
| 10.7 | Nombre o tracto ambiguo → tocarlo y elegir de la lista | Se aplica a todos los renglones con el mismo texto |
| 10.8 | Pegar otra lista con ese mismo texto | Ya lo reconoce solo (lo recordó) |
| 10.9 | **Subir Excel** en lugar de pegar | Lee el archivo igual que lo pegado |
| 10.10 | Crear con renglones aún "por elegir" | Pregunta antes de crearlos |
| 10.11 | Renglón con bloqueo | Se crea sin asignar y avisa |
| 10.12 | Tablero nacional → pegar con columna "No. viaje" | Se guarda como "Viaje …" |

## 11. Servicios armados: un solo formulario

| # | Prueba | Esperado |
|---|---|---|
| 11.1 | Servicios armados → **Nuevo servicio** (también como admin) | Pide elegir **Internacional** o **Nacional** |
| 11.2 | Internacional, Cruce transfer expo → **Servicio completo (+ nacional)** | Aparece la sección "Nacional (antes del cruce)" con tractos y operadores nacionales |
| 11.3 | Lo mismo en **impo** | La sección dice "(después del cruce)" |
| 11.4 | En la sección nacional agregar **2 stops** y **Redondo (+ regreso)** | Aparece la sección "Regreso" (vacía, destino ↔ origen) |
| 11.5 | Guardar 11.4 | Un solo folio de orden con sus tramos en orden: expo = nacional → cruce → regreso |
| 11.6 | Nacional, Viaje nacional → **Servicio completo (+ cruce)** | Aparece la sección de cruce con AVC y autorización y tractos/operadores de cruce |
| 11.7 | Guardar 11.6 en impo | Tramos: cruce primero (llega a STX), luego nacional |
| 11.8 | Viaje nacional → Transfer externo "Otro transfer deja la caja en STX (impo)" | Pide el transfer (toma Millennial); 2 tramos |
| 11.9 | Abrir la orden | Tramos con folio, área y estatus; el 2.º dice "Espera el tramo anterior" |
| 11.10 | Subir / Bajar un tramo; Agregar tramo | Cambia el orden; el nuevo trae caja y referencia |
| 11.11 | 💬 → Estatus al cliente | Lista los tramos |
| 11.12 | Cancelar orden sin tramos en camino / con un tramo en camino | Cancela todo / lo impide |
| 11.13 | Cada tramo | Cae en el tablero de su área (cruce en el de cruces, nacional en el nacional) |

## 12. Transfer externo y caseta

| # | Prueba | Esperado |
|---|---|---|
| 12.1 | U6 registra la entrada de la caja del 11.8 | Recepción "Entregado"; el viaje queda listo para asignar |
| 12.2 | "Otro transfer se la lleva de STX (expo)"; U6 registra la salida | Se marca "Entregado" |
| 12.3 | Tramo de transfer externo | No hay campos de tracto ni operador |

## 13. Viaje nacional (U2)

| # | Prueba | Esperado |
|---|---|---|
| 13.1 | Tipos disponibles | Viaje nacional, **Colocación nacional**, Trompo y transfer externo |
| 13.2 | Lista de tractos y operadores | Solo nacionales y permisionarios (no T-A ni O-A1) |
| 13.3 | Colocación nacional | Sin AVC; guarda |
| 13.4 | Asignar T-N y O-N sin carta porte | Aviso; etiqueta "Sin carta porte" |
| 13.5 | Folio de carta porte y "Lista" | Desaparece la etiqueta |
| 13.6 | Salida por caseta | "En camino" |
| 13.7 | Hitos Llegó a cargar → Salió cargado → stops → Llegó a destino → Descargado | Guardan hora; "Entregado" |
| 13.8 | Switch "POD recibido" | Guarda la hora |
| 13.9 | Viaje corto | Etiqueta "Corto"; el operador puede tener varios en el día |
| 13.10 | Cita que ya no alcanza, sin salir | "Cita en riesgo"; si ya pasó, "Cita vencida" |

## 14. Seguimiento con un toque

| # | Prueba | Esperado |
|---|---|---|
| 14.1 | Viaje en camino → Comida | Queda con hora en la tarjeta |
| 14.2 | Imprevisto / Reporta ubicación | Pide nota |
| 14.3 | Cruce → Rojo | Lo marca "Inspeccionada" |
| 14.4 | Mensaje "Estatus al cliente" | Incluye "Última actualización…" |

## 15. Permisionarios

| # | Prueba | Esperado |
|---|---|---|
| 15.1 | Viaje por asignar → Ofrecer a un permisionario → O-P | "Ofrecido a…" |
| 15.2 | Ofrecer a otro con oferta pendiente | "Ya hay una oferta esperando respuesta" |
| 15.3 | Rechazó sin motivo / con motivo | Pide motivo / queda registrado |
| 15.4 | Ofrecer de nuevo → Aceptó | Asignado con T-P |

## 16. Unidades libres y TSI

| # | Prueba | Esperado |
|---|---|---|
| 16.1 | Tablero nacional → ⋮ → Unidades libres / para TSI | Tractos nacionales sin bloqueos ni movimientos; Copiar |
| 16.2 | Tracto que entregó fuera y no ha regresado | "libre en …" |

## 17. Entrega de turno

| # | Prueba | Esperado |
|---|---|---|
| 17.1 | Abrir entrega de turno | Por asignar, citas (12 h), en ruta, imprevistos |
| 17.2 | Entregar sin elegir quién recibe | Lo pide |
| 17.3 | U2 entrega a U3 con notas; U3 abre y Recibe | Queda en las últimas entregas |
| 17.4 | Admin o U3 | Ve las dos entregas (Internacional y Nacional) |

## 18. Servicio a cliente: solicitud (U4)

| # | Prueba | Esperado |
|---|---|---|
| 18.1 | Tablero de cruces → Nueva solicitud | Línea fija en STX; **no** aparece Asignación (tracto/operador) ni Autorización; **no** hay Trompo |
| 18.2 | Guardar **sin caja** | Se guarda; despacho completa la caja |
| 18.3 | Guardar | "Por asignar"; despacho la ve y la asigna |
| 18.7 | **Equipo de amarre** → encender → Bandas 2, Gatas 1 | Se guarda; el detalle dice "2 bandas, 1 gatas"; la tarjeta "Amarre: …"; el mensaje de Asignación y Docs listos dice "Llevar: …" |
| 18.8 | Plantilla con equipo de amarre → Usar plantilla | Llena también el amarre |
| 18.4 | Corregirla mientras está por asignar | Se puede |
| 18.5 | Intentar B1 o línea Millennial | No se permite (salvo transfer externo) |
| 18.6 | Intentar mover estatus | No tiene botones |

## 19. Clientes (U4)

| # | Prueba | Esperado |
|---|---|---|
| 19.1 | Clientes y tarifas → **Cliente** → guardar sin nombre | "Escribe el nombre del cliente" |
| 19.2 | Alta completa: nombre, razón social, RFC, WhatsApp, correos, dirección, 2 contactos (uno con "Recibe el estatus"), 1 lugar habitual, instrucciones fijas | Se guarda; aparece en la lista |
| 19.3 | Dar de alta otro con el mismo nombre (minúsculas) | "Ya existe el cliente" |
| 19.4 | Abrir la ficha | Pestañas Datos, Tarifas y Plantillas; botones de WhatsApp y llamar del contacto |
| 19.5 | Editar → desactivar | Desaparece; vuelve con "Mostrar inactivos" |
| 19.6 | Como U5 | Ve clientes y tarifas, sin botón de alta ni editar |

## 20. Tarifas (U4, en el panel web)

| # | Prueba | Esperado |
|---|---|---|
| 20.1 | Tarifas → menú de Excel → **Descargar formato** | Baja "Formato_tarifas_STX.xlsx" con hojas Tarifas e Instrucciones |
| 20.2 | Llenar 3 renglones (uno de un cliente nuevo, uno con Moneda MXN, uno sin moneda) → **Subir formato lleno**, elegir USD | "3 nuevas, 1 cliente nuevo"; el de MXN queda en MXN, el vacío en USD |
| 20.3 | Subir otra vez el mismo archivo con otro precio | "3 actualizadas" (no se duplican) |
| 20.4 | Subir el Excel de Facturación original | Lo lee (ya no sale el error de XFD) o pide usar el formato |
| 20.5 | Desde el teléfono → Descargar formato | Aviso: hacerlo desde el panel web |
| 20.6 | Ficha del cliente → Tarifas → + | Alta a mano; "Quitar" la desactiva |
| 20.7 | Buscar en Tarifas por cliente, origen o estado | Encuentra |

## 21. Formulario con cliente, precio y plantillas (U4)

| # | Prueba | Esperado |
|---|---|---|
| 21.1 | Nuevo → escribir el cliente del 19.2 | Sale el recuadro amarillo con sus **instrucciones** |
| 21.2 | Elegir origen y destino que coinciden con una tarifa, en un cruce | "Tarifa: Carrier $… + cruce $…" y botón **Usar tarifa** con la suma |
| 21.3 | Viaje nacional sin cruce con esa tarifa | Sugiere solo el carrier |
| 21.4 | Ruta sin tarifa | "Sin tarifa para esta ruta"; se puede escribir el precio |
| 21.5 | Guardar con precio | En el detalle, Cierre muestra el precio |
| 21.6 | Ícono de plantillas → **Guardar como plantilla** "Ruta prueba" | Se guarda; aparece en la ficha del cliente |
| 21.7 | Nuevo → **Usar plantilla** → "Ruta prueba" | Llena tipo, ruta, stops, servicio completo y redondo; pide revisar caja, fecha y asignación |
| 21.8 | Como U1 | No ve el campo de precio |

## 22. Mi tablero de servicio (U4)

| # | Prueba | Esperado |
|---|---|---|
| 22.1 | Abrir con servicios en distintos estados | Contadores grandes (Por asignar, Docs pendientes, En ruta, Atención, Entregados) y chips del semáforo: Atención, Por asignar, En ruta, Entregado sin POD, Por cerrar, Listo para facturar, Facturado |
| 22.1b | Tarjetas | Mismo diseño que el tablero de cruces, con el semáforo arriba a la derecha, fecha, precio y documentos |
| 22.1c | En PC → ícono de columnas | Vista por etapa igual que el tablero de cruces |
| 22.2 | Tocar un chip / elegir cliente / buscar caja | Filtra |
| 22.3 | Periodo Hoy / 7 días / 30 días | Cambia la lista |
| 22.4 | Con el tablero abierto, despacho marca **Rojo** o **Imprevisto** en un servicio | En ≤ 1 min sale aviso rojo "⚠ folio cliente: …" con botón Ver; aparece arriba en Atención |
| 22.5 | Cita en riesgo o vencida | Sale en Atención con el motivo |
| 22.6 | Megáfono → **Estatus al cliente** → elegir el cliente | Mensaje con sus servicios abiertos o entregados hoy; botones WhatsApp por contacto que recibe estatus, Correo (n) y Copiar |
| 22.7 | WhatsApp | Abre WhatsApp con el número y el mensaje |
| 22.8 | Cliente que no está en el catálogo | Avisa que lo agregues para mandarlo con un toque; Copiar funciona |

## 23. Cierre y facturación

| # | Prueba | Esperado |
|---|---|---|
| 23.1 | Servicio no entregado → Detalle → Cierre | "Listo para facturar (al entregar)" deshabilitado |
| 23.2 | Entregado sin POD | "Falta el POD firmado"; botón deshabilitado; semáforo "Entregado sin POD" |
| 23.3 | **Subir** → POD → PDF o foto (< 5 MB) | Aparece en Documentos; se marca POD recibido; tocarlo lo abre |
| 23.4 | Archivo de más de 5 MB | "El archivo pesa más de 5 MB" |
| 23.5 | U2 (despacho nacional) sube el POD de su viaje | Puede |
| 23.6 | U4 → **Listo para facturar** | Semáforo "Listo para facturar"; queda en el historial |
| 23.7 | U4 cambia el precio (lápiz) | Historial "Precio: … → …" |
| 23.8 | U5 → Por facturar | Sale el servicio del 23.6 |
| 23.9 | U5 → **Marcar facturado** con folio F-PRUEBA | "Facturado · F-PRUEBA" |
| 23.10 | U4 intenta cambiar precio o borrar documento de un facturado | Ya no hay botones (o "Ya está facturado") |
| 23.11 | U5 → Quitar facturado | Regresa a Listo para facturar |
| 23.12 | Trompo entregado | Pasa a "Por cerrar" sin pedir POD |

## 24. Indicadores por cliente (U4 o U5)

| # | Prueba | Esperado |
|---|---|---|
| 24.1 | Abrir (mes actual) | Una tarjeta por cliente: servicios, entregados, rojos, imprevistos, espera, sin POD, por facturar, facturados, importes |
| 24.2 | Servicio con cita entregado a tiempo y otro tarde | "% a tiempo" (verde ≥ 95, naranja ≥ 85, rojo menor) |
| 24.3 | Cambiar el rango de fechas | Recalcula |
| 24.4 | **Excel** (panel web) | Hojas "Indicadores" y "Por semana" |

## 25. Reportes de operaciones

| # | Prueba | Esperado |
|---|---|---|
| 25.1 | Pestañas Movimientos, Bitácora, Operadores, Tiempos | Muestran lo probado |
| 25.2 | Bitácora por tracto | Cargados, vacíos, trompos, caseta, diésel |
| 25.3 | Asistencia | Según la jornada |
| 25.4 | Excel | 5 hojas |
| 25.5 | Periodo de más de 92 días | Lo rechaza |

## 26. Operadores y unidades desde operaciones (U3)

| # | Prueba | Esperado |
|---|---|---|
| 26.1 | **Operadores de operaciones** | Solo salen los operadores dados de alta en taller (propios), con switch "opera para STX"; todos vienen marcados. Los de caseta que no dio de alta taller no salen |
| 26.2 | Marcar un operador de caseta / desmarcar uno | Aparece / desaparece en Jornada y en la lista para asignar |
| 26.3 | **Alta de operadores** → nuevo con tipo, licencia y vencimientos | Se guarda y queda marcado para operaciones |
| 26.4 | Editar un operador: cambiar tipo y documentos (visa, FAST…) | Se guarda |
| 26.5 | **Alta de unidades** → nuevo tracto con documentos | Se guarda; **no** pregunta si está en patio ni ofrece entrada de taller, preventivo, historial de taller o baja |
| 26.6 | Registrar un documento de la unidad | Se guarda y se ve |

## 27. Correcciones 3.6.1

| # | Usuario | Prueba | Esperado |
|---|---|---|---|
| 27.1 | U4 | Nueva solicitud de cruce | **No** sale la sección AVC ni "Transfer externo" |
| 27.2 | U4 | Guardar sin guía / referencia | Pide "Escribe la guía / referencia del cliente" |
| 27.3 | U4 | Elegir un cliente del catálogo | Sale "Tarifas (n) y últimos servicios"; al tocar una tarifa se llena origen y destino |
| 27.4 | U4 | Viaje nacional: tocar Origen, Destino o Agregar stop | El título dice "(México)" y solo salen lugares de México |
| 27.5 | U4 | Cruce expo: Origen / Destino | Origen de México, destino de EE.UU. (impo al revés) |
| 27.6 | U4 | Servicio completo expo (+ nacional) | El nacional va MX → MX y el cruce MX → EE.UU. |
| 27.7 | U4 | Servicios armados sin ninguno | Mensaje que explica que aquí salen los de varios tramos; los de un movimiento están en Mi tablero |
| 27.8 | U4 | Nuevo servicio armado sin caja | Se guarda (la caja la completa despacho); sin referencia no |
| 27.9 | U1 | Editar un servicio de STX que creó U4 | Aviso con candado; no deja cambiar tipo, expo/impo, cargada/vacía, línea, cliente, referencia, ruta ni cita. Sí caja, tracto, operadores, carta porte, AVC y notas |
| 27.10 | U1 | Caja vacía | Ya no sale "Puede quedar pendiente" |
| 27.11 | U1 | En ese servicio: **Solicitar stop** → lugar y motivo | "Solicitud enviada"; la tarjeta dice "Stop por autorizar" |
| 27.12 | U4 o U3 | Abrir ese servicio → Stops por autorizar → ✔ | El stop se agrega a la ruta. Con ✖ pide motivo y no se agrega |
| 27.13 | U1 | Nuevo cruce: lista de líneas | Solo excepciones (Millennial, Jigsaw…); no STX, propias ni permisionarios |
| 27.14 | U1 | Pegar lista de asignaciones: lista de líneas | Solo excepciones |
| 27.15 | U1 | Cruce B1 con un solo operador → avanzar de LAYOUT PENDING | Sí avanza (el operador 2 es opcional) |
| 27.16 | U1 | Elegir operador 1 y abrir la lista del operador 2 | El operador 1 no aparece (y al revés) |
| 27.17 | U1 | Detalle de un cruce → Aduanas (CROSSING) → Aduana mexicana: Verde, hora | Se guarda; la tarjeta dice "MX: Verde" |
| 27.18 | U1 | Aduana americana: DOT / Rojo / Otra inspección | "Otra" pide escribir qué fue; queda Inspeccionada y la tarjeta en rojo |
| 27.19 | U1 | Entrega de turno con un servicio sin asignar con cita en 2 días | Sale en "Por asignar" con su fecha y en "Citas en las próximas 48 horas" |
| 27.20 | U1 | Asignado con documentos pendientes | Sale en "Asignados con documentos pendientes" |
| 27.21 | U1 → U3 | U1 entrega el turno a U3; U3 cierra sesión y vuelve a entrar | Ventana que no se cierra; "Enterado (3)" cuenta 3 segundos y luego se puede tocar. Ya no vuelve a salir |
| 27.22 | Todos | Encabezado del menú de Operaciones | U1 "Cruces y trompos", U2 "Viajes nacionales y trompos", U3 "Cruces, viajes y servicios", U4 "Servicios a clientes", U5 "Consulta y facturación"; el puesto sale en lugar de "Despachador" |
| 27.23 | U3 | Jornada | Solo operadores dados de alta en taller |

## 28. Mejoras 3.7.0

| # | Usuario | Prueba | Esperado |
|---|---|---|---|
| 28.1 | U4 | Tarifas → Descargar formato | Columnas: Cliente, Origen, País/Estado/Ciudad origen, Destino, País/Estado/Ciudad destino, Carrier, Cruce, Moneda |
| 28.2 | U4 | Subir formato con un renglón sin país, estado o ciudad (lugar nuevo) | Ese renglón no se carga; sale la lista de renglones que no entraron y por qué |
| 28.3 | U4 | Nueva tarifa a mano sin estado o ciudad | Pide "Escribe lugar, estado y ciudad del origen y del destino" |
| 28.4 | U4 | Formulario: tocar una tarifa completa del cliente | Se llena origen y destino y la lista se cierra sola |
| 28.5 | U4 | Tarifa vieja sin país/estado/ciudad | Sale en gris "no llena la ruta"; en Tarifas dice "edítala" |
| 28.6 | U4 | Nueva solicitud sin cliente | Pide "Escribe el cliente" |
| 28.7 | U4 | Servicio con un cliente que no está en el catálogo | Pregunta "¿Lo agrego?": Agregar / No, solo este servicio / Cancelar (también en Servicios armados) |
| 28.8 | U4 (PC) | Clientes | Lista compacta con letra inicial y buscador fijo a la izquierda; la ficha se abre a la derecha |
| 28.9 | U4 | Ficha del cliente → 🗑 Borrar | Pide confirmación; sale del catálogo y de tarifas. Sus viajes conservan el nombre. Se puede volver a dar de alta con el mismo nombre |
| 28.10 | U3 | Lugares: filtros México / EE.UU. y por tipo (Patio STX, Bodega, Aduana, Cliente…) | La lista se filtra; muestra "n de m" |
| 28.11 | U4 | Tablero nacional → Nueva solicitud | No sale el selector Internacional/Nacional: solo nacional + "Servicio completo (+ cruce)" |
| 28.12 | U4 | Tablero de cruces → Nueva solicitud | Solo cruce + "Servicio completo (+ nacional)" |
| 28.13 | U4 | Servicios armados → Nuevo servicio | Sí deja elegir Internacional o Nacional |
| 28.14 | U4 | Servicio armado expo con solo el nacional → botón | "Agregar cruce" (sale de donde llega el nacional) |
| 28.15 | U4 | Servicio armado impo con solo el nacional → botón | "Agregar cruce", queda como tramo 1 (antes del nacional) |
| 28.16 | U4 | Con ida completa | "Agregar regreso (nacional)" en impo / "Agregar regreso (cruce)" en expo; luego el otro regreso |
| 28.17 | U4 | Con 4 tramos | Ya no aparece el botón |
| 28.18 | U1 | Asignar un tracto sin placas o sin aseguranza | No deja: "falta registrar…" |
| 28.19 | U1 | Tracto B1/transfer sin tarjeta de circulación, aseguranza USA, TAG Laredo expo/impo o TAG ANAM | No deja (TAG Puente Colombia ya no es obligatorio) |
| 28.20 | U1 | Operador sin licencia o examen médico; B1/transfer sin visa o gafete ANAM | No deja (FAST no es obligatorio) |
| 28.21 | U1 | Documento vencido, unidad en taller o retenida (también por rendimiento de diésel bajo), operador de vacaciones o con falta | No deja; el supervisor puede forzar con motivo |
| 28.22 | U3 | Jornada: operador sin marcar con su unidad en taller | Se ve "Unidad en taller" solo |
| 28.23 | U3 | Marcarlo Trabajando (se reportó) | Se ve "Trabajando" y abajo "Unidad en taller (automático)" |
| 28.24 | U3 | Operador en viaje | Se ve "En viaje" |

## 29. Mejoras 3.8.0

**Aviso cuando llega la caja**

| # | Usuario | Prueba | Esperado |
|---|---|---|---|
| 29.1 | U4 | Nueva solicitud con una caja que todavía no está en STX → marcar "Avisarme cuando llegue la caja a STX" | En el tablero sale la etiqueta naranja "Caja aún no llega" |
| 29.2 | Caseta | Registrar la entrada de esa caja | A quien capturó y a despacho del área les llega la notificación "Llegó la caja …"; la etiqueta cambia a verde "Caja llegó hh:mm" |
| 29.3 | U4 | Solicitud sin marcar la casilla | No llega aviso |

**Documentos de salida (viajes y cruces que salen de STX)**

| # | Usuario | Prueba | Esperado |
|---|---|---|---|
| 29.4 | U1 | Asignar un cruce que sale de STX | En la tarjeta: "Sube fotos de documentos" (rojo). En el detalle aparece la sección "Documentos de salida" |
| 29.5 | U1 | Detalle → Documentos de salida → Tomar foto / Subir archivo | La foto queda en la lista; la etiqueta cambia a "Caseta revisa docs" |
| 29.6 | Caseta | Salida de unidad → elegir el tracto asignado | Aparece la tarjeta "Falta revisar documentos · M-…" con botón Revisar |
| 29.7 | Caseta | Confirmar la salida sin revisar | No deja: "Falta la revisión de documentos" |
| 29.8 | Caseta | Revisar → ver fotos (se amplían al tocarlas) → palomear cliente, línea, caja y placas → "Todo coincide" | "Documentos correctos"; ya se puede confirmar la salida y el movimiento pasa a En camino |
| 29.9 | Caseta | Revisar y dejar sin palomear las placas → "Detener y avisar a operaciones" | Pide confirmación; la salida queda detenida y a operaciones le llega "Salida detenida M-…: No coincide: placas" |
| 29.10 | Caseta | Intentar la salida detenida | No deja: "Salida detenida… Operaciones debe corregir o autorizar" |
| 29.11 | U1 | Detalle → "Ya corregí: revisar de nuevo" | A caseta le llega "Revisa de nuevo"; vuelve a quedar por revisar |
| 29.12 | U1 | Detalle → "Autorizar salida" con motivo | A caseta le llega "Salida autorizada"; caseta registra la salida |
| 29.13 | Caseta | Revisar un movimiento sin fotos | No se puede palomear; solo "Detener y avisar" (operaciones recibe "no ha subido las fotos") |
| 29.14 | U1 | Cambiar la caja o el tracto después de revisado | Caseta debe revisar de nuevo |
| 29.15 | Caseta | Menú → Revisión de documentos | Lista de salidas del día por revisar |
| 29.16 | Caseta | Salida de un trompo o de un movimiento que no sale de STX | No pide revisión |

**Vista simplificada**

| # | Usuario | Prueba | Esperado |
|---|---|---|---|
| 29.17 | U1 (PC) | Tablero → botón de vista → "Tabla (simplificada)" | Un renglón por movimiento: folio, fecha, tipo, estatus, cliente, origen, destino, caja, tracto, operador, línea y referencia; borde del color del estatus; lo que falta en rojo |
| 29.18 | U1 | Tocar un renglón | Abre el detalle |
| 29.19 | U1 | Salir y volver a entrar | Se queda la vista elegida (en ese equipo) |
| 29.20 | U1 (teléfono) | Vista tabla | Solo folio, tipo, estatus, caja y tracto |
| 29.21 | U4 | Mi tablero de servicio → vista tabla | Igual que en el tablero de cruces |

