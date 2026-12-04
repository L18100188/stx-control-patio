-- =====================================================================
-- STX Control de Patio — Controles para que no se brinquen las reglas
--
--  1. Pase: datos para mostrar "PUEDE SALIR / NO LIBERAR" y la lista de
--     unidades en espera de autorización (para la caseta).
--  2. Recordatorio por correo de pendientes sin decisión (configurable).
--  3. Conteo físico del patio: el guardia marca lo que ve y el sistema
--     avisa las diferencias contra el inventario.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Pase de un movimiento y unidades en espera
-- ---------------------------------------------------------------------
create or replace function pase_movimiento(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', m.id, 'tipo_movimiento', m.tipo_movimiento, 'tipo_operacion', m.tipo_operacion, 'estado', m.estado,
    'caja', cj.numero, 'tractocamion', tr.numero, 'condicion', m.condicion_caja,
    'operador', coalesce(op.nombre, fo.nombre), 'empresa', em.nombre,
    'fecha', m.fecha_local, 'registro', pr.nombre,
    'motivo_retencion', m.motivo_retencion, 'motivo_conflicto', m.motivo_conflicto,
    'tiene_anomalia', exists (select 1 from inspecciones i where i.movimiento_id = m.id and i.tiene_anomalia),
    'decision', au.decision, 'decidio', pa.nombre, 'motivo_decision', au.motivo, 'fecha_decision', au.fecha,
    'folio_intercambio', it.folio)
    from movimientos m
    left join unidades cj on cj.id = m.caja_id
    left join unidades tr on tr.id = m.tractocamion_id
    left join operadores op on op.id = m.operador_id
    left join firmas fo on fo.movimiento_id = m.id and fo.firmante = 'operador'
    left join empresas em on em.id = m.empresa_id
    left join perfiles pr on pr.id = m.registrado_por
    left join autorizaciones au on au.movimiento_id = m.id
    left join perfiles pa on pa.id = au.autorizado_por
    left join intercambios it on m.id in (it.entrada_movimiento_id, it.salida_movimiento_id)
   where m.id = p_id and mi_rol() is not null
$$;

-- Unidades esperando decisión y las decididas en las últimas 3 horas
create or replace function unidades_en_espera()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(pase_movimiento(m.id) order by m.fecha_local desc), '[]')
    from movimientos m
   where mi_rol() is not null
     and m.tipo_movimiento in ('entrada', 'salida')
     and (m.estado in ('pendiente_autorizacion', 'conflicto')
          or (m.resuelto_en > now() - interval '3 hours'
              and exists (select 1 from autorizaciones a where a.movimiento_id = m.id)))
$$;

-- ---------------------------------------------------------------------
-- Cola genérica de avisos por correo (recordatorios y conteos)
-- ---------------------------------------------------------------------
create table correos_avisos (
  id           bigint generated always as identity primary key,
  tipo         text not null check (tipo in ('recordatorio', 'conteo')),
  referencia   jsonb not null,           -- recordatorio: {"movimientos": [...]} · conteo: {"conteo_id": "..."}
  creado_en    timestamptz not null default now(),
  enviado_en   timestamptz,
  intentos     int not null default 0,
  ultimo_error text
);
create index correos_avisos_pend_idx on correos_avisos (creado_en) where enviado_en is null;
alter table correos_avisos enable row level security;
create policy lectura_admin on correos_avisos for select to authenticated using (mi_rol() = 'admin');
revoke all on correos_avisos from anon;

-- ---------------------------------------------------------------------
-- 2. Recordatorio de pendientes sin decisión
-- ---------------------------------------------------------------------
insert into configuracion (clave, valor)
values ('recordatorio_pendientes', '{"activo": true, "minutos": 30, "repetir_cada": 60}')
on conflict (clave) do nothing;

alter table movimientos add column ultimo_recordatorio timestamptz;

