-- =====================================================================
-- 3.0.0 · Operaciones, Fase 1: lo que sale solo de los movimientos
--
-- ops_reporte(desde, hasta, area):
--   movimientos  lista completa (Excel para facturación)
--   bitacora     por tracto: cargados, vacíos, trompos, colocaciones,
--                días, salidas/entradas en caseta y litros de diésel
--   operadores   control por operador: movimientos y asistencia por día
--   dias         fechas del periodo (columnas de la asistencia)
--   tiempos      horas promedio por estatus de documentos, por cliente
--                y por línea
-- =====================================================================

create or replace function _ops_horas_entre(p_mov uuid, p_de text[], p_a text[]) returns numeric
language sql stable security definer set search_path = public as $$
  -- Horas desde que entró a uno de p_de (o el alta) hasta que entró a uno de p_a
  select round(extract(epoch from (a.en - d.en)) / 3600.0, 1)
    from (select min(h.en) as en from ops_historial h
           where h.mov_id = p_mov and ((h.campo = 'docs' and h.a = any (p_de)) or (h.campo = 'alta' and 'alta' = any (p_de)))) d,
         (select min(h.en) as en from ops_historial h where h.mov_id = p_mov and h.campo = 'docs' and h.a = any (p_a)) a
   where d.en is not null and a.en is not null and a.en >= d.en
$$;

