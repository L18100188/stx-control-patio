-- =====================================================================
-- 3.0.0 · Operaciones, Fase 1: tablero de cruces (base de datos)
--
-- • Puestos de operaciones como módulos del perfil: ops_nacional,
--   ops_americano (despachadores), ops_supervisor, ops_manager (ambas
--   áreas) y ops_consulta (facturación).
-- • Catálogo de lugares (bodegas, patios, aduanas) con alias.
-- • Movimiento de operaciones: cruce transfer, cruce B1, colocación,
--   trompo (y viaje nacional para la Fase 2), con estatus de documentos
--   y estatus de operación separados, historial con la hora de cada
--   cambio, AVC con vencimiento calculado y marcas.
-- • Jornada del operador por día (guardia, descanso, pidió el día,
--   falta, incapacidad, vacaciones).
-- • Disponibilidad conectada con caseta y taller.
-- • La salida y entrada en caseta marcan solas la hora y el estatus.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Puestos
-- ---------------------------------------------------------------------
-- Áreas que el usuario puede operar: admin, manager y supervisor ambas.
create or replace function _ops_areas() returns text[]
language sql stable security definer set search_path = public as $$
  select case
    when p.rol in ('admin', 'direccion') or p.modulos && array['ops_manager', 'ops_supervisor'] then array['nacional', 'americano']
    else array_remove(array[case when 'ops_nacional' = any (p.modulos) then 'nacional' end,
                            case when 'ops_americano' = any (p.modulos) then 'americano' end], null)
  end
    from perfiles p where p.id = auth.uid() and p.activo
$$;

create or replace function _ops_veo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo
                   and (p.rol in ('admin', 'direccion')
                        or p.modulos && array['ops_nacional', 'ops_americano', 'ops_supervisor', 'ops_manager', 'ops_consulta']))
$$;

create or replace function _ops_opero(p_area text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(p_area = any (_ops_areas()), false)
$$;

-- Supervisor, manager o admin: pueden forzar una asignación con motivo.
create or replace function _ops_superviso() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo
                   and (p.rol in ('admin', 'direccion') or p.modulos && array['ops_supervisor', 'ops_manager']))
$$;

-- ---------------------------------------------------------------------
-- 2. Lugares
-- ---------------------------------------------------------------------
create table if not exists ops_lugares (
  id         uuid primary key default gen_random_uuid(),
  nombre     text not null,
  tipo       text not null default 'bodega' check (tipo in ('patio_stx', 'bodega', 'aduana', 'cliente', 'otro')),
  lado       text not null default 'mx' check (lado in ('mx', 'us')),
  direccion  text,
  ciudad     text,
  notas      text,
  activo     boolean not null default true,
  creado_en  timestamptz not null default now(),
  actualizado_en timestamptz
);
create unique index if not exists ops_lugares_nombre on ops_lugares (upper(trim(nombre)));
insert into ops_lugares (nombre, tipo, lado, ciudad) values ('STX', 'patio_stx', 'mx', 'Nuevo Laredo')
on conflict do nothing;

alter table ops_lugares enable row level security;
drop policy if exists lectura_ops on ops_lugares;
create policy lectura_ops on ops_lugares for select to authenticated using (_ops_veo());

