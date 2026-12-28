-- =====================================================================
-- 2.21.0 · Reporte de inventario completo
--
-- Suma al reporte: existencias con valor, estado y días que alcanza;
-- todos los movimientos del periodo (kardex); compras por folio; consumo
-- por OT; por unidad con renglones y refacciones principales; valor por
-- categoría, refacciones sobre el máximo y dinero parado.
-- Reescribe la función completa; se puede correr más de una vez.
-- =====================================================================
create or replace function reporte_inventario(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
begin
  perform _exigir(_veo_panel_taller(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return jsonb_build_object(
    'valor_almacen', (select coalesce(round(sum(existencia * costo_promedio), 2), 0) from refacciones where activo),
    'refacciones', (select count(*) from refacciones where activo),
    'agotadas', (select count(*) from refacciones where activo and existencia = 0),
    'en_minimo', (select count(*) from refacciones where activo and existencia > 0 and existencia <= minimo),
    'entradas', (select coalesce(round(sum(cantidad * costo_unitario), 2), 0) from inventario_movimientos
                  where tipo = 'entrada' and creado_en >= v_ini and creado_en < v_fin),
    'salidas', (select coalesce(round(sum(-cantidad * costo_unitario), 2), 0) from inventario_movimientos
                 where tipo in ('salida', 'devolucion') and creado_en >= v_ini and creado_en < v_fin),
    'salidas_ot', (select coalesce(round(sum(-cantidad * costo_unitario), 2), 0) from inventario_movimientos
                 where tipo in ('salida', 'devolucion') and ot_id is not null and creado_en >= v_ini and creado_en < v_fin),
    'ajustes', (select coalesce(round(sum(cantidad * costo_unitario), 2), 0) from inventario_movimientos
                 where tipo = 'ajuste' and motivo <> 'Existencia inicial' and creado_en >= v_ini and creado_en < v_fin),
    'vales', (select count(distinct folio) from inventario_movimientos
               where tipo = 'salida' and creado_en >= v_ini and creado_en < v_fin),
    'compras', (select count(distinct folio) from inventario_movimientos
               where tipo = 'entrada' and creado_en >= v_ini and creado_en < v_fin),
    'por_dia', case when p_hasta - p_desde <= 92 then coalesce((select jsonb_agg(x order by x.dia) from (
        select d::date as dia,
               coalesce((select round(sum(m.cantidad * m.costo_unitario), 2) from inventario_movimientos m
                          where m.tipo = 'entrada' and (m.creado_en at time zone 'America/Matamoros')::date = d::date), 0) as entradas,
               coalesce((select round(sum(-m.cantidad * m.costo_unitario), 2) from inventario_movimientos m
                          where m.tipo in ('salida', 'devolucion') and (m.creado_en at time zone 'America/Matamoros')::date = d::date), 0) as salidas
          from generate_series(p_desde, p_hasta, interval '1 day') d) x), '[]'::jsonb) end,
    'por_unidad', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select u.id as unidad_id, u.numero as unidad, u.tipo as unidad_tipo, count(distinct m.ot_id) as ots,
               round(sum(-m.cantidad * m.costo_unitario), 2) as importe,
               count(*) filter (where m.tipo = 'salida') as renglones,
               count(distinct m.refaccion_id) as refacciones,
               max(m.creado_en) as ultima,
               (select string_agg(z.descripcion, ', ') from (
                  select r2.descripcion from inventario_movimientos m2
                    join refacciones r2 on r2.id = m2.refaccion_id join ordenes_trabajo o2 on o2.id = m2.ot_id
                   where o2.unidad_id = u.id and m2.tipo in ('salida', 'devolucion')
                     and m2.creado_en >= v_ini and m2.creado_en < v_fin
                   group by r2.descripcion having sum(m2.cantidad) <> 0
                   order by sum(-m2.cantidad * m2.costo_unitario) desc limit 3) z) as principales
          from inventario_movimientos m join ordenes_trabajo o on o.id = m.ot_id join unidades u on u.id = o.unidad_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by u.id, u.numero, u.tipo having sum(m.cantidad) <> 0) x), '[]'::jsonb),
    'por_categoria', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select coalesce(r.categoria, 'Sin categoría') as categoria, round(sum(-m.cantidad * m.costo_unitario), 2) as importe,
               count(distinct r.id) as refacciones
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by 1 having sum(m.cantidad) <> 0) x), '[]'::jsonb),
    'por_proveedor', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select coalesce(pr.nombre, 'Sin proveedor') as proveedor, count(distinct m.folio) as compras,
               round(sum(m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m left join proveedores pr on pr.id = m.proveedor_id
         where m.tipo = 'entrada' and m.creado_en >= v_ini and m.creado_en < v_fin
         group by 1) x), '[]'::jsonb),
    'compras_lista', coalesce((select jsonb_agg(x order by x.fecha desc) from (
        select _folio_inv('entrada', m.folio) as folio, min(m.creado_en) as fecha,
               coalesce(max(pr.nombre), 'Sin proveedor') as proveedor, max(m.factura) as factura,
               count(*) as renglones, round(sum(m.cantidad * m.costo_unitario), 2) as importe,
               max(pf.nombre) as registro
          from inventario_movimientos m left join proveedores pr on pr.id = m.proveedor_id
          left join perfiles pf on pf.id = m.registrado_por
         where m.tipo = 'entrada' and m.creado_en >= v_ini and m.creado_en < v_fin
         group by m.folio) x), '[]'::jsonb),
    'por_ot', coalesce((select jsonb_agg(x order by x.fecha desc) from (
        select o.id as ot_id, _folio_ot(o.folio) as ot, u.numero as unidad, u.tipo as unidad_tipo, o.estado,
               min(m.creado_en) as fecha, count(*) filter (where m.tipo = 'salida') as renglones,
               round(sum(-m.cantidad * m.costo_unitario), 2) as importe,
               string_agg(distinct m.recibe, ', ') as recibe
          from inventario_movimientos m join ordenes_trabajo o on o.id = m.ot_id join unidades u on u.id = o.unidad_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by o.id, o.folio, u.numero, u.tipo, o.estado having sum(m.cantidad) <> 0) x), '[]'::jsonb),
    'movimientos', coalesce((select jsonb_agg(x order by x.fecha desc) from (
        select _folio_inv(m.tipo, m.folio) as folio, m.creado_en as fecha, m.tipo, r.codigo, r.descripcion,
               r.unidad_medida, m.cantidad, m.costo_unitario, round(m.cantidad * m.costo_unitario, 2) as importe,
               m.existencia_despues, _folio_ot(o.folio) as ot, u.numero as unidad, pr.nombre as proveedor,
               m.factura, m.recibe, m.motivo, pf.nombre as registro
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
          left join ordenes_trabajo o on o.id = m.ot_id left join unidades u on u.id = o.unidad_id
          left join proveedores pr on pr.id = m.proveedor_id left join perfiles pf on pf.id = m.registrado_por
         where m.creado_en >= v_ini and m.creado_en < v_fin
         order by m.creado_en desc limit 3000) x), '[]'::jsonb),
    'existencias', coalesce((select jsonb_agg(x order by x.valor desc, x.descripcion) from (
        select r.codigo, r.descripcion, r.categoria, r.marca, r.ubicacion, r.aplica_a, r.unidad_medida,
               r.existencia, r.minimo, r.maximo, r.costo_promedio, r.ultimo_costo,
               round(r.existencia * r.costo_promedio, 2) as valor, pr.nombre as proveedor,
               case when r.existencia = 0 then 'agotada'
                    when r.minimo > 0 and r.existencia <= r.minimo then 'minimo'
                    when r.maximo is not null and r.existencia > r.maximo then 'sobre_maximo'
                    else 'ok' end as estado,
               coalesce(c.salio, 0) as consumo, coalesce(c.entro, 0) as compras,
               case when coalesce(c.salio, 0) > 0
                    then round(r.existencia / (c.salio / (p_hasta - p_desde + 1)::numeric)) end as dias_alcanza,
               (select max(m.creado_en) from inventario_movimientos m where m.refaccion_id = r.id
                  and m.tipo = 'salida') as ultima_salida,
               r.ultimo_conteo
          from refacciones r left join proveedores pr on pr.id = r.proveedor_id
          left join lateral (
            select -sum(m.cantidad) filter (where m.tipo in ('salida', 'devolucion')) as salio,
                   sum(m.cantidad) filter (where m.tipo = 'entrada') as entro
              from inventario_movimientos m
             where m.refaccion_id = r.id and m.creado_en >= v_ini and m.creado_en < v_fin) c on true
         where r.activo) x), '[]'::jsonb),
    'valor_por_categoria', coalesce((select jsonb_agg(x order by x.valor desc) from (
        select coalesce(categoria, 'Sin categoría') as categoria, count(*) as refacciones,
               round(sum(existencia * costo_promedio), 2) as valor
          from refacciones where activo group by 1) x), '[]'::jsonb),
    'sobre_maximo', (select count(*) from refacciones where activo and maximo is not null and existencia > maximo),
    'valor_sin_movimiento', (select coalesce(round(sum(r.existencia * r.costo_promedio), 2), 0) from refacciones r
         where r.activo and r.existencia > 0
           and not exists (select 1 from inventario_movimientos m where m.refaccion_id = r.id
                             and m.tipo in ('salida', 'devolucion') and m.creado_en > now() - interval '90 days')),
    'mas_usadas', coalesce((select jsonb_agg(x order by x.importe desc) from (
        select r.codigo, r.descripcion, r.unidad_medida, -sum(m.cantidad) as cantidad,
               round(sum(-m.cantidad * m.costo_unitario), 2) as importe
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
         where m.tipo in ('salida', 'devolucion') and m.creado_en >= v_ini and m.creado_en < v_fin
         group by r.codigo, r.descripcion, r.unidad_medida having sum(m.cantidad) <> 0
         order by 5 desc limit 20) x), '[]'::jsonb),
    'ajustes_lista', coalesce((select jsonb_agg(x order by x.fecha desc) from (
        select _folio_inv(m.tipo, m.folio) as folio, r.codigo, r.descripcion, m.cantidad,
               round(m.cantidad * m.costo_unitario, 2) as importe, m.motivo, pf.nombre as registro, m.creado_en as fecha
          from inventario_movimientos m join refacciones r on r.id = m.refaccion_id
          left join perfiles pf on pf.id = m.registrado_por
         where m.tipo = 'ajuste' and m.motivo <> 'Existencia inicial' and m.creado_en >= v_ini and m.creado_en < v_fin) x), '[]'::jsonb),
    'sin_movimiento', coalesce((select jsonb_agg(x order by x.valor desc) from (
        select r.codigo, r.descripcion, r.existencia, round(r.existencia * r.costo_promedio, 2) as valor,
               (select max(m.creado_en) from inventario_movimientos m where m.refaccion_id = r.id
                  and m.tipo in ('salida', 'devolucion')) as ultima_salida
          from refacciones r
         where r.activo and r.existencia > 0
           and not exists (select 1 from inventario_movimientos m where m.refaccion_id = r.id
                             and m.tipo in ('salida', 'devolucion') and m.creado_en > now() - interval '90 days')) x), '[]'::jsonb),
    'por_comprar', coalesce((select jsonb_agg(x order by x.proveedor nulls last, x.descripcion) from (
        select r.codigo, r.descripcion, r.unidad_medida, r.existencia, r.minimo, r.maximo, pr.nombre as proveedor,
               r.ultimo_costo, greatest(coalesce(r.maximo, r.minimo * 2) - r.existencia, 0) as sugerido,
               round(greatest(coalesce(r.maximo, r.minimo * 2) - r.existencia, 0) * coalesce(r.ultimo_costo, r.costo_promedio), 2)
                 as costo_estimado
          from refacciones r left join proveedores pr on pr.id = r.proveedor_id
         where r.activo and r.existencia <= r.minimo and r.minimo > 0) x), '[]'::jsonb));
end $$;

revoke execute on function reporte_inventario(date, date) from public, anon;
grant execute on function reporte_inventario(date, date) to authenticated;
