-- =====================================================================
-- Taller — Fase 1A: órdenes de trabajo (OT) y tareas de mecánicos
--
-- 1. Órdenes de trabajo: folio OT-000001, estados, historial.
-- 2. Autorización: hasta el monto (8,000 MXN) autoriza taller; arriba
--    del monto o en taller externo autoriza la directora (o el admin).
-- 3. Tareas: taller las asigna a un mecánico o las deja libres; el
--    mecánico las inicia, pausa y termina; taller las revisa.
--    El tiempo se guarda en tramos (inicio/fin) en el servidor.
-- 4. Vistas para las pantallas y avisos push.
--
-- Todo cambio pasa por funciones que validan permisos y auditan.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------
create table ordenes_trabajo (
  id               uuid primary key default gen_random_uuid(),
  folio            int not null unique,
  unidad_id        uuid not null references unidades (id),
  km               numeric check (km is null or km >= 0),
  origen           text not null default 'taller'
                   check (origen in ('taller', 'operador', 'caseta', 'despacho')),
  prioridad        text not null default 'normal' check (prioridad in ('urgente', 'normal', 'programada')),
  tipo             text not null default 'correctiva' check (tipo in ('correctiva', 'preventiva')),
  sistema          text,
  falla            text not null check (length(trim(falla)) > 0),
  puede_rodar      boolean,
  diagnostico      text,
  trabajo_realizado text,
  externo          boolean not null default false,
  proveedor_id     uuid references proveedores (id),
  costo_estimado   numeric check (costo_estimado is null or costo_estimado >= 0),
  costo_final      numeric check (costo_final is null or costo_final >= 0),
  estado           text not null default 'solicitud'
                   check (estado in ('solicitud', 'diagnostico', 'por_autorizar', 'autorizada', 'en_reparacion',
                                     'espera_refaccion', 'terminada', 'liberada', 'rechazada', 'cancelada')),
  motivo           text,               -- de rechazo o cancelación
  monto_autorizado numeric,            -- hasta cuánto se autorizó
  autorizada_por   uuid references perfiles (id),
  autorizada_en    timestamptz,
  terminada_en     timestamptz,
  liberada_por     uuid references perfiles (id),
  liberada_en      timestamptz,
  cerrada_en       timestamptz,
  creado_por       uuid references perfiles (id) default auth.uid(),
  creado_en        timestamptz not null default now(),
  actualizado_en   timestamptz not null default now()
);
-- Una sola OT abierta por unidad: lo nuevo se agrega como tarea
create unique index ot_abierta_por_unidad on ordenes_trabajo (unidad_id)
  where estado not in ('liberada', 'rechazada', 'cancelada');
create index ot_estado_idx on ordenes_trabajo (estado, creado_en desc);

create table ot_historial (
  id              bigint generated always as identity primary key,
  ot_id           uuid not null references ordenes_trabajo (id) on delete cascade,
  estado_anterior text,
  estado          text not null,
  nota            text,
  usuario_id      uuid references perfiles (id) default auth.uid(),
  en              timestamptz not null default now()
);
create index ot_historial_idx on ot_historial (ot_id, en);

create table ot_tareas (
  id                uuid primary key default gen_random_uuid(),
  ot_id             uuid not null references ordenes_trabajo (id) on delete cascade,
  descripcion       text not null check (length(trim(descripcion)) > 0),
  mecanico_id       uuid references perfiles (id),
  estado            text not null default 'libre'
                    check (estado in ('libre', 'asignada', 'en_curso', 'en_pausa', 'por_revisar', 'aprobada', 'cancelada')),
  minutos_estimados int check (minutos_estimados is null or minutos_estimados > 0),
  posicion          int,               -- orden en la cola que fija taller
  motivo_pausa      text,
  nota_mecanico     text,
  motivo_regreso    text,
  veces_regresada   int not null default 0,
  creada_por        uuid references perfiles (id) default auth.uid(),
  creada_en         timestamptz not null default now(),
  asignada_en       timestamptz,
  iniciada_en       timestamptz,
  terminada_en      timestamptz,
  aprobada_por      uuid references perfiles (id),
  aprobada_en       timestamptz,
  actualizado_en    timestamptz not null default now(),
  constraint tarea_con_mecanico check (estado in ('libre', 'cancelada') or mecanico_id is not null)
);
-- Solo una tarea en curso por mecánico
create unique index tarea_en_curso_por_mecanico on ot_tareas (mecanico_id) where estado = 'en_curso';
create index ot_tareas_ot_idx on ot_tareas (ot_id);
create index ot_tareas_cola_idx on ot_tareas (mecanico_id, estado);

