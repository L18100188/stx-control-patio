-- =====================================================================
-- STX Control de Patio — Esquema base
-- Tipos, catálogos, operaciones, inspecciones, accesos y auditoría.
--
-- Principios:
--   * Los movimientos son eventos: nunca se actualizan ni se borran.
--   * El estado actual de cada unidad se calcula en el servidor.
--   * Los IDs (UUID) se generan en el teléfono para evitar duplicados.
--   * Las escrituras de operación pasan por funciones (RPC), no directo a tablas.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- Tipos
-- ---------------------------------------------------------------------
create type rol_usuario         as enum ('admin', 'despachador', 'caseta', 'consulta');
create type tipo_unidad         as enum ('caja', 'tractocamion');
create type condicion_caja      as enum ('cargada', 'vacia', 'no_especificada');
create type ubicacion_unidad    as enum ('patio', 'fuera', 'taller');
create type situacion_operativa as enum ('disponible', 'en_operacion', 'retenida');
create type tipo_movimiento     as enum ('entrada', 'salida', 'cambio_ubicacion', 'actualizacion');
create type tipo_operacion      as enum ('caja', 'trompo');  -- caja: con o sin tractocamión
create type estado_movimiento   as enum ('confirmado', 'pendiente_autorizacion', 'conflicto', 'descartado');
create type resultado_punto     as enum ('correcto', 'anomalia', 'no_aplica');
create type tipo_sello          as enum ('botella', 'plastico');
create type condicion_sello     as enum ('integro', 'danado', 'violado', 'sin_sello');
create type elemento_inspeccion as enum ('tractocamion', 'caja');
create type tipo_acceso         as enum ('empleado', 'visitante', 'vehiculo_particular');
create type sentido_acceso      as enum ('entrada', 'salida');

-- ---------------------------------------------------------------------
-- Administración
-- ---------------------------------------------------------------------
create table perfiles (
  id              uuid primary key references auth.users (id) on delete restrict,
  nombre          text not null check (length(trim(nombre)) > 0),
  rol             rol_usuario not null default 'consulta',
  puede_autorizar boolean not null default false,  -- autorizar anomalías (admin siempre puede)
  activo          boolean not null default true,
  creado_en       timestamptz not null default now()
);