create or replace function ops_guardar_lugar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid;
begin
  perform _exigir(cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  perform _exigir(_texto(p, 'nombre') is not null, 'Escribe el nombre o alias del lugar');
  if v_id is null then
    insert into ops_lugares (nombre, tipo, lado, direccion, ciudad, notas)
    values (upper(trim(p ->> 'nombre')), coalesce(p ->> 'tipo', 'bodega'), coalesce(p ->> 'lado', 'mx'),
            _texto(p, 'direccion'), _texto(p, 'ciudad'), _texto(p, 'notas'))
    returning id into v_id;
  else
    update ops_lugares set nombre = upper(trim(p ->> 'nombre')), tipo = coalesce(p ->> 'tipo', tipo),
           lado = coalesce(p ->> 'lado', lado), direccion = _texto(p, 'direccion'), ciudad = _texto(p, 'ciudad'),
           notas = _texto(p, 'notas'), activo = coalesce((p ->> 'activo')::boolean, activo), actualizado_en = now()
     where id = v_id;
    perform _exigir(found, 'El lugar no existe');
  end if;
  perform _auditar('ops_guardar_lugar', 'ops_lugares', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe un lugar llamado ' || upper(trim(p ->> 'nombre')), errcode = 'P0001';
end $$;

-- Busca un lugar por nombre/alias; si no existe y se pide, lo crea.
create or replace function _ops_lugar(p_nombre text, p_crear boolean default false) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if nullif(trim(coalesce(p_nombre, '')), '') is null then
    return null;
  end if;
  select id into v_id from ops_lugares where upper(trim(nombre)) = upper(trim(p_nombre));
  if v_id is null and p_crear then
    insert into ops_lugares (nombre) values (upper(trim(p_nombre))) on conflict do nothing returning id into v_id;
    if v_id is null then
      select id into v_id from ops_lugares where upper(trim(nombre)) = upper(trim(p_nombre));
    end if;
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 3. Jornada del operador
-- ---------------------------------------------------------------------
create table if not exists ops_jornadas (
  operador_id    uuid not null references operadores (id) on delete cascade,
  fecha          date not null,
  estado         text not null check (estado in ('trabajando', 'guardia', 'descanso', 'pidio_dia', 'falta',
                                                 'incapacidad', 'vacaciones')),
  nota           text,
  registrado_por uuid references perfiles (id),
  registrado_en  timestamptz not null default now(),
  primary key (operador_id, fecha)
);
alter table ops_jornadas enable row level security;
drop policy if exists lectura_ops on ops_jornadas;
create policy lectura_ops on ops_jornadas for select to authenticated using (_ops_veo());

create or replace function _ops_estado_jornada_texto(p text) returns text
language sql immutable as $$
  select case p when 'trabajando' then 'trabajando' when 'guardia' then 'de guardia en STX' when 'descanso' then 'en descanso'
                when 'pidio_dia' then 'pidió el día' when 'falta' then 'con falta' when 'incapacidad' then 'con incapacidad'
                when 'vacaciones' then 'de vacaciones' else p end
$$;

-- Área del operador según su tipo: transfer y B1 cruzan (americano).
create or replace function _ops_area_operador(o operadores) returns text
language sql immutable as $$
  select case when o.tipo_operador in ('transfer', 'b1') then 'americano' else 'nacional' end
$$;

create or replace function ops_guardar_jornada(p_operador uuid, p_fecha date, p_estado text, p_nota text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o operadores;
begin
  select * into o from operadores where id = p_operador;
  perform _exigir(o.id is not null, 'El operador no existe');
  perform _exigir(_ops_opero(_ops_area_operador(o)), 'No tienes permiso para los operadores de esa área');
  if p_estado is null or p_estado = 'disponible' then
    delete from ops_jornadas where operador_id = p_operador and fecha = p_fecha;
  else
    insert into ops_jornadas (operador_id, fecha, estado, nota, registrado_por)
    values (p_operador, p_fecha, p_estado, nullif(trim(coalesce(p_nota, '')), ''), auth.uid())
    on conflict (operador_id, fecha) do update
      set estado = excluded.estado, nota = excluded.nota, registrado_por = excluded.registrado_por, registrado_en = now();
  end if;
  perform _auditar('ops_guardar_jornada', 'ops_jornadas', p_operador,
                   jsonb_build_object('fecha', p_fecha, 'estado', p_estado, 'nota', p_nota));
end $$;

-- ---------------------------------------------------------------------
-- 4. Movimientos de operaciones
-- ---------------------------------------------------------------------
create sequence if not exists ops_folio;

create table if not exists ops_movimientos (
  id              uuid primary key default gen_random_uuid(),
  folio           bigint not null default nextval('ops_folio'),
  area            text not null default 'americano' check (area in ('americano', 'nacional')),
  tipo            text not null check (tipo in ('cruce_transfer', 'cruce_b1', 'colocacion', 'trompo', 'viaje_nacional')),
  sentido         text check (sentido in ('expo', 'impo')),
  carga           text not null default 'cargada' check (carga in ('cargada', 'vacia', 'trompo')),
  linea_id        uuid references empresas (id),
  cliente         text,
  caja_id         uuid references unidades (id),
  guia            text,
  origen_id       uuid references ops_lugares (id),
  destino_id      uuid references ops_lugares (id),
  unidad_id       uuid references unidades (id),
  operador_id     uuid references operadores (id),
  operador2_id    uuid references operadores (id),
  fecha           date not null default (now() at time zone 'America/Matamoros')::date,
  hora_cita       time,
  estado_docs     text check (estado_docs in ('layout_pending', 'layout_email', 'paper_pending', 'paper_email',
                                              'printed_documents', 'docs_in_process', 'paper_ready', 'ready',
                                              'crossing', 'closed')),
  estado_op       text not null default 'pendiente' check (estado_op in ('pendiente', 'asignado', 'en_camino', 'en_aduana',
                                                                         'cruzando', 'entregado', 'cancelado')),
  avc_tipo        text check (avc_tipo in ('normal', 'remesa')),
  avc_fecha       date,
  avc_vence       date,
  avc_rectificacion boolean not null default false,
  inspeccionada   boolean not null default false,
  autorizo        text,
  autorizo_medio  text,
  forzado_motivo  text,
  despachador_id  uuid references perfiles (id),
  hora_salida     timestamptz,
  hora_aduana_mx  timestamptz,
  hora_aduana_us  timestamptz,
  hora_llegada    timestamptz,
  notas           text,
  cancelado_motivo text,
  creado_por      uuid references perfiles (id),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz,
  check (operador2_id is null or operador2_id <> operador_id)
);
create index if not exists ops_mov_fecha on ops_movimientos (fecha desc);
create index if not exists ops_mov_unidad on ops_movimientos (unidad_id, fecha);
create index if not exists ops_mov_operador on ops_movimientos (operador_id, fecha);
create index if not exists ops_mov_caja on ops_movimientos (caja_id);
create unique index if not exists ops_mov_folio on ops_movimientos (folio);

create table if not exists ops_historial (
  id        bigserial primary key,
  mov_id    uuid not null references ops_movimientos (id) on delete cascade,
  campo     text not null check (campo in ('docs', 'op', 'asignacion', 'marca', 'alta')),
  de        text,
  a         text,
  nota      text,
  por       uuid references perfiles (id),
  en        timestamptz not null default now()
);
create index if not exists ops_historial_mov on ops_historial (mov_id, en);

alter table ops_movimientos enable row level security;
alter table ops_historial enable row level security;
drop policy if exists lectura_ops on ops_movimientos;
drop policy if exists lectura_ops on ops_historial;
create policy lectura_ops on ops_movimientos for select to authenticated using (_ops_veo());
create policy lectura_ops on ops_historial for select to authenticated using (_ops_veo());

create or replace function _ops_folio(p bigint) returns text
language sql immutable as $$ select 'M-' || lpad(p::text, 6, '0') $$;

create or replace function _ops_estados_docs() returns text[]
language sql immutable as $$
  select array['layout_pending', 'layout_email', 'paper_pending', 'paper_email', 'printed_documents',
               'docs_in_process', 'paper_ready', 'ready', 'crossing', 'closed']
$$;

-- Vencimiento del AVC: pedimento normal 3 días; remesa o consolidado hasta el domingo de esa semana.
create or replace function _ops_avc_vence(p_tipo text, p_fecha date) returns date
language sql immutable as $$
  select case when p_fecha is null or p_tipo is null then null
              when p_tipo = 'normal' then p_fecha + 3
              else p_fecha + (7 - extract(isodow from p_fecha)::int) end
$$;

create or replace function _ops_avc_estado(m ops_movimientos) returns text
language sql stable as $$
  select case when m.avc_vence is null then null
              when m.avc_rectificacion then 'rectificacion'
              when m.estado_op in ('cruzando', 'entregado', 'cancelado') then 'usado'
              when m.avc_vence < (now() at time zone 'America/Matamoros')::date then 'vencido'
              when m.avc_vence <= (now() at time zone 'America/Matamoros')::date + 1 then 'por_vencer'
              else 'vigente' end
$$;

-- ---------------------------------------------------------------------
-- 5. Disponibilidad (caseta + taller + documentos + jornada)
-- ---------------------------------------------------------------------
create or replace function _ops_revisar_operador(p_operador uuid, p_fecha date, p_mov uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  o   operadores;
  j   ops_jornadas;
  d   jsonb;
  b   jsonb := '[]'::jsonb;
  a   jsonb := '[]'::jsonb;
  n   int;
begin
  if p_operador is null then
    return jsonb_build_object('bloqueos', b, 'avisos', a);
  end if;
  select * into o from operadores where id = p_operador;
  if o.id is null then
    return jsonb_build_object('bloqueos', jsonb_build_array('El operador no existe'), 'avisos', a);
  end if;
  if not o.activo or o.baja_en is not null then
    b := b || to_jsonb(o.nombre || ' está dado de baja');
  end if;
  for d in select * from jsonb_array_elements(coalesce(_documentos_operador(o), '[]'::jsonb)) loop
    if (d ->> 'vence') is not null and (d ->> 'vence')::date < p_fecha then
      b := b || to_jsonb(o.nombre || ': ' || (d ->> 'documento') || ' vencido el ' || to_char((d ->> 'vence')::date, 'DD/MM/YYYY'));
    elsif (d ->> 'vence') is not null and (d ->> 'vence')::date <= p_fecha + 7 then
      a := a || to_jsonb(o.nombre || ': ' || (d ->> 'documento') || ' vence el ' || to_char((d ->> 'vence')::date, 'DD/MM/YYYY'));
    end if;
  end loop;
  select * into j from ops_jornadas where operador_id = p_operador and fecha = p_fecha;
  if j.estado is not null and j.estado <> 'trabajando' then
    b := b || to_jsonb(o.nombre || ' está ' || _ops_estado_jornada_texto(j.estado) || ' ese día');
  end if;
  select count(*) into n from ops_movimientos m
   where (m.operador_id = p_operador or m.operador2_id = p_operador)
     and m.estado_op in ('en_camino', 'en_aduana', 'cruzando') and m.id is distinct from p_mov;
  if n > 0 then
    a := a || to_jsonb(o.nombre || ' tiene un movimiento en curso');
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a);
end $$;

create or replace function _ops_revisar_unidad(p_unidad uuid, p_fecha date, p_mov uuid, p_cruza boolean) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  u   unidades;
  b   jsonb := '[]'::jsonb;
  a   jsonb := '[]'::jsonb;
  v   text;
  e   estado_actual;
  n   int;
  r   record;
begin
  if p_unidad is null then
    return jsonb_build_object('bloqueos', b, 'avisos', a);
  end if;
  select * into u from unidades where id = p_unidad;
  if u.baja_en is not null then
    b := b || to_jsonb('Tracto ' || u.numero || ' dado de baja');
  end if;
  v := _bloqueo_salida(p_unidad);
  if v is not null then
    b := b || to_jsonb('Tracto ' || u.numero || ': ' || v);
  end if;
  for r in select d.tipo, max(d.vence) as vence from unidad_documentos d
            where d.unidad_id = p_unidad
              and d.tipo = any (_documentos_requeridos(case when p_cruza then 'b1_transfer' else coalesce(u.servicio, 'nacional') end))
            group by d.tipo loop
    if r.vence is not null and r.vence < p_fecha then
      b := b || to_jsonb('Tracto ' || u.numero || ': documento ' || replace(r.tipo, '_', ' ') || ' vencido el '
                         || to_char(r.vence, 'DD/MM/YYYY'));
    end if;
  end loop;
  select * into e from estado_actual where unidad_id = p_unidad;
  if e.ubicacion = 'fuera' then
    a := a || to_jsonb('Tracto ' || u.numero || ' está fuera del patio');
  end if;
  select count(*) into n from ops_movimientos m
   where m.unidad_id = p_unidad and m.estado_op in ('en_camino', 'en_aduana', 'cruzando') and m.id is distinct from p_mov;
  if n > 0 then
    a := a || to_jsonb('Tracto ' || u.numero || ' tiene un movimiento en curso');
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a);
end $$;

create or replace function _ops_revisar_caja(p_caja uuid, p_origen uuid, p_mov uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  c   unidades;
  b   jsonb := '[]'::jsonb;
  a   jsonb := '[]'::jsonb;
  v   text;
  e   estado_actual;
  s   text;
  n   int;
begin
  if p_caja is null then
    return jsonb_build_object('bloqueos', b, 'avisos', a);
  end if;
  select * into c from unidades where id = p_caja;
  v := _bloqueo_salida(p_caja);
  if v is not null then
    b := b || to_jsonb('Caja ' || c.numero || ': ' || v);
  end if;
  select * into e from estado_actual where unidad_id = p_caja;
  if e.situacion = 'retenida' then
    b := b || to_jsonb('Caja ' || c.numero || ' RETENIDA en caseta'
                       || coalesce(': ' || (select m.motivo_retencion from movimientos m where m.id = e.ultimo_movimiento_id), ''));
  end if;
  -- Sello roto en su última entrada
  select string_agg(distinct s2.condicion::text, ', ') into s
    from sellos s2
   where s2.movimiento_id = (select m.id from movimientos m where m.caja_id = p_caja and m.tipo_movimiento = 'entrada'
                               and m.estado = 'confirmado' order by m.fecha_local desc limit 1)
     and s2.condicion in ('danado', 'violado');
  if s is not null and e.ubicacion = 'patio' then
    b := b || to_jsonb('Caja ' || c.numero || ' llegó con sello ' || replace(replace(s, 'danado', 'dañado'), 'violado', 'violado')
                       || ': no puede salir');
  end if;
  if exists (select 1 from ops_lugares l where l.id = p_origen and l.tipo = 'patio_stx')
     and coalesce(e.ubicacion::text, 'fuera') <> 'patio' then
    a := a || to_jsonb('Caja ' || c.numero || ' no está en el patio según caseta');
  end if;
  select count(*) into n from ops_movimientos m
   where m.caja_id = p_caja and m.estado_op in ('en_camino', 'en_aduana', 'cruzando') and m.id is distinct from p_mov;
  if n > 0 then
    a := a || to_jsonb('Caja ' || c.numero || ' ya va en otro movimiento');
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a);
end $$;

-- Disponibilidad de una asignación: bloqueos (no se puede) y avisos (revisar).
create or replace function ops_disponibilidad(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_fecha date := coalesce(nullif(p ->> 'fecha', '')::date, (now() at time zone 'America/Matamoros')::date);
  v_mov   uuid := nullif(p ->> 'id', '')::uuid;
  v_tipo  text := coalesce(p ->> 'tipo', 'cruce_transfer');
  v_cruza boolean := v_tipo in ('cruce_transfer', 'cruce_b1', 'colocacion') or (v_tipo = 'trompo' and coalesce(p ->> 'area', 'americano') = 'americano');
  x       jsonb;
  b       jsonb := '[]'::jsonb;
  a       jsonb := '[]'::jsonb;
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  for x in select * from jsonb_array_elements(jsonb_build_array(
             _ops_revisar_unidad(nullif(p ->> 'unidad_id', '')::uuid, v_fecha, v_mov, v_cruza),
             _ops_revisar_operador(nullif(p ->> 'operador_id', '')::uuid, v_fecha, v_mov),
             _ops_revisar_operador(nullif(p ->> 'operador2_id', '')::uuid, v_fecha, v_mov),
             _ops_revisar_caja(nullif(p ->> 'caja_id', '')::uuid, nullif(p ->> 'origen_id', '')::uuid, v_mov))) loop
    b := b || (x -> 'bloqueos');
    a := a || (x -> 'avisos');
  end loop;
  if v_tipo = 'cruce_b1' and nullif(p ->> 'operador_id', '') is not null and nullif(p ->> 'operador2_id', '') is null then
    a := a || to_jsonb('Cruce B1 con un solo operador (normalmente va en team)'::text);
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a, 'puede', jsonb_array_length(b) = 0);
end $$;

-- ---------------------------------------------------------------------
-- 6. Guardar movimiento (alta, edición y asignación)
-- ---------------------------------------------------------------------
create or replace function _ops_hist(p_mov uuid, p_campo text, p_de text, p_a text, p_nota text default null)
returns void language sql security definer set search_path = public as $$
  insert into ops_historial (mov_id, campo, de, a, nota, por) values (p_mov, p_campo, p_de, p_a, p_nota, auth.uid())
$$;

create or replace function _ops_es_cruce(p_tipo text) returns boolean
language sql immutable as $$ select p_tipo in ('cruce_transfer', 'cruce_b1') $$;

create or replace function ops_guardar_movimiento(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  m        ops_movimientos;
  v_tipo   text := coalesce(p ->> 'tipo', 'cruce_transfer');
  v_area   text;
  v_linea  uuid := nullif(p ->> 'linea_id', '')::uuid;
  v_caja   uuid := nullif(p ->> 'caja_id', '')::uuid;
  v_carga  text;
  v_disp   jsonb;
  v_forzar text := nullif(trim(coalesce(p ->> 'forzar_motivo', '')), '');
  v_asign  boolean;
  v_antes  text;
begin
  perform _exigir(v_tipo in ('cruce_transfer', 'cruce_b1', 'colocacion', 'trompo', 'viaje_nacional'), 'Tipo de movimiento no válido');
  v_area := coalesce(p ->> 'area', case when v_tipo = 'viaje_nacional' then 'nacional' else 'americano' end);
  perform _exigir(_ops_opero(v_area), 'No tienes permiso para operar esa área');
  v_carga := case when v_tipo = 'trompo' then 'trompo' else coalesce(nullif(p ->> 'carga', ''), 'cargada') end;
  perform _exigir(v_carga in ('cargada', 'vacia', 'trompo'), 'Carga no válida');
  perform _exigir(v_carga = 'trompo' or v_caja is not null or nullif(trim(coalesce(p ->> 'caja', '')), '') is not null,
                  'Falta la caja (o márcalo como trompo)');
  perform _exigir(coalesce(p ->> 'sentido', 'expo') in ('expo', 'impo'), 'Sentido no válido');
  if v_caja is null and nullif(trim(coalesce(p ->> 'caja', '')), '') is not null and v_carga <> 'trompo' then
    v_caja := _obtener_unidad('caja', p ->> 'caja', v_linea);
  end if;
  if v_carga = 'trompo' then v_caja := null; end if;
  -- Placas y VIN de la caja (vienen en la lista de Millennial): solo si no los tiene
  if v_caja is not null and (_texto(p, 'caja_placas') is not null or _texto(p, 'caja_vin') is not null) then
    update unidades set placas = coalesce(nullif(placas, ''), upper(_texto(p, 'caja_placas'))),
                        vin = coalesce(nullif(vin, ''), upper(_texto(p, 'caja_vin')))
     where id = v_caja and not propia;
  end if;
  p := p || jsonb_build_object('caja_id', v_caja, 'tipo', v_tipo, 'area', v_area,
                               'origen_id', coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
                               'destino_id', coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)));

  -- Disponibilidad: con bloqueos no se guarda, salvo supervisor con motivo
  v_disp := ops_disponibilidad(p);
  if not (v_disp ->> 'puede')::boolean then
    perform _exigir(v_forzar is not null and _ops_superviso(),
      'No se puede asignar: ' || (select string_agg(x, '; ') from jsonb_array_elements_text(v_disp -> 'bloqueos') x)
      || case when _ops_superviso() then '. Para asignar de todos modos escribe el motivo.' else '. Pide autorización al supervisor.' end);
  end if;

  v_asign := nullif(p ->> 'unidad_id', '') is not null and nullif(p ->> 'operador_id', '') is not null;

  if v_id is null then
    insert into ops_movimientos (area, tipo, sentido, carga, linea_id, cliente, caja_id, guia, origen_id, destino_id,
                                 unidad_id, operador_id, operador2_id, fecha, hora_cita, estado_docs, estado_op,
                                 avc_tipo, avc_fecha, avc_vence, autorizo, autorizo_medio, forzado_motivo, despachador_id,
                                 notas, creado_por)
    values (v_area, v_tipo, case when v_carga = 'trompo' and p ->> 'sentido' is null then null else coalesce(p ->> 'sentido', 'expo') end,
            v_carga, v_linea, _texto(p, 'cliente'), v_caja, _texto(p, 'guia'),
            (p ->> 'origen_id')::uuid, (p ->> 'destino_id')::uuid,
            nullif(p ->> 'unidad_id', '')::uuid, nullif(p ->> 'operador_id', '')::uuid, nullif(p ->> 'operador2_id', '')::uuid,
            coalesce(nullif(p ->> 'fecha', '')::date, (now() at time zone 'America/Matamoros')::date),
            nullif(p ->> 'hora_cita', '')::time,
            case when _ops_es_cruce(v_tipo) then coalesce(nullif(p ->> 'estado_docs', ''), 'layout_pending') end,
            case when v_asign then 'asignado' else 'pendiente' end,
            nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date,
            _ops_avc_vence(nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date),
            _texto(p, 'autorizo'), _texto(p, 'autorizo_medio'),
            case when not (v_disp ->> 'puede')::boolean then v_forzar end,
            case when v_asign then auth.uid() end, _texto(p, 'notas'), auth.uid())
    returning * into m;
    perform _exigir(m.estado_docs is null or m.estado_docs = any (_ops_estados_docs()), 'Estatus de documentos no válido');
    perform _ops_hist(m.id, 'alta', null, m.estado_op, case when m.forzado_motivo is not null then 'Forzado: ' || m.forzado_motivo end);
  else
    select * into m from ops_movimientos where id = v_id for update;
    perform _exigir(m.id is not null, 'El movimiento no existe');
    perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
    perform _exigir(m.estado_op not in ('entregado', 'cancelado'), 'El movimiento ya está terminado');
    v_antes := concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                         (select nombre from operadores where id = m.operador_id),
                         (select nombre from operadores where id = m.operador2_id));
    update ops_movimientos set
           tipo = v_tipo, area = v_area,
           sentido = case when v_carga = 'trompo' and p ->> 'sentido' is null then null else coalesce(p ->> 'sentido', 'expo') end,
           carga = v_carga, linea_id = v_linea, cliente = _texto(p, 'cliente'), caja_id = v_caja, guia = _texto(p, 'guia'),
           origen_id = (p ->> 'origen_id')::uuid, destino_id = (p ->> 'destino_id')::uuid,
           unidad_id = nullif(p ->> 'unidad_id', '')::uuid, operador_id = nullif(p ->> 'operador_id', '')::uuid,
           operador2_id = nullif(p ->> 'operador2_id', '')::uuid,
           fecha = coalesce(nullif(p ->> 'fecha', '')::date, fecha), hora_cita = nullif(p ->> 'hora_cita', '')::time,
           estado_docs = case when _ops_es_cruce(v_tipo) then coalesce(estado_docs, 'layout_pending') end,
           estado_op = case when estado_op in ('pendiente', 'asignado') then case when v_asign then 'asignado' else 'pendiente' end
                            else estado_op end,
           avc_tipo = nullif(p ->> 'avc_tipo', ''), avc_fecha = nullif(p ->> 'avc_fecha', '')::date,
           avc_vence = _ops_avc_vence(nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date),
           autorizo = _texto(p, 'autorizo'), autorizo_medio = _texto(p, 'autorizo_medio'),
           forzado_motivo = case when not (v_disp ->> 'puede')::boolean then v_forzar else forzado_motivo end,
           despachador_id = case when v_asign then coalesce(despachador_id, auth.uid()) end,
           notas = _texto(p, 'notas'), actualizado_en = now()
     where id = v_id
    returning * into m;
    if v_antes is distinct from concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                                          (select nombre from operadores where id = m.operador_id),
                                          (select nombre from operadores where id = m.operador2_id)) then
      perform _ops_hist(m.id, 'asignacion', nullif(v_antes, ''),
                        nullif(concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                                         (select nombre from operadores where id = m.operador_id),
                                         (select nombre from operadores where id = m.operador2_id)), ''),
                        case when m.forzado_motivo is not null and not (v_disp ->> 'puede')::boolean then 'Forzado: ' || m.forzado_motivo end);
    end if;
  end if;
  -- Asignado ese día = trabajando
  if m.operador_id is not null then
    insert into ops_jornadas (operador_id, fecha, estado, registrado_por) values (m.operador_id, m.fecha, 'trabajando', auth.uid())
    on conflict do nothing;
  end if;
  if m.operador2_id is not null then
    insert into ops_jornadas (operador_id, fecha, estado, registrado_por) values (m.operador2_id, m.fecha, 'trabajando', auth.uid())
    on conflict do nothing;
  end if;
  perform _auditar('ops_guardar_movimiento', 'ops_movimientos', m.id, p);
  return jsonb_build_object('id', m.id, 'folio', _ops_folio(m.folio), 'estado_op', m.estado_op, 'avisos', v_disp -> 'avisos');
