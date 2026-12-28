-- =====================================================================
-- 2.19.1 · Reporte de diésel con el formato de la hoja de control
--
-- Cada relleno trae km inicial (el del relleno anterior), semana del año
-- (ISO, la misma que usa la hoja) y el tipo de unidad, para la tabla
-- "Rellenos" y la de "Por semana". Se puede correr más de una vez.
-- =====================================================================
create or replace function reporte_diesel(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
  v_min numeric := coalesce((ajustes_taller() ->> 'rendimiento_minimo')::numeric, 2.8);
begin
  perform _exigir(administro_taller() or _veo_panel_taller(), 'Solo taller ve los reportes de diésel');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');

  return jsonb_build_object(
    'resumen', (
      select jsonb_build_object(
        'pipas', (select count(*) from diesel_pipas where anulada_en is null and fecha between p_desde and p_hasta),
        'litros_pipas', (select coalesce(sum(litros), 0) from diesel_pipas
                          where anulada_en is null and fecha between p_desde and p_hasta),
        'costo_pipas', (select coalesce(round(sum(litros * precio_litro), 2), 0) from diesel_pipas
                         where anulada_en is null and fecha between p_desde and p_hasta),
        'precio_promedio', (select round(sum(litros * precio_litro) / nullif(sum(litros) filter (where precio_litro is not null), 0), 2)
                              from diesel_pipas where anulada_en is null and fecha between p_desde and p_hasta),
        'cargas', count(*),
        'litros_cargados', coalesce(round(sum(c.litros), 1), 0),
        'costo_cargado', coalesce(round(sum(c.litros * c.precio_litro), 2), 0),
        'km', coalesce(round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)), 0),
        'rendimiento', round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)
                             / nullif(sum(c.litros) filter (where c.rendimiento is not null), 0), 2),
        'unidades', count(distinct c.unidad_id),
        'operadores', count(distinct c.operador_id),
        'rellenos_bajos', count(*) filter (where c.rendimiento < v_min),
        'con_alerta', count(*) filter (where cardinality(c.alertas) > 0),
        'retenciones', (select count(*) from retenciones_taller where creado_en >= v_ini and creado_en < v_fin),
        'tanque_nivel', round(_nivel_tanque_diesel(), 0),
        'tanque_capacidad', (ajustes_taller() ->> 'tanque_capacidad_l')::numeric,
        'rendimiento_minimo', v_min)
        from diesel_cargas c
       where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin),
    'pipas', coalesce((select jsonb_agg(jsonb_build_object(
        'fecha', p.fecha, 'proveedor', coalesce(pr.nombre, 'Sin proveedor'), 'litros', p.litros,
        'precio_litro', p.precio_litro, 'total', round(p.litros * p.precio_litro, 2), 'factura', p.factura,
        'nota', p.nota, 'registro', pf.nombre) order by p.fecha desc, p.creado_en desc)
        from diesel_pipas p left join proveedores pr on pr.id = p.proveedor_id
        left join perfiles pf on pf.id = p.registrado_por
       where p.anulada_en is null and p.fecha between p_desde and p_hasta), '[]'::jsonb),
    'proveedores', coalesce((select jsonb_agg(x order by x.litros desc) from (
        select coalesce(pr.nombre, 'Sin proveedor') as proveedor, count(*) as pipas, sum(p.litros) as litros,
               round(sum(p.litros * p.precio_litro), 2) as total,
               round(sum(p.litros * p.precio_litro) / nullif(sum(p.litros) filter (where p.precio_litro is not null), 0), 2)
                 as precio_promedio
          from diesel_pipas p left join proveedores pr on pr.id = p.proveedor_id
         where p.anulada_en is null and p.fecha between p_desde and p_hasta
         group by pr.nombre) x), '[]'::jsonb),
    'cargas', coalesce((select jsonb_agg(jsonb_build_object(
        'folio', c.folio, 'fecha', c.creado_en, 'unidad_id', c.unidad_id, 'unidad', u.numero,
        'operador', coalesce(o.nombre, 'Sin operador'), 'km', c.km, 'recorridos', c.km - c.km_anterior,
        'km_inicial', c.km_anterior,
        'semana', extract(week from (c.creado_en at time zone 'America/Matamoros'))::int,
        'anio_semana', extract(isoyear from (c.creado_en at time zone 'America/Matamoros'))::int,
        'unidad_tipo', u.tipo,
        'galones', c.galones, 'litros', c.litros, 'rendimiento', c.rendimiento, 'precio_litro', c.precio_litro,
        'costo', round(c.litros * c.precio_litro, 2), 'alertas', to_jsonb(c.alertas),
        'revisada', c.revisada_en is not null, 'registro', pf.nombre) order by c.creado_en desc)
        from diesel_cargas c join unidades u on u.id = c.unidad_id
        left join operadores o on o.id = c.operador_id
        left join perfiles pf on pf.id = c.registrado_por
       where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin), '[]'::jsonb),
    'unidades', coalesce((select jsonb_agg(x order by x.rendimiento nulls last, x.unidad) from (
        select c.unidad_id, u.numero as unidad, li.nombre as linea,
               (select oa.nombre from asignaciones_operador a join operadores oa on oa.id = a.operador_id
                 where a.unidad_id = c.unidad_id and a.hasta is null) as operador_asignado,
               count(*) as cargas, round(sum(c.litros), 1) as litros,
               round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)) as km,
               round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)
                     / nullif(sum(c.litros) filter (where c.rendimiento is not null), 0), 2) as rendimiento,
               round(sum(c.litros * c.precio_litro), 2) as costo,
               round(sum(c.litros * c.precio_litro)
                     / nullif(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null), 0), 2) as costo_km,
               count(*) filter (where c.rendimiento < v_min) as rellenos_bajos,
               max(c.creado_en) as ultima_carga
          from diesel_cargas c join unidades u on u.id = c.unidad_id
          left join empresas li on li.id = u.empresa_id
         where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin
         group by c.unidad_id, u.numero, li.nombre) x), '[]'::jsonb),
    'operadores', coalesce((select jsonb_agg(x order by x.rendimiento nulls last, x.operador) from (
        select coalesce(o.nombre, 'Sin operador') as operador, c.operador_id,
               count(*) as cargas, round(sum(c.litros), 1) as litros,
               round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)) as km,
               round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)
                     / nullif(sum(c.litros) filter (where c.rendimiento is not null), 0), 2) as rendimiento,
               round(sum(c.litros * c.precio_litro), 2) as costo,
               count(*) filter (where c.rendimiento < v_min) as rellenos_bajos,
               (select count(*) from retenciones_taller r join diesel_cargas c2 on c2.id = r.carga_id
                 where c2.operador_id is not distinct from c.operador_id
                   and r.creado_en >= v_ini and r.creado_en < v_fin) as retenciones,
               string_agg(distinct u.numero, ', ') as unidades
          from diesel_cargas c join unidades u on u.id = c.unidad_id
          left join operadores o on o.id = c.operador_id
         where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin
         group by o.nombre, c.operador_id) x), '[]'::jsonb),
    'por_dia', coalesce((select jsonb_agg(jsonb_build_object('fecha', d, 'cargado', coalesce(ca.l, 0),
                                                             'entrado', coalesce(pi.l, 0)) order by d)
        from generate_series(p_desde, p_hasta, interval '1 day') g(d0)
        cross join lateral (select g.d0::date as d) dd
        left join lateral (select sum(litros) as l from diesel_cargas c where c.anulada_en is null
                             and (c.creado_en at time zone 'America/Matamoros')::date = dd.d) ca on true
        left join lateral (select sum(litros) as l from diesel_pipas p where p.anulada_en is null and p.fecha = dd.d) pi on true
       where p_hasta - p_desde <= 92), '[]'::jsonb));
end $$;

revoke execute on function reporte_diesel(date, date) from public, anon;
grant execute on function reporte_diesel(date, date) to authenticated;
