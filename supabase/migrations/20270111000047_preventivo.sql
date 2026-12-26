-- =====================================================================
-- 2.13.0 · Fase 3: Preventivo
-- Plan de servicios por km o por días (lo que pase primero), estado por
-- unidad, OT preventiva con sus tareas, reinicio al terminar la OT,
-- avisos a taller y reporte de cumplimiento. Solo lo ve taller.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------
create table if not exists servicios_preventivos (
  id           uuid primary key default gen_random_uuid(),
  nombre       text not null,
  tipo_unidad  tipo_unidad not null,
  cada_km      numeric check (cada_km is null or cada_km > 0),
  cada_dias    int check (cada_dias is null or cada_dias > 0),
  sistema      text,
  tareas       text[] not null default '{}',
  activo       boolean not null default true,
  orden        int not null default 0,
  creado_en    timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  check (cada_km is not null or cada_dias is not null),
  check (tipo_unidad = 'tractocamion' or cada_km is null)   -- las cajas no llevan km
);
create unique index if not exists servicio_preventivo_nombre on servicios_preventivos (tipo_unidad, upper(nombre));

-- Último servicio hecho por unidad (sin fila = aún no se captura)
create table if not exists preventivo_unidad (
  unidad_id     uuid not null references unidades (id) on delete cascade,
  servicio_id   uuid not null references servicios_preventivos (id) on delete cascade,
  ultimo_km     numeric,
  ultima_fecha  date,
  ultima_ot_id  uuid references ordenes_trabajo (id),
  aplica        boolean not null default true,
  avisado_en    timestamptz,               -- aviso de vencido ya enviado (se limpia al hacerlo)
  actualizado_por uuid references perfiles (id) default auth.uid(),
  actualizado_en timestamptz not null default now(),
  primary key (unidad_id, servicio_id)
);

-- Servicios incluidos en una OT preventiva y cuándo tocaba hacerlos
create table if not exists ot_servicios (
  ot_id        uuid not null references ordenes_trabajo (id) on delete cascade,
  servicio_id  uuid not null references servicios_preventivos (id),
  debia_km     numeric,
  debia_fecha  date,
  hecho_km     numeric,
  hecho_fecha  date,
  a_tiempo     boolean,
  primary key (ot_id, servicio_id)
);

alter table servicios_preventivos enable row level security;
alter table preventivo_unidad enable row level security;
alter table ot_servicios enable row level security;
drop policy if exists lectura_taller on servicios_preventivos;
drop policy if exists lectura_taller on preventivo_unidad;
drop policy if exists lectura_taller on ot_servicios;
create policy lectura_taller on servicios_preventivos for select to authenticated using (tengo_modulo('taller'));
create policy lectura_taller on preventivo_unidad for select to authenticated using (tengo_modulo('taller'));
create policy lectura_taller on ot_servicios for select to authenticated using (tengo_modulo('taller'));

-- ---------------------------------------------------------------------
-- 2. Plan típico (solo si el catálogo está vacío)
-- ---------------------------------------------------------------------
insert into servicios_preventivos (nombre, tipo_unidad, cada_km, cada_dias, sistema, tareas, orden)
select * from (values
  ('Servicio de motor (aceite y filtros)', 'tractocamion'::tipo_unidad, 25000, 120, 'Motor',
     array['Cambiar aceite de motor', 'Cambiar filtro de aceite', 'Cambiar filtros de combustible',
           'Revisar fugas y niveles'], 1),
  ('Engrasado general', 'tractocamion', 10000, 30, 'Dirección y suspensión',
     array['Engrasar chasis, crucetas y dirección', 'Engrasar quinta rueda'], 2),
  ('Revisión de frenos', 'tractocamion', 25000, 90, 'Frenos y aire',
     array['Revisar balatas y tambores', 'Ajustar matracas', 'Purgar tanques de aire'], 3),
  ('Filtro de aire', 'tractocamion', 50000, 180, 'Motor',
     array['Cambiar filtro de aire', 'Revisar ductos y abrazaderas'], 4),
  ('Llantas: alineación y rotación', 'tractocamion', 50000, 180, 'Llantas',
     array['Revisar presión y desgaste', 'Alinear', 'Rotar llantas si hace falta'], 5),
  ('Sistema eléctrico y baterías', 'tractocamion', 60000, 180, 'Eléctrico y luces',
     array['Probar baterías y alternador', 'Limpiar terminales', 'Revisar luces'], 6),
  ('Anticongelante y mangueras', 'tractocamion', 100000, 365, 'Motor',
     array['Revisar o cambiar anticongelante', 'Revisar mangueras y bandas'], 7),
  ('Transmisión y diferenciales', 'tractocamion', 150000, 365, 'Tren motriz',
     array['Cambiar aceite de transmisión', 'Cambiar aceite de diferenciales'], 8),
  ('Engrasado de caja', 'caja', null, 30, 'Dirección y suspensión',
     array['Engrasar mamelones y ejes', 'Engrasar patines'], 1),
  ('Luces y conexiones', 'caja', null, 30, 'Eléctrico y luces',
     array['Revisar luces y cableado', 'Revisar conector y mangueras de aire'], 2),
  ('Frenos de caja', 'caja', null, 90, 'Frenos y aire',
     array['Revisar balatas y tambores', 'Ajustar matracas', 'Revisar cámaras de aire'], 3),
  ('Puertas, bisagras y sellos', 'caja', null, 90, 'Carrocería y caja',
     array['Revisar y engrasar bisagras', 'Revisar sellos y chapas'], 4),
  ('Piso, paredes y techo', 'caja', null, 180, 'Carrocería y caja',
     array['Revisar piso, paredes y techo', 'Reportar golpes o filtraciones'], 5),
  ('Mazas y baleros', 'caja', null, 365, 'Llantas',
     array['Revisar mazas y baleros', 'Cambiar grasa o aceite de mazas'], 6)
) v(nombre, tipo_unidad, cada_km, cada_dias, sistema, tareas, orden)
where not exists (select 1 from servicios_preventivos);

