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
- La OT **no** se termina sola: cuando todas sus tareas están aprobadas llega un aviso y taller la termina con *Terminar OT*, capturando el costo final. Liberarla avisa al despachador.
- Avisos push: OT autorizada o rechazada (a taller), OT por autorizar (a la directora), unidad liberada (a despachador y taller).

Pendiente para las siguientes partes de la Fase 1: cotizaciones y facturas (1B), conexión con caseta (1C), app de operadores (1D), avisos y reportes (1E).

### Instalar la Fase 1A en Supabase

1. **SQL Editor:** ejecuta `supabase/migrations/20261220000025_ordenes_trabajo.sql`.
2. Ejecuta también, en orden: `supabase/migrations/20261221000026_personal_taller.sql` (mecánicos sin app) `20261222000027_mecanico_solo_consulta.sql` (el usuario de mecánico solo consulta) `20261223000028_mecanico_sin_costos.sql` (sin costos ni tiempos para el mecánico) `20261224000029_correcciones_ot.sql` (autorización antes de trabajar, historial de tareas) y `20261225000030_terminar_ot.sql` (taller termina la OT con el costo final). Los usuarios mecánico que ya existían pasan a la lista de personal, ya ligados, con sus tareas y tiempos.
3. Genera el APK y la web nuevos (versión 1.9.5).
4. En la app, como jefe de taller o Alexis: *Personal de taller* → agrega a los mecánicos y ayudantes.

## Fase 2: diésel (versión 2.0.0)

La bomba Fill-Rite tiene dos contadores:

- **Pantalla de arriba:** los galones de *esta* carga. Se reinicia en cada carga.
- **Totalizador de abajo:** nunca se reinicia.

En cada carga se captura:

- la unidad (tractocamión) y el operador;
- el km del odómetro;
- los galones de la pantalla;
- el totalizador después de cargar;
- foto de la bomba, foto del odómetro y la firma del operador.

El sistema calcula solo:

- **Litros** = galones × 3.785.
- **Totalizador contra pantalla.** El totalizador de antes de la carga es el de después de la carga anterior. Si el totalizador avanzó más que los galones de la pantalla, **salió diésel sin registrar** entre una carga y otra. Se acepta una diferencia de 0.5 gal (configurable).
- **Rendimiento** = km recorridos desde el relleno anterior de esa unidad ÷ litros de hoy. El tanque se llena siempre completo. El primer relleno de cada unidad no tiene rendimiento.
- **Alertas:** rendimiento menor a 2.8 km/L o mayor a 4 km/L (configurables), o diésel sin registrar. La carga queda *por revisar* y llega un aviso a taller. Taller la marca como revisada con una nota.
- El folio sigue a las notas de papel: **D-6035** en adelante (configurable).
- El km de la unidad queda al día en su expediente.

Quién:

- **Captura:** jefe de taller, Alexis, la directora y el administrador. También cualquier guardia o usuario al que el administrador le active *Usuarios → (usuario) → Captura cargas de diésel*. El mecánico no captura.
- **Solo taller y administración** ven el rendimiento por unidad, el tanque y las pipas, marcan cargas como revisadas y anulan. Solo se anula la última carga, porque las siguientes dependen de su totalizador.
- **Pipas:** al registrar lo que entra al tanque (litros, precio, proveedor, factura), el tanque muestra cuánto *debería quedar*, y cada carga toma el precio de la última pipa para calcular su costo.
- Las fotos y la firma se borran después de 90 días (configurable) para cuidar el espacio del plan gratis. Los datos se quedan.
- La lista de cargas y el rendimiento se descargan en Excel desde la PC.

### Instalar la Fase 2 en Supabase

1. **SQL Editor:** ejecuta `supabase/migrations/20261226000031_diesel.sql`.
2. **Edge Functions → admin-usuarios:** pega el código nuevo de `supabase/functions/admin-usuarios/index.ts` y despliega (permite dar el módulo de diésel).
3. **Edge Functions → enviar-correo:** pega el código nuevo de `supabase/functions/enviar-correo/index.ts` y despliega (borra las fotos de diésel viejas).
4. Genera el APK y la web nuevos (versión 2.0.0).
5. Ejecuta también `supabase/migrations/20261227000032_diesel_tanque.sql` (versión 2.1.0: cambiar el totalizador y nivel del tanque).
6. Como administrador o directora: *Admin → Ajustes de taller → Totalizador de la bomba → Capturar* (el contador de abajo). Después, en la misma pantalla, la **capacidad del tanque** y el **mínimo** para pedir pipa.
7. En *Diésel → Tanque y pipas → Registrar medición*, mide una vez lo que hay en el tanque.
8. Si un guardia o el encargado de la bomba va a capturar: *Usuarios → (usuario) → Captura cargas de diésel*.

### Versión 2.1.0: totalizador y tanque

- **Cambiar el totalizador.** Solo el administrador o la directora, en *Ajustes de taller → Totalizador de la bomba → Cambiar*, con motivo. Sirve si se cambió o se reinició la bomba, o si se capturó mal. Pide confirmar y el botón se habilita después de 3 segundos. La siguiente carga se compara contra la lectura nueva, y el cambio queda en la auditoría.
- **Km.** La bomba solo mide galones. El km sale del tablero de la unidad: el inicial es el del último relleno de esa unidad y el final es el de hoy, al regresar del viaje.
- **Nivel del tanque (aproximado)** = última medición + pipas que entraron − cargas que salieron desde entonces. Se dibuja el tanque con su nivel, la línea del mínimo y los datos a un lado.
  - Necesita: la **capacidad** del tanque, una **medición** inicial y registrar **cada pipa**.
  - Al bajar del **mínimo** llega un aviso a taller para pedir pipa.
  - Conviene medir cada semana o con cada pipa. La diferencia entre lo medido y lo calculado muestra diésel que salió sin registrar (o un error al capturar).

### Versión 2.2.0: solo km y galones

El proceso en la bomba, como la nota de papel *Relleno de diésel*:

1. La unidad llega de viaje y se acerca a la bomba.
2. En la app: *Diésel → Relleno de diésel*. Se elige la unidad y el operador.
3. **Solo se teclean dos datos:** el **km final** (el tablero de la unidad) y los **galones** (la pantalla de la bomba).
4. El sistema llena el resto:
   - **Km inicial:** el km final del relleno anterior de esa unidad.
   - **Km recorridos:** km final − km inicial.
   - **Litros:** galones × 3.785.
   - **Odómetro inicial de la bomba:** el final del relleno anterior.
   - **Odómetro final:** inicial + galones. Si se teclea en *Verificar con el totalizador* (opcional), se compara contra la pantalla y avisa si salió diésel sin registrar.
   - **Rendimiento:** km recorridos ÷ litros.
5. Firma del operador. El encargado es el usuario que registra. Las fotos son opcionales.

Primer relleno de una unidad en el sistema: se puede teclear el km inicial (el km final de la última nota de papel) para que ese mismo relleno ya tenga rendimiento.

**Correo:** si el rendimiento sale abajo de 2.8 km/L (o arriba del máximo, o salió diésel sin registrar), además del aviso al teléfono de taller se manda un correo con los datos y las fotos.
- Se envía a los destinatarios marcados como **Diésel** en *Admin → Correos y avisos*.
- Cada correo se marca para *Caseta*, *Diésel* o ambos.

**Instalar:** ejecuta `supabase/migrations/20261228000033_diesel_captura_minima.sql`, vuelve a desplegar `enviar-correo` y genera el APK y la web 2.2.0.

### Versión 2.3.0: retención por rendimiento bajo

- El relleno **siempre se acepta**. Si el rendimiento sale **abajo del mínimo (2.8 km/L)**, la unidad queda **RETENIDA**.
- **Caseta:** en la salida, la unidad aparece con candado (*RETENIDA POR TALLER (diésel)*) y no se puede elegir. Aunque se teclee el número, el servidor rechaza la salida.
- **Liberar:** solo el jefe de taller, Alexis, la directora o el administrador, en *Diésel → Unidades retenidas → Liberar unidad*, con una nota (por qué se libera). El despachador no la libera.
- **Avisos:** al retener llega un aviso al teléfono de taller, la directora, el admin y caseta. El correo de diésel dice que quedó retenida. Al liberar, caseta y taller reciben un aviso de que ya puede salir.
- Si se anula el relleno que la retuvo, la retención se libera sola.
- En *Liberadas* queda el historial: quién liberó, cuándo y por qué.

**Instalar:** ejecuta `supabase/migrations/20261229000034_retencion_diesel.sql`, vuelve a desplegar `enviar-correo` y genera el APK y la web 2.3.0.

### Versión 2.4.0: Fase 1B (cotizaciones, facturas y fotos)

Dentro de cada OT aparecen tres tarjetas nuevas: **Cotizaciones**, **Facturas** y **Fotos**. Las dos primeras solo las ven taller, la directora y el admin.

**Cotizaciones**
- *Agregar*: proveedor (si no existe se da de alta), total, concepto, tarea opcional y el PDF o la foto de la cotización.
- Se marca con la casilla la cotización **elegida**. Si la OT está en diagnóstico, aparece el botón *Usar $X como costo estimado*.
- La directora las ve en la misma OT cuando le toca autorizar.

**Facturas**
- **Con XML (recomendado):** se elige el XML del CFDI y el sistema llena solo el proveedor (por RFC, y lo da de alta si es nuevo), el folio, la fecha, el subtotal, el IVA, el total, la moneda, el folio fiscal (UUID) y los conceptos. La misma factura no se puede registrar dos veces. Solo acepta facturas de ingreso (tipo I) timbradas.
- **Ticket sin XML:** proveedor, total y folio, o la foto del ticket.
- Se puede adjuntar el PDF o una foto, y ligarla a una tarea (la refacción de esa tarea).
- Al **terminar la OT**, el costo final se llena solo con lo facturado (se puede cambiar).
- *Quitar* una factura pide motivo y queda en el historial de la OT.

**Fotos**
- Antes, durante o después, con tarea y nota opcionales. Desde el teléfono, con cámara o galería (hasta 10 a la vez). En la web, eligiendo archivos.
- Se comprimen al subir y **se borran 180 días después de cerrar la OT**, para cuidar el espacio del plan gratis. Los PDF y los XML se conservan.
- El personal de taller con usuario de consulta puede ver las fotos.

**Facturas y gastos** (menú de Taller): facturas o cotizaciones de todas las OT en un periodo, total, los 5 proveedores con más gasto, búsqueda y Excel (en la web).

**Instalar:**
1. Ejecuta `supabase/migrations/20261230000035_documentos_ot.sql`. Crea el almacenamiento privado `taller` (PDF e imágenes de hasta 5 MB).
2. Vuelve a desplegar `enviar-correo` (borra las fotos viejas de las OT).
3. Genera el APK y la web 2.4.0.

### Versión 2.5.0: correcciones de la prueba de la 2.4

- **Diésel con rendimiento bajo:** mientras la unidad esté retenida, la carga no se marca como revisada ni se anula. El detalle de la carga muestra el aviso y el botón *Ir a unidades retenidas*. RH revisa con el operador y, cuando lo indique, taller libera la unidad con una nota. Al liberarla, la carga queda revisada con esa nota.
- **Cancelar OT:** botón rojo *Cancelar OT* visible en la OT abierta. No se borra: queda cancelada con su motivo y su historial.
- **OT de otras líneas:** en *Nueva OT → Otra línea* se elige la línea, tracto o caja, y el número. No se crea expediente ni se guarda km. La OT muestra *Servicio a [línea]* y una tarjeta de **Cobro** con el monto a cobrar y *Ya se cobró*, que se marca cuando la OT está terminada. En *Facturas y gastos → Por cobrar* salen todos los servicios pendientes de cobro y los cobrados del periodo, con Excel.
- **Editar cotizaciones y facturas:** lápiz en cada cotización y botón *Editar* en el detalle de la factura. De una factura con XML solo se cambian el concepto, la tarea, la nota y el archivo, porque los datos fiscales vienen del XML. Si el total de una cotización cambia, queda en el historial.
- **Adjuntar en la web:** el botón de elegir archivo (PDF, XML o foto) usa ahora el selector del navegador.

**Instalar:** ejecuta `supabase/migrations/20261231000036_correcciones_1b.sql` y genera el APK y la web 2.5.0. No cambia ninguna función del servidor.

### Versión 2.6.0: varias facturas a la vez y facturas tardías