create or replace function guardar_recordatorio(p_activo boolean, p_minutos int, p_repetir int)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia los recordatorios');
  perform _exigir(p_minutos between 5 and 1440, 'El primer aviso debe ser entre 5 y 1440 minutos');
  perform _exigir(p_repetir between 15 and 1440, 'La repetición debe ser entre 15 y 1440 minutos');
  update configuracion
     set valor = jsonb_build_object('activo', p_activo, 'minutos', p_minutos, 'repetir_cada', p_repetir)
   where clave = 'recordatorio_pendientes';
  perform _auditar('configurar_recordatorio', 'configuracion', null,
                   jsonb_build_object('activo', p_activo, 'minutos', p_minutos, 'repetir_cada', p_repetir));
  return jsonb_build_object('activo', p_activo, 'minutos', p_minutos, 'repetir_cada', p_repetir);
end $$;

-- Junta los pendientes vencidos en un solo correo de recordatorio
create or replace function _recordatorios_pendientes()
returns int language plpgsql security definer set search_path = public as $$
declare
  cfg jsonb := (select valor from configuracion where clave = 'recordatorio_pendientes');
  ids uuid[];
begin
  if cfg is null or not coalesce((cfg->>'activo')::boolean, false) then return 0; end if;
  select array_agg(m.id order by m.fecha_local) into ids
    from movimientos m
   where m.estado in ('pendiente_autorizacion', 'conflicto')
     and ((m.ultimo_recordatorio is null
           and m.recibido_en < now() - make_interval(mins => (cfg->>'minutos')::int))
          or m.ultimo_recordatorio < now() - make_interval(mins => (cfg->>'repetir_cada')::int));
  if ids is null then return 0; end if;
  insert into correos_avisos (tipo, referencia) values ('recordatorio', jsonb_build_object('movimientos', to_jsonb(ids)));
  update movimientos set ultimo_recordatorio = now() where id = any (ids);
  return cardinality(ids);
end $$;