end $$;

-- ---------------------------------------------------------------------
-- 7. Cambiar estatus (documentos u operación), marcas y cancelar
-- ---------------------------------------------------------------------
create or replace function ops_cambiar_estado(p_id uuid, p_campo text, p_estado text, p_nota text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m     ops_movimientos;
  v_de  text;
  v_disp jsonb;
  v_ahora timestamptz := now();
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op <> 'cancelado', 'El movimiento está cancelado');
  if p_campo = 'docs' then
    perform _exigir(_ops_es_cruce(m.tipo), 'Solo los cruces llevan estatus de documentos');
    perform _exigir(p_estado = any (_ops_estados_docs()), 'Estatus de documentos no válido');
    perform _exigir(p_estado not in ('ready', 'crossing', 'closed') or m.operador_id is not null,
                    'Primero asigna operador: los documentos se le entregan a él');
    v_de := m.estado_docs;
    if v_de is not distinct from p_estado then
      return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
    end if;
    update ops_movimientos set estado_docs = p_estado, actualizado_en = v_ahora,
           estado_op = case when p_estado = 'crossing' and estado_op in ('asignado', 'en_camino', 'en_aduana') then 'cruzando'
                            when p_estado = 'closed' and estado_op <> 'entregado' and operador_id is not null then 'entregado'
                            else estado_op end,
           hora_aduana_mx = case when p_estado = 'crossing' then coalesce(hora_aduana_mx, v_ahora) else hora_aduana_mx end,
           hora_llegada = case when p_estado = 'closed' then coalesce(hora_llegada, v_ahora) else hora_llegada end
     where id = p_id returning * into m;
    perform _ops_hist(m.id, 'docs', v_de, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
  elsif p_campo = 'op' then
    perform _exigir(p_estado in ('pendiente', 'asignado', 'en_camino', 'en_aduana', 'cruzando', 'entregado'), 'Estatus no válido');
    perform _exigir(p_estado in ('pendiente') or (m.unidad_id is not null and m.operador_id is not null),
                    'Primero asigna tracto y operador');
    perform _exigir(p_estado <> 'cruzando' or _ops_es_cruce(m.tipo) or m.tipo in ('trompo', 'colocacion'),
                    'Ese movimiento no cruza');
    if p_estado = 'en_camino' and m.estado_op in ('pendiente', 'asignado') then
      v_disp := ops_disponibilidad(to_jsonb(m));
      perform _exigir((v_disp ->> 'puede')::boolean or m.forzado_motivo is not null,
        'No puede salir: ' || (select string_agg(x, '; ') from jsonb_array_elements_text(v_disp -> 'bloqueos') x));
    end if;
    v_de := m.estado_op;
    if v_de = p_estado then
      return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
    end if;
    update ops_movimientos set estado_op = p_estado, actualizado_en = v_ahora,
           hora_salida = case when p_estado = 'en_camino' then coalesce(hora_salida, v_ahora) else hora_salida end,
           hora_aduana_mx = case when p_estado in ('en_aduana') then coalesce(hora_aduana_mx, v_ahora) else hora_aduana_mx end,
           hora_aduana_us = case when p_estado = 'cruzando' then coalesce(hora_aduana_us, v_ahora) else hora_aduana_us end,
           hora_llegada = case when p_estado = 'entregado' then coalesce(hora_llegada, v_ahora) else hora_llegada end,
           estado_docs = case when estado_docs is null then null
                              when p_estado = 'cruzando' and estado_docs in ('paper_ready', 'ready') then 'crossing'
                              when p_estado = 'entregado' then 'closed'
                              else estado_docs end
     where id = p_id returning * into m;
    perform _ops_hist(m.id, 'op', v_de, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
  else
    perform _exigir(false, 'Campo no válido');
  end if;
  return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
end $$;

create or replace function ops_marcar(p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  update ops_movimientos set
         avc_tipo = case when p ? 'avc_tipo' then nullif(p ->> 'avc_tipo', '') else avc_tipo end,
         avc_fecha = case when p ? 'avc_fecha' then nullif(p ->> 'avc_fecha', '')::date else avc_fecha end,
         avc_rectificacion = coalesce((p ->> 'avc_rectificacion')::boolean, avc_rectificacion),
         inspeccionada = coalesce((p ->> 'inspeccionada')::boolean, inspeccionada),
         actualizado_en = now()
   where id = p_id returning * into m;
  update ops_movimientos set avc_vence = _ops_avc_vence(m.avc_tipo, m.avc_fecha) where id = p_id returning * into m;
  perform _ops_hist(m.id, 'marca', null, p::text);
  return jsonb_build_object('id', m.id, 'avc_vence', m.avc_vence, 'avc_estado', _ops_avc_estado(m),
                            'inspeccionada', m.inspeccionada, 'avc_rectificacion', m.avc_rectificacion);
end $$;

create or replace function ops_cancelar(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op not in ('entregado', 'cancelado'), 'El movimiento ya está terminado');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la cancelación');
  update ops_movimientos set estado_op = 'cancelado', cancelado_motivo = trim(p_motivo), actualizado_en = now() where id = p_id;
  perform _ops_hist(p_id, 'op', m.estado_op, 'cancelado', trim(p_motivo));
end $$;

-- ---------------------------------------------------------------------
-- 8. Tablero
-- ---------------------------------------------------------------------
create or replace function _ops_fila(m ops_movimientos) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', m.id, 'folio', _ops_folio(m.folio), 'area', m.area, 'tipo', m.tipo, 'sentido', m.sentido, 'carga', m.carga,
    'linea_id', m.linea_id, 'linea', (select nombre from empresas where id = m.linea_id), 'cliente', m.cliente,
    'caja_id', m.caja_id, 'caja', c.numero, 'placas', c.placas, 'vin', c.vin, 'guia', m.guia,
    'origen_id', m.origen_id, 'origen', (select nombre from ops_lugares where id = m.origen_id),
    'destino_id', m.destino_id, 'destino', (select nombre from ops_lugares where id = m.destino_id),
    'unidad_id', m.unidad_id, 'unidad', t.numero,
    'operador_id', m.operador_id, 'operador', (select nombre from operadores where id = m.operador_id),
    'operador2_id', m.operador2_id, 'operador2', (select nombre from operadores where id = m.operador2_id),
    'fecha', m.fecha, 'hora_cita', m.hora_cita, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op,
    'avc_tipo', m.avc_tipo, 'avc_fecha', m.avc_fecha, 'avc_vence', m.avc_vence, 'avc_estado', _ops_avc_estado(m),
    'avc_rectificacion', m.avc_rectificacion, 'inspeccionada', m.inspeccionada,
    'autorizo', m.autorizo, 'autorizo_medio', m.autorizo_medio, 'forzado_motivo', m.forzado_motivo,
    'despachador', (select nombre from perfiles where id = m.despachador_id),
    'hora_salida', m.hora_salida, 'hora_aduana_mx', m.hora_aduana_mx, 'hora_aduana_us', m.hora_aduana_us,
    'hora_llegada', m.hora_llegada, 'notas', m.notas, 'cancelado_motivo', m.cancelado_motivo,
    'creado_en', m.creado_en, 'actualizado_en', coalesce(m.actualizado_en, m.creado_en),
    'docs_desde', (select max(h.en) from ops_historial h where h.mov_id = m.id and h.campo in ('docs', 'alta')))
    from (select 1) z
    left join unidades c on c.id = m.caja_id
    left join unidades t on t.id = m.unidad_id
$$;

-- Movimientos del periodo (más los pendientes y en curso de antes) del área.
create or replace function ops_tablero(p_desde date, p_hasta date, p_area text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return coalesce((
    select jsonb_agg(_ops_fila(m) order by
             case m.estado_op when 'cruzando' then 0 when 'en_aduana' then 1 when 'en_camino' then 2 when 'asignado' then 3
                              when 'pendiente' then 4 when 'entregado' then 5 else 6 end,
             m.fecha, m.hora_cita nulls last, m.folio)
      from ops_movimientos m
     where (p_area is null or m.area = p_area)
       and ((m.fecha between p_desde and p_hasta)
            or (m.fecha < p_desde and m.estado_op not in ('entregado', 'cancelado')))), '[]'::jsonb);
end $$;

create or replace function ops_movimiento(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m ops_movimientos;
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  select * into m from ops_movimientos where id = p_id;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  return _ops_fila(m) || jsonb_build_object(
    'historial', coalesce((select jsonb_agg(jsonb_build_object('campo', h.campo, 'de', h.de, 'a', h.a, 'nota', h.nota,
                                                               'por', pf.nombre, 'en', h.en) order by h.en, h.id)
                             from ops_historial h left join perfiles pf on pf.id = h.por where h.mov_id = m.id), '[]'::jsonb),
    'disponibilidad', case when m.estado_op in ('pendiente', 'asignado') then ops_disponibilidad(to_jsonb(m)) end);
end $$;

-- Operadores y tractos para asignar, con su disponibilidad del día.
create or replace function ops_recursos(p_fecha date, p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return jsonb_build_object(
    'operadores', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'linea_id', o.empresa_id, 'tipo', o.tipo_operador,
        'jornada', j.estado, 'jornada_nota', j.nota,
        'movimientos', (select count(*) from ops_movimientos m where (m.operador_id = o.id or m.operador2_id = o.id)
                          and m.fecha = p_fecha and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_operador(o.id, p_fecha, null)) order by o.nombre)
        from operadores o left join empresas e on e.id = o.empresa_id
        left join ops_jornadas j on j.operador_id = o.id and j.fecha = p_fecha
       where o.activo and o.baja_en is null and (p_area is null or _ops_area_operador(o) = p_area)), '[]'::jsonb),
    'unidades', coalesce((select jsonb_agg(jsonb_build_object(
        'id', u.id, 'numero', u.numero, 'linea', e.nombre, 'linea_id', u.empresa_id, 'propia', u.propia,
        'ubicacion', ea.ubicacion,
        'operador_asignado', (select oa.nombre from asignaciones_operador a join operadores oa on oa.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null),
        'operador_asignado_id', (select a.operador_id from asignaciones_operador a where a.unidad_id = u.id and a.hasta is null),
        'movimientos', (select count(*) from ops_movimientos m where m.unidad_id = u.id and m.fecha = p_fecha
                          and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_unidad(u.id, p_fecha, null, p_area = 'americano')) order by u.numero)
        from unidades u left join empresas e on e.id = u.empresa_id left join estado_actual ea on ea.unidad_id = u.id
       where u.tipo = 'tractocamion' and u.baja_en is null
         and (u.propia or _es_linea_grupo(u.empresa_id))), '[]'::jsonb),
    'lugares', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre, 'tipo', l.tipo, 'lado', l.lado,
                                                             'ciudad', l.ciudad, 'direccion', l.direccion, 'notas', l.notas,
                                                             'activo', l.activo) order by l.nombre)
                          from ops_lugares l), '[]'::jsonb),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.nombre)
                         from empresas e where e.activo), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(distinct m.cliente) from ops_movimientos m where m.cliente is not null), '[]'::jsonb),
    'areas', to_jsonb(_ops_areas()),
    'superviso', _ops_superviso());