create or replace function ops_reporte(p_desde date, p_hasta date, p_area text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := (p_desde::timestamp) at time zone 'America/Matamoros';
  v_fin timestamptz := ((p_hasta + 1)::timestamp) at time zone 'America/Matamoros';
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  perform _exigir(p_hasta - p_desde <= 92, 'El periodo máximo es de 3 meses');

  return jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta,
    'dias', (select jsonb_agg(d::date order by d) from generate_series(p_desde, p_hasta, interval '1 day') d),

    'movimientos', coalesce((
      select jsonb_agg(_ops_fila(m) || jsonb_build_object(
               'semana', extract(week from m.fecha)::int,
               'horas_docs', _ops_horas_entre(m.id, array['alta'], array['paper_ready', 'ready', 'crossing', 'closed']),
               'horas_cruce', round(extract(epoch from (coalesce(m.hora_llegada, m.hora_aduana_us) - m.hora_salida)) / 3600.0, 1))
             order by m.fecha, m.folio)
        from ops_movimientos m
       where m.fecha between p_desde and p_hasta and (p_area is null or m.area = p_area)), '[]'::jsonb),

    'bitacora', coalesce((
      select jsonb_agg(x order by x ->> 'unidad') from (
        select jsonb_build_object(
          'unidad_id', u.id, 'unidad', u.numero, 'linea', e.nombre,
          'movimientos', count(m.id) filter (where m.estado_op <> 'cancelado'),
          'cargados', count(m.id) filter (where m.estado_op <> 'cancelado' and m.carga = 'cargada' and m.tipo <> 'colocacion'),
          'vacios', count(m.id) filter (where m.estado_op <> 'cancelado' and m.carga = 'vacia' and m.tipo <> 'colocacion'),
          'trompos', count(m.id) filter (where m.estado_op <> 'cancelado' and m.carga = 'trompo'),
          'colocaciones', count(m.id) filter (where m.estado_op <> 'cancelado' and m.tipo = 'colocacion'),
          'entregados', count(m.id) filter (where m.estado_op = 'entregado'),
          'dias', count(distinct m.fecha) filter (where m.estado_op <> 'cancelado'),
          'operadores', (select string_agg(distinct o.nombre, ', ') from ops_movimientos m2 join operadores o on o.id in (m2.operador_id, m2.operador2_id)
                          where m2.unidad_id = u.id and m2.fecha between p_desde and p_hasta and m2.estado_op <> 'cancelado'),
          'salidas_caseta', (select count(*) from movimientos c where c.tractocamion_id = u.id and c.estado = 'confirmado'
                               and c.tipo_movimiento = 'salida' and c.fecha_local >= v_ini and c.fecha_local < v_fin),
          'entradas_caseta', (select count(*) from movimientos c where c.tractocamion_id = u.id and c.estado = 'confirmado'
                                and c.tipo_movimiento = 'entrada' and c.fecha_local >= v_ini and c.fecha_local < v_fin),
          'litros', (select coalesce(round(sum(d.litros), 1), 0) from diesel_cargas d where d.unidad_id = u.id and d.anulada_en is null
                       and d.creado_en >= v_ini and d.creado_en < v_fin),
          'detalle', jsonb_agg(jsonb_build_object(
                       'fecha', m.fecha, 'folio', _ops_folio(m.folio), 'tipo', m.tipo, 'carga', m.carga, 'sentido', m.sentido,
                       'caja', (select numero from unidades where id = m.caja_id),
                       'origen', (select nombre from ops_lugares where id = m.origen_id),
                       'destino', (select nombre from ops_lugares where id = m.destino_id),
                       'operador', (select nombre from operadores where id = m.operador_id),
                       'operador2', (select nombre from operadores where id = m.operador2_id),
                       'hora_salida', m.hora_salida, 'hora_llegada', m.hora_llegada, 'estado_op', m.estado_op)
                     order by m.fecha, m.hora_salida nulls last, m.folio) filter (where m.estado_op <> 'cancelado')) as x
          from unidades u
          join ops_movimientos m on m.unidad_id = u.id and m.fecha between p_desde and p_hasta and (p_area is null or m.area = p_area)
          left join empresas e on e.id = u.empresa_id
         group by u.id, u.numero, e.nombre) t), '[]'::jsonb),

    'operadores', coalesce((
      select jsonb_agg(x order by x ->> 'operador') from (
        select jsonb_build_object(
          'operador_id', o.id, 'operador', o.nombre, 'linea', e.nombre, 'tipo', o.tipo_operador,
          'movimientos', (select count(*) from ops_movimientos m where o.id in (m.operador_id, m.operador2_id)
                            and m.fecha between p_desde and p_hasta and m.estado_op <> 'cancelado'),
          'cargados', (select count(*) from ops_movimientos m where o.id in (m.operador_id, m.operador2_id)
                         and m.fecha between p_desde and p_hasta and m.estado_op <> 'cancelado' and m.carga = 'cargada' and m.tipo <> 'colocacion'),
          'vacios', (select count(*) from ops_movimientos m where o.id in (m.operador_id, m.operador2_id)
                       and m.fecha between p_desde and p_hasta and m.estado_op <> 'cancelado' and m.carga = 'vacia' and m.tipo <> 'colocacion'),
          'trompos', (select count(*) from ops_movimientos m where o.id in (m.operador_id, m.operador2_id)
                        and m.fecha between p_desde and p_hasta and m.estado_op <> 'cancelado' and m.carga = 'trompo'),
          'colocaciones', (select count(*) from ops_movimientos m where o.id in (m.operador_id, m.operador2_id)
                             and m.fecha between p_desde and p_hasta and m.estado_op <> 'cancelado' and m.tipo = 'colocacion'),
          -- Asistencia: con movimientos = trabajó; si no, lo que se marcó en la jornada
          'asistencia', (select jsonb_object_agg(d::date, coalesce(
                             case when exists (select 1 from ops_movimientos m where o.id in (m.operador_id, m.operador2_id)
                                                 and m.fecha = d::date and m.estado_op <> 'cancelado') then 'trabajando' end,
                             (select j.estado from ops_jornadas j where j.operador_id = o.id and j.fecha = d::date),
                             'sin_marcar'))
                           from generate_series(p_desde, p_hasta, interval '1 day') d)) as x
          from operadores o left join empresas e on e.id = o.empresa_id
         where o.activo and o.baja_en is null
           and (p_area is null or _ops_area_operador(o) = p_area)
           and (exists (select 1 from ops_movimientos m where o.id in (m.operador_id, m.operador2_id) and m.fecha between p_desde and p_hasta)
                or exists (select 1 from ops_jornadas j where j.operador_id = o.id and j.fecha between p_desde and p_hasta)
                or o.tipo_operador in ('transfer', 'b1') and coalesce(p_area, 'americano') = 'americano')) t), '[]'::jsonb),

    'tiempos', jsonb_build_object(
      'por_cliente', coalesce((select jsonb_agg(x order by x ->> 'nombre') from (
          select jsonb_build_object('nombre', coalesce(m.cliente, 'Sin cliente'), 'movimientos', count(*),
                   'horas_docs', round(avg(_ops_horas_entre(m.id, array['alta'], array['paper_ready', 'ready', 'crossing', 'closed'])), 1),
                   'horas_ccp', round(avg(_ops_horas_entre(m.id, array['alta', 'layout_pending'], array['layout_email', 'paper_pending', 'paper_email', 'printed_documents', 'docs_in_process', 'paper_ready', 'ready', 'crossing', 'closed'])), 1),
                   'horas_docs_cruce', round(avg(_ops_horas_entre(m.id, array['paper_pending'], array['paper_email', 'printed_documents', 'docs_in_process', 'paper_ready', 'ready', 'crossing', 'closed'])), 1),
                   'horas_espera_operador', round(avg(_ops_horas_entre(m.id, array['paper_ready'], array['ready', 'crossing', 'closed'])), 1)) x
            from ops_movimientos m
           where m.fecha between p_desde and p_hasta and m.estado_docs is not null and m.estado_op <> 'cancelado'
             and (p_area is null or m.area = p_area)
           group by coalesce(m.cliente, 'Sin cliente')) t), '[]'::jsonb),
      'por_linea', coalesce((select jsonb_agg(x order by x ->> 'nombre') from (
          select jsonb_build_object('nombre', coalesce(e.nombre, 'Sin línea'), 'movimientos', count(*),
                   'horas_docs', round(avg(_ops_horas_entre(m.id, array['alta'], array['paper_ready', 'ready', 'crossing', 'closed'])), 1),
                   'horas_espera_operador', round(avg(_ops_horas_entre(m.id, array['paper_ready'], array['ready', 'crossing', 'closed'])), 1),
                   'horas_cruce', round(avg(extract(epoch from (coalesce(m.hora_llegada, m.hora_aduana_us) - m.hora_salida)) / 3600.0)::numeric, 1)) x
            from ops_movimientos m left join empresas e on e.id = m.linea_id
           where m.fecha between p_desde and p_hasta and m.estado_op <> 'cancelado' and (p_area is null or m.area = p_area)
           group by coalesce(e.nombre, 'Sin línea')) t), '[]'::jsonb))
  );
end $$;

revoke execute on function _ops_horas_entre(uuid, text[], text[]) from public, anon, authenticated;
revoke execute on function ops_reporte(date, date, text) from public, anon;
grant execute on function ops_reporte(date, date, text) to authenticated;
