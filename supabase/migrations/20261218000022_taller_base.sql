-- =====================================================================
-- Taller — Fase 0 (parte 2): base común.
--
-- 1. Permisos por módulo (perfiles.modulos) y ayudantes de permisos.
-- 2. Unidades propias: expediente básico y documentos con vencimiento.
-- 3. Operadores propios: número de empleado, licencia, alta y baja.
-- 4. Proveedores.
-- 5. Ajustes de taller (monto de autorización, días de aviso, etc.).
--
-- Caseta no cambia: sus permisos siguen dependiendo del rol.
-- Todo cambio pasa por funciones (RPC) que validan permisos y auditan.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Permisos por módulo
-- ---------------------------------------------------------------------
-- Módulos: 'taller' por ahora; 'diesel', 'inventario' y 'llantas' en
-- fases siguientes. El administrador tiene todos.
alter table perfiles add column modulos text[] not null default '{}';

create or replace function _modulos_por_rol(p_rol rol_usuario) returns text[]
language sql immutable as $$
  select case p_rol::text
    when 'taller'    then array['taller']
    when 'direccion' then array['taller']
    when 'gerencia'  then array['taller']
    when 'mecanico'  then array['taller']
    else '{}'::text[]
  end
$$;

-- Al cambiar de rol se ponen los módulos de ese rol (si no se mandan otros)
create or replace function _modulos_al_cambiar_rol() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' or new.rol is distinct from old.rol then
    if tg_op = 'INSERT' or new.modulos is not distinct from old.modulos then
      new.modulos := _modulos_por_rol(new.rol);
    end if;
  end if;
  return new;
end $$;
create trigger modulos_por_rol before insert or update of rol on perfiles
  for each row execute function _modulos_al_cambiar_rol();

create or replace function tengo_modulo(p_modulo text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from perfiles
     where id = auth.uid() and activo
       and (rol = 'admin' or p_modulo = any (modulos))
  )
$$;

-- Administra taller: admin, jefe de taller y su asistente
create or replace function administro_taller() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(mi_rol()::text in ('admin', 'taller'), false) and tengo_modulo('taller')
$$;

-- Dirección y gerencia también ven los reportes de caseta
create or replace function puedo_ver_reportes() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(mi_rol()::text in ('admin', 'despachador', 'consulta', 'direccion', 'gerencia'), false)
$$;

-- ---------------------------------------------------------------------
-- 5. Ajustes de taller (antes que lo demás: los usan las vistas)
-- ---------------------------------------------------------------------
insert into configuracion (clave, valor) values ('taller', jsonb_build_object(
  'monto_autorizacion',    8000,   -- MXN; arriba de esto autoriza la directora
  'dias_aviso_gerencia',   30,     -- OT abierta más de N días avisa a gerencia
  'dias_aviso_documentos', 30,     -- aviso antes de que venza un documento
  'rendimiento_minimo',    2.8,    -- km/L (Fase 2)
  'folio_ot_inicial',      1,
  'empresa_propia_id',     null    -- línea de STX en caseta
)) on conflict (clave) do nothing;

create or replace function ajustes_taller() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select valor from configuracion where clave = 'taller'), '{}'::jsonb)
$$;