-- ---------------------------------------------------------------------
-- 3. Estado de cada servicio por unidad
-- ---------------------------------------------------------------------
create or replace function _preventivo_filas(p_unidad uuid default null)
returns table (unidad_id uuid, unidad_tipo text, numero text, km_actual numeric, servicio_id uuid, servicio text,
               sistema text, cada_km numeric, cada_dias int, aplica boolean, ultimo_km numeric, ultima_fecha date,
               proximo_km numeric, km_restantes numeric, proxima_fecha date, dias_restantes int, en_ot text,
               en_ot_id uuid, avance numeric, estado text)
language sql stable security definer set search_path = public as $$
  with a as (
    select coalesce((ajustes_taller() ->> 'preventivo_aviso_km')::numeric, 2000) as km,
           coalesce((ajustes_taller() ->> 'preventivo_aviso_dias')::int, 7) as dias,
           (now() at time zone 'America/Matamoros')::date as hoy
  ), b as (
    select u.id as unidad_id, u.tipo::text as unidad_tipo, u.numero, u.km_actual, s.id as servicio_id,
           s.nombre as servicio, s.sistema, s.cada_km, s.cada_dias, s.orden,
           coalesce(p.aplica, true) as aplica, p.ultimo_km, p.ultima_fecha,
           p.ultimo_km + s.cada_km as proximo_km,
           p.ultima_fecha + s.cada_dias as proxima_fecha,
           (select _folio_ot(o.folio) from ot_servicios os join ordenes_trabajo o on o.id = os.ot_id
             where os.servicio_id = s.id and o.unidad_id = u.id and _ot_abierta(o.estado) and os.hecho_fecha is null
             limit 1) as en_ot,
           (select o.id from ot_servicios os join ordenes_trabajo o on o.id = os.ot_id
             where os.servicio_id = s.id and o.unidad_id = u.id and _ot_abierta(o.estado) and os.hecho_fecha is null
             limit 1) as en_ot_id,
           (p.unidad_id is not null and (p.ultima_fecha is not null or p.ultimo_km is not null)) as capturado
      from unidades u
      join servicios_preventivos s on s.tipo_unidad = u.tipo and s.activo
      left join preventivo_unidad p on p.unidad_id = u.id and p.servicio_id = s.id
     where u.propia and u.baja_en is null and (p_unidad is null or u.id = p_unidad)
  )
  select b.unidad_id, b.unidad_tipo, b.numero, b.km_actual, b.servicio_id, b.servicio, b.sistema, b.cada_km,
         b.cada_dias, b.aplica, b.ultimo_km, b.ultima_fecha, b.proximo_km,
         case when b.proximo_km is not null and b.km_actual is not null then b.proximo_km - b.km_actual end,
         b.proxima_fecha,
         case when b.proxima_fecha is not null then b.proxima_fecha - a.hoy end,
         b.en_ot, b.en_ot_id,
         round(greatest(
           case when b.cada_km is not null and b.ultimo_km is not null and b.km_actual is not null
                then (b.km_actual - b.ultimo_km) / b.cada_km end,
           case when b.cada_dias is not null and b.ultima_fecha is not null
                then (a.hoy - b.ultima_fecha)::numeric / b.cada_dias end), 3),
         case
           when not b.aplica then 'no_aplica'
           when b.en_ot is not null then 'en_ot'
           when not b.capturado then 'sin_dato'
           when (b.proximo_km is not null and b.km_actual is not null and b.km_actual >= b.proximo_km)
             or (b.proxima_fecha is not null and a.hoy >= b.proxima_fecha) then 'vencido'
           when (b.proximo_km is not null and b.km_actual is not null and b.proximo_km - b.km_actual <= a.km)
             or (b.proxima_fecha is not null and b.proxima_fecha - a.hoy <= a.dias) then 'por_vencer'
           else 'al_dia'
         end
    from b cross join a
   order by b.unidad_tipo desc, b.numero, b.orden, b.servicio
$$;

-- ---------------------------------------------------------------------
-- 4. Catálogo y ajustes
-- ---------------------------------------------------------------------
create or replace function servicios_preventivos_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return jsonb_build_object(
    'aviso_km', coalesce((ajustes_taller() ->> 'preventivo_aviso_km')::numeric, 2000),
    'aviso_dias', coalesce((ajustes_taller() ->> 'preventivo_aviso_dias')::int, 7),
    'servicios', coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'nombre', s.nombre, 'tipo_unidad', s.tipo_unidad, 'cada_km', s.cada_km, 'cada_dias', s.cada_dias,
        'sistema', s.sistema, 'tareas', to_jsonb(s.tareas), 'activo', s.activo, 'orden', s.orden)
        order by s.tipo_unidad desc, s.activo desc, s.orden, s.nombre)
        from servicios_preventivos s), '[]'::jsonb));
