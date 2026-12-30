-- =====================================================================
-- 3.3.0 · Operaciones: ajustes después de la primera revisión
--
-- · Cada área usa sus tractos y operadores (cruces: B1/transfer o de
--   Millennial; nacional: el resto). Asignar uno de la otra área bloquea.
-- · Colocación también en nacional (en el mismo país, sin AVC).
-- · Las líneas son las de "Líneas de caseta".
-- · Lugares tipo "patio" (patio de otro, de donde se engancha la caja).
-- · Alias: cómo vienen escritos operadores y tractos en las listas
--   ("JORGE PEREZ" → nombre completo; "401" → 401M), para que la app
--   los recuerde.
-- · Servicio a cliente también asigna tracto y operador.
-- · Servicio completo / redondo / stops desde el mismo formulario: la
--   orden acepta tramos con asignación y el regreso de un tramo.
-- =====================================================================

alter table ops_lugares drop constraint if exists ops_lugares_tipo_check;
alter table ops_lugares add constraint ops_lugares_tipo_check
  check (tipo in ('patio_stx', 'patio', 'bodega', 'aduana', 'cliente', 'otro'));

create table if not exists ops_alias (
  tipo      text not null check (tipo in ('operador', 'unidad')),
  texto     text not null,
  ref_id    uuid not null,
  por       uuid references perfiles (id),
  en        timestamptz not null default now(),
  primary key (tipo, texto)
);
alter table ops_alias enable row level security;
drop policy if exists lectura_ops on ops_alias;
create policy lectura_ops on ops_alias for select to authenticated using (_ops_veo());

-- Área de un tracto: B1/transfer o de Millennial = cruces; el resto = nacional
create or replace function _ops_area_unidad(u unidades) returns text
language sql stable security definer set search_path = public as $$
  select case when u.servicio = 'b1_transfer'
                or exists (select 1 from empresas e where e.id = u.empresa_id and upper(trim(e.nombre)) = 'MILLENNIAL')
              then 'americano' else 'nacional' end
$$;

