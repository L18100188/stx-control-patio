-- =====================================================================
-- 2.19.0 · Fase 6: panel de taller pulido y costo variable por unidad
--
--  * panel_taller suma: reportes de operadores (24 h), fallas sin pasar a
--    tarea, revisiones de llantas vencidas, OT con muchos días y los últimos
--    reportes de operadores. Para admin y directora, el costo variable del mes.
--  * costo_por_unidad(desde, hasta): por unidad de STX (tractos y cajas)
--    diésel del sistema (litros × precio de la pipa), mantenimiento (OT
--    terminadas en el periodo) y costo por km. Solo admin y directora.
-- =====================================================================

-- Costo variable por unidad de STX en un periodo
create or replace function costo_por_unidad(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
  v_max numeric := coalesce((ajustes_taller() ->> 'rendimiento_maximo')::numeric, 6);
  r     jsonb;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador y la directora ven los costos');
  perform _exigir(p_hasta >= p_desde, 'El rango de fechas no es válido');
  perform _exigir(p_hasta - p_desde <= 800, 'El periodo puede ser de hasta 2 años');

  with diesel as (
    select c.unidad_id,
           count(*) as cargas,
           round(sum(c.litros), 1) as litros,
           round(sum(c.litros * c.precio_litro), 2) as costo_diesel,
           count(*) filter (where c.precio_litro is null) as sin_precio,
           -- km creíbles: rendimiento entre 0.5 km/L y el máximo de ajustes
           round(sum(c.km - c.km_anterior) filter (where c.km_anterior is not null and c.km > c.km_anterior
                                                     and c.rendimiento between 0.5 and v_max)) as km,
           sum(c.litros) filter (where c.km_anterior is not null and c.km > c.km_anterior
                                   and c.rendimiento between 0.5 and v_max) as litros_km
      from diesel_cargas c
     where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin
     group by c.unidad_id
  ), mant as (
    select o.unidad_id,
           count(*) as ots,
           count(*) filter (where o.tipo = 'correctiva') as correctivas,
           count(*) filter (where o.tipo = 'preventiva') as preventivas,
           round(coalesce(sum(o.costo_final), 0), 2) as costo_mant,
           round(coalesce(sum(o.costo_final) filter (where o.tipo = 'correctiva'), 0), 2) as costo_correctivo,
           round(coalesce(sum(o.costo_final) filter (where o.tipo = 'preventiva'), 0), 2) as costo_preventivo
      from ordenes_trabajo o
     where o.estado in ('terminada', 'liberada')
       and coalesce(o.terminada_en, o.liberada_en, o.creado_en) >= v_ini
       and coalesce(o.terminada_en, o.liberada_en, o.creado_en) < v_fin
     group by o.unidad_id
  ), filas as (
    select u.id as unidad_id, u.numero, u.tipo::text as tipo, u.marca, u.modelo,
           (select op.nombre from asignaciones_operador a join operadores op on op.id = a.operador_id
             where a.unidad_id = u.id and a.hasta is null limit 1) as operador,
           coalesce(d.cargas, 0) as cargas, coalesce(d.litros, 0) as litros, coalesce(d.costo_diesel, 0) as costo_diesel,
           coalesce(d.sin_precio, 0) as cargas_sin_precio, d.km, d.litros_km,
           coalesce(m.ots, 0) as ots, coalesce(m.correctivas, 0) as correctivas, coalesce(m.preventivas, 0) as preventivas,
           coalesce(m.costo_mant, 0) as costo_mant, coalesce(m.costo_correctivo, 0) as costo_correctivo,
           coalesce(m.costo_preventivo, 0) as costo_preventivo
      from unidades u
      left join diesel d on d.unidad_id = u.id
      left join mant m on m.unidad_id = u.id
     where u.propia and (u.baja_en is null or u.baja_en >= p_desde)
  ), calc as (
    select f.*, f.costo_diesel + f.costo_mant as costo_total,
           case when f.km > 0 then round((f.costo_diesel + f.costo_mant) / f.km, 2) end as costo_km,
           case when f.km > 0 and f.litros_km > 0 then round(f.km / f.litros_km, 2) end as rendimiento
      from filas f
  ), meses as (
    select to_char(m, 'YYYY-MM') as mes
      from generate_series(date_trunc('month', p_desde::timestamp), date_trunc('month', p_hasta::timestamp), interval '1 month') m
  ), mes_d as (
    select to_char(c.creado_en at time zone 'America/Matamoros', 'YYYY-MM') as mes,
           round(sum(c.litros * c.precio_litro), 2) as costo_diesel
      from diesel_cargas c join unidades u on u.id = c.unidad_id and u.propia
     where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin
     group by 1
  ), mes_m as (
    select to_char(coalesce(o.terminada_en, o.liberada_en, o.creado_en) at time zone 'America/Matamoros', 'YYYY-MM') as mes,
           round(sum(o.costo_final), 2) as costo_mant
      from ordenes_trabajo o join unidades u on u.id = o.unidad_id and u.propia
     where o.estado in ('terminada', 'liberada')
       and coalesce(o.terminada_en, o.liberada_en, o.creado_en) >= v_ini
       and coalesce(o.terminada_en, o.liberada_en, o.creado_en) < v_fin
     group by 1
  )
  select jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta,
    'totales', (select jsonb_build_object(
        'costo_diesel', coalesce(sum(costo_diesel), 0), 'costo_mant', coalesce(sum(costo_mant), 0),
        'costo_total', coalesce(sum(costo_total), 0), 'litros', coalesce(sum(litros), 0),
        'km', coalesce(sum(km), 0),
        'costo_km', case when sum(km) filter (where tipo = 'tractocamion') > 0
                         then round(sum(costo_total) filter (where tipo = 'tractocamion')
                                    / sum(km) filter (where tipo = 'tractocamion'), 2) end,
        'cargas_sin_precio', coalesce(sum(cargas_sin_precio), 0),
        'unidades_con_costo', count(*) filter (where costo_total > 0))
      from calc),
    'unidades', coalesce((select jsonb_agg(to_jsonb(c) - 'litros_km' order by c.costo_total desc, c.numero) from calc c), '[]'::jsonb),
    'meses', coalesce((select jsonb_agg(jsonb_build_object(
        'mes', m.mes, 'costo_diesel', coalesce(d.costo_diesel, 0), 'costo_mant', coalesce(mm.costo_mant, 0),
        'costo_total', coalesce(d.costo_diesel, 0) + coalesce(mm.costo_mant, 0)) order by m.mes)
      from meses m left join mes_d d on d.mes = m.mes left join mes_m mm on mm.mes = m.mes), '[]'::jsonb))
  into r;
  return r;
