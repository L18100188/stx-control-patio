-- =====================================================================
-- 2.18.1 · Fallas por sistema cuentan cada falla de la OT
--
-- Antes cada OT contaba una vez con el sistema de su primera falla. Ahora cada
-- falla de la lista (ot_fallas) cuenta en su sistema. El costo de la OT se
-- reparte entre sus fallas, así la suma por sistema sigue dando el costo total.
-- "Última falla" de cada unidad toma el sistema de la falla más reciente.
-- =====================================================================
do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('reporte_taller_avanzado(date, date)'::regprocedure) into v_def;
  if position('ot_fallas' in v_def) > 0 then
    return;
  end if;
  v_nuevo := replace(v_def,
$a$  sistemas as (
    select coalesce(sistema, 'Sin clasificar') as sistema, count(*) as fallas,
           coalesce(sum(costo_final) filter (where estado in ('terminada', 'liberada')), 0) as costo,
           count(distinct unidad_id) as unidades
      from ots_periodo where tipo = 'correctiva' group by 1
  ),$a$,
$b$  -- Cada falla reportada cuenta en su sistema; el costo de la OT se reparte entre sus fallas
  fallas_periodo as (
    select coalesce(f.sistema, case when f.id is null then o.sistema end, 'Sin clasificar') as sistema, o.unidad_id,
           case when o.estado in ('terminada', 'liberada')
                then coalesce(o.costo_final, 0) / count(*) over (partition by o.id) else 0 end as costo
      from ots_periodo o
      left join ot_fallas f on f.ot_id = o.id
     where o.tipo = 'correctiva'
  ),
  sistemas as (
    select sistema, count(*) as fallas, round(sum(costo), 2) as costo, count(distinct unidad_id) as unidades
      from fallas_periodo group by 1
  ),$b$);
  v_nuevo := replace(v_nuevo,
    '(array_agg(sistema order by creado_en desc) filter (where sistema is not null))[1] as ultimo_sistema',
    '(select f.sistema from ot_fallas f join ordenes_trabajo x on x.id = f.ot_id
       where x.unidad_id = ots.unidad_id and f.sistema is not null
       order by f.creado_en desc, f.orden desc limit 1) as ultimo_sistema');
  if v_nuevo = v_def or position('fallas_periodo' in v_nuevo) = 0 or position('x.unidad_id = ots.unidad_id' in v_nuevo) = 0 then
    raise exception 'No se pudo actualizar reporte_taller_avanzado';
  end if;
  execute v_nuevo;
end $$;
