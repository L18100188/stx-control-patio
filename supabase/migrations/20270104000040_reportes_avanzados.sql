-- =====================================================================
-- STX Control de Patio — Reportes avanzados de taller y diésel
--
-- Un solo llamado regresa todo el tablero del periodo:
--   · indicadores (rendimiento de la flota, costo por km, disponibilidad,
--     tiempo promedio en taller, fallas)
--   · rendimiento por unidad y por operador (mejores y peores)
--   · tendencia mensual de rendimiento, litros y costos
--   · fallas por unidad (cuántas, costo, días parado, días entre fallas)
--   · fallas y costo por sistema
-- Solo unidades de STX (los servicios a otras líneas van en Gastos).
-- =====================================================================

create or replace function reporte_taller_avanzado(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini   timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin   timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
  v_dias  numeric := greatest(p_hasta - p_desde + 1, 1);
  v_min   numeric := coalesce((ajustes_taller() ->> 'rendimiento_minimo')::numeric, 2.8);
  v_tract int;
  r       jsonb;
begin
  perform _exigir(administro_taller(), 'Solo taller ve los reportes');
  perform _exigir(p_hasta >= p_desde, 'El rango de fechas no es válido');
  select count(*) into v_tract from unidades where propia and baja_en is null and tipo = 'tractocamion';

  with cargas as (
    select c.*, u.numero, (c.km - c.km_anterior) as recorrido
      from diesel_cargas c join unidades u on u.id = c.unidad_id
     where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin
  ),
  ots as (
    select o.*, u.numero, u.tipo as unidad_tipo,
           -- días parada dentro del periodo (desde que se aceptó hasta que se cerró)
           greatest(0, extract(epoch from (least(coalesce(o.cerrada_en, now()), v_fin)
                                           - greatest(o.creado_en, v_ini))) / 86400.0) as dias_parada
      from ordenes_trabajo o join unidades u on u.id = o.unidad_id
     where u.propia and o.estado not in ('cancelada', 'rechazada', 'solicitud')
       and o.creado_en < v_fin and coalesce(o.cerrada_en, now()) >= v_ini
  ),
  ots_periodo as (select * from ots where creado_en >= v_ini),
  por_unidad as (
    select c.unidad_id, c.numero,
           count(*) as cargas, round(sum(c.litros), 1) as litros,
           round(sum(c.recorrido) filter (where c.rendimiento is not null)) as km,
           round(sum(c.recorrido) filter (where c.rendimiento is not null)
                 / nullif(sum(c.litros) filter (where c.rendimiento is not null), 0), 2) as rendimiento,
           count(*) filter (where c.rendimiento < v_min) as bajos,
           round(sum(c.litros * c.precio_litro), 2) as costo_diesel
      from cargas c group by c.unidad_id, c.numero
  ),
  mant_unidad as (
    select unidad_id, numero, unidad_tipo,
           count(*) filter (where creado_en >= v_ini) as ots,
           count(*) filter (where creado_en >= v_ini and tipo = 'correctiva') as fallas,
           count(*) filter (where creado_en >= v_ini and tipo = 'preventiva') as preventivas,
           coalesce(sum(costo_final) filter (where creado_en >= v_ini and estado in ('terminada', 'liberada')), 0) as costo,
           round(sum(dias_parada)::numeric, 1) as dias_parada,
           (array_agg(sistema order by creado_en desc) filter (where sistema is not null))[1] as ultimo_sistema
      from ots group by unidad_id, numero, unidad_tipo
  ),
  meses as (
    select to_char(m, 'YYYY-MM') as mes from generate_series(date_trunc('month', p_desde::timestamp),
                                                            date_trunc('month', p_hasta::timestamp), interval '1 month') m
  ),
  mes_diesel as (
    select to_char(creado_en at time zone 'America/Matamoros', 'YYYY-MM') as mes,
           round(sum(litros), 1) as litros,
           round(sum(recorrido) filter (where rendimiento is not null)
                 / nullif(sum(litros) filter (where rendimiento is not null), 0), 2) as rendimiento,
           round(sum(litros * precio_litro), 2) as costo_diesel,
           round(sum(recorrido) filter (where rendimiento is not null)) as km
      from cargas group by 1
  ),
  mes_mant as (
    select to_char(creado_en at time zone 'America/Matamoros', 'YYYY-MM') as mes,
           count(*) as ots, count(*) filter (where tipo = 'correctiva') as fallas,
           coalesce(sum(costo_final) filter (where estado in ('terminada', 'liberada')), 0) as costo_mant
      from ots_periodo group by 1
  ),
  sistemas as (
    select coalesce(sistema, 'Sin clasificar') as sistema, count(*) as fallas,
           coalesce(sum(costo_final) filter (where estado in ('terminada', 'liberada')), 0) as costo,
           count(distinct unidad_id) as unidades
      from ots_periodo where tipo = 'correctiva' group by 1
  ),
  operadores_r as (
    select coalesce(o.nombre, 'Sin operador') as operador, c.operador_id,
           count(*) as cargas, round(sum(c.litros), 1) as litros,
           round(sum(c.recorrido) filter (where c.rendimiento is not null)) as km,
           round(sum(c.recorrido) filter (where c.rendimiento is not null)
                 / nullif(sum(c.litros) filter (where c.rendimiento is not null), 0), 2) as rendimiento,
           count(*) filter (where c.rendimiento < v_min) as bajos
      from cargas c left join operadores o on o.id = c.operador_id
     group by o.nombre, c.operador_id
  )
  select jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta, 'dias', v_dias, 'rendimiento_minimo', v_min, 'tractos', v_tract,
    'kpis', jsonb_build_object(
      'rendimiento', (select round(sum(recorrido) filter (where rendimiento is not null)
                                   / nullif(sum(litros) filter (where rendimiento is not null), 0), 2) from cargas),
      'litros', (select coalesce(round(sum(litros), 1), 0) from cargas),
      'km', (select coalesce(round(sum(recorrido) filter (where rendimiento is not null)), 0) from cargas),
      'costo_diesel', (select coalesce(round(sum(litros * precio_litro), 2), 0) from cargas),
      'cargas', (select count(*) from cargas),
      'cargas_bajas', (select count(*) from cargas where rendimiento < v_min),
      'ots', (select count(*) from ots_periodo),
      'fallas', (select count(*) from ots_periodo where tipo = 'correctiva'),
      'preventivas', (select count(*) from ots_periodo where tipo = 'preventiva'),
      'abiertas', (select count(*) from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                    where u.propia and _ot_abierta(o.estado) and o.estado <> 'solicitud'),
      'costo_mant', (select coalesce(sum(costo_final) filter (where estado in ('terminada', 'liberada')), 0) from ots_periodo),
      'dias_promedio_taller', (select round(avg(extract(epoch from (cerrada_en - creado_en)) / 86400.0)::numeric, 1)
                                 from ots_periodo where cerrada_en is not null),
      'dias_parada', (select round(coalesce(sum(dias_parada), 0)::numeric, 1) from ots where unidad_tipo = 'tractocamion'),
      'disponibilidad', case when v_tract > 0 then
          round(100 - 100 * (select coalesce(sum(dias_parada), 0) from ots where unidad_tipo = 'tractocamion')::numeric
                / (v_tract * v_dias), 1) end,
      'retenciones', (select count(*) from retenciones_taller where creado_en >= v_ini and creado_en < v_fin)),
    'rendimiento_unidades', coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object(
        'costo_km', case when p.km > 0 then round(p.costo_diesel / p.km, 2) end)
        order by p.rendimiento desc nulls last) from por_unidad p), '[]'::jsonb),
    'rendimiento_operadores', coalesce((select jsonb_agg(to_jsonb(x) order by x.rendimiento desc nulls last)
                                          from operadores_r x), '[]'::jsonb),
    'fallas_unidades', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object(
        'dias_entre_fallas', case when m.fallas > 0 then round(v_dias / m.fallas, 1) end,
        'costo_diesel', p.costo_diesel, 'km', p.km,
        'costo_total_km', case when p.km > 0 then round((m.costo + coalesce(p.costo_diesel, 0)) / p.km, 2) end)
        order by m.fallas desc, m.costo desc)
        from mant_unidad m left join por_unidad p on p.unidad_id = m.unidad_id), '[]'::jsonb),
    'sin_fallas', coalesce((select jsonb_agg(u.numero order by u.numero) from unidades u
        where u.propia and u.baja_en is null and u.tipo = 'tractocamion'
          and not exists (select 1 from ots_periodo o where o.unidad_id = u.id and o.tipo = 'correctiva')), '[]'::jsonb),
    'sistemas', coalesce((select jsonb_agg(to_jsonb(s) order by s.fallas desc, s.costo desc) from sistemas s), '[]'::jsonb),
    'meses', coalesce((select jsonb_agg(jsonb_build_object(
        'mes', m.mes, 'rendimiento', d.rendimiento, 'litros', coalesce(d.litros, 0), 'km', coalesce(d.km, 0),
        'costo_diesel', coalesce(d.costo_diesel, 0), 'ots', coalesce(t.ots, 0), 'fallas', coalesce(t.fallas, 0),
        'costo_mant', coalesce(t.costo_mant, 0)) order by m.mes)
        from meses m left join mes_diesel d on d.mes = m.mes left join mes_mant t on t.mes = m.mes), '[]'::jsonb)
  ) into r;
  return r;