-- El reloj ahora también revisa recordatorios y la cola de avisos
create or replace function _tick_correos(p_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  nuevos int := _inventarios_programados();
  recordatorios int := _recordatorios_pendientes();
  pendientes int;
begin
  select (select count(*) from correos_inventario where enviado_en is null and intentos < 5)
       + (select count(*) from correos_pendientes where enviado_en is null and intentos < 5)
       + (select count(*) from correos_avisos where enviado_en is null and intentos < 5)
    into pendientes;
  if pendientes > 0 and p_url is not null and to_regproc('net.http_post') is not null then
    perform net.http_post(url := p_url, body := '{}'::jsonb, headers := '{"Content-Type": "application/json"}'::jsonb);
  end if;
  return jsonb_build_object('inventarios_nuevos', nuevos, 'recordatorios', recordatorios, 'pendientes', pendientes);
end $$;

-- ---------------------------------------------------------------------
-- 3. Conteo físico del patio
-- ---------------------------------------------------------------------
create table conteos (
  id            uuid primary key default gen_random_uuid(),
  iniciado_por  uuid not null references perfiles (id),
  iniciado_en   timestamptz not null default now(),
  cerrado_por   uuid references perfiles (id),
  cerrado_en    timestamptz,
  notas         text
);
create unique index conteos_uno_abierto on conteos ((true)) where cerrado_en is null;

create table conteo_items (
  id          uuid primary key default gen_random_uuid(),
  conteo_id   uuid not null references conteos (id),
  unidad_id   uuid references unidades (id),        -- null = encontrada sin registro
  numero      text not null,
  tipo        tipo_unidad,
  en_sistema  boolean not null,                     -- estaba en el inventario al iniciar
  encontrada  boolean,                              -- null = falta revisar
  marcado_por uuid references perfiles (id),
  marcado_en  timestamptz,
  unique (conteo_id, numero)
);

alter table conteos      enable row level security;
alter table conteo_items enable row level security;
create policy lectura_usuarios_activos on conteos      for select to authenticated using (mi_rol() is not null);
create policy lectura_usuarios_activos on conteo_items for select to authenticated using (mi_rol() is not null);
revoke all on conteos, conteo_items from anon;

-- Inicia un conteo con la foto del inventario actual (o devuelve el abierto)
create or replace function iniciar_conteo()
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  select id into v_id from conteos where cerrado_en is null;
  if v_id is not null then return v_id; end if;
  insert into conteos (iniciado_por) values (auth.uid()) returning id into v_id;
  insert into conteo_items (conteo_id, unidad_id, numero, tipo, en_sistema)
  select v_id, u.id, u.numero, u.tipo, true
    from estado_actual e join unidades u on u.id = e.unidad_id
   where e.ubicacion <> 'fuera';
  return v_id;
end $$;

-- Marca una unidad como encontrada o no. Si el número no estaba en el
-- inventario y se encontró, se agrega como "sin registro".
create or replace function marcar_conteo(p_conteo uuid, p_numero text, p_encontrada boolean, p_tipo text default 'caja')
returns void language plpgsql security definer set search_path = public as $$
declare v_num text := upper(trim(p_numero));
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  perform _exigir(exists (select 1 from conteos where id = p_conteo and cerrado_en is null), 'El conteo ya está cerrado');
  perform _exigir(length(v_num) > 0, 'Escribe el número');
  update conteo_items set encontrada = p_encontrada, marcado_por = auth.uid(), marcado_en = now()
   where conteo_id = p_conteo and upper(numero) = v_num;
  if not found then
    perform _exigir(p_encontrada, 'Ese número no está en el inventario');
    insert into conteo_items (conteo_id, unidad_id, numero, tipo, en_sistema, encontrada, marcado_por, marcado_en)
    values (p_conteo, (select id from unidades where upper(trim(numero)) = v_num and tipo = p_tipo::tipo_unidad),
            v_num, p_tipo::tipo_unidad, false, true, auth.uid(), now());
  end if;
end $$;

-- Cierra el conteo y manda el resultado por correo
create or replace function cerrar_conteo(p_conteo uuid, p_notas text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  faltan int;
  no_encontradas int;
  sin_registro int;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  select count(*) filter (where encontrada is null),
         count(*) filter (where en_sistema and encontrada = false),
         count(*) filter (where not en_sistema)
    into faltan, no_encontradas, sin_registro
    from conteo_items where conteo_id = p_conteo;
  perform _exigir(faltan = 0, format('Faltan %s unidades por revisar', faltan));
  update conteos set cerrado_por = auth.uid(), cerrado_en = now(), notas = nullif(trim(p_notas), '')
   where id = p_conteo and cerrado_en is null;
  perform _exigir(found, 'El conteo ya estaba cerrado');
  insert into correos_avisos (tipo, referencia) values ('conteo', jsonb_build_object('conteo_id', p_conteo));
  perform _auditar('cerrar_conteo', 'conteos', p_conteo,
                   jsonb_build_object('no_encontradas', no_encontradas, 'sin_registro', sin_registro));
  return jsonb_build_object('no_encontradas', no_encontradas, 'sin_registro', sin_registro);
end $$;

-- Resumen de conteos para la app
create view v_conteos as
select c.id, c.iniciado_en, c.cerrado_en, c.notas,
       pi.nombre as iniciado_por, pc.nombre as cerrado_por,
       count(i.*) filter (where i.en_sistema)                             as en_sistema,
       count(i.*) filter (where i.en_sistema and i.encontrada)            as encontradas,
       count(i.*) filter (where i.en_sistema and i.encontrada = false)    as no_encontradas,
       count(i.*) filter (where not i.en_sistema)                         as sin_registro,
       count(i.*) filter (where i.encontrada is null)                     as por_revisar
  from conteos c
  left join conteo_items i on i.conteo_id = c.id
  left join perfiles pi on pi.id = c.iniciado_por
  left join perfiles pc on pc.id = c.cerrado_por
 group by c.id, pi.nombre, pc.nombre;
alter view v_conteos set (security_invoker = true);

-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function pase_movimiento(uuid), unidades_en_espera(), guardar_recordatorio(boolean, int, int),
                           _recordatorios_pendientes(), _tick_correos(text), iniciar_conteo(),
                           marcar_conteo(uuid, text, boolean, text), cerrar_conteo(uuid, text)
  from public, anon;
grant execute on function pase_movimiento(uuid), unidades_en_espera(), guardar_recordatorio(boolean, int, int),
                          iniciar_conteo(), marcar_conteo(uuid, text, boolean, text), cerrar_conteo(uuid, text)
  to authenticated;
revoke execute on function _recordatorios_pendientes(), _tick_correos(text) from authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table conteo_items;
  end if;
end $$;