-- Tiempo trabajado: un tramo por cada Iniciar/Reanudar hasta Pausar/Terminar
create table ot_tramos (
  id          bigint generated always as identity primary key,
  tarea_id    uuid not null references ot_tareas (id) on delete cascade,
  mecanico_id uuid not null references perfiles (id),
  inicio      timestamptz not null default now(),
  fin         timestamptz,
  motivo      text,                    -- por qué terminó (pausa, terminada, reasignada…)
  check (fin is null or fin >= inicio)
);
create unique index tramo_abierto_por_tarea on ot_tramos (tarea_id) where fin is null;

alter table ordenes_trabajo enable row level security;
alter table ot_historial    enable row level security;
alter table ot_tareas       enable row level security;
alter table ot_tramos       enable row level security;
create policy lectura_taller on ordenes_trabajo for select to authenticated using (tengo_modulo('taller'));
create policy lectura_taller on ot_historial    for select to authenticated using (tengo_modulo('taller'));
create policy lectura_taller on ot_tareas       for select to authenticated using (tengo_modulo('taller'));
create policy lectura_taller on ot_tramos       for select to authenticated using (tengo_modulo('taller'));
revoke insert, update, delete on ordenes_trabajo, ot_historial, ot_tareas, ot_tramos from authenticated, anon;

-- ---------------------------------------------------------------------
-- 2. Ayudantes
-- ---------------------------------------------------------------------
create or replace function _folio_ot(p_folio int) returns text
language sql immutable as $$ select 'OT-' || lpad(p_folio::text, 6, '0') $$;

create or replace function _soy_mecanico() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles where id = auth.uid() and activo and rol = 'mecanico')
$$;

-- ¿Este costo o taller externo necesita a la directora?
create or replace function _requiere_direccion(p_costo numeric, p_externo boolean) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(p_externo, false)
      or coalesce(p_costo, 0) > coalesce((ajustes_taller() ->> 'monto_autorizacion')::numeric, 8000)
$$;

create or replace function _ot_abierta(p_estado text) returns boolean
language sql immutable as $$ select p_estado not in ('liberada', 'rechazada', 'cancelada') $$;