end $$;

revoke execute on function reporte_taller_avanzado(date, date) from public, anon;
grant execute on function reporte_taller_avanzado(date, date) to authenticated;

-- =====================================================================
-- Espacio usado (plan gratis: 500 MB de base de datos y 1 GB de archivos)
-- =====================================================================
create or replace function uso_almacenamiento() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_buckets jsonb := '[]'::jsonb;
  v_tablas  jsonb;
begin
  perform _exigir(mi_rol() = 'admin' or administro_taller(), 'No tienes permiso');
  if to_regclass('storage.objects') is not null then
    execute $q$
      select coalesce(jsonb_agg(jsonb_build_object('bucket', bucket_id, 'archivos', n, 'bytes', b) order by b desc), '[]'::jsonb)
        from (select bucket_id, count(*) as n, coalesce(sum((metadata ->> 'size')::bigint), 0) as b
                from storage.objects group by bucket_id) x $q$
      into v_buckets;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('tabla', relname, 'bytes', bytes) order by bytes desc), '[]'::jsonb)
    into v_tablas
    from (select c.relname, pg_total_relation_size(c.oid) as bytes
            from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r'
           order by 2 desc limit 6) t;
  return jsonb_build_object(
    'base_bytes', pg_database_size(current_database()),
    'base_limite', 500 * 1024 * 1024,
    'archivos_limite', 1024 * 1024 * 1024,
    'archivos_bytes', coalesce((select sum((b ->> 'bytes')::bigint) from jsonb_array_elements(v_buckets) b), 0),
    'buckets', v_buckets,
    'tablas', v_tablas,
    'dias_fotos_ot', coalesce((ajustes_taller() ->> 'dias_fotos_ot')::int, 180),
    'dias_imagenes_diesel', coalesce((ajustes_taller() ->> 'diesel_dias_imagenes')::int, 90));
end $$;

revoke execute on function uso_almacenamiento() from public, anon;
grant execute on function uso_almacenamiento() to authenticated;