- **Varias facturas de una vez:** en *Facturas → Agregar → Con XML* se pueden elegir varios XML y sus PDF al mismo tiempo. Cada PDF se junta con el XML del mismo nombre (por ejemplo `A981.xml` y `A981.pdf`). Antes de guardar se ve la lista con proveedor, folio y total de cada una, y el total a registrar. Las repetidas o con error se marcan en rojo y no se guardan. A cada una se le puede adjuntar el PDF a mano.
- **Solo PDF o ticket** (antes "Ticket sin XML"): proveedor y total a mano, con el PDF o la foto. El XML no es obligatorio. Tampoco el PDF: se puede agregar después con *Editar*.
- **Facturas después de terminar o liberar la OT:** el costo final se ajusta solo por la diferencia (sube al agregar, baja al quitar), y queda en el historial. Si pasa de lo autorizado, llega un aviso a la directora.

**Instalar:** ejecuta `supabase/migrations/20270101000037_factura_tardia.sql` y genera el APK y la web 2.6.0.

### Versión 2.7.0: Fase 1C (conexión con caseta) y 1E (avisos y reportes)

**Caseta y taller**
- Si al **entrar** una unidad de STX el guardia marca anomalías en la inspección, o daños en el intercambio, se abre sola una **solicitud de OT** (origen *caseta*) y taller recibe el aviso. Si la unidad ya tenía una OT abierta, la falla se anota en el historial de esa OT.
- Una unidad de STX con **OT abierta no puede salir** por caseta. Al guardia le aparece con candado: *"EN TALLER con la OT-… abierta"*.
- Si la unidad puede rodar mientras se repara (por ejemplo, espera una refacción), taller toca **Dejar salir** en la OT y escribe por qué. Caseta recibe el aviso.
- Al **liberar** la OT de una unidad que está dentro, caseta recibe el aviso *"🔓 Unidad … liberada"*.
- Las unidades de otras líneas no se bloquean.

**Avisos y reportes**
- Una OT con más de 30 días abierta (se cambia en *Ajustes de taller*) avisa una vez a taller, la directora y el admin.
- **Reportes de taller** (menú de taller), con rango de fechas y Excel en la web:
  - *Unidades*: OT, abiertas, gasto, facturado y días en taller. Toca una para ver su expediente.
  - *Mecánicos*: tareas terminadas, horas trabajadas, estimado contra real, pausas y la pausa más frecuente, veces regresada.
  - *Diésel por operador*: cargas, litros, km/L, rellenos bajos y retenciones.
- **Expediente de taller** de cada unidad (también desde *Unidades de STX*, icono de historial): todas sus OT con trabajos, costo, facturas y fotos, y su diésel.
- Capacidad del tanque de diésel: 25,000 L.

**Instalar:** ejecuta `supabase/migrations/20270102000038_caseta_taller_reportes.sql` y genera el APK y la web 2.7.0. No hay funciones que desplegar.

### Versión 2.8.0: patio, operadores, análisis y espacio

**Totalizador fuera**
- Se quitó el totalizador (odómetro de abajo de la bomba) de todo el sistema: captura, notas, Excel, tanque, ajustes y correo. Las lecturas guardadas se borraron y la auditoría ya no las muestra. La directora lo lleva en su propio sistema.
- Ahora se anula la **última carga de cada unidad** (antes, solo la última de todas).

**Unidades y patio**
- Al dar de alta una unidad, taller elige si **ya está en el patio**:
  - *Sí*: se abre la **entrada al patio de taller** (km, operador, fila/cajón; para caja, vacía o cargada). Queda en el inventario en vivo. Con *Entra directo a taller* se abre su OT y queda "En taller".
  - *No*: queda en el catálogo. Cuando llegue, el guardia le da entrada normal y caseta la reconoce (no se duplica).
- La misma pantalla está en *Unidades de STX → icono de entrada* y en el expediente de cada unidad que esté fuera.

**Solicitud de OT desde el inventario**
- En *Patio*, a una unidad de STX ya no se le pone "En taller" a mano: el despachador, el guardia o el admin tocan **Solicitar OT a taller** (falla, prioridad, si puede rodar).
- Taller recibe el aviso. En la OT toca **Aceptar solicitud** (la unidad pasa a "En taller" en el inventario y no sale hasta liberarla) o **Rechazar** (con motivo; quien la pidió recibe la respuesta).
- Al cerrar la OT (liberada o cancelada) la unidad regresa sola a "En patio". Las unidades de otras líneas siguen con el botón *Enviar a taller*.

**Operador asignado**
- Cada tracto puede tener su operador: *Unidad 017 - Fernando Alvarado*. Se asigna desde el expediente de la unidad (*Asignar / Cambiar*) o desde *Operadores* (*Asignar unidad*).
- Si la unidad entra a taller, se le da otra al operador y la anterior queda sin operador. Queda el historial de quién trajo cada unidad.
- El relleno de diésel, la entrada de taller y la OT ponen solos al operador asignado.

**Nueva OT**
- Se elige **Tracto o Caja** con su icono. La caja no lleva kilometraje y sus sistemas no incluyen motor ni cabina. Al buscar la unidad se ve su operador y si ya tiene una OT abierta.

**Análisis y gráficas** (menú de taller)
- *Resumen*: rendimiento de la flota, costo de diésel por km, disponibilidad de tractos, días promedio en taller, fallas, costo de mantenimiento, litros y rellenos bajos; **hallazgos** automáticos con qué atender primero; gráfica de rendimiento por mes y de costo por mes (diésel + mantenimiento).
- *Rendimiento*: mejores y peores unidades, km/L por unidad contra el mínimo y costo de diésel por km.
- *Fallas*: unidades que más fallan (y cada cuántos días), tractos sin fallas, fallas por sistema, días parada y costo por unidad.
- *Operadores*: mejores y por mejorar, km/L por operador y rellenos bajos.
- Periodo de 30 días a 1 año o fechas libres; Excel con todas las tablas.

**Fotos y archivos (plan gratis)**
- Las imágenes de facturas, cotizaciones y fotos de OT se reducen a 1600 px en JPG antes de subirse.
- Las fotos de OT guardan una **miniatura**; la lista descarga solo miniaturas y la foto completa se baja al abrirla. Las ligas se reutilizan una hora para no volver a descargar.
- *Ajustes de taller → Fotos y espacio*: días que se guardan las fotos de OT (después de cerrarla) y de diésel, y cuánto se ha usado de la base (500 MB) y de los archivos (1 GB).