create or replace function _cambiar_estado_ot(p_id uuid, p_estado text, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare v_antes text;
begin
  select estado into v_antes from ordenes_trabajo where id = p_id for update;
  if v_antes is not distinct from p_estado then return; end if;
  update ordenes_trabajo set
    estado         = p_estado,
    actualizado_en = now(),
    terminada_en   = case when p_estado = 'terminada' then now() else terminada_en end,
    cerrada_en     = case when not _ot_abierta(p_estado) then now() else null end
  where id = p_id;
  insert into ot_historial (ot_id, estado_anterior, estado, nota) values (p_id, v_antes, p_estado, p_nota);
end $$;

create or replace function _etiqueta_ot(p_id uuid) returns text
language sql stable security definer set search_path = public as $$
  select _folio_ot(o.folio) || ' · ' || case u.tipo when 'caja' then 'Caja ' else 'Tracto ' end || u.numero
    from ordenes_trabajo o join unidades u on u.id = o.unidad_id where o.id = p_id
$$;

-- Cierra el tramo abierto de una tarea (si hay)
create or replace function _cerrar_tramo(p_tarea uuid, p_motivo text) returns void
language sql security definer set search_path = public as $$
  update ot_tramos set fin = now(), motivo = p_motivo where tarea_id = p_tarea and fin is null
$$;

-- Si ya no quedan tareas pendientes, la OT pasa a Terminada
create or replace function _revisar_fin_ot(p_ot uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from ordenes_trabajo where id = p_ot
               and estado in ('autorizada', 'en_reparacion', 'espera_refaccion'))
     and exists (select 1 from ot_tareas where ot_id = p_ot and estado = 'aprobada')
     and not exists (select 1 from ot_tareas where ot_id = p_ot and estado not in ('aprobada', 'cancelada')) then
    perform _cambiar_estado_ot(p_ot, 'terminada', 'Todas las tareas aprobadas');
    perform _push(null, array['taller'], 'OT terminada',
      _etiqueta_ot(p_ot) || ': todas las tareas están aprobadas. Falta liberarla.',
      jsonb_build_object('pantalla', 'ot', 'ot_id', p_ot));
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 3. Órdenes de trabajo
-- ---------------------------------------------------------------------
create or replace function crear_ot(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid;
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_abierta int;
  v_folio  int;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para crear órdenes de trabajo');
  perform _exigir(exists (select 1 from unidades where id = v_unidad and propia and baja_en is null),
                  'Elige una unidad de STX activa');
  select folio into v_abierta from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
  perform _exigir(v_abierta is null, 'La unidad ya tiene abierta la ' || _folio_ot(v_abierta)
                                     || '. Agrega lo nuevo como tarea en esa OT.');
  perform _exigir(_texto(p, 'falla') is not null, 'Describe la falla o el trabajo a realizar');

  perform pg_advisory_xact_lock(hashtext('folio_ot'));
  select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
    into v_folio from ordenes_trabajo;

  insert into ordenes_trabajo (folio, unidad_id, km, origen, prioridad, tipo, sistema, falla, puede_rodar, estado)
  values (v_folio, v_unidad, (p ->> 'km')::numeric, 'taller',
          coalesce(_texto(p, 'prioridad'), 'normal'), coalesce(_texto(p, 'tipo'), 'correctiva'),
          _texto(p, 'sistema'), _texto(p, 'falla'), (p ->> 'puede_rodar')::boolean, 'diagnostico')
  returning id into v_id;
  insert into ot_historial (ot_id, estado, nota) values (v_id, 'diagnostico', 'OT creada por taller');

  -- El kilometraje de la OT actualiza el de la unidad si es mayor
  update unidades set km_actual = (p ->> 'km')::numeric, km_actualizado_en = now()
   where id = v_unidad and (p ->> 'km') is not null
     and (km_actual is null or km_actual < (p ->> 'km')::numeric);

  perform _auditar('crear_ot', 'ordenes_trabajo', v_id, p);
  return v_id;
end $$;

-- Datos de diagnóstico y costos. Si el costo sube por encima de lo
-- autorizado y le toca a la directora, vuelve a pedir autorización.
create or replace function editar_ot(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := (p ->> 'id')::uuid;
  o    ordenes_trabajo;
  v_costo numeric;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para editar órdenes de trabajo');
  select * into o from ordenes_trabajo where id = v_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(_ot_abierta(o.estado), 'La OT ya está cerrada');
  perform _exigir(not coalesce((p ->> 'externo')::boolean, o.externo)
                  or coalesce((p ->> 'proveedor_id')::uuid, o.proveedor_id) is not null,
                  'Elige el proveedor del taller externo');

  update ordenes_trabajo set
    km                = case when p ? 'km' then (p ->> 'km')::numeric else km end,
    prioridad         = coalesce(_texto(p, 'prioridad'), prioridad),
    tipo              = coalesce(_texto(p, 'tipo'), tipo),
    sistema           = case when p ? 'sistema' then _texto(p, 'sistema') else sistema end,
    falla             = coalesce(_texto(p, 'falla'), falla),
    puede_rodar       = case when p ? 'puede_rodar' then (p ->> 'puede_rodar')::boolean else puede_rodar end,
    diagnostico       = case when p ? 'diagnostico' then _texto(p, 'diagnostico') else diagnostico end,
    trabajo_realizado = case when p ? 'trabajo_realizado' then _texto(p, 'trabajo_realizado') else trabajo_realizado end,
    externo           = coalesce((p ->> 'externo')::boolean, externo),
    proveedor_id      = case when p ? 'proveedor_id' then (p ->> 'proveedor_id')::uuid else proveedor_id end,
    costo_estimado    = case when p ? 'costo_estimado' then (p ->> 'costo_estimado')::numeric else costo_estimado end,
    costo_final       = case when p ? 'costo_final' then (p ->> 'costo_final')::numeric else costo_final end,
    actualizado_en    = now()
  where id = v_id
  returning * into o;

  -- Solicitud revisada por taller → diagnóstico
  if o.estado = 'solicitud' then
    perform _cambiar_estado_ot(v_id, 'diagnostico', 'Taller revisa la solicitud');
  end if;

  -- Ya autorizada: ¿el costo rebasa lo autorizado y le toca a la directora?
  v_costo := greatest(coalesce(o.costo_final, 0), coalesce(o.costo_estimado, 0));
  if o.estado in ('autorizada', 'en_reparacion', 'espera_refaccion', 'terminada')
     and _requiere_direccion(v_costo, o.externo)
     and (v_costo > coalesce(o.monto_autorizado, 0)
          or (o.externo and not exists (select 1 from perfiles where id = o.autorizada_por
                                          and rol in ('admin', 'direccion')))) then
    perform _cambiar_estado_ot(v_id, 'por_autorizar', 'El costo subió a ' || to_char(v_costo, 'FM999,999,990')
                                                      || ' MXN: vuelve a pedir autorización');
    perform _push(null, array['direccion'], 'OT por autorizar (el costo subió)',
      _etiqueta_ot(v_id) || ': ahora ' || to_char(v_costo, 'FM999,999,990') || ' MXN.',
      jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
  end if;

  perform _auditar('editar_ot', 'ordenes_trabajo', v_id, p);
  return (select estado from ordenes_trabajo where id = v_id);
end $$;

-- Taller termina el diagnóstico: autoriza él mismo o la manda a la directora
create or replace function pedir_autorizacion_ot(p_id uuid) returns text
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para autorizar órdenes de trabajo');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.estado in ('solicitud', 'diagnostico'), 'La OT no está en diagnóstico');
  perform _exigir(o.costo_estimado is not null, 'Captura el costo estimado antes de autorizar');
  perform _exigir(not o.externo or o.proveedor_id is not null, 'Elige el proveedor del taller externo');

  if _requiere_direccion(o.costo_estimado, o.externo) and mi_rol() <> 'admin' then
    perform _cambiar_estado_ot(p_id, 'por_autorizar',
      case when o.externo then 'Taller externo' else 'Pasa del monto' end || ': espera a la directora');
    perform _push(null, array['direccion'], 'OT por autorizar',
      _etiqueta_ot(p_id) || ': ' || to_char(o.costo_estimado, 'FM999,999,990') || ' MXN'
        || case when o.externo then ' (taller externo)' else '' end || '. ' || left(o.falla, 80),
      jsonb_build_object('pantalla', 'ot', 'ot_id', p_id));
  else
    update ordenes_trabajo set monto_autorizado = o.costo_estimado, autorizada_por = auth.uid(),
                               autorizada_en = now() where id = p_id;
    perform _cambiar_estado_ot(p_id, 'autorizada', 'Autorizada por taller');
  end if;
  perform _auditar('pedir_autorizacion_ot', 'ordenes_trabajo', p_id, null);
  return (select estado from ordenes_trabajo where id = p_id);
end $$;

-- La directora (o el admin) autoriza o rechaza
create or replace function autorizar_ot(p_id uuid, p_aprobar boolean, p_motivo text default null) returns text
language plpgsql security definer set search_path = public as $$
declare
  o ordenes_trabajo;
  v_monto numeric;
  v_nuevo text;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo la directora autoriza esta OT');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.estado = 'por_autorizar', 'La OT no está esperando autorización');
  if p_aprobar then
    v_monto := greatest(coalesce(o.costo_final, 0), coalesce(o.costo_estimado, 0));
    update ordenes_trabajo set monto_autorizado = v_monto, autorizada_por = auth.uid(), autorizada_en = now(),
                               motivo = null where id = p_id;
    -- Si ya había trabajo (vuelve a autorizar por costo), regresa a reparación
    v_nuevo := case
      when exists (select 1 from ot_tareas where ot_id = p_id and estado not in ('aprobada', 'cancelada'))
        and exists (select 1 from ot_tareas where ot_id = p_id and iniciada_en is not null) then 'en_reparacion'
      when exists (select 1 from ot_tareas where ot_id = p_id and estado = 'aprobada')
        and not exists (select 1 from ot_tareas where ot_id = p_id and estado not in ('aprobada', 'cancelada'))
        then 'terminada'
      else 'autorizada' end;
    perform _cambiar_estado_ot(p_id, v_nuevo, coalesce('Autorizada: ' || nullif(trim(p_motivo), ''), 'Autorizada'));
  else
    perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo del rechazo');
    update ordenes_trabajo set motivo = trim(p_motivo) where id = p_id;
    update ot_tareas set estado = 'cancelada', actualizado_en = now()
     where ot_id = p_id and estado not in ('aprobada', 'cancelada');
    update ot_tramos set fin = now(), motivo = 'OT rechazada'
     where fin is null and tarea_id in (select id from ot_tareas where ot_id = p_id);
    perform _cambiar_estado_ot(p_id, 'rechazada', trim(p_motivo));
  end if;
  perform _push(null, array['taller'],
    case when p_aprobar then '🟢 OT autorizada' else '🔴 OT rechazada' end,
    _etiqueta_ot(p_id) || case when p_aprobar then ': ya se puede trabajar.' else ': ' || left(trim(p_motivo), 100) end,
    jsonb_build_object('pantalla', 'ot', 'ot_id', p_id));
  perform _auditar('autorizar_ot', 'ordenes_trabajo', p_id, jsonb_build_object('aprobar', p_aprobar, 'motivo', p_motivo));
  return (select estado from ordenes_trabajo where id = p_id);
end $$;

-- Cambios manuales: espera de refacción, reanudar, terminar sin tareas
create or replace function cambiar_estado_ot(p_id uuid, p_estado text, p_nota text default null) returns text
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para cambiar la OT');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(
    (p_estado = 'espera_refaccion' and o.estado in ('autorizada', 'en_reparacion'))
    or (p_estado = 'en_reparacion' and o.estado = 'espera_refaccion')
    or (p_estado = 'terminada' and o.estado in ('autorizada', 'en_reparacion', 'espera_refaccion')),
    'No se puede pasar de ' || o.estado || ' a ' || p_estado);
  if p_estado = 'terminada' then
    perform _exigir(not exists (select 1 from ot_tareas where ot_id = p_id and estado not in ('aprobada', 'cancelada')),
                    'Hay tareas sin aprobar en esta OT');
  end if;
  perform _cambiar_estado_ot(p_id, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
  perform _auditar('cambiar_estado_ot', 'ordenes_trabajo', p_id, jsonb_build_object('estado', p_estado, 'nota', p_nota));
  return p_estado;
end $$;

-- La unidad puede salir
create or replace function liberar_ot(p_id uuid, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para liberar unidades');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.estado = 'terminada', 'Solo se libera una OT terminada');
  update ordenes_trabajo set liberada_por = auth.uid(), liberada_en = now() where id = p_id;
  perform _cambiar_estado_ot(p_id, 'liberada', coalesce(nullif(trim(coalesce(p_nota, '')), ''), 'Unidad liberada'));
  perform _push(null, array['despachador', 'taller'], '🟢 Unidad liberada de taller',
    _etiqueta_ot(p_id) || ': ya puede salir.', jsonb_build_object('pantalla', 'ot', 'ot_id', p_id));
  perform _auditar('liberar_ot', 'ordenes_trabajo', p_id, jsonb_build_object('nota', p_nota));
end $$;

create or replace function cancelar_ot(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para cancelar la OT');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo de la cancelación');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(_ot_abierta(o.estado), 'La OT ya está cerrada');
  update ot_tramos set fin = now(), motivo = 'OT cancelada'
   where fin is null and tarea_id in (select id from ot_tareas where ot_id = p_id);
  update ot_tareas set estado = 'cancelada', actualizado_en = now()
   where ot_id = p_id and estado not in ('aprobada', 'cancelada');
  update ordenes_trabajo set motivo = trim(p_motivo) where id = p_id;
  perform _cambiar_estado_ot(p_id, 'cancelada', trim(p_motivo));
  perform _auditar('cancelar_ot', 'ordenes_trabajo', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

-- ---------------------------------------------------------------------
-- 4. Tareas (taller)
-- ---------------------------------------------------------------------
create or replace function _avisar_tarea(p_tarea uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas;
begin
  select * into t from ot_tareas where id = p_tarea;
  if t.estado = 'libre' then
    perform _push(null, array['mecanico'], 'Tarea disponible',
      _etiqueta_ot(t.ot_id) || ': ' || left(t.descripcion, 100), jsonb_build_object('pantalla', 'tareas'));
  elsif t.estado = 'asignada' then
    perform _push(t.mecanico_id, null,
      case when t.veces_regresada > 0 and t.motivo_regreso is not null then 'Tarea regresada para corregir'
           else 'Tarea nueva asignada' end,
      _etiqueta_ot(t.ot_id) || ': ' || left(t.descripcion, 100)
        || coalesce(' — ' || left(t.motivo_regreso, 80), ''),
      jsonb_build_object('pantalla', 'tareas'));
  end if;
end $$;

create or replace function agregar_tarea(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_ot  uuid := (p ->> 'ot_id')::uuid;
  v_mec uuid := (p ->> 'mecanico_id')::uuid;
  v_id  uuid;
  v_estado text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para agregar tareas');
  select estado into v_estado from ordenes_trabajo where id = v_ot for update;
  perform _exigir(v_estado is not null, 'La OT no existe');
  perform _exigir(_ot_abierta(v_estado) and v_estado <> 'terminada', 'La OT ya no admite tareas');
  perform _exigir(_texto(p, 'descripcion') is not null, 'Describe la tarea');
  perform _exigir(v_mec is null or exists (select 1 from perfiles where id = v_mec and activo and rol = 'mecanico'),
                  'Elige un mecánico activo');
  insert into ot_tareas (ot_id, descripcion, mecanico_id, estado, minutos_estimados, asignada_en)
  values (v_ot, _texto(p, 'descripcion'), v_mec, case when v_mec is null then 'libre' else 'asignada' end,
          (p ->> 'minutos_estimados')::int, case when v_mec is not null then now() end)
  returning id into v_id;
  if v_estado = 'solicitud' then
    perform _cambiar_estado_ot(v_ot, 'diagnostico', 'Taller revisa la solicitud');
  end if;
  perform _avisar_tarea(v_id);
  perform _auditar('agregar_tarea', 'ot_tareas', v_id, p);
  return v_id;
end $$;

create or replace function editar_tarea(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_id uuid := (p ->> 'id')::uuid;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para editar tareas');
  perform _exigir(_texto(p, 'descripcion') is not null, 'Describe la tarea');
  update ot_tareas set descripcion = _texto(p, 'descripcion'),
                       minutos_estimados = (p ->> 'minutos_estimados')::int, actualizado_en = now()
   where id = v_id and estado not in ('aprobada', 'cancelada');
  perform _exigir(found, 'La tarea ya está cerrada o no existe');
  perform _auditar('editar_tarea', 'ot_tareas', v_id, p);
end $$;

-- Asigna, reasigna o deja libre (p_mecanico null). Si estaba en curso, se pausa.
create or replace function asignar_tarea(p_id uuid, p_mecanico uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para asignar tareas');
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(found, 'La tarea no existe');
  perform _exigir(t.estado in ('libre', 'asignada', 'en_curso', 'en_pausa'), 'La tarea ya se terminó');
  perform _exigir(p_mecanico is null or exists (select 1 from perfiles where id = p_mecanico and activo and rol = 'mecanico'),
                  'Elige un mecánico activo');
  if t.mecanico_id is not distinct from p_mecanico then return; end if;
  perform _cerrar_tramo(p_id, 'Reasignada');
  update ot_tareas set
    mecanico_id = p_mecanico,
    estado      = case when p_mecanico is null then 'libre' else 'asignada' end,
    asignada_en = case when p_mecanico is null then null else now() end,
    posicion    = null,
    motivo_pausa = null,
    actualizado_en = now()
  where id = p_id;
  if t.mecanico_id is not null and t.estado in ('en_curso', 'en_pausa', 'asignada') then
    perform _push(t.mecanico_id, null, 'Tarea reasignada',
      _etiqueta_ot(t.ot_id) || ': ' || left(t.descripcion, 80) || ' ya no está en tu cola.',
      jsonb_build_object('pantalla', 'tareas'));
  end if;
  perform _avisar_tarea(p_id);
  perform _auditar('asignar_tarea', 'ot_tareas', p_id, jsonb_build_object('mecanico_id', p_mecanico));
end $$;

create or replace function cancelar_tarea(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_ot uuid;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para cancelar tareas');
  perform _cerrar_tramo(p_id, 'Cancelada');
  update ot_tareas set estado = 'cancelada', actualizado_en = now()
   where id = p_id and estado not in ('aprobada', 'cancelada')
  returning ot_id into v_ot;
  perform _exigir(v_ot is not null, 'La tarea ya está cerrada o no existe');
  perform _revisar_fin_ot(v_ot);
  perform _auditar('cancelar_tarea', 'ot_tareas', p_id, null);
end $$;

-- Taller revisa lo que el mecánico terminó
create or replace function revisar_tarea(p_id uuid, p_aprobar boolean, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para revisar tareas');
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(found, 'La tarea no existe');
  perform _exigir(t.estado = 'por_revisar', 'La tarea no está por revisar');
  if p_aprobar then
    update ot_tareas set estado = 'aprobada', aprobada_por = auth.uid(), aprobada_en = now(), actualizado_en = now()
     where id = p_id;
    perform _revisar_fin_ot(t.ot_id);
  else
    perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe qué hay que corregir');
    update ot_tareas set estado = 'asignada', motivo_regreso = trim(p_motivo), veces_regresada = veces_regresada + 1,
                         terminada_en = null, posicion = 0, actualizado_en = now()
     where id = p_id;
    perform _avisar_tarea(p_id);
  end if;
  perform _auditar('revisar_tarea', 'ot_tareas', p_id, jsonb_build_object('aprobar', p_aprobar, 'motivo', p_motivo));
end $$;

-- Orden de la cola de un mecánico (lista de tareas en el orden deseado)
create or replace function ordenar_cola(p_mecanico uuid, p_tareas uuid[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para ordenar la cola');
  update ot_tareas t set posicion = x.i, actualizado_en = now()
    from unnest(p_tareas) with ordinality as x(id, i)
   where t.id = x.id and t.mecanico_id = p_mecanico and t.estado in ('asignada', 'en_pausa');
  perform _auditar('ordenar_cola', 'ot_tareas', p_mecanico, to_jsonb(p_tareas));
end $$;

-- ---------------------------------------------------------------------
-- 5. Tareas (mecánico)
-- ---------------------------------------------------------------------
create or replace function _mi_tarea(p_id uuid) returns ot_tareas
language plpgsql security definer set search_path = public as $$
declare t ot_tareas;
begin
  perform _exigir(_soy_mecanico(), 'Solo los mecánicos trabajan tareas');
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(found, 'La tarea no existe');
  perform _exigir(t.mecanico_id = auth.uid(), 'Esta tarea no es tuya. Habla con Alexis o el jefe de taller.');
  return t;
end $$;

create or replace function tomar_tarea(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(_soy_mecanico(), 'Solo los mecánicos toman tareas');
  update ot_tareas set mecanico_id = auth.uid(), estado = 'asignada', asignada_en = now(), actualizado_en = now()
   where id = p_id and estado = 'libre';
  perform _exigir(found, 'Otro mecánico ya tomó esta tarea');
  perform _auditar('tomar_tarea', 'ot_tareas', p_id, null);
end $$;

create or replace function iniciar_tarea(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  t ot_tareas := _mi_tarea(p_id);
  v_ot text;
  v_otra text;
begin
  perform _exigir(t.estado in ('asignada', 'en_pausa'), 'La tarea no se puede iniciar');
  select estado into v_ot from ordenes_trabajo where id = t.ot_id for update;
  perform _exigir(v_ot <> 'por_autorizar', 'La OT espera la autorización de la directora. Aún no se puede trabajar.');
  perform _exigir(v_ot in ('solicitud', 'diagnostico', 'autorizada', 'en_reparacion', 'espera_refaccion'),
                  'La OT ya no está abierta');
  select descripcion into v_otra from ot_tareas where mecanico_id = auth.uid() and estado = 'en_curso';
  perform _exigir(v_otra is null, 'Ya tienes una tarea en curso (' || left(coalesce(v_otra, ''), 60) || '). Páusala o termínala primero.');
  insert into ot_tramos (tarea_id, mecanico_id) values (p_id, auth.uid());
  update ot_tareas set estado = 'en_curso', iniciada_en = coalesce(iniciada_en, now()), motivo_pausa = null,
                       actualizado_en = now()
   where id = p_id;
  if v_ot in ('autorizada', 'espera_refaccion') then
    perform _cambiar_estado_ot(t.ot_id, 'en_reparacion', 'Mecánico inició una tarea');
  elsif v_ot = 'solicitud' then
    perform _cambiar_estado_ot(t.ot_id, 'diagnostico', 'Mecánico inició una tarea');
  end if;
  perform _auditar('iniciar_tarea', 'ot_tareas', p_id, null);
end $$;

create or replace function pausar_tarea(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas := _mi_tarea(p_id);
begin
  perform _exigir(t.estado = 'en_curso', 'La tarea no está en curso');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Elige el motivo de la pausa');
  perform _cerrar_tramo(p_id, 'Pausa: ' || trim(p_motivo));
  update ot_tareas set estado = 'en_pausa', motivo_pausa = trim(p_motivo), actualizado_en = now() where id = p_id;
  perform _auditar('pausar_tarea', 'ot_tareas', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

create or replace function terminar_tarea(p_id uuid, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas := _mi_tarea(p_id);
begin
  perform _exigir(t.estado in ('en_curso', 'en_pausa'), 'Inicia la tarea antes de terminarla');
  perform _cerrar_tramo(p_id, 'Terminada');
  update ot_tareas set estado = 'por_revisar', nota_mecanico = nullif(trim(coalesce(p_nota, '')), ''),
                       terminada_en = now(), motivo_pausa = null, actualizado_en = now()
   where id = p_id;
  perform _push(null, array['taller'], 'Tarea terminada, por revisar',
    _etiqueta_ot(t.ot_id) || ': ' || left(t.descripcion, 80) || ' — ' ||
      coalesce((select nombre from perfiles where id = auth.uid()), 'mecánico'),
    jsonb_build_object('pantalla', 'ot', 'ot_id', t.ot_id));
  perform _auditar('terminar_tarea', 'ot_tareas', p_id, jsonb_build_object('nota', p_nota));
end $$;

-- ---------------------------------------------------------------------
-- 6. Vistas
-- ---------------------------------------------------------------------
create view v_tareas as
select t.id, t.ot_id, o.folio, _folio_ot(o.folio) as folio_texto, o.estado as estado_ot, o.prioridad,
       u.tipo as unidad_tipo, u.numero as unidad_numero,
       t.descripcion, t.estado, t.mecanico_id, m.nombre as mecanico,
       t.minutos_estimados, t.posicion, t.motivo_pausa, t.nota_mecanico, t.motivo_regreso, t.veces_regresada,
       t.creada_en, t.asignada_en, t.iniciada_en, t.terminada_en, t.aprobada_en,
       ab.inicio as en_curso_desde,
       coalesce(tr.segundos, 0) / 60.0 as minutos_trabajados,
       extract(epoch from (coalesce(t.aprobada_en, now()) - coalesce(t.asignada_en, t.creada_en))) / 60.0
         as minutos_totales,
       case o.prioridad when 'urgente' then 0 when 'normal' then 1 else 2 end as prioridad_orden
  from ot_tareas t
  join ordenes_trabajo o on o.id = t.ot_id
  join unidades u on u.id = o.unidad_id
  left join perfiles m on m.id = t.mecanico_id
  left join ot_tramos ab on ab.tarea_id = t.id and ab.fin is null
  left join lateral (
    select sum(extract(epoch from (coalesce(x.fin, now()) - x.inicio))) as segundos
      from ot_tramos x where x.tarea_id = t.id
  ) tr on true;
alter view v_tareas set (security_invoker = true);

create view v_ordenes_trabajo as
select o.id, o.folio, _folio_ot(o.folio) as folio_texto, o.unidad_id, u.tipo as unidad_tipo, u.numero as unidad_numero,
       u.marca, u.modelo, o.km, o.origen, o.prioridad, o.tipo, o.sistema, o.falla, o.puede_rodar, o.diagnostico,
       o.trabajo_realizado, o.externo, o.proveedor_id, pr.nombre as proveedor,
       o.costo_estimado, o.costo_final, o.monto_autorizado, o.estado, o.motivo,
       _requiere_direccion(greatest(coalesce(o.costo_final, 0), coalesce(o.costo_estimado, 0)), o.externo)
         as requiere_direccion,
       o.autorizada_por, pa.nombre as autorizada_por_nombre, o.autorizada_en,
       o.terminada_en, o.liberada_en, o.cerrada_en, o.creado_por, pc.nombre as creado_por_nombre, o.creado_en,
       o.actualizado_en,
       extract(day from (coalesce(o.cerrada_en, now()) - o.creado_en))::int as dias_abierta,
       coalesce(tt.total, 0) as tareas_total,
       coalesce(tt.aprobadas, 0) as tareas_aprobadas,
       coalesce(tt.por_revisar, 0) as tareas_por_revisar,
       coalesce(tt.en_curso, 0) as tareas_en_curso,
       coalesce(tt.libres, 0) as tareas_libres
  from ordenes_trabajo o
  join unidades u on u.id = o.unidad_id
  left join proveedores pr on pr.id = o.proveedor_id
  left join perfiles pa on pa.id = o.autorizada_por
  left join perfiles pc on pc.id = o.creado_por
  left join lateral (
    select count(*) filter (where estado <> 'cancelada') as total,
           count(*) filter (where estado = 'aprobada') as aprobadas,
           count(*) filter (where estado = 'por_revisar') as por_revisar,
           count(*) filter (where estado = 'en_curso') as en_curso,
           count(*) filter (where estado = 'libre') as libres
      from ot_tareas where ot_id = o.id
  ) tt on true;
alter view v_ordenes_trabajo set (security_invoker = true);

create view v_ot_historial as
select h.id, h.ot_id, h.estado_anterior, h.estado, h.nota, h.en, p.nombre as usuario
  from ot_historial h left join perfiles p on p.id = h.usuario_id;
alter view v_ot_historial set (security_invoker = true);

-- Mecánicos activos (para asignar y para el tablero)
create view v_mecanicos as
select p.id, p.nombre from perfiles p where p.activo and p.rol = 'mecanico';
alter view v_mecanicos set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 7. Permisos de ejecución
-- ---------------------------------------------------------------------
-- _folio_ot y _requiere_direccion los usan las vistas (con los permisos de quien consulta)
revoke execute on function _soy_mecanico(), _ot_abierta(text),
  _cambiar_estado_ot(uuid, text, text), _etiqueta_ot(uuid), _cerrar_tramo(uuid, text), _revisar_fin_ot(uuid),
  _avisar_tarea(uuid), _mi_tarea(uuid)
  from public, anon, authenticated;
revoke execute on function crear_ot(jsonb), editar_ot(jsonb), pedir_autorizacion_ot(uuid), autorizar_ot(uuid, boolean, text),
  cambiar_estado_ot(uuid, text, text), liberar_ot(uuid, text), cancelar_ot(uuid, text),
  agregar_tarea(jsonb), editar_tarea(jsonb), asignar_tarea(uuid, uuid), cancelar_tarea(uuid),
  revisar_tarea(uuid, boolean, text), ordenar_cola(uuid, uuid[]),
  tomar_tarea(uuid), iniciar_tarea(uuid), pausar_tarea(uuid, text), terminar_tarea(uuid, text)
  from public, anon;
grant execute on function crear_ot(jsonb), editar_ot(jsonb), pedir_autorizacion_ot(uuid), autorizar_ot(uuid, boolean, text),
  cambiar_estado_ot(uuid, text, text), liberar_ot(uuid, text), cancelar_ot(uuid, text),
  agregar_tarea(jsonb), editar_tarea(jsonb), asignar_tarea(uuid, uuid), cancelar_tarea(uuid),
  revisar_tarea(uuid, boolean, text), ordenar_cola(uuid, uuid[]),
  tomar_tarea(uuid), iniciar_tarea(uuid), pausar_tarea(uuid, text), terminar_tarea(uuid, text)
  to authenticated;
revoke execute on function _folio_ot(int), _requiere_direccion(numeric, boolean) from public, anon;
grant execute on function _folio_ot(int), _requiere_direccion(numeric, boolean) to authenticated;
revoke all on v_tareas, v_ordenes_trabajo, v_ot_historial, v_mecanicos from anon;
grant select on v_tareas, v_ordenes_trabajo, v_ot_historial, v_mecanicos to authenticated;
