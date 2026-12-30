-- =====================================================================
-- 3.4.0 · Operaciones: lugares con país, estado y ciudad
--
-- · ops_lugares.estado (de la lista de estados de México o EE.UU.);
--   el país es "lado" (mx/us) y la ciudad se escribe a mano.
-- =====================================================================

alter table ops_lugares add column if not exists estado text;
update ops_lugares set estado = 'TAMAULIPAS' where tipo = 'patio_stx' and estado is null;

create or replace function ops_guardar_lugar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid;
begin
  perform _exigir(cardinality(coalesce(_ops_areas(), '{}')) > 0 or _ops_servicio(), 'No tienes permiso');
  perform _exigir(nullif(p ->> 'horas_traslado', '') is null or (p ->> 'horas_traslado')::numeric between 0 and 99,
                  'Horas de traslado no válidas');
  perform _exigir(_texto(p, 'nombre') is not null, 'Escribe el nombre o alias del lugar');
  perform _exigir(coalesce(p ->> 'lado', 'mx') in ('mx', 'us'), 'País no válido');
  if v_id is null then
    insert into ops_lugares (nombre, tipo, lado, direccion, estado, ciudad, notas, horas_traslado)
    values (upper(trim(p ->> 'nombre')), coalesce(p ->> 'tipo', 'bodega'), coalesce(p ->> 'lado', 'mx'),
            _texto(p, 'direccion'), _texto(p, 'estado'), _texto(p, 'ciudad'), _texto(p, 'notas'), nullif(p ->> 'horas_traslado', '')::numeric)
    returning id into v_id;
  else
    update ops_lugares set nombre = upper(trim(p ->> 'nombre')), tipo = coalesce(p ->> 'tipo', tipo),
           lado = coalesce(p ->> 'lado', lado), direccion = _texto(p, 'direccion'),
           estado = _texto(p, 'estado'), ciudad = _texto(p, 'ciudad'),
           notas = _texto(p, 'notas'), horas_traslado = nullif(p ->> 'horas_traslado', '')::numeric, activo = coalesce((p ->> 'activo')::boolean, activo), actualizado_en = now()
     where id = v_id;
    perform _exigir(found, 'El lugar no existe');
  end if;
  perform _auditar('ops_guardar_lugar', 'ops_lugares', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe un lugar llamado ' || upper(trim(p ->> 'nombre')), errcode = 'P0001';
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
                                                             'estado', l.estado, 'ciudad', l.ciudad, 'direccion', l.direccion, 'notas', l.notas,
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