-- La app recuerda la elección: texto como viene en la lista → operador o tracto
create or replace function ops_guardar_alias(p_tipo text, p_texto text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_texto text := upper(regexp_replace(trim(coalesce(p_texto, '')), '\s+', ' ', 'g'));
begin
  perform _exigir(cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  perform _exigir(p_tipo in ('operador', 'unidad'), 'Tipo no válido');
  perform _exigir(v_texto <> '', 'Falta el texto');
  perform _exigir(case p_tipo when 'operador' then exists (select 1 from operadores where id = p_id)
                              else exists (select 1 from unidades where id = p_id) end, 'No existe');
  insert into ops_alias (tipo, texto, ref_id, por) values (p_tipo, v_texto, p_id, auth.uid())
  on conflict (tipo, texto) do update set ref_id = excluded.ref_id, por = excluded.por, en = now();
end $$;

create or replace function ops_disponibilidad(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_fecha date := coalesce(nullif(p ->> 'fecha', '')::date, (now() at time zone 'America/Matamoros')::date);
  v_mov   uuid := nullif(p ->> 'id', '')::uuid;
  v_tipo  text := coalesce(p ->> 'tipo', 'cruce_transfer');
  v_area  text := coalesce(nullif(p ->> 'area', ''), case when v_tipo in ('viaje_nacional', 'recepcion_externo', 'entrega_externo')
                                                         then 'nacional' else 'americano' end);
  -- Colocación y trompo cruzan (o se mueven en EE.UU.) solo en el área americana
  v_cruza boolean := v_tipo in ('cruce_transfer', 'cruce_b1') or (v_tipo in ('colocacion', 'trompo') and v_area = 'americano');
  v_ua    text;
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
  -- Cada área tiene sus tractos y sus operadores
  if nullif(p ->> 'unidad_id', '') is not null then
    select _ops_area_unidad(u) into v_ua from unidades u where u.id = (p ->> 'unidad_id')::uuid;
    if v_ua is distinct from v_area then
      b := b || to_jsonb('El tracto ' || (select numero from unidades where id = (p ->> 'unidad_id')::uuid) || ' es de '
                         || case v_ua when 'americano' then 'cruces' else 'nacional' end);
    end if;
  end if;
  for x in select to_jsonb(o) from operadores o
            where o.id in (nullif(p ->> 'operador_id', '')::uuid, nullif(p ->> 'operador2_id', '')::uuid) loop
    if _ops_area_operador((select o from operadores o where o.id = (x ->> 'id')::uuid)) <> v_area then
      b := b || to_jsonb((x ->> 'nombre') || ' es operador de '
                         || case when v_area = 'americano' then 'nacional' else 'cruces' end);
    end if;
  end loop;
  if v_tipo = 'viaje_nacional' and nullif(p ->> 'unidad_id', '') is not null and not coalesce((p ->> 'carta_porte_lista')::boolean, false) then
    a := a || to_jsonb('Falta la carta porte'::text);
  end if;
  if v_mov is not null and exists (
       select 1 from ops_movimientos x join ops_movimientos y on y.orden_id = x.orden_id and y.orden_paso < x.orden_paso
        where x.id = v_mov and y.estado_op not in ('entregado', 'cancelado')) then
    a := a || to_jsonb('El tramo anterior de la orden no ha terminado'::text);
  end if;
  if v_tipo = 'cruce_b1' and nullif(p ->> 'operador_id', '') is not null and nullif(p ->> 'operador2_id', '') is null then
    a := a || to_jsonb('Cruce B1 con un solo operador (normalmente va en team)'::text);
  end if;
  return jsonb_build_object('bloqueos', b, 'avisos', a, 'puede', jsonb_array_length(b) = 0);
end $$;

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
        'revision', _ops_revisar_unidad(u.id, p_fecha, null, p_area = 'americano'),
        'permisionario', not u.propia and not _es_linea_grupo(u.empresa_id),
        -- Libre fuera de patio: entregó su último viaje en otra ciudad (para planear el regreso)
        'libre_en', (select coalesce(l.ciudad, l.nombre) from ops_movimientos m join ops_lugares l on l.id = m.destino_id
                      where m.unidad_id = u.id and m.estado_op <> 'cancelado'
                        and coalesce(ea.ubicacion::text, 'fuera') = 'fuera' and l.tipo <> 'patio_stx'
                        and m.estado_op = 'entregado'
                        and not exists (select 1 from ops_movimientos y where y.unidad_id = u.id
                                          and y.estado_op in ('asignado', 'en_camino', 'en_aduana', 'cruzando'))
                        and m.hora_llegada > coalesce((select max(mv.fecha_local) from movimientos mv
                                                        where mv.tractocamion_id = u.id and mv.tipo_movimiento = 'entrada'
                                                          and mv.estado = 'confirmado'), '-infinity')
                      order by m.hora_llegada desc limit 1)) order by u.numero)
        from unidades u left join empresas e on e.id = u.empresa_id left join estado_actual ea on ea.unidad_id = u.id
       where u.tipo = 'tractocamion' and u.baja_en is null
         and (p_area is null or _ops_area_unidad(u) = p_area)
         and (u.propia or _es_linea_grupo(u.empresa_id)
              or (coalesce(p_area, 'nacional') = 'nacional'
                  and exists (select 1 from asignaciones_operador a join operadores o on o.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null and o.tipo_operador = 'permisionario')))), '[]'::jsonb),
    'lugares', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre, 'tipo', l.tipo, 'lado', l.lado,
                                                             'ciudad', l.ciudad, 'direccion', l.direccion, 'notas', l.notas,
                                                             'activo', l.activo, 'horas_traslado', l.horas_traslado) order by l.nombre)
                          from ops_lugares l), '[]'::jsonb),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.nombre)
                         from empresas e where e.id = any (_lineas_caseta())), '[]'::jsonb),
    'alias', coalesce((select jsonb_agg(jsonb_build_object('tipo', a.tipo, 'texto', a.texto, 'ref_id', a.ref_id))
                        from ops_alias a), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(distinct m.cliente) from ops_movimientos m where m.cliente is not null), '[]'::jsonb),
    'areas', to_jsonb(_ops_areas()),
    'superviso', _ops_superviso(),
    'servicio', _ops_servicio() and cardinality(coalesce(_ops_areas(), '{}')) = 0,
    'linea_stx', (select id from empresas where upper(trim(nombre)) = 'STX' limit 1));
end $$;