**Instalar:** ejecuta en orden `supabase/migrations/20270103000039_taller_patio_operadores.sql`, `20270104000040_reportes_avanzados.sql` y `20270105000041_permiso_operador_de.sql`, despliega la función `enviar-correo` (correo de diésel sin totalizador y borrado de miniaturas) y genera el APK y la web 2.8.0.

### Versión 2.8.1: confirmar antes de guardar la carga

- Se quitó **Anular carga** de diésel: chocaba con la retención por rendimiento bajo.
- Antes de guardar, la app muestra el resumen (unidad, operador, km inicial y final, galones, litros y rendimiento) y pregunta **¿Todo está correcto?**. El botón *Sí, guardar* se habilita a los 3 segundos; *Corregir* regresa a la captura. Si el rendimiento sale bajo, avisa que la unidad quedará retenida.
- Las cargas que ya estaban anuladas se quedan así. Las pipas sí se pueden anular.

**Instalar:** ejecuta `supabase/migrations/20270106000042_sin_anular_cargas.sql` y genera el APK y la web 2.8.1.

### Versión 2.9.0: caseta ⇄ taller para todas las unidades, documentos y entrada con fecha

**Caseta ⇄ taller**
- *Solicitar OT a taller* aparece en **todas** las unidades del Patio (antes solo en las de STX). Lo usan el despachador y el guardia.
- Las anomalías al entrar (llantas, daños, puntos CTPAT) abren la solicitud de OT para cualquier unidad.
- Si la unidad es de otra línea (por ejemplo KIRCHOFF), la OT queda como **servicio a esa línea** y el aviso a taller dice la línea.
- Al aceptar, la unidad queda *En taller* y no sale hasta que taller la libere o permita la salida. Una solicitud que taller todavía no acepta bloquea la salida solo de unidades del grupo.

**Líneas del grupo**: STX, MILLENNIAL y JIGSAW (*Ajustes de taller › Caseta*). Sus unidades son de casa aunque las registre el guardia: expediente, diésel y OT sin cobro. Si el guardia elige otra línea del grupo, caseta usa la unidad que ya dio de alta taller.

**Operadores**: tipo (permisionario, nacional, B1, transfer), línea, RFC, dirección y teléfono. Licencia y examen médico con vigencia; B1 y transfer además visa, FAST y gafete ANAM con vigencia. La lista marca lo vencido, por vencer o sin fecha. Los permisionarios no necesitan número de empleado.

**Unidades**: línea y servicio (nacional o B1/transfer). Nacional pide aseguranza MX (póliza, aseguradora y vigencia). B1/transfer además aseguranza USA y TAG Puente Colombia, Laredo Expo, Laredo Impo y ANAM. El expediente muestra los que faltan.

**Entrada de taller**: se elige la fecha y hora en que entró (hasta un año atrás). Los días en patio y la OT cuentan desde esa fecha. La sección *Entró con fallas* abre la OT.

**Reporte avanzado**: los rellenos con rendimiento imposible (más del máximo de ajustes o menos de 0.5 km/L) ya no entran en los promedios; el costo por km usa solo los km con precio de diésel; la disponibilidad queda entre 0 y 100 %; las OT con salida permitida no cuentan como días parados. Los hallazgos avisan de rellenos dudosos y sin precio.

**Instalar:** ejecuta `supabase/migrations/20270107000043_lineas_documentos_entrada.sql` y genera el APK y la web 2.9.0. Después revisa en *Ajustes de taller › Caseta* que las líneas del grupo sean las correctas.

### Versión 2.10.0: listas de caseta y el guardia decide si va a taller

**Patio**: la OT de cada unidad se ve en la lista (*solicitud a taller*, *en taller*, *rechazada/cancelada por taller*) y en el filtro *Con OT o anomalía*. Si taller rechaza o cancela, la ficha sigue mostrando la OT, la falla y el motivo mientras la unidad esté dentro.

**OT**: *Cancelar la OT* está en el menú de los 3 puntos. Mientras está en solicitud aparece deshabilitado: primero se acepta o se rechaza.

**Entradas y salidas**
- *Operador*: solo los que registró taller (nacional, B1, transfer, permisionario). Si no está, se escribe el nombre: va de paso y no se guarda en el catálogo.
- *Número de caja o tracto* (entrada): el botón de lista muestra las unidades que registró taller; al elegir o escribir una registrada se llena su línea (y en el tracto, su operador asignado). Si no está, se escribe a mano. La salida sigue mostrando todo lo que está dentro del patio.
- *Línea* y *Empresa transportista*: solo las que elige el administrador en *Ajustes de taller › Caseta › Líneas en la lista de caseta*, más **OTRA** para escribirla a mano en ese registro.
- Si hay anomalías, antes de enviar pregunta **¿Enviar reporte a taller?** Sí: solicitud de OT. No: solo el correo, como siempre.

**Incidencias**: con *Falla mecánica*, al enviar pregunta si va a taller. Sí: elige la unidad, abre la misma solicitud que usa el despachador y además manda el correo. No: solo el correo.

**Instalar:** ejecuta `supabase/migrations/20270108000044_caseta_listas_preguntar_taller.sql`, genera el APK y la web 2.10.0 y elige en *Ajustes de taller › Caseta* las líneas que verá el guardia (al principio están STX, MILLENNIAL y JIGSAW).

### Versión 2.11.0: líneas de caseta en taller y quién autoriza la reparación

**Líneas de caseta** (menú de taller): cada línea va en un grupo. Al tocarla se cambia de grupo o de nombre; con *Agregar línea* se da de alta una nueva o un permisionario.
- *Propias*: viaje propio, taller decide la reparación. La línea principal (STX) siempre es propia.
- *Excepciones*: aparecen en caseta; la reparación la autoriza su línea (al principio MILLENNIAL y JIGSAW).
- *Permisionarios*: aparecen en caseta en su propio grupo; la reparación la autoriza el permisionario.
- *No aparecen*: el guardia las escribe a mano con «OTRA».