end $$;

revoke execute on function costo_por_unidad(date, date) from public, anon;
grant execute on function costo_por_unidad(date, date) to authenticated;

-- ---------------------------------------------------------------------
-- Panel: lo de siempre + lo nuevo
-- ---------------------------------------------------------------------
do $$
begin
  if to_regprocedure('_panel_taller_base()') is null then
    alter function panel_taller() rename to _panel_taller_base;
  end if;
end $$;
revoke execute on function _panel_taller_base() from public, anon, authenticated;

create or replace function panel_taller() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v      jsonb := _panel_taller_base();
  v_dias int := coalesce((ajustes_taller() ->> 'dias_aviso_gerencia')::int, 30);
  v_mes  date := date_trunc('month', now() at time zone 'America/Matamoros')::date;
  v_cost jsonb;
begin
  v := jsonb_set(v, '{cifras}', (v -> 'cifras') || jsonb_build_object(
    'reportes_operador_hoy', (select count(*) from reportes_operador where creado_en > now() - interval '24 hours'),
    'fallas_sin_tarea', (select count(*) from ot_fallas f join ordenes_trabajo o on o.id = f.ot_id
                          where f.tarea_id is null and _ot_abierta(o.estado)
                            and o.estado not in ('solicitud', 'terminada')),
    'llantas_vencidas', (select count(*) from _preventivo_filas() p join servicios_preventivos s on s.id = p.servicio_id
                          where s.clave = 'revision_llantas' and p.estado in ('vencido', 'sin_dato') and p.aplica),
    'ot_muchos_dias', (select count(*) from ordenes_trabajo o
                        where _ot_abierta(o.estado) and o.estado <> 'solicitud'
                          and current_date - (o.creado_en at time zone 'America/Matamoros')::date >= v_dias),
    'dias_aviso', v_dias));
  v := v || jsonb_build_object('reportes_operador', coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'creado_en', r.creado_en, 'unidad', u.numero, 'unidad_tipo', u.tipo,
                                        'nombre', r.nombre, 'registrado', r.operador_id is not null, 'sistema', r.sistema,
                                        'falla', r.falla, 'puede_rodar', r.puede_rodar, 'ot_id', r.ot_id,
                                        'ot', _folio_ot(o.folio)) order by r.creado_en desc)
      from (select * from reportes_operador where creado_en > now() - interval '7 days' order by creado_en desc limit 5) r
      join unidades u on u.id = r.unidad_id
      left join ordenes_trabajo o on o.id = r.ot_id), '[]'::jsonb));
  if mi_rol() = 'admin' then
    v_cost := costo_por_unidad(v_mes, (now() at time zone 'America/Matamoros')::date);
    v := v || jsonb_build_object('costos', jsonb_build_object(
      'mes', to_char(v_mes, 'YYYY-MM'),
      'totales', v_cost -> 'totales',
      'top', coalesce((select jsonb_agg(e) from (
                select e from jsonb_array_elements(v_cost -> 'unidades') e
                 where (e ->> 'costo_total')::numeric > 0 limit 5) x), '[]'::jsonb)));
  end if;
  return v;
end $$;
revoke execute on function panel_taller() from public, anon;
grant execute on function panel_taller() to authenticated;