create table dispositivos (
  id          uuid primary key default gen_random_uuid(),
  nombre      text not null,
  autorizado  boolean not null default true,
  creado_en   timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Catálogos
-- ---------------------------------------------------------------------
create table clientes (
  id         uuid primary key default gen_random_uuid(),
  nombre     text not null check (length(trim(nombre)) > 0),
  es_interno boolean not null default false,       -- INTERNO STX
  activo     boolean not null default true,
  creado_en  timestamptz not null default now()
);
create unique index clientes_nombre_uq on clientes (upper(trim(nombre)));

-- Empresas transportistas / líneas
create table empresas (
  id        uuid primary key default gen_random_uuid(),
  nombre    text not null check (length(trim(nombre)) > 0),
  activo    boolean not null default true,
  creado_en timestamptz not null default now()
);
create unique index empresas_nombre_uq on empresas (upper(trim(nombre)));

create table operadores (
  id         uuid primary key default gen_random_uuid(),
  nombre     text not null check (length(trim(nombre)) > 0),
  empresa_id uuid references empresas (id),
  activo     boolean not null default true,
  creado_en  timestamptz not null default now()
);

create table empleados (
  id              uuid primary key default gen_random_uuid(),
  nombre          text not null check (length(trim(nombre)) > 0),
  numero_empleado text,
  departamento    text,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now()
);
create unique index empleados_numero_uq on empleados (numero_empleado) where numero_empleado is not null;

-- Cajas y tractocamiones. numero = número de caja o número económico.
create table unidades (
  id         uuid primary key default gen_random_uuid(),
  tipo       tipo_unidad not null,
  numero     text not null check (length(trim(numero)) > 0),
  empresa_id uuid references empresas (id),
  creado_en  timestamptz not null default now()
);
create unique index unidades_tipo_numero_uq on unidades (tipo, upper(trim(numero)));

-- ---------------------------------------------------------------------
-- Plantillas de inspección (checklists)
-- ---------------------------------------------------------------------
create table plantillas_inspeccion (
  id       uuid primary key default gen_random_uuid(),
  codigo   text not null unique,              -- 'tractocamion_7', 'caja_10'
  nombre   text not null,
  elemento elemento_inspeccion not null,
  activa   boolean not null default true
);

create table plantilla_puntos (
  id           uuid primary key default gen_random_uuid(),
  plantilla_id uuid not null references plantillas_inspeccion (id),
  orden        int  not null,
  descripcion  text not null,
  unique (plantilla_id, orden)
);

-- ---------------------------------------------------------------------
-- Operaciones de unidades (eventos)
-- ---------------------------------------------------------------------
create table movimientos (
  id                uuid primary key,                     -- generado en el teléfono
  tipo_movimiento   tipo_movimiento not null,
  tipo_operacion    tipo_operacion,                       -- null en cambio_ubicacion / actualizacion
  caja_id           uuid references unidades (id),
  tractocamion_id   uuid references unidades (id),
  operador_id       uuid references operadores (id),
  empresa_id        uuid references empresas (id),
  cliente_id        uuid references clientes (id),
  condicion_caja    condicion_caja,
  ubicacion_destino ubicacion_unidad,                     -- cambio_ubicacion
  situacion_nueva   situacion_operativa,                  -- actualizacion
  observaciones     text,
  estado            estado_movimiento not null,
  motivo_conflicto  text,
  registrado_por    uuid not null references perfiles (id),
  dispositivo_id    uuid references dispositivos (id),
  fecha_local       timestamptz not null,                 -- hora del teléfono
  recibido_en       timestamptz not null default now(),   -- hora del servidor
  resuelto_por      uuid references perfiles (id),
  resuelto_en       timestamptz,

  -- Reglas de negocio validadas por la base de datos
  constraint mov_trompo_sin_caja
    check (tipo_operacion is distinct from 'trompo' or (caja_id is null and tractocamion_id is not null and condicion_caja is null)),
  constraint mov_caja_requiere_caja
    check (tipo_operacion is distinct from 'caja' or (caja_id is not null and condicion_caja is not null)),
  constraint mov_cargada_requiere_cliente
    check (tipo_movimiento <> 'entrada' or condicion_caja is distinct from 'cargada' or cliente_id is not null),
  constraint mov_entrada_salida_requiere_operacion
    check (tipo_movimiento not in ('entrada', 'salida') or tipo_operacion is not null),
  constraint mov_cambio_ubicacion
    check (tipo_movimiento <> 'cambio_ubicacion' or (ubicacion_destino is not null and coalesce(caja_id, tractocamion_id) is not null))
);
create index movimientos_caja_idx    on movimientos (caja_id, fecha_local desc);
create index movimientos_tracto_idx  on movimientos (tractocamion_id, fecha_local desc);
create index movimientos_fecha_idx   on movimientos (fecha_local desc);
create index movimientos_estado_idx  on movimientos (estado) where estado in ('pendiente_autorizacion', 'conflicto');

-- Sellos: el de salida es un registro distinto del de entrada.
create table sellos (
  id            uuid primary key default gen_random_uuid(),
  movimiento_id uuid not null references movimientos (id),
  tipo          tipo_sello,
  numero        text,
  condicion     condicion_sello not null,
  observaciones text,
  constraint sello_numero_si_existe check (condicion = 'sin_sello' or (numero is not null and tipo is not null))
);
create index sellos_movimiento_idx on sellos (movimiento_id);

-- Estado actual por unidad (solo lo modifica el servidor)
create table estado_actual (
  unidad_id            uuid primary key references unidades (id),
  ubicacion            ubicacion_unidad not null,
  condicion            condicion_caja,                -- solo cajas
  situacion            situacion_operativa not null default 'disponible',
  cliente_id           uuid references clientes (id),
  fecha_ingreso        timestamptz,                   -- última entrada a STX
  ultimo_movimiento_id uuid not null references movimientos (id),
  ultima_fecha         timestamptz not null,
  actualizado_por      uuid not null references perfiles (id)
);
create index estado_actual_ubicacion_idx on estado_actual (ubicacion);

-- ---------------------------------------------------------------------
-- Inspecciones CTPAT
-- ---------------------------------------------------------------------
create table inspecciones (
  id            uuid primary key,                       -- generado en el teléfono
  movimiento_id uuid not null references movimientos (id),
  plantilla_id  uuid not null references plantillas_inspeccion (id),
  elemento      elemento_inspeccion not null,
  unidad_id     uuid not null references unidades (id),
  inspector_id  uuid not null references perfiles (id),
  fecha_local   timestamptz not null,
  tiene_anomalia boolean not null,
  observaciones text,
  unique (movimiento_id, elemento)
);

create table inspeccion_puntos (
  id                 uuid primary key default gen_random_uuid(),
  inspeccion_id      uuid not null references inspecciones (id),
  plantilla_punto_id uuid not null references plantilla_puntos (id),
  resultado          resultado_punto not null,
  observaciones      text,
  unique (inspeccion_id, plantilla_punto_id)
);

-- Autorización de anomalías: no modifica la inspección original.
create table autorizaciones (
  id             uuid primary key default gen_random_uuid(),
  movimiento_id  uuid not null unique references movimientos (id),
  autorizado_por uuid not null references perfiles (id),
  motivo         text not null check (length(trim(motivo)) > 0),
  fecha          timestamptz not null default now()
);

-- Fotografías (archivo en Supabase Storage, bucket 'evidencias')
create table evidencias (
  id                  uuid primary key,                -- generado en el teléfono
  movimiento_id       uuid references movimientos (id),
  inspeccion_punto_id uuid references inspeccion_puntos (id),
  sello_id            uuid references sellos (id),
  ruta_storage        text not null,
  subido_por          uuid not null references perfiles (id),
  creado_en           timestamptz not null default now(),
  constraint evidencia_con_destino check (num_nonnulls(movimiento_id, inspeccion_punto_id, sello_id) >= 1)
);

-- ---------------------------------------------------------------------
-- Accesos de personas y vehículos particulares
-- (empleados, visitantes/mecánicos y vehículos particulares)
-- ---------------------------------------------------------------------
create table accesos (
  id                  uuid primary key,                -- generado en el teléfono
  tipo                tipo_acceso not null,
  sentido             sentido_acceso not null,
  entrada_id          uuid references accesos (id),    -- la salida apunta a su entrada
  empleado_id         uuid references empleados (id),  -- empleado
  nombre              text,                            -- visitante: nombre / vehículo: conductor
  empresa             text,                            -- línea o empresa que lo envía
  acompanantes        text[] not null default '{}',    -- vehículo particular
  verificado          boolean not null,                -- verificación simple de seguridad
  observaciones       text,
  registrado_por      uuid not null references perfiles (id),
  dispositivo_id      uuid references dispositivos (id),
  fecha_local         timestamptz not null,
  recibido_en         timestamptz not null default now(),

  constraint acceso_verificado check (verificado),
  constraint acceso_empleado check (tipo <> 'empleado' or empleado_id is not null),
  constraint acceso_visitante check (tipo <> 'visitante' or (sentido = 'salida' or (nombre is not null and empresa is not null))),
  constraint acceso_vehiculo  check (tipo <> 'vehiculo_particular' or (sentido = 'salida' or (nombre is not null and empresa is not null))),
  constraint acceso_salida_ref check (sentido = 'entrada' or tipo = 'empleado' or entrada_id is not null)
);
create index accesos_fecha_idx    on accesos (fecha_local desc);
create index accesos_empleado_idx on accesos (empleado_id, fecha_local desc);
create unique index accesos_una_salida_por_entrada on accesos (entrada_id) where entrada_id is not null;

-- ---------------------------------------------------------------------
-- Auditoría y errores de sincronización
-- ---------------------------------------------------------------------
create table auditoria (
  id          bigint generated always as identity primary key,
  accion      text not null,
  tabla       text,
  registro_id uuid,
  usuario_id  uuid references perfiles (id),
  datos       jsonb,
  fecha       timestamptz not null default now()
);
create index auditoria_fecha_idx on auditoria (fecha desc);

create table sync_errors (
  id             bigint generated always as identity primary key,
  usuario_id     uuid references perfiles (id),
  dispositivo_id uuid references dispositivos (id),
  payload        jsonb,
  error          text not null,
  fecha          timestamptz not null default now()
);