Esto vale para la empresa transportista y para la línea dueña de la caja. Ya no existe el campo *Línea de STX* en Ajustes.

**Unidades**: solo las que da de alta taller aparecen en las listas. Las que se habían marcado solas al pasar por caseta (sin datos ni documentos) se quitaron. En el expediente, *⋮ › Quitar de la lista* saca una unidad que no interesa (su historial se conserva).

**Anomalías en entradas y salidas**: si el registro queda por autorizar, el guardia ya no pregunta. Al autorizar, el despachador ve las fallas y decide *¿Enviar reporte a taller?*. Si solo hay daños o llantas del intercambio (no necesita autorización), pregunta el guardia.

**Quién autoriza en taller**: cuenta la línea transportista del viaje. Si es propia, taller acepta como siempre. Si es otra, la OT lo indica y para aceptar la solicitud se anota quién de esa línea autorizó.

**Instalar:** ejecuta `supabase/migrations/20270109000045_lineas_taller_autoriza_linea.sql`, instala la app 2.11.0 y revisa en *Líneas de caseta* los grupos.

### Versión 2.11.1: número tecleado y línea fija

- En la entrada, al teclear el número de caja o tracto salen abajo las unidades registradas parecidas (puede haber varias con el mismo número en distintas líneas). Solo si el guardia toca una se toma como registrada: su línea queda fija con candado (en el tracto, también la transportista) y se llena su operador asignado.
- Si no toca ninguna, es de paso aunque tenga el mismo número, y la línea se elige libre. Al cambiar el número se suelta la registrada.
- Expediente de unidad: botón *Editar* visible en el recuadro Datos; si algo falla al abrir o guardar, sale el mensaje del error.

### Versión 2.12.0: panel de taller, flota, baja formal y reportes de diésel

Migración `20270110000046_panel_flota_baja_diesel.sql`.

- **Panel de taller** (menú Taller, arriba): cifras de unidades en taller, taller externo, solicitudes,
  por autorizar, espera de refacción, por liberar, retenidas por diésel y tractos disponibles; lista de
  **lo más urgente** (urgente, no puede rodar, espera autorización, solicitud sin responder, terminada sin
  liberar, muchos días); **unidades en taller** con mecánico trabajando y avance de tareas; pendientes
  (tareas por revisar o sin asignar, tractos sin operador, documentos, rellenos por revisar, gasto del mes,
  tanque). RPC `panel_taller()`.
- **Unidades y asignaciones**: todas las unidades registradas con su operador asignado y si están
  **en taller**, **en taller externo** o **libres**; filtros, búsqueda y Excel (web). RPC `flota_taller()`.
- **Baja formal**: botón visible al final del expediente. Pide tipo (venta, siniestro, robo, chatarra,
  devolución, otro), fecha (no futura) y detalle. No se permite con OT abierta. Suelta al operador asignado,
  libera la retención de diésel y la unidad sale de caseta, diésel, flota y OT. Se puede reactivar.
  `baja_unidad(p_id, p_motivo, p_tipo, p_fecha)`; columna `unidades.baja_tipo`.
- **Reportes de diésel** (menú Diésel): resumen del periodo (pipas, litros entrados y cargados, costo,
  rendimiento, costo por km, rellenos bajos, retenciones) con gráfica por día; pipas y total por proveedor;
  todos los rellenos; por unidad (con costo por km) y por operador. Excel con una hoja por sección.
  RPC `reporte_diesel(p_desde, p_hasta)`.

### Versión 2.12.1: panel en la pantalla principal de taller

- La tarjeta de arriba de la sección **Taller** ahora es el panel: en taller, taller externo, solicitudes,
  por autorizar, por liberar, retenidas por diésel, tractos disponibles y las 3 OT más urgentes (tocar una
  abre la OT; tocar la tarjeta abre el panel completo). Solo la ven admin, dirección y taller.
- Se quitó la opción "Panel de taller" del menú (ya está arriba).
- Los conteos de flota (tractos y cajas) quedan en **Unidades y asignaciones**, que además filtra
  *Con documentos pendientes*.
- Los documentos (vencidos, por vencer y faltantes) quedan en **Unidades de STX**, con el filtro
  *Solo unidades con pendientes*.

### Versión 2.13.0: Fase 3, Preventivo

Migración `20270111000047_preventivo.sql`. Solo lo ve taller (admin, dirección y taller); caseta no ve nada.

- **Plan de servicios** (Preventivo › ícono de lista): cada servicio vence por km o por días, lo que pase
  primero. Viene cargado un plan típico (se puede editar, pausar o agregar):
  - Tractos: servicio de motor 25,000 km/120 d, engrasado 10,000 km/30 d, frenos 25,000 km/90 d,
    filtro de aire 50,000 km/180 d, llantas 50,000 km/180 d, eléctrico 60,000 km/180 d,
    anticongelante 100,000 km/365 d, transmisión y diferenciales 150,000 km/365 d.
  - Cajas (solo días): engrasado 30, luces y conexiones 30, frenos 90, puertas y sellos 90,
    piso/paredes/techo 180, mazas y baleros 365.
- **Aviso**: "por vencer" a 2,000 km o 7 días (se cambia en el plan). Al vencer, taller recibe una
  notificación (una por unidad hasta que se haga el servicio).
- **Por unidad** (Preventivo › unidad, o Expediente › Preventivo): estado de cada servicio (al día, por
  vencer, vencido, en OT, sin dato, no aplica), último servicio, próximo y cuánto falta. Se captura cuándo
  se hizo cada uno o **Empezar a contar desde hoy** si no se sabe. Un servicio puede marcarse *No aplica*.
- **OT preventiva**: marcar servicios y tocar *Abrir OT preventiva*. Se crea con tipo preventiva,
  prioridad programada y las tareas de cada servicio; si la unidad ya tiene OT abierta, se agregan ahí.
  Al **terminar** la OT se reinicia el contador con su km y fecha, y queda si salió a tiempo o tarde.
- El km se actualiza solo con los rellenos de diésel y las OT.
- **Panel de taller** y tarjeta de inicio: servicios vencidos y unidades sin preventivo capturado.
  **Unidades y asignaciones**: etiqueta y filtro *Con servicio vencido*.
- **Cumplimiento** (Preventivo › ícono de gráfica): servicios hechos a tiempo y tarde, vencidos hoy, y
  preventivo contra correctivo (OT, costo y días).