create or replace function ops_guardar_orden(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id   uuid := nullif(p ->> 'id', '')::uuid;
  o      ops_ordenes;
  v_caja uuid := nullif(p ->> 'caja_id', '')::uuid;
  x      jsonb;
  v_ids  uuid[] := '{}';
  v_r    jsonb;
  v_stx  uuid := (select id from empresas where upper(trim(nombre)) = 'STX' limit 1);
begin
  perform _exigir(_ops_servicio() or cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  perform _exigir(_texto(p, 'cliente') is not null or jsonb_array_length(coalesce(p -> 'tramos', '[]'::jsonb)) > 0,
                  'Falta el cliente');
  perform _exigir(coalesce(p ->> 'carga', 'cargada') in ('cargada', 'vacia'), 'Carga no válida');
  if v_caja is null and _texto(p, 'caja') is not null then
    -- La caja queda con la línea con la que llega a caseta
    v_caja := _obtener_unidad('caja', p ->> 'caja',
                              case p ->> 'caja_de' when 'stx' then v_stx
                                   when 'millennial' then (select id from empresas where upper(trim(nombre)) = 'MILLENNIAL' limit 1)
                                   else nullif(p ->> 'caja_linea_id', '')::uuid end);
  end if;
  if v_id is null then
    insert into ops_ordenes (cliente, ref_cliente, contacto, caja_id, caja_de, carga, sentido, origen_id, destino_id,
                             cita_carga, cita_entrega, ruta, instrucciones, estado, creado_por)
    values (coalesce(_texto(p, 'cliente'), 'Sin cliente'), _texto(p, 'ref_cliente'), _texto(p, 'contacto'), v_caja, nullif(p ->> 'caja_de', ''),
            coalesce(nullif(p ->> 'carga', ''), 'cargada'), nullif(p ->> 'sentido', ''),
            coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
            coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)),
            nullif(p ->> 'cita_carga', '')::timestamptz, nullif(p ->> 'cita_entrega', '')::timestamptz,
            _texto(p, 'ruta'), _texto(p, 'instrucciones'),
            case when coalesce((p ->> 'confirmada')::boolean, false) then 'confirmada' else 'solicitada' end, auth.uid())
    returning * into o;
    -- Cada tramo se guarda como movimiento (con su asignación si quien captura opera esa área).
    -- regreso_de_paso: el tramo es el regreso del tramo n (viaje redondo).
    for x in select * from jsonb_array_elements(coalesce(p -> 'tramos', '[]'::jsonb)) loop
      v_r := ops_guardar_movimiento(jsonb_strip_nulls(jsonb_build_object(
        'cliente', nullif(o.cliente, 'Sin cliente'), 'caja_id', o.caja_id, 'carga', o.carga, 'sentido', o.sentido,
        'guia', o.ref_cliente, 'linea_id', v_stx)) || (x - 'id' - 'regreso_de_paso' - 'redondo')
        || jsonb_build_object('orden_id', o.id,
                              'regreso_de', case when x ? 'regreso_de_paso' then v_ids[(x ->> 'regreso_de_paso')::int] end));
      v_ids := v_ids || (v_r ->> 'id')::uuid;
      if x ? 'regreso_de_paso' then
        update ops_movimientos set redondo = true where id = v_ids[(x ->> 'regreso_de_paso')::int];
      end if;
    end loop;
  else
    select * into o from ops_ordenes where id = v_id for update;
    perform _exigir(o.id is not null, 'La orden no existe');
    perform _exigir(o.estado not in ('terminada', 'cancelada'), 'La orden ya está cerrada');
    update ops_ordenes set cliente = _texto(p, 'cliente'), ref_cliente = _texto(p, 'ref_cliente'), contacto = _texto(p, 'contacto'),
           caja_id = coalesce(v_caja, caja_id), caja_de = nullif(p ->> 'caja_de', ''),
           carga = coalesce(nullif(p ->> 'carga', ''), carga), sentido = nullif(p ->> 'sentido', ''),
           origen_id = coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
           destino_id = coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)),
           cita_carga = nullif(p ->> 'cita_carga', '')::timestamptz, cita_entrega = nullif(p ->> 'cita_entrega', '')::timestamptz,
           ruta = _texto(p, 'ruta'), instrucciones = _texto(p, 'instrucciones'),
           estado = case when estado = 'solicitada' and coalesce((p ->> 'confirmada')::boolean, false) then 'confirmada' else estado end,
           actualizado_en = now()
     where id = v_id returning * into o;
  end if;
  perform _auditar('ops_guardar_orden', 'ops_ordenes', o.id, p);
  return _ops_orden_fila(o);
end $$;

create or replace function _ops_servicio_puede(p jsonb, p_id uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare m ops_movimientos;
begin
  if not _ops_servicio() then
    return false;
  end if;
  -- Recepción y entrega a un transfer externo: la línea es la del transfer (Millennial, etc.)
  perform _exigir(_ops_es_stx(nullif(p ->> 'linea_id', '')::uuid) or coalesce(p ->> 'tipo', '') in ('recepcion_externo', 'entrega_externo'),
                  'Servicio a cliente solo da de alta movimientos de STX');
  perform _exigir(coalesce(p ->> 'tipo', 'cruce_transfer') in ('cruce_transfer', 'colocacion', 'trompo', 'viaje_nacional',
                                                               'recepcion_externo', 'entrega_externo'),
                  'Servicio a cliente da de alta transfer, colocaciones, trompos y viajes nacionales de STX');
  -- Desde 3.3.0 servicio a cliente también asigna tracto y operador en el mismo formulario
  -- (la disponibilidad se revisa igual y no puede forzar).
  if p_id is not null then
    select * into m from ops_movimientos where id = p_id;
    perform _exigir(m.estado_op = 'pendiente' and (_ops_es_stx(m.linea_id) or m.tipo in ('recepcion_externo', 'entrega_externo')),
                    'Ya está asignado: los cambios los hace despacho');
  end if;
  return true;
end $$;

revoke execute on function _ops_area_unidad(unidades) from public, anon, authenticated;
revoke execute on function ops_guardar_alias(text, text, uuid) from public, anon;
grant execute on function ops_guardar_alias(text, text, uuid) to authenticated;