end $$;

-- ---------------------------------------------------------------------
-- 9. Caseta marca sola la salida y la llegada
-- ---------------------------------------------------------------------
create or replace function _ops_desde_caseta() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  m     ops_movimientos;
  v_hoy date := (new.fecha_local at time zone 'America/Matamoros')::date;
begin
  if new.estado <> 'confirmado' or new.tractocamion_id is null
     or new.tipo_movimiento not in ('entrada', 'salida')
     or (tg_op = 'UPDATE' and old.estado = 'confirmado') then
    return new;
  end if;
  if new.tipo_movimiento = 'salida' then
    select * into m from ops_movimientos
     where unidad_id = new.tractocamion_id and estado_op = 'asignado' and fecha between v_hoy - 1 and v_hoy
       and (caja_id is null or new.caja_id is null or caja_id = new.caja_id)
     order by (caja_id is not distinct from new.caja_id) desc, fecha, hora_cita nulls last, folio limit 1;
    if m.id is not null then
      update ops_movimientos set estado_op = 'en_camino', hora_salida = new.fecha_local, actualizado_en = now()
       where id = m.id;
      insert into ops_historial (mov_id, campo, de, a, nota, por)
      values (m.id, 'op', 'asignado', 'en_camino', 'Salida registrada en caseta', new.registrado_por);
    end if;
  else
    select * into m from ops_movimientos o
     where o.unidad_id = new.tractocamion_id and o.estado_op in ('en_camino', 'en_aduana', 'cruzando')
       and exists (select 1 from ops_lugares l where l.id = o.destino_id and l.tipo = 'patio_stx')
     order by o.hora_salida nulls last limit 1;
    if m.id is not null then
      update ops_movimientos set estado_op = 'entregado', hora_llegada = new.fecha_local, actualizado_en = now(),
             estado_docs = case when estado_docs is not null then 'closed' end
       where id = m.id;
      insert into ops_historial (mov_id, campo, de, a, nota, por)
      values (m.id, 'op', m.estado_op, 'entregado', 'Entrada registrada en caseta', new.registrado_por);
    end if;
  end if;
  return new;