- RPCs: `servicios_preventivos_lista`, `guardar_servicio_preventivo`, `guardar_aviso_preventivo`,
  `registrar_servicio_hecho`, `aplica_servicio`, `iniciar_preventivo`, `ot_preventiva`,
  `preventivo_unidades`, `preventivo_de_unidad`, `reporte_preventivo`.

### Versión 2.14.0: Fase 4, Inventario de refacciones

Migración `20270112000048_inventario.sql`. Lo manejan taller y admin (jefe de taller y Alexis). Caseta,
despachador y mecánicos no lo ven.

- **Catálogo** (Taller › Inventario de refacciones › Nueva refacción): número de parte o clave (no se
  repite), descripción, categoría, se cuenta por (pieza, litro, galón, metro, juego, kit, cubeta, tambo),
  aplica a tracto/caja/ambos, marca, ubicación en el almacén, mínimo, máximo, proveedor habitual y notas.
  Al dar de alta se puede poner lo que ya hay y su costo. Las refacciones se dan de alta una por una; la
  carga por Excel queda para el final del proyecto.
- **Entrada (compra)**: cantidad, costo unitario sin IVA, proveedor y factura. Recalcula el **costo
  promedio**.
- **Salida**: a una OT (desde la refacción o desde la OT con *Sacar*) o de uso general con motivo. Sale al
  costo promedio. No deja sacar más de lo que hay.
- **Devolución**: desde la OT, lo que no se usó regresa al almacén (no más de lo que se dio a esa OT).
- **Ajuste por conteo**: se escribe lo que se contó y el motivo; queda la diferencia en el kárdex.
- **Kárdex** por refacción: cada movimiento con fecha, quién, OT y unidad, costo y existencia.
- **Aviso**: al llegar al mínimo taller recibe una notificación (una vez, hasta que se surta).
- **En la OT**: sección *Refacciones del almacén* con su total. Al terminar la OT el costo final sugerido
  suma facturas + refacciones. Si la OT ya estaba terminada, cada salida o devolución ajusta el costo
  final, queda en el historial y avisa a la directora si pasa de lo autorizado.
- **Panel de taller**: *Refacciones por surtir*.
- **Reportes**: valor del almacén, compras, consumo y ajustes del periodo, por comprar (cuánto pedir para
  llegar al máximo), consumo por unidad, las más usadas y sin movimiento en 90 días. Excel del almacén
  en la web.
- RPCs: `guardar_refaccion`, `entrada_refaccion`, `salida_refaccion`, `devolver_refaccion`,
  `ajustar_refaccion`, `inventario_lista`, `kardex_refaccion`, `refacciones_de_ot`, `reporte_inventario`.

### Versión 2.15.0: Inventario como sección propia

Migración `20270113000049_inventario_seccion.sql`. El inventario sale de Taller y tiene su propia sección
**Inventario** (como Diésel), visible para taller y admin.

- **Panel del almacén** en la pantalla principal de la sección: valor del almacén, agotadas, en mínimo,
  consumo y compras del mes, refacciones sin contar en 30 días, faltante por conteo del mes, lo que hay
  que surtir, últimos movimientos y las unidades que más consumen. Cada cifra abre su pantalla.
- **Existencias**: catálogo, ficha con kárdex, alta y edición (lo que ya había).
- **Entrada de compra**: una factura con varias refacciones; un solo folio **E-**. Si un renglón está mal
  no se guarda nada y dice cuál.
- **Vale de salida**: varias refacciones a una OT (o uso general con motivo) y **quién recibe** (de la lista
  de personal de taller, porque los mecánicos no tienen teléfono); folio **S-**. Desde la OT, *Sacar*
  abre el vale ya con la OT puesta.
- **Conteo físico**: por ubicación o solo las que no se cuentan hace 30 días; se escribe lo contado y
  solo se ajusta lo que tiene diferencia (folio **A-**), con el valor del faltante o sobrante.
- **Por comprar**: lo que está en el mínimo, agrupado por proveedor, con cuánto pedir y costo estimado;
  Excel en la web.
- **Movimientos**: todos los movimientos del periodo con folio, filtros y búsqueda; Excel en la web.
- **Reportes de inventario**: pestañas Resumen (cifras, gráfica compras contra consumo por día, consumo
  por categoría), Por unidad, Refacciones (más usadas y sin movimiento), Compras por proveedor, Ajustes y
  Por comprar. Excel con todas las hojas.
- RPCs nuevas: `entrada_compra`, `salida_vale`, `conteo_inventario`, `movimientos_inventario`,
  `panel_inventario`. `reporte_inventario`, `kardex_refaccion` e `inventario_lista` traen más datos.

### Versión 2.16.0: facturas de OT y almacén sin contar doble

Migración `20270114000050_facturas_almacen.sql`. Una factura se captura **una sola vez**:

- **Compra para una reparación**: la factura (XML) va en la OT, como siempre. En su detalle,
  *Mandar al almacén* lista los conceptos: se marca lo que sobró o se compró de más, cuántos de la
  factura y a qué refacción entran (si la clave coincide ya viene sugerida; también se puede dar de alta
  ahí). Entra al almacén a su costo sin IVA y la OT baja ese concepto con su parte de IVA. En
  *Refacciones del almacén* de la OT sale en verde como descuento. Si fue un error, *Regresar* lo saca
  del almacén mientras no se haya usado. Una factura con conceptos en el almacén no se puede quitar.
- **Compra para tener en stock**: *Entrada de compra* acepta el XML. Llena proveedor (lo da de alta si
  no existe), folio y renglones con costo sin IVA. Los conceptos sin refacción se ligan (*Elegir* o
  *Nueva*); los que se dejan así (flete, mano de obra) no entran al almacén. El sistema **aprende** qué
  refacción es cada clave de cada proveedor (y la equivalencia, p. ej. 1 cubeta = 19 litros) y la
  sugiere la siguiente vez.
- **Candado**: el mismo folio fiscal no se registra en una OT y en una entrada de compra; dice dónde está.
- Tablas nuevas: `inventario_facturas` (XML de las entradas de compra) y `refaccion_equivalencias`.
  `inventario_movimientos` gana `documento_id`, `concepto` e `importe_ot`.