create or replace function guardar_ajustes_taller(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_actual jsonb := ajustes_taller();
  v_nuevo  jsonb := v_actual;
  k text;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia los ajustes de taller');
  foreach k in array array['monto_autorizacion', 'dias_aviso_gerencia', 'dias_aviso_documentos',
                           'rendimiento_minimo', 'folio_ot_inicial'] loop
    if p ? k then
      perform _exigir(jsonb_typeof(p -> k) = 'number' and (p ->> k)::numeric > 0,
                      'El valor de ' || replace(k, '_', ' ') || ' debe ser un número mayor a cero');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  if p ? 'empresa_propia_id' then
    perform _exigir(p -> 'empresa_propia_id' = 'null'::jsonb
                    or exists (select 1 from empresas where id = (p ->> 'empresa_propia_id')::uuid),
                    'La línea seleccionada no existe');
    v_nuevo := jsonb_set(v_nuevo, '{empresa_propia_id}', p -> 'empresa_propia_id');
  end if;
  update configuracion set valor = v_nuevo where clave = 'taller';
  perform _auditar('ajustes_taller', 'configuracion', null, jsonb_build_object('antes', v_actual, 'despues', v_nuevo));
  return v_nuevo;
end $$;

-- ---------------------------------------------------------------------
-- 2. Unidades propias
-- ---------------------------------------------------------------------
alter table unidades
  add column propia             boolean not null default false,
  add column placas             text,
  add column vin                text,
  add column marca              text,
  add column modelo             text,
  add column anio               int check (anio is null or anio between 1950 and 2100),
  add column motor              text,
  add column transmision        text,
  add column capacidad_tanque_l numeric check (capacidad_tanque_l is null or capacidad_tanque_l > 0),
  add column fecha_compra       date,
  add column notas              text,
  add column km_actual          numeric check (km_actual is null or km_actual >= 0),
  add column km_actualizado_en  timestamptz,
  add column baja_en            timestamptz,
  add column baja_motivo        text,
  add column actualizado_en     timestamptz;
create index unidades_propias_idx on unidades (tipo, numero) where propia;

create or replace function _texto(p jsonb, k text) returns text
language sql immutable as $$ select nullif(trim(p ->> k), '') $$;

-- Alta o edición de una unidad propia. Si el número ya existe (porque pasó
-- por caseta), se reutiliza ese registro y se marca como propia.
create or replace function guardar_unidad(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_tipo   tipo_unidad;
  v_numero text := upper(_texto(p, 'numero'));
  v_otro   uuid;
  v_emp    uuid := (ajustes_taller() ->> 'empresa_propia_id')::uuid;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta unidades');
  perform _exigir(v_numero is not null, 'Escribe el número económico');
  begin
    v_tipo := (p ->> 'tipo')::tipo_unidad;
  exception when others then
    v_tipo := null;
  end;
  perform _exigir(v_tipo is not null, 'Indica si es tracto o caja');

  select id into v_otro from unidades where tipo = v_tipo and upper(trim(numero)) = v_numero;
  if v_id is null then
    v_id := v_otro;  -- ya existía por caseta (o se está dando de alta otra vez)
  else
    perform _exigir(exists (select 1 from unidades where id = v_id), 'La unidad no existe');
    perform _exigir(v_otro is null or v_otro = v_id, 'Ya existe otra unidad con el número ' || v_numero);
  end if;

  if v_id is null then
    insert into unidades (tipo, numero, empresa_id, propia)
    values (v_tipo, v_numero, v_emp, true) returning id into v_id;
  end if;

  update unidades set
    tipo               = v_tipo,
    numero             = v_numero,
    propia             = true,
    empresa_id         = coalesce(empresa_id, v_emp),
    placas             = upper(_texto(p, 'placas')),
    vin                = upper(_texto(p, 'vin')),
    marca              = _texto(p, 'marca'),
    modelo             = _texto(p, 'modelo'),
    anio               = (p ->> 'anio')::int,
    motor              = _texto(p, 'motor'),
    transmision        = _texto(p, 'transmision'),
    capacidad_tanque_l = (p ->> 'capacidad_tanque_l')::numeric,
    fecha_compra       = (p ->> 'fecha_compra')::date,
    notas              = _texto(p, 'notas'),
    km_actual          = coalesce((p ->> 'km_actual')::numeric, km_actual),
    km_actualizado_en  = case when (p ->> 'km_actual') is not null
                                and (p ->> 'km_actual')::numeric is distinct from km_actual
                              then now() else km_actualizado_en end,
    actualizado_en     = now()
  where id = v_id;

  perform _auditar('guardar_unidad', 'unidades', v_id, p);
  return v_id;
end $$;

-- Baja (venta, siniestro) o reactivación. El expediente se conserva.
create or replace function baja_unidad(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de baja unidades');
  perform _exigir(exists (select 1 from unidades where id = p_id and propia), 'La unidad no es propia');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la baja');
  update unidades set baja_en = now(), baja_motivo = trim(p_motivo), actualizado_en = now() where id = p_id;
  perform _auditar('baja_unidad', 'unidades', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

create or replace function reactivar_unidad(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para reactivar unidades');
  update unidades set baja_en = null, baja_motivo = null, actualizado_en = now() where id = p_id and propia;
  perform _auditar('reactivar_unidad', 'unidades', p_id, null);
end $$;

-- Documentos con vencimiento
create table unidad_documentos (
  id          uuid primary key default gen_random_uuid(),
  unidad_id   uuid not null references unidades (id),
  tipo        text not null check (tipo in ('tarjeta_circulacion', 'verificacion_contaminantes',
                                            'verificacion_fisicomecanica', 'poliza_seguro', 'permiso_sct', 'otro')),
  descripcion text,                -- para 'otro' (o aseguradora, etc.)
  folio       text,
  vence       date,
  notas       text,
  creado_por  uuid not null references perfiles (id),
  creado_en   timestamptz not null default now(),
  actualizado_en timestamptz,
  constraint documento_otro_con_descripcion check (tipo <> 'otro' or length(trim(coalesce(descripcion, ''))) > 0)
);
create index unidad_documentos_unidad_idx on unidad_documentos (unidad_id);
-- Uno vigente por tipo (salvo "otro"): al renovar se edita el mismo
create unique index unidad_documentos_tipo_uq on unidad_documentos (unidad_id, tipo) where tipo <> 'otro';

alter table unidad_documentos enable row level security;
create policy lectura_taller on unidad_documentos for select to authenticated using (tengo_modulo('taller'));
revoke insert, update, delete on unidad_documentos from authenticated, anon;

create or replace function guardar_documento(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_tipo   text := _texto(p, 'tipo');
begin
  perform _exigir(administro_taller(), 'No tienes permiso para registrar documentos');
  perform _exigir(exists (select 1 from unidades where id = v_unidad and propia), 'La unidad no es propia');
  if v_id is null and v_tipo <> 'otro' then
    select id into v_id from unidad_documentos where unidad_id = v_unidad and tipo = v_tipo;
  end if;
  if v_id is null then
    insert into unidad_documentos (unidad_id, tipo, descripcion, folio, vence, notas, creado_por)
    values (v_unidad, v_tipo, _texto(p, 'descripcion'), _texto(p, 'folio'), (p ->> 'vence')::date,
            _texto(p, 'notas'), auth.uid())
    returning id into v_id;
  else
    update unidad_documentos set
      tipo = v_tipo, descripcion = _texto(p, 'descripcion'), folio = _texto(p, 'folio'),
      vence = (p ->> 'vence')::date, notas = _texto(p, 'notas'), actualizado_en = now()
    where id = v_id and unidad_id = v_unidad;
    perform _exigir(found, 'El documento no existe');
  end if;
  perform _auditar('guardar_documento', 'unidad_documentos', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Esa unidad ya tiene ese documento; edítalo para renovarlo', errcode = 'P0001';
end $$;

create or replace function borrar_documento(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_fila unidad_documentos;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para borrar documentos');
  delete from unidad_documentos where id = p_id returning * into v_fila;
  perform _exigir(v_fila.id is not null, 'El documento no existe');
  perform _auditar('borrar_documento', 'unidad_documentos', p_id, to_jsonb(v_fila));
end $$;

create view v_documentos_unidad as
select d.id, d.unidad_id, u.numero, u.tipo as tipo_unidad,
       d.tipo, d.descripcion, d.folio, d.vence, d.notas,
       (d.vence - (now() at time zone 'America/Matamoros')::date) as dias_restantes,
       case
         when d.vence is null then 'sin_fecha'
         when d.vence < (now() at time zone 'America/Matamoros')::date then 'vencido'
         when d.vence <= (now() at time zone 'America/Matamoros')::date
                         + coalesce((ajustes_taller() ->> 'dias_aviso_documentos')::int, 30) then 'por_vencer'
         else 'vigente'
       end as estado
  from unidad_documentos d
  join unidades u on u.id = d.unidad_id;
alter view v_documentos_unidad set (security_invoker = true);

-- Expediente: datos + ubicación en caseta + resumen de documentos
create view v_unidades_propias as
select u.id, u.tipo, u.numero, u.placas, u.vin, u.marca, u.modelo, u.anio, u.motor, u.transmision,
       u.capacidad_tanque_l, u.fecha_compra, u.notas, u.km_actual, u.km_actualizado_en,
       u.baja_en, u.baja_motivo, (u.baja_en is null) as activa,
       coalesce(e.ubicacion::text, 'sin_registro') as ubicacion,
       e.ultima_fecha as ultimo_movimiento_fecha,
       op.nombre as ultimo_operador,
       coalesce(doc.vencidos, 0)   as documentos_vencidos,
       coalesce(doc.por_vencer, 0) as documentos_por_vencer,
       doc.proximo_vence
  from unidades u
  left join estado_actual e on e.unidad_id = u.id
  left join lateral (
    select o.nombre from movimientos m join operadores o on o.id = m.operador_id
     where u.id in (m.caja_id, m.tractocamion_id) and m.estado = 'confirmado'
     order by m.fecha_local desc limit 1
  ) op on true
  left join lateral (
    select count(*) filter (where estado = 'vencido')::int    as vencidos,
           count(*) filter (where estado = 'por_vencer')::int as por_vencer,
           min(vence) filter (where estado in ('vencido', 'por_vencer', 'vigente')) as proximo_vence
      from v_documentos_unidad d where d.unidad_id = u.id
  ) doc on true
 where u.propia;
alter view v_unidades_propias set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 3. Operadores propios
-- ---------------------------------------------------------------------
alter table operadores
  add column propio          boolean not null default false,
  add column numero_empleado text,
  add column telefono        text,
  add column licencia        text,
  add column licencia_vence  date,
  add column baja_en         timestamptz,
  add column baja_motivo     text,
  add column actualizado_en  timestamptz;
create unique index operadores_numero_empleado_uq on operadores (upper(trim(numero_empleado)))
  where numero_empleado is not null;

create or replace function guardar_operador(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_nombre text := _texto(p, 'nombre');
  v_num    text := upper(_texto(p, 'numero_empleado'));
  v_emp    uuid := coalesce((p ->> 'empresa_id')::uuid, (ajustes_taller() ->> 'empresa_propia_id')::uuid);
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta operadores');
  perform _exigir(v_nombre is not null, 'Escribe el nombre del operador');
  perform _exigir(v_num is not null, 'Escribe el número de empleado');
  perform _exigir(not exists (select 1 from operadores where upper(trim(numero_empleado)) = v_num
                                and id is distinct from v_id),
                  'Ya existe un operador con el número de empleado ' || v_num);
  if v_id is null then
    insert into operadores (nombre, empresa_id, propio, numero_empleado)
    values (v_nombre, v_emp, true, v_num) returning id into v_id;
  end if;
  update operadores set
    nombre = v_nombre, numero_empleado = v_num, propio = true,
    empresa_id = coalesce(v_emp, empresa_id),
    telefono = _texto(p, 'telefono'), licencia = upper(_texto(p, 'licencia')),
    licencia_vence = (p ->> 'licencia_vence')::date, actualizado_en = now()
  where id = v_id;
  perform _exigir(found, 'El operador no existe');
  perform _auditar('guardar_operador', 'operadores', v_id, p);
  return v_id;
end $$;

-- Baja: deja de aparecer en caseta y pierde acceso a la app; su historial queda
create or replace function baja_operador(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de baja operadores');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la baja');
  update operadores set activo = false, baja_en = now(), baja_motivo = trim(p_motivo),
                        actualizado_en = now()
   where id = p_id and propio;
  perform _exigir(found, 'El operador no es de STX');
  perform _auditar('baja_operador', 'operadores', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

create or replace function reactivar_operador(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para reactivar operadores');
  update operadores set activo = true, baja_en = null, baja_motivo = null, actualizado_en = now()
   where id = p_id and propio;
  perform _exigir(found, 'El operador no es de STX');
  perform _auditar('reactivar_operador', 'operadores', p_id, null);
end $$;

create view v_operadores_propios as
select o.id, o.nombre, o.numero_empleado, o.telefono, o.licencia, o.licencia_vence,
       o.activo, o.baja_en, o.baja_motivo, e.nombre as empresa,
       case
         when o.licencia_vence is null then 'sin_fecha'
         when o.licencia_vence < (now() at time zone 'America/Matamoros')::date then 'vencida'
         when o.licencia_vence <= (now() at time zone 'America/Matamoros')::date
                         + coalesce((ajustes_taller() ->> 'dias_aviso_documentos')::int, 30) then 'por_vencer'
         else 'vigente'
       end as estado_licencia,
       ul.fecha_local as ultimo_movimiento_fecha,
       ul.numero      as ultima_unidad
  from operadores o
  left join empresas e on e.id = o.empresa_id
  left join lateral (
    select m.fecha_local, coalesce(t.numero, c.numero) as numero
      from movimientos m
      left join unidades t on t.id = m.tractocamion_id
      left join unidades c on c.id = m.caja_id
     where m.operador_id = o.id and m.estado = 'confirmado'
     order by m.fecha_local desc limit 1
  ) ul on true
 where o.propio;
alter view v_operadores_propios set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 4. Proveedores (talleres externos, refaccionarias, llanteras…)
-- ---------------------------------------------------------------------
create table proveedores (
  id         uuid primary key default gen_random_uuid(),
  nombre     text not null check (length(trim(nombre)) > 0),
  rfc        text,
  giro       text,              -- taller externo, refaccionaria, llantera, grúa…
  contacto   text,
  telefono   text,
  correo     text,
  notas      text,
  activo     boolean not null default true,
  creado_en  timestamptz not null default now(),
  actualizado_en timestamptz
);
create unique index proveedores_nombre_uq on proveedores (upper(trim(nombre)));
create unique index proveedores_rfc_uq on proveedores (upper(trim(rfc))) where rfc is not null;

alter table proveedores enable row level security;
create policy lectura_taller on proveedores for select to authenticated using (tengo_modulo('taller'));
revoke insert, update, delete on proveedores from authenticated, anon;

create or replace function guardar_proveedor(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_nombre text := _texto(p, 'nombre');
  v_rfc    text := upper(_texto(p, 'rfc'));
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta proveedores');
  perform _exigir(v_nombre is not null, 'Escribe el nombre del proveedor');
  perform _exigir(v_rfc is null or v_rfc ~ '^[A-Z&Ñ]{3,4}[0-9]{6}[A-Z0-9]{3}$', 'El RFC no tiene el formato correcto');
  perform _exigir(not exists (select 1 from proveedores where upper(trim(nombre)) = upper(v_nombre)
                                and id is distinct from v_id), 'Ya existe un proveedor con ese nombre');
  perform _exigir(v_rfc is null or not exists (select 1 from proveedores where upper(trim(rfc)) = v_rfc
                                and id is distinct from v_id), 'Ya existe un proveedor con ese RFC');
  if v_id is null then
    insert into proveedores (nombre) values (v_nombre) returning id into v_id;
  end if;
  update proveedores set
    nombre = v_nombre, rfc = v_rfc, giro = _texto(p, 'giro'), contacto = _texto(p, 'contacto'),
    telefono = _texto(p, 'telefono'), correo = lower(_texto(p, 'correo')), notas = _texto(p, 'notas'),
    activo = coalesce((p ->> 'activo')::boolean, activo), actualizado_en = now()
  where id = v_id;
  perform _exigir(found, 'El proveedor no existe');
  perform _auditar('guardar_proveedor', 'proveedores', v_id, p);
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- Permisos de ejecución
-- ---------------------------------------------------------------------
revoke execute on function _modulos_al_cambiar_rol(), _texto(jsonb, text)
  from public, anon, authenticated;
revoke execute on function tengo_modulo(text), administro_taller(), ajustes_taller(), guardar_ajustes_taller(jsonb),
                           guardar_unidad(jsonb), baja_unidad(uuid, text), reactivar_unidad(uuid),
                           guardar_documento(jsonb), borrar_documento(uuid),
                           guardar_operador(jsonb), baja_operador(uuid, text), reactivar_operador(uuid),
                           guardar_proveedor(jsonb)
  from public, anon;
grant execute on function tengo_modulo(text), administro_taller(), ajustes_taller(), guardar_ajustes_taller(jsonb),
                          guardar_unidad(jsonb), baja_unidad(uuid, text), reactivar_unidad(uuid),
                          guardar_documento(jsonb), borrar_documento(uuid),
                          guardar_operador(jsonb), baja_operador(uuid, text), reactivar_operador(uuid),
                          guardar_proveedor(jsonb)
  to authenticated;
revoke all on v_documentos_unidad, v_unidades_propias, v_operadores_propios from anon;
grant select on v_documentos_unidad, v_unidades_propias, v_operadores_propios to authenticated;