end $$;

drop trigger if exists ops_desde_caseta on movimientos;
create trigger ops_desde_caseta after insert or update of estado on movimientos
  for each row execute function _ops_desde_caseta();

-- ---------------------------------------------------------------------
-- 10. Permisos
-- ---------------------------------------------------------------------
revoke execute on function _ops_areas(), _ops_veo(), _ops_opero(text), _ops_superviso(), _ops_lugar(text, boolean),
  _ops_estado_jornada_texto(text), _ops_area_operador(operadores), _ops_folio(bigint), _ops_estados_docs(),
  _ops_avc_vence(text, date), _ops_avc_estado(ops_movimientos), _ops_revisar_operador(uuid, date, uuid),
  _ops_revisar_unidad(uuid, date, uuid, boolean), _ops_revisar_caja(uuid, uuid, uuid), _ops_hist(uuid, text, text, text, text),
  _ops_es_cruce(text), _ops_fila(ops_movimientos), _ops_desde_caseta() from public, anon, authenticated;
revoke execute on function ops_guardar_lugar(jsonb), ops_guardar_jornada(uuid, date, text, text), ops_disponibilidad(jsonb),
  ops_guardar_movimiento(jsonb), ops_cambiar_estado(uuid, text, text, text), ops_marcar(uuid, jsonb), ops_cancelar(uuid, text),
  ops_tablero(date, date, text), ops_movimiento(uuid), ops_recursos(date, text) from public, anon;
grant execute on function ops_guardar_lugar(jsonb), ops_guardar_jornada(uuid, date, text, text), ops_disponibilidad(jsonb),
  ops_guardar_movimiento(jsonb), ops_cambiar_estado(uuid, text, text, text), ops_marcar(uuid, jsonb), ops_cancelar(uuid, text),
  ops_tablero(date, date, text), ops_movimiento(uuid), ops_recursos(date, text) to authenticated;
-- Las reglas de lectura usan _ops_veo(): debe poder ejecutarse.
grant execute on function _ops_veo(), _ops_avc_vence(text, date) to authenticated;

-- Tiempo real: el tablero se actualiza solo en todas las pantallas
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'ops_movimientos') then
    alter publication supabase_realtime add table ops_movimientos;
  end if;
end $$;