end $$;

create or replace function guardar_servicio_preventivo(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id    uuid := nullif(p ->> 'id', '')::uuid;
  v_tipo  tipo_unidad;
  v_km    numeric := nullif(p ->> 'cada_km', '')::numeric;
  v_dias  int := nullif(p ->> 'cada_dias', '')::int;
  v_tareas text[];
begin
  perform _exigir(administro_taller(), 'No tienes permiso para cambiar el plan de servicios');
  perform _exigir(_texto(p, 'nombre') is not null, 'Escribe el nombre del servicio');
  perform _exigir(p ->> 'tipo_unidad' in ('tractocamion', 'caja'), 'Elige si es para tracto o caja');
  v_tipo := (p ->> 'tipo_unidad')::tipo_unidad;
  if v_tipo = 'caja' then v_km := null; end if;
  perform _exigir(v_km is not null or v_dias is not null, 'Pon cada cuántos km o cada cuántos días');
  perform _exigir(coalesce(v_km, 1) > 0 and coalesce(v_dias, 1) > 0, 'Los intervalos deben ser mayores a cero');
  select coalesce(array_agg(trim(t)) filter (where length(trim(t)) > 0), '{}')
    into v_tareas from jsonb_array_elements_text(coalesce(p -> 'tareas', '[]'::jsonb)) t;
  if v_id is null then
    insert into servicios_preventivos (nombre, tipo_unidad, cada_km, cada_dias, sistema, tareas, activo, orden)
    values (_texto(p, 'nombre'), v_tipo, v_km, v_dias, _texto(p, 'sistema'), v_tareas,
            coalesce((p ->> 'activo')::boolean, true),
            coalesce((select max(orden) + 1 from servicios_preventivos where tipo_unidad = v_tipo), 1))
    returning id into v_id;
  else
    update servicios_preventivos set nombre = _texto(p, 'nombre'), tipo_unidad = v_tipo, cada_km = v_km,
           cada_dias = v_dias, sistema = _texto(p, 'sistema'), tareas = v_tareas,
           activo = coalesce((p ->> 'activo')::boolean, activo), actualizado_en = now()
     where id = v_id;
    perform _exigir(found, 'El servicio no existe');
  end if;
  perform _auditar('guardar_servicio_preventivo', 'servicios_preventivos', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe un servicio con ese nombre', errcode = 'P0001';
end $$;

create or replace function guardar_aviso_preventivo(p_km numeric, p_dias int) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  perform _exigir(coalesce(p_km, 0) > 0 and coalesce(p_dias, 0) > 0, 'Pon km y días mayores a cero');
  update configuracion set valor = valor || jsonb_build_object('preventivo_aviso_km', p_km, 'preventivo_aviso_dias', p_dias)
   where clave = 'taller';
  perform _auditar('guardar_aviso_preventivo', 'configuracion', null, jsonb_build_object('km', p_km, 'dias', p_dias));
end $$;

-- ---------------------------------------------------------------------
-- 5. Captura del último servicio, "no aplica" y empezar desde hoy
-- ---------------------------------------------------------------------
create or replace function registrar_servicio_hecho(p_unidad uuid, p_servicio uuid, p_km numeric, p_fecha date)
returns void language plpgsql security definer set search_path = public as $$
declare
  u unidades;
  s servicios_preventivos;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  select * into u from unidades where id = p_unidad and propia and baja_en is null;
  perform _exigir(u.id is not null, 'Elige una unidad de STX activa');
  select * into s from servicios_preventivos where id = p_servicio and tipo_unidad = u.tipo;
  perform _exigir(s.id is not null, 'Ese servicio no es para este tipo de unidad');
  perform _exigir(p_fecha is not null, 'Pon la fecha del último servicio');
  perform _exigir(p_fecha <= (now() at time zone 'America/Matamoros')::date, 'La fecha no puede ser futura');
  if s.cada_km is not null then
    perform _exigir(p_km is not null and p_km >= 0, 'Pon el kilometraje del último servicio');
    perform _exigir(u.km_actual is null or p_km <= u.km_actual,
                    'El km del servicio no puede ser mayor al km actual (' || to_char(u.km_actual, 'FM999,999,990') || ')');
  end if;
  insert into preventivo_unidad (unidad_id, servicio_id, ultimo_km, ultima_fecha, aplica)
  values (p_unidad, p_servicio, case when s.cada_km is not null then p_km end, p_fecha, true)
  on conflict (unidad_id, servicio_id) do update
     set ultimo_km = excluded.ultimo_km, ultima_fecha = excluded.ultima_fecha, aplica = true,
         avisado_en = null, actualizado_por = auth.uid(), actualizado_en = now();
  perform _auditar('registrar_servicio_hecho', 'preventivo_unidad', p_unidad,
                   jsonb_build_object('servicio', s.nombre, 'km', p_km, 'fecha', p_fecha));
end $$;

create or replace function aplica_servicio(p_unidad uuid, p_servicio uuid, p_aplica boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  perform _exigir(exists (select 1 from unidades u join servicios_preventivos s on s.tipo_unidad = u.tipo
                           where u.id = p_unidad and s.id = p_servicio and u.propia), 'Servicio o unidad no válidos');
  insert into preventivo_unidad (unidad_id, servicio_id, aplica) values (p_unidad, p_servicio, coalesce(p_aplica, true))
  on conflict (unidad_id, servicio_id) do update set aplica = excluded.aplica, actualizado_por = auth.uid(),
                                                     actualizado_en = now();
  perform _auditar('aplica_servicio', 'preventivo_unidad', p_unidad, jsonb_build_object('servicio', p_servicio, 'aplica', p_aplica));
end $$;

-- Sin historial: empieza a contar desde hoy con el km actual
create or replace function iniciar_preventivo(p_unidad uuid) returns int
language plpgsql security definer set search_path = public as $$
declare
  u unidades;
  n int;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  select * into u from unidades where id = p_unidad and propia and baja_en is null;
  perform _exigir(u.id is not null, 'Elige una unidad de STX activa');
  perform _exigir(u.tipo = 'caja' or u.km_actual is not null,
                  'Captura primero el kilometraje actual del tracto (en Editar datos o con un relleno de diésel)');
  insert into preventivo_unidad (unidad_id, servicio_id, ultimo_km, ultima_fecha)
  select u.id, s.id, case when s.cada_km is not null then u.km_actual end, (now() at time zone 'America/Matamoros')::date
    from servicios_preventivos s
   where s.tipo_unidad = u.tipo and s.activo
  on conflict (unidad_id, servicio_id) do update
     set ultimo_km = excluded.ultimo_km, ultima_fecha = excluded.ultima_fecha, actualizado_por = auth.uid(),
         actualizado_en = now()
   where preventivo_unidad.ultima_fecha is null and preventivo_unidad.ultimo_km is null;
  get diagnostics n = row_count;
  perform _auditar('iniciar_preventivo', 'preventivo_unidad', p_unidad, jsonb_build_object('servicios', n));
  return n;
end $$;

-- ---------------------------------------------------------------------
-- 6. OT preventiva: crea la OT (o usa la abierta) con las tareas
-- ---------------------------------------------------------------------
create or replace function ot_preventiva(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_unidad  uuid := (p ->> 'unidad_id')::uuid;
  v_ids     uuid[];
  u         unidades;
  v_ot      uuid;
  v_estado  text;
  v_folio   int;
  s         record;
  t         text;
  v_nombres text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para crear órdenes de trabajo');
  select * into u from unidades where id = v_unidad and propia and baja_en is null;
  perform _exigir(u.id is not null, 'Elige una unidad de STX activa');
  select coalesce(array_agg(x::uuid), '{}') into v_ids from jsonb_array_elements_text(coalesce(p -> 'servicios', '[]'::jsonb)) x;
  perform _exigir(cardinality(v_ids) > 0, 'Elige al menos un servicio');
  perform _exigir((select count(*) from servicios_preventivos where id = any(v_ids) and tipo_unidad = u.tipo and activo)
                  = cardinality(v_ids), 'Algún servicio no es para este tipo de unidad');
  select string_agg(nombre, ', ' order by orden) into v_nombres from servicios_preventivos where id = any(v_ids);

  select id, estado, folio into v_ot, v_estado, v_folio from ordenes_trabajo
   where unidad_id = v_unidad and _ot_abierta(estado) limit 1;
  if v_ot is not null then
    perform _exigir(v_estado <> 'terminada', 'La ' || _folio_ot(v_folio) || ' ya está terminada: libérala y vuelve a intentar');
    insert into ot_historial (ot_id, estado, nota) values (v_ot, v_estado, 'Se agregó preventivo: ' || v_nombres);
    if (p ->> 'km') is not null then
      update unidades set km_actual = (p ->> 'km')::numeric, km_actualizado_en = now()
       where id = v_unidad and (km_actual is null or km_actual < (p ->> 'km')::numeric);
    end if;
  else
    v_ot := crear_ot(jsonb_build_object(
      'unidad_id', v_unidad, 'km', p -> 'km', 'tipo', 'preventiva', 'prioridad', coalesce(_texto(p, 'prioridad'), 'programada'),
      'sistema', (select sistema from servicios_preventivos where id = v_ids[1]),
      'falla', 'Preventivo: ' || v_nombres, 'puede_rodar', true));
  end if;

  for s in
    select f.servicio_id, f.proximo_km, f.proxima_fecha, sp.tareas, sp.nombre
      from _preventivo_filas(v_unidad) f join servicios_preventivos sp on sp.id = f.servicio_id
     where f.servicio_id = any(v_ids)
       and not exists (select 1 from ot_servicios os where os.ot_id = v_ot and os.servicio_id = f.servicio_id)
  loop
    insert into ot_servicios (ot_id, servicio_id, debia_km, debia_fecha) values (v_ot, s.servicio_id, s.proximo_km, s.proxima_fecha);
    if cardinality(s.tareas) = 0 then
      perform agregar_tarea(jsonb_build_object('ot_id', v_ot, 'descripcion', s.nombre));
    else
      foreach t in array s.tareas loop
        perform agregar_tarea(jsonb_build_object('ot_id', v_ot, 'descripcion', t));
      end loop;
    end if;
  end loop;
  perform _auditar('ot_preventiva', 'ordenes_trabajo', v_ot, p);
  return v_ot;
end $$;

-- Al terminar (o liberar) la OT se reinicia el contador de sus servicios
create or replace function _preventivo_al_terminar() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_km    numeric;
  v_hoy   date := (now() at time zone 'America/Matamoros')::date;
begin
  if new.estado in ('terminada', 'liberada') and coalesce(old.estado, '') not in ('terminada', 'liberada') then
    select coalesce(new.km, km_actual) into v_km from unidades where id = new.unidad_id;
    update ot_servicios os set
      hecho_km = case when sp.cada_km is not null then v_km end,
      hecho_fecha = v_hoy,
      a_tiempo = (os.debia_km is null or v_km is null or sp.cada_km is null or v_km <= os.debia_km)
             and (os.debia_fecha is null or v_hoy <= os.debia_fecha)
      from servicios_preventivos sp
     where os.ot_id = new.id and sp.id = os.servicio_id and os.hecho_fecha is null;
    insert into preventivo_unidad (unidad_id, servicio_id, ultimo_km, ultima_fecha, ultima_ot_id, aplica)
    select new.unidad_id, os.servicio_id, os.hecho_km, os.hecho_fecha, new.id, true
      from ot_servicios os where os.ot_id = new.id and os.hecho_fecha = v_hoy
    on conflict (unidad_id, servicio_id) do update
       set ultimo_km = excluded.ultimo_km, ultima_fecha = excluded.ultima_fecha, ultima_ot_id = excluded.ultima_ot_id,
           aplica = true, avisado_en = null, actualizado_en = now();
  end if;
  return new;
end $$;

drop trigger if exists preventivo_al_terminar on ordenes_trabajo;
create trigger preventivo_al_terminar after update of estado on ordenes_trabajo
  for each row execute function _preventivo_al_terminar();

-- ---------------------------------------------------------------------
-- 7. Consultas para la app
-- ---------------------------------------------------------------------
create or replace function preventivo_unidades() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return coalesce((
    select jsonb_agg(x order by x.orden_estado, x.tipo desc, x.numero) from (
      select f.unidad_id as id, f.unidad_tipo as tipo, f.numero, f.km_actual, li.nombre as linea,
             (select oa.nombre from asignaciones_operador a join operadores oa on oa.id = a.operador_id
               where a.unidad_id = f.unidad_id and a.hasta is null) as operador,
             count(*) filter (where f.estado = 'vencido') as vencidos,
             count(*) filter (where f.estado = 'por_vencer') as por_vencer,
             count(*) filter (where f.estado = 'sin_dato') as sin_dato,
             count(*) filter (where f.estado = 'en_ot') as en_ot,
             count(*) filter (where f.estado = 'al_dia') as al_dia,
             (array_agg(f.servicio order by f.avance desc nulls last) filter (where f.estado in ('vencido', 'por_vencer', 'al_dia')))[1]
               as proximo,
             (array_agg(f.km_restantes order by f.avance desc nulls last) filter (where f.estado in ('vencido', 'por_vencer', 'al_dia')))[1]
               as proximo_km,
             (array_agg(f.dias_restantes order by f.avance desc nulls last) filter (where f.estado in ('vencido', 'por_vencer', 'al_dia')))[1]
               as proximo_dias,
             case when bool_or(f.estado = 'vencido') then 'vencido'
                  when bool_or(f.estado = 'por_vencer') then 'por_vencer'
                  when bool_or(f.estado = 'sin_dato') then 'sin_dato'
                  when bool_or(f.estado = 'en_ot') then 'en_ot'
                  else 'al_dia' end as estado,
             case when bool_or(f.estado = 'vencido') then 1 when bool_or(f.estado = 'por_vencer') then 2
                  when bool_or(f.estado = 'sin_dato') then 3 when bool_or(f.estado = 'en_ot') then 4 else 5 end as orden_estado
        from _preventivo_filas() f
        join unidades u on u.id = f.unidad_id
        left join empresas li on li.id = u.empresa_id
       group by f.unidad_id, f.unidad_tipo, f.numero, f.km_actual, li.nombre) x), '[]'::jsonb);
end $$;

create or replace function preventivo_de_unidad(p_unidad uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return jsonb_build_object(
    'unidad', (select jsonb_build_object('id', u.id, 'tipo', u.tipo, 'numero', u.numero, 'km_actual', u.km_actual,
                                         'km_actualizado_en', u.km_actualizado_en,
                                         'ot_abierta', (select _folio_ot(o.folio) from ordenes_trabajo o
                                                         where o.unidad_id = u.id and _ot_abierta(o.estado) limit 1),
                                         'ot_abierta_id', (select o.id from ordenes_trabajo o
                                                            where o.unidad_id = u.id and _ot_abierta(o.estado) limit 1))
                 from unidades u where u.id = p_unidad),
    'servicios', coalesce((select jsonb_agg(to_jsonb(f) - 'unidad_id' - 'unidad_tipo' - 'numero') from _preventivo_filas(p_unidad) f),
                          '[]'::jsonb),
    'historial', coalesce((select jsonb_agg(jsonb_build_object(
        'servicio', sp.nombre, 'fecha', os.hecho_fecha, 'km', os.hecho_km, 'a_tiempo', os.a_tiempo,
        'ot', _folio_ot(o.folio), 'ot_id', o.id) order by os.hecho_fecha desc)
        from ot_servicios os join ordenes_trabajo o on o.id = os.ot_id join servicios_preventivos sp on sp.id = os.servicio_id
       where o.unidad_id = p_unidad and os.hecho_fecha is not null), '[]'::jsonb));
end $$;

create or replace function reporte_preventivo(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return jsonb_build_object(
    'hechos', (select count(*) from ot_servicios where hecho_fecha between p_desde and p_hasta),
    'a_tiempo', (select count(*) from ot_servicios where hecho_fecha between p_desde and p_hasta and a_tiempo),
    'tarde', (select count(*) from ot_servicios where hecho_fecha between p_desde and p_hasta and not a_tiempo),
    'vencidos_hoy', (select count(*) from _preventivo_filas() where estado = 'vencido'),
    'por_vencer_hoy', (select count(*) from _preventivo_filas() where estado = 'por_vencer'),
    'sin_dato_hoy', (select count(*) from _preventivo_filas() where estado = 'sin_dato'),
    'tipos', coalesce((select jsonb_agg(x order by x.tipo) from (
        select o.tipo, count(*) as ots,
               round(coalesce(sum(coalesce(o.costo_final, o.costo_estimado)), 0), 2) as costo,
               round(avg(extract(epoch from (coalesce(o.cerrada_en, o.terminada_en) - o.creado_en)) / 86400)
                     filter (where coalesce(o.cerrada_en, o.terminada_en) is not null), 1) as dias_promedio
          from ordenes_trabajo o join unidades u on u.id = o.unidad_id
         where u.propia and o.estado not in ('cancelada', 'rechazada')
           and o.creado_en >= v_ini and o.creado_en < v_fin
         group by o.tipo) x), '[]'::jsonb),
    'lista', coalesce((select jsonb_agg(jsonb_build_object(
        'fecha', os.hecho_fecha, 'unidad', u.numero, 'unidad_tipo', u.tipo, 'servicio', sp.nombre, 'km', os.hecho_km,
        'debia_km', os.debia_km, 'debia_fecha', os.debia_fecha, 'a_tiempo', os.a_tiempo, 'ot', _folio_ot(o.folio))
        order by os.hecho_fecha desc, u.numero)
        from ot_servicios os join ordenes_trabajo o on o.id = os.ot_id join unidades u on u.id = o.unidad_id
        join servicios_preventivos sp on sp.id = os.servicio_id
       where os.hecho_fecha between p_desde and p_hasta), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- 8. Aviso a taller cuando un servicio se vence (uno por unidad)
-- ---------------------------------------------------------------------
create or replace function _aviso_preventivo() returns int
language plpgsql security definer set search_path = public as $$
declare
  r record;
  n int := 0;
begin
  for r in
    select f.unidad_id, f.unidad_tipo, f.numero, string_agg(f.servicio, ', ' order by f.servicio) as servicios,
           array_agg(f.servicio_id) as ids
      from _preventivo_filas() f
      join preventivo_unidad p on p.unidad_id = f.unidad_id and p.servicio_id = f.servicio_id
     where f.estado = 'vencido' and p.avisado_en is null
     group by f.unidad_id, f.unidad_tipo, f.numero
  loop
    update preventivo_unidad set avisado_en = now() where unidad_id = r.unidad_id and servicio_id = any(r.ids);
    perform _push(null, array['taller'], '🔧 Servicio vencido',
      case r.unidad_tipo when 'caja' then 'Caja ' else 'Tracto ' end || r.numero || ': ' || left(r.servicios, 120),
      jsonb_build_object('pantalla', 'preventivo', 'unidad_id', r.unidad_id));
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function _tick_correos(p_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  nuevos int := _inventarios_programados();
  recordatorios int := _recordatorios_pendientes();
  conteo int := _aviso_conteo_diario();
  ot_vencidas int := _aviso_ot_vencidas();
  preventivo int := _aviso_preventivo();
  pendientes int;
begin
  if p_url is not null then
    insert into ajustes_servidor (clave, valor) values ('url_funcion', p_url)
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  select (select count(*) from correos_inventario where enviado_en is null and intentos < 5)
       + (select count(*) from correos_pendientes where enviado_en is null and intentos < 5)
       + (select count(*) from correos_avisos where enviado_en is null and intentos < 5)
       + (select count(*) from push_cola where enviado_en is null and intentos < 5)
       + (select count(*) from evidencias_por_borrar(1))
    into pendientes;
  if pendientes > 0 and p_url is not null and to_regproc('net.http_post') is not null then
    perform net.http_post(url := p_url, body := '{}'::jsonb, headers := '{"Content-Type": "application/json"}'::jsonb);
  end if;
  return jsonb_build_object('inventarios_nuevos', nuevos, 'recordatorios', recordatorios,
                            'aviso_conteo', conteo, 'ot_vencidas', ot_vencidas, 'preventivo', preventivo,
                            'pendientes', pendientes);
end $$;

-- ---------------------------------------------------------------------
-- 8b. Panel y flota con el preventivo
-- ---------------------------------------------------------------------
create or replace function panel_taller() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_dias int := coalesce((ajustes_taller() ->> 'dias_aviso_gerencia')::int, 30);
  v_res jsonb;
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');

  with abiertas as (
    select o.*, (current_date - (o.creado_en at time zone 'America/Matamoros')::date) as dias,
           u.numero as unidad, u.tipo::text as unidad_tipo, u.propia, pr.nombre as proveedor,
           oa.nombre as operador,
           (select count(*) from ot_tareas t where t.ot_id = o.id and t.estado <> 'cancelada') as tareas,
           (select count(*) from ot_tareas t where t.ot_id = o.id and t.estado = 'aprobada') as tareas_listas,
           (select string_agg(distinct p.nombre, ', ') from ot_tareas t join personal_taller p on p.id = t.mecanico_id
             where t.ot_id = o.id and t.estado = 'en_curso') as trabajando
      from ordenes_trabajo o
      join unidades u on u.id = o.unidad_id
      left join proveedores pr on pr.id = o.proveedor_id
      left join asignaciones_operador asg on asg.unidad_id = u.id and asg.hasta is null
      left join operadores oa on oa.id = asg.operador_id
     where _ot_abierta(o.estado)
  ), prev as (
    select unidad_id, estado from _preventivo_filas()
  ), urg as (
    select a.*,
           (case when a.prioridad = 'urgente' then 100 else 0 end
          + case when a.puede_rodar is false then 50 else 0 end
          + case a.estado when 'por_autorizar' then 40 when 'solicitud' then 35 when 'terminada' then 25
                          when 'espera_refaccion' then 15 else 0 end
          + least(a.dias, 60)) as puntos,
           array_remove(array[
             case when a.prioridad = 'urgente' then 'Urgente' end,
             case when a.puede_rodar is false then 'No puede rodar' end,
             case a.estado when 'solicitud' then 'Solicitud sin responder'
                           when 'por_autorizar' then 'Espera autorización'
                           when 'terminada' then 'Terminada: falta liberar'
                           when 'espera_refaccion' then 'Espera refacción' end,
             case when a.dias >= v_dias then 'Lleva ' || a.dias || ' días' end], null) as motivos
      from abiertas a
  )
  select jsonb_build_object(
    'cifras', jsonb_build_object(
      'tractos', (select count(*) from unidades where propia and baja_en is null and tipo = 'tractocamion'),
      'cajas', (select count(*) from unidades where propia and baja_en is null and tipo = 'caja'),
      'en_taller', (select count(distinct unidad_id) from abiertas where estado <> 'solicitud' and not externo and propia),
      'externo', (select count(distinct unidad_id) from abiertas where estado <> 'solicitud' and externo),
      'tractos_en_taller', (select count(distinct unidad_id) from abiertas
                             where estado <> 'solicitud' and propia and unidad_tipo = 'tractocamion'),
      'solicitudes', (select count(*) from abiertas where estado = 'solicitud'),
      'diagnostico', (select count(*) from abiertas where estado = 'diagnostico'),
      'por_autorizar', (select count(*) from abiertas where estado = 'por_autorizar'),
      'reparacion', (select count(*) from abiertas where estado in ('autorizada', 'en_reparacion')),
      'refaccion', (select count(*) from abiertas where estado = 'espera_refaccion'),
      'por_liberar', (select count(*) from abiertas where estado = 'terminada'),
      'otros_clientes', (select count(*) from abiertas where not propia),
      'retenidas', (select count(*) from retenciones_taller where liberada_en is null),
      'cargas_por_revisar', (select count(*) from diesel_cargas where anulada_en is null and cardinality(alertas) > 0
                               and revisada_en is null),
      'tareas_en_curso', (select count(*) from ot_tareas where estado = 'en_curso'),
      'tareas_por_revisar', (select count(*) from ot_tareas where estado = 'por_revisar'),
      'tareas_libres', (select count(*) from ot_tareas t join ordenes_trabajo o on o.id = t.ot_id
                         where t.estado = 'libre' and _ot_abierta(o.estado)),
      'mecanicos', (select count(*) from personal_taller where activo),
      'mecanicos_ocupados', (select count(distinct mecanico_id) from ot_tareas where estado = 'en_curso'),
      'sin_operador', (select count(*) from unidades u where u.propia and u.baja_en is null and u.tipo = 'tractocamion'
                         and not exists (select 1 from asignaciones_operador a where a.unidad_id = u.id and a.hasta is null)),
      'docs_vencidos', (select count(*) from v_documentos_unidad d join unidades u on u.id = d.unidad_id
                         where u.propia and u.baja_en is null and d.estado = 'vencido'),
      'docs_por_vencer', (select count(*) from v_documentos_unidad d join unidades u on u.id = d.unidad_id
                           where u.propia and u.baja_en is null and d.estado = 'por_vencer'),
      'gasto_mes', (select coalesce(sum(coalesce(costo_final, costo_estimado)), 0) from ordenes_trabajo
                     where estado not in ('cancelada', 'rechazada')
                       and date_trunc('month', creado_en at time zone 'America/Matamoros')
                         = date_trunc('month', now() at time zone 'America/Matamoros')),
      'prev_vencidos', (select count(*) from prev where estado = 'vencido'),
      'prev_por_vencer', (select count(*) from prev where estado = 'por_vencer'),
      'prev_unidades', (select count(distinct unidad_id) from prev where estado = 'vencido'),
      'prev_sin_dato', (select count(distinct unidad_id) from prev where estado = 'sin_dato'),
      'tanque_nivel', round(_nivel_tanque_diesel(), 0),
      'tanque_capacidad', (ajustes_taller() ->> 'tanque_capacidad_l')::numeric,
      'tanque_minimo', (ajustes_taller() ->> 'tanque_minimo_l')::numeric),
    'urgentes', coalesce((select jsonb_agg(jsonb_build_object(
        'id', id, 'folio', _folio_ot(folio), 'unidad', unidad, 'unidad_tipo', unidad_tipo, 'estado', estado,
        'prioridad', prioridad, 'falla', falla, 'dias', dias, 'motivos', to_jsonb(motivos), 'externo', externo,
        'propia', propia) order by puntos desc, creado_en)
        from (select * from urg where cardinality(motivos) > 0 order by puntos desc, creado_en limit 12) z), '[]'::jsonb),
    'en_taller', coalesce((select jsonb_agg(jsonb_build_object(
        'id', id, 'folio', _folio_ot(folio), 'unidad_id', unidad_id, 'unidad', unidad, 'unidad_tipo', unidad_tipo,
        'estado', estado, 'prioridad', prioridad, 'falla', falla, 'dias', dias, 'externo', externo,
        'proveedor', proveedor, 'operador', operador, 'tareas', tareas, 'tareas_listas', tareas_listas,
        'trabajando', trabajando, 'permite_salida', permite_salida, 'propia', propia)
        order by externo, dias desc)
        from abiertas where estado <> 'solicitud'), '[]'::jsonb))
  into v_res;
  return v_res;
end $$;

create or replace function flota_taller() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  return coalesce((
    select jsonb_agg(x order by x.tipo desc, x.numero) from (
      select u.id, u.tipo::text as tipo, u.numero, u.placas, u.marca, u.modelo, u.anio, u.servicio, u.km_actual,
             li.nombre as linea,
             asg.operador_id, oa.nombre as operador, oa.telefono as operador_telefono, asg.desde as operador_desde,
             coalesce(e.ubicacion::text, 'sin_registro') as ubicacion, e.ultima_fecha,
             ot.id as ot_id, _folio_ot(ot.folio) as ot_folio, ot.estado as ot_estado, ot.prioridad as ot_prioridad,
             ot.falla as ot_falla, ot.externo as ot_externo, pr.nombre as proveedor, ot.permite_salida,
             (current_date - (ot.creado_en at time zone 'America/Matamoros')::date) as dias_en_taller,
             exists (select 1 from retenciones_taller r where r.unidad_id = u.id and r.liberada_en is null) as retenida,
             coalesce((select count(*) from v_documentos_unidad d where d.unidad_id = u.id and d.estado = 'vencido'), 0)
               + coalesce(jsonb_array_length(to_jsonb(array(
                   select r from unnest(_documentos_requeridos(u.servicio)) r
                    where not exists (select 1 from unidad_documentos d where d.unidad_id = u.id and d.tipo = r)))), 0)
               as documentos_pendientes,
             (select count(*) from _preventivo_filas(u.id) pf where pf.estado = 'vencido') as servicios_vencidos,
             (select count(*) from _preventivo_filas(u.id) pf where pf.estado = 'por_vencer') as servicios_por_vencer,
             case when ot.id is null or ot.estado = 'solicitud' then 'libre'
                  when ot.externo then 'externo'
                  else 'taller' end as estado
        from unidades u
        left join empresas li on li.id = u.empresa_id
        left join estado_actual e on e.unidad_id = u.id
        left join asignaciones_operador asg on asg.unidad_id = u.id and asg.hasta is null
        left join operadores oa on oa.id = asg.operador_id
        left join lateral (select * from ordenes_trabajo o where o.unidad_id = u.id and _ot_abierta(o.estado)
                            order by o.creado_en desc limit 1) ot on true
        left join proveedores pr on pr.id = ot.proveedor_id
       where u.propia and u.baja_en is null) x), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- 9. Permisos
-- ---------------------------------------------------------------------
revoke execute on function _preventivo_filas(uuid), _preventivo_al_terminar(), _aviso_preventivo(), _tick_correos(text)
  from public, anon, authenticated;
revoke execute on function servicios_preventivos_lista(), guardar_servicio_preventivo(jsonb),
  guardar_aviso_preventivo(numeric, int), registrar_servicio_hecho(uuid, uuid, numeric, date),
  aplica_servicio(uuid, uuid, boolean), iniciar_preventivo(uuid), ot_preventiva(jsonb), preventivo_unidades(),
  preventivo_de_unidad(uuid), reporte_preventivo(date, date) from public, anon;
grant execute on function servicios_preventivos_lista(), guardar_servicio_preventivo(jsonb),
  guardar_aviso_preventivo(numeric, int), registrar_servicio_hecho(uuid, uuid, numeric, date),
  aplica_servicio(uuid, uuid, boolean), iniciar_preventivo(uuid), ot_preventiva(jsonb), preventivo_unidades(),
  preventivo_de_unidad(uuid), reporte_preventivo(date, date) to authenticated;