- RPCs nuevas: `sugerir_refacciones`, `almacen_de_factura`, `factura_al_almacen`, `regresar_del_almacen`,
  `xml_factura_compra`. Cambian `entrada_compra` (XML), `leer_cfdi` (descuento por concepto y candado),
  `documentos_ot` (`al_almacen`, `con_conceptos`) y `refacciones_de_ot` (renglones de origen factura).

### Versión 2.16.1: flete repartido en el costo

- En *Entrada de compra* con XML, los conceptos sin refacción tienen una casilla para **repartir su importe
  en el costo de las piezas**, en proporción a su importe. Se marcan solos los que parecen flete, envío,
  paquetería, maniobras, traslado o seguro; las refacciones sin ligar no se marcan. Cada renglón muestra
  "Con lo repartido: $…" y la nota del movimiento dice cuánto se repartió y de qué.
- La tarjeta de conceptos sin refacción (y la de conceptos ya en el almacén) se lee bien en modo oscuro.
- XML de prueba con un proveedor ficticio en `docs/pruebas-xml`.

### Versión 2.16.2: un solo cuadro y servicios fuera del almacén

Migración `20270115000051_conceptos_servicio.sql`.

- *Mandar al almacén* (factura de OT): un solo cuadro, "Cuántas van al almacén", cuando la factura y el almacén
  cuentan igual. El segundo cuadro ("Entran al almacén") sale solo si cuentan distinto (cubeta → litros,
  caja → piezas, o una equivalencia ya aprendida), o si se toca "¿En el almacén se cuenta distinto?". Debajo
  dice cuántas van al almacén y cuántas se quedan en la OT.
- Los **servicios** (mano de obra, flete, maniobras) salen en gris, "Servicio: se queda en la OT", y no se
  pueden mandar al almacén; el servidor también lo impide. Se reconocen por la clave SAT del concepto
  (70 en adelante), la clave de unidad E48/ACT, la unidad "SERVICIO" o la descripción.
- `leer_cfdi` guarda `clave_sat` y `clave_unidad` de cada concepto; `sugerir_refacciones` regresa `es_servicio`.
- En *Entrada de compra* los servicios no tienen "Elegir/Nueva" y se marcan solos para repartirse en el costo.

### Versión 2.17.0: reporte de falla del operador y revisión de llantas

Migración `20270116000052_reporte_operador_llantas.sql`.

**Reporte de falla del operador (sin cuenta)**
- Link del panel web: `https://<tu-panel>/?reportar`. El operador lo guarda en sus marcadores o escanea el QR.
  También hay un botón "¿Eres operador? Reportar una falla" debajo de *Entrar*.
- Pantalla sencilla: tracto o caja y número, nombre y teléfono (10 dígitos), qué falla (botones por sistema),
  descripción, si puede rodar y hasta 3 fotos opcionales. Al enviar ve el folio.
- **Solo unidades en el patio STX**: la unidad debe estar registrada dentro (patio o taller) en la caseta.
  Si está fuera, dice que el reporte se hace con la unidad en el patio o que llame a despacho.
- Si el teléfono es de un operador dado de alta, la OT dice "operador registrado"; si no, "no registrado".
- Crea una **solicitud de OT** (origen operador; urgente si no puede rodar) o, si la unidad ya tiene OT abierta,
  se agrega al historial de esa OT. Aviso a taller (🚨 si no puede rodar).
- Contra abuso: 3 reportes por unidad por hora, 6 por teléfono al día, 40 al día en total. Sin cuenta no se puede
  leer nada; las fotos van a un bucket privado que solo ve taller.
- *Taller › Link para operadores*: link, QR para imprimir, copiar link, encender/apagar los reportes y los últimos 50.
  En la app Android el link sale si se compila con `PANEL_URL` en `config.json`; en el panel web sale siempre.
- RPCs: `reportar_falla` (anon), `reportes_operador_activo` (anon), `activar_reportes_operador`, `reportes_operador_lista`.
  Tabla `reportes_operador`. Política de Storage `reportes_subir` (solo `reportes/<uuid>.jpg`).

**Revisión de llantas (Preventivo)**
- Servicio nuevo "Revisión de llantas" cada 30 días para tractos y cajas (no se controla cada llanta).
- En el preventivo de la unidad, "Registrar revisión": por eje (tracto: Dirección, Tracción 1, Tracción 2;
  caja: Eje 1, Eje 2) Bien / Regular / Cambiar, con presión y dibujo opcionales, km y nota.
- Lo marcado "Cambiar" abre una OT de Llantas (o se agrega a la OT abierta) con una tarea por eje.
- La revisión reinicia el contador del servicio y queda en "Revisiones de llantas" de la unidad.
- RPCs: `registrar_revision_llantas`, `revisiones_llantas_de`; `preventivo_de_unidad` regresa
  `llantas_servicio_id` y `revisiones_llantas`. Tabla `revisiones_llantas`; `servicios_preventivos.clave`.

### Versión 2.18.0: varias fallas en un mismo reporte

Migración `20270117000053_varias_fallas.sql`.

- Al reportar a taller se pueden poner **varias fallas** (hasta 10), cada una con su sistema (opcional) y su
  descripción, con el botón "Agregar otra falla". Aplica en:
  - el link del operador;
  - *Solicitar OT a taller* / *Reportar otra falla a taller* desde el patio (despacho);
  - la incidencia de falla mecánica que se manda a taller (guardia);
  - *Nueva orden de trabajo* y *Entrada de taller* (taller).
- La OT guarda cada falla en la lista **Fallas reportadas**, con quién la reportó y cuándo. Lo que se reporta
  después (otro guardia, el operador, despacho) se agrega a la misma lista como falla 2, 3…
- En el detalle de la OT, taller pasa cada falla a tarea (o "Todas a tareas"); la falla queda marcada como tarea.
- La OT sigue teniendo su texto de falla (todas numeradas) y el sistema de la primera, así que listas, PDF y
  reportes siguen funcionando. Las OT anteriores tienen su falla como la primera de la lista.
- Tabla `ot_fallas`. Las funciones `solicitar_ot`, `crear_ot`, `entrada_taller` y `reportar_falla` aceptan
  `fallas: [{sistema, falla}]` (siguen aceptando `falla` y `sistema`). RPC nueva `fallas_a_tareas`.

### Versión 2.18.1: gráficas por falla

Migración `20270118000054_graficas_por_falla.sql`.

- *Análisis y gráficas › Fallas por sistema* (y la hoja "Sistemas" del Excel) cuenta **cada falla** de la OT en su
  sistema, no solo la primera. Las fallas sin sistema salen en "Sin clasificar".
- El costo de una OT terminada se reparte en partes iguales entre sus fallas, así la suma por sistema sigue dando
  el costo total de las correctivas.
- "Última" falla de cada unidad toma el sistema de la falla más reciente reportada.
- Los conteos de OT, fallas por unidad y días entre fallas siguen contando visitas a taller (una por OT).

### Versión 2.19.0: Fase 6, panel de taller pulido y costo por unidad

Migración `20270119000055_panel_costos.sql`.

**Panel de taller**
- Cifra nueva **Reportes de operadores (24 h)**; al tocarla abre *Link para operadores*.
- *En taller* y *Por liberar* abren las órdenes; *En taller* dice cuántas llevan más días que el aviso de ajustes.
- **Últimos reportes de operadores** (los 5 más recientes de la semana); al tocar uno abre su OT.
- En pendientes: **Fallas reportadas sin pasar a tarea** y **Revisiones de llantas pendientes** (vencidas o nunca hechas).
- Solo admin y directora: **Costo variable del mes** (total, diésel, mantenimiento, costo por km) y las 5 unidades
  que más cuestan, con el botón *Ver costo por unidad*.

**Costo por unidad** (admin y directora; *Taller › Costo por unidad* o desde el panel)
- Periodo: este mes, mes pasado, últimos 3 meses o este año. Tractos y cajas por separado; ordenar por mayor costo,
  costo por km, mantenimiento o km.
- **Diésel**: litros cargados en el patio × precio de la pipa (las cargas sin precio no suman y se avisa cuántas).
  **Km** y km/L solo con rellenos de rendimiento creíble.
- **Mantenimiento**: costo final de las OT terminadas en el periodo (correctivo y preventivo).
- Costo total, costo por km, resumen por mes y descarga a Excel.
- Solo costos variables: no incluye viajes, nómina ni gastos fijos.
- RPC `costo_por_unidad(desde, hasta)`; `panel_taller` suma `reportes_operador_hoy`, `fallas_sin_tarea`,
  `llantas_vencidas`, `ot_muchos_dias`, `reportes_operador` y `costos` (este último solo para admin y directora).

### Versión 2.19.1: reporte de diésel con el formato de la hoja de control

Migración `20270120000056_reporte_diesel_semana.sql`.

- *Reportes de diésel › Rellenos* usa las columnas de la hoja de control: **Km inicial, Km final, Distancia, Litros,
  Rendimiento, Semana, Camión, Millas, Total del diésel y Fecha de relleno** (con los mismos colores de
  encabezado), más precio por litro, operador, folio y alertas.
- Filtro **por camión**, renglón de **TOTAL** (distancia, millas, litros, rendimiento ponderado y costo) y tabla
  **Por semana** (semana del año, como en la hoja).
- Rendimiento en verde si llega al mínimo de ajustes, en rojo si no. Millas = km × 0.6214.
- El Excel trae la hoja "Rellenos" con ese formato y colores, con totales, y la hoja "Por semana"; las demás hojas
  siguen igual.
- No incluye la columna Utilidad: necesita los ingresos de los viajes, que no están en el sistema.

### Versión 2.20.0: reportes de taller completos

Migración `20270121000057_reporte_taller_completo.sql`.

- **Por OT** (vista nueva, la primera): una fila por OT del periodo con folio, fecha, unidad, línea, tipo
  (correctiva/preventiva), origen, prioridad, estado, fallas y sistemas, diagnóstico, trabajo realizado, mecánicos,
  tareas hechas/total, horas de mecánico, km, taller externo, costo estimado, refacciones de almacén, externo y
  otros, costo final, facturado, cobro, fechas de terminada y liberada, y días en taller. Al tocarla abre la OT.
- **Unidades**: suma correctivas, preventivas, urgentes, fallas, sistema que más falla, refacciones, externo y otros,
  costo promedio por OT, cobrado, horas de mecánico, km actual, línea y última OT. Los días en taller ahora cuentan
  solo los del periodo.
- **Mecánicos**: suma OT atendidas, unidades, tareas pendientes hoy, horas por tarea y eficiencia
  (horas estimadas ÷ reales).
- Periodos rápidos (este mes, mes pasado, 3 meses, este año), búsqueda, filtro tractos/cajas y abiertas/cerradas,
  totales arriba y Excel con todas las columnas.
- *Refacciones* = lo que salió del almacén a la OT; *Externo y otros* = el resto del costo final (facturas de taller
  externo, servicios).
- RPC nueva `reporte_taller_ordenes(desde, hasta)`; `reporte_taller_unidades` y `reporte_taller_mecanicos` con más
  campos y horario de Matamoros.

### Versión 2.21.0: reporte de inventario completo

Migración `20270122000058_reporte_inventario_completo.sql` (reescribe `reporte_inventario` completa; se puede correr
más de una vez).

- **Existencias** (pestaña nueva): todas las refacciones con clave, descripción, categoría, marca, ubicación, hay,
  mínimo, máximo, estado (agotada, en mínimo, sobre el máximo, bien), costo promedio, último costo, valor, lo que
  salió y entró en el periodo, **días que alcanza** con el consumo del periodo, última salida, último conteo y
  proveedor. Búsqueda y filtro por estado.
- **Movimientos** (pestaña nueva, kardex): cada entrada, salida, devolución y ajuste del periodo con folio,
  cantidad, costo, importe, cuánto quedó, OT, unidad, proveedor, factura, quién recibió, motivo y quién registró.
  Búsqueda y filtro por tipo.
- **Por unidad**: renglones, refacciones distintas, las 3 principales y última salida; debajo, consumo **por OT**.
- **Compras**: además de por proveedor, cada compra por folio con factura, renglones e importe.
- **Resumen**: refacciones sobre el máximo, dinero parado (90 días sin salida) y valor del almacén por categoría.
- Periodos rápidos: mes pasado y este año. El Excel trae todas las hojas nuevas con encabezados.
