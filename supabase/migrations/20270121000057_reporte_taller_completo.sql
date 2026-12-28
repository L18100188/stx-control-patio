-- =====================================================================
-- 2.20.0 · Reportes de taller completos
--
-- • reporte_taller_ordenes: una fila por OT abierta en el periodo con
--   fallas, mecánicos, tareas, horas, refacciones, externo y costo.
-- • reporte_taller_unidades: suma correctivas/preventivas, fallas, sistema
--   que más falla, refacciones, externo, horas de mecánico, costo promedio,
--   km y línea. Días en taller solo dentro del periodo.
-- • reporte_taller_mecanicos: suma OT atendidas, tareas en curso,
--   eficiencia (estimado ÷ real) y promedio por tarea.
-- =====================================================================

create or replace function _ot_minutos(p_ot uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(round(sum(extract(epoch from (coalesce(tr.fin, now()) - tr.inicio)) / 60)), 0)
    from ot_tramos tr join ot_tareas t on t.id = tr.tarea_id
   where t.ot_id = p_ot
$$;
revoke execute on function _ot_minutos(uuid) from public, anon, authenticated;

create or replace function reporte_taller_ordenes(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  d timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  h timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return coalesce((
    select jsonb_agg(x order by x.creado_en desc) from (
      select o.id, o.folio, _folio_ot(o.folio) as folio_texto, o.creado_en, o.unidad_id,
             u.numero as unidad, u.tipo as unidad_tipo, coalesce(ce.nombre, ue.nombre) as linea,
             o.cliente_empresa_id is not null as servicio_externo,
             o.tipo, o.origen, o.prioridad, o.estado, o.puede_rodar, o.km,
             (select count(*) from ot_fallas f where f.ot_id = o.id) as fallas,
             coalesce((select string_agg(distinct coalesce(f.sistema, 'Sin clasificar'), ', ')
                         from ot_fallas f where f.ot_id = o.id), o.sistema) as sistemas,
             coalesce((select f.falla from ot_fallas f where f.ot_id = o.id order by f.orden, f.creado_en limit 1),
                      o.falla) as falla,
             o.diagnostico, o.trabajo_realizado,
             (select string_agg(distinct pt.nombre, ', ') from ot_tareas t join personal_taller pt on pt.id = t.mecanico_id
               where t.ot_id = o.id) as mecanicos,
             (select count(*) from ot_tareas t where t.ot_id = o.id) as tareas,
             (select count(*) from ot_tareas t where t.ot_id = o.id and t.estado = 'aprobada') as tareas_hechas,
             _ot_minutos(o.id) as minutos,
             o.externo, pr.nombre as proveedor,
             _refacciones_costo_ot(o.id) as refacciones,
             case when o.costo_final is not null then greatest(o.costo_final - _refacciones_costo_ot(o.id), 0) end
               as externo_otros,
             o.costo_estimado, o.costo_final,
             (select coalesce(sum(dd.total_mxn), 0) from ot_documentos dd
               where dd.ot_id = o.id and dd.tipo = 'factura' and dd.anulado_en is null) as facturado,
             o.cobro_monto, o.terminada_en, o.liberada_en,
             round(greatest(extract(epoch from (coalesce(o.liberada_en, o.cerrada_en, o.terminada_en, now()) - o.creado_en)), 0)
                   / 86400, 1) as dias
        from ordenes_trabajo o
        join unidades u on u.id = o.unidad_id
        left join empresas ce on ce.id = o.cliente_empresa_id
        left join empresas ue on ue.id = u.empresa_id
        left join proveedores pr on pr.id = o.proveedor_id
       where o.creado_en >= d and o.creado_en < h
         and o.estado not in ('cancelada', 'rechazada')) x), '[]'::jsonb);
end $$;
revoke execute on function reporte_taller_ordenes(date, date) from public, anon;
grant execute on function reporte_taller_ordenes(date, date) to authenticated;

create or replace function reporte_taller_unidades(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  d timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  h timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return coalesce((
    select jsonb_agg(x order by x.gasto desc, x.unidad) from (
      select u.id as unidad_id, u.numero as unidad, u.tipo as unidad_tipo, e.nombre as cliente,
             ue.nombre as linea, u.km_actual,
             count(*) as ots,
             count(*) filter (where o.tipo = 'correctiva') as correctivas,
             count(*) filter (where o.tipo = 'preventiva') as preventivas,
             count(*) filter (where _ot_abierta(o.estado)) as abiertas,
             count(*) filter (where o.prioridad = 'urgente') as urgentes,
             coalesce(sum((select count(*) from ot_fallas f where f.ot_id = o.id)), 0) as fallas,
             (select coalesce(f.sistema, 'Sin clasificar') from ot_fallas f join ordenes_trabajo o2 on o2.id = f.ot_id
               where o2.unidad_id = u.id and o2.creado_en >= d and o2.creado_en < h
                 and o2.estado not in ('cancelada', 'rechazada')
               group by 1 order by count(*) desc, 1 limit 1) as sistema_frecuente,
             coalesce(sum(o.costo_final) filter (where o.estado in ('terminada', 'liberada')), 0) as gasto,
             coalesce(sum(_refacciones_costo_ot(o.id)) filter (where o.estado in ('terminada', 'liberada')), 0)
               as refacciones,
             coalesce(sum(greatest(o.costo_final - _refacciones_costo_ot(o.id), 0))
                        filter (where o.estado in ('terminada', 'liberada')), 0) as externo_otros,
             round(avg(o.costo_final) filter (where o.estado in ('terminada', 'liberada')), 2) as costo_promedio,
             coalesce(sum((select sum(total_mxn) from ot_documentos dd where dd.ot_id = o.id
                             and dd.tipo = 'factura' and dd.anulado_en is null)), 0) as facturado,
             coalesce(sum(o.cobro_monto), 0) as cobrado,
             round(sum(_ot_minutos(o.id)) / 60.0, 1) as horas_mecanico,
             round(sum(greatest(extract(epoch from (least(coalesce(o.liberada_en, o.cerrada_en, now()), h)
                                                     - greatest(o.creado_en, d))), 0)) / 86400, 1) as dias_en_taller,
             max(o.creado_en) as ultima_ot,
             (array_agg(_folio_ot(o.folio) order by o.creado_en desc))[1] as ultima_ot_folio
        from ordenes_trabajo o
        join unidades u on u.id = o.unidad_id
        left join empresas e on e.id = o.cliente_empresa_id
        left join empresas ue on ue.id = u.empresa_id
       where o.creado_en >= d and o.creado_en < h
         and o.estado not in ('cancelada', 'rechazada')
       group by u.id, u.numero, u.tipo, e.nombre, ue.nombre, u.km_actual) x), '[]'::jsonb);
end $$;

create or replace function reporte_taller_mecanicos(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  d timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  h timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  return coalesce((
    select jsonb_agg(y order by y.minutos_trabajados desc, y.nombre) from (
      select x.*,
             case when x.minutos_reales_con_estimado > 0
                  then round(x.minutos_estimados * 100.0 / x.minutos_reales_con_estimado) end as eficiencia,
             case when x.tareas_terminadas > 0 then round(x.minutos_tareas_terminadas / x.tareas_terminadas) end
               as minutos_por_tarea
        from (
          select pt.id, pt.nombre, pt.especialidad, pt.activo,
                 (select count(*) from ot_tareas t where t.mecanico_id = pt.id and t.estado = 'aprobada'
                     and t.aprobada_en >= d and t.aprobada_en < h) as tareas_terminadas,
                 (select count(*) from ot_tareas t where t.mecanico_id = pt.id
                     and t.estado not in ('aprobada', 'cancelada')) as tareas_pendientes,
                 (select count(distinct t.ot_id) from ot_tareas t
                   where t.mecanico_id = pt.id
                     and exists (select 1 from ot_tramos tr where tr.tarea_id = t.id and tr.inicio < h
                                   and coalesce(tr.fin, now()) > d)) as ots_atendidas,
                 (select string_agg(distinct u.numero, ', ') from ot_tareas t
                    join ordenes_trabajo o on o.id = t.ot_id join unidades u on u.id = o.unidad_id
                   where t.mecanico_id = pt.id
                     and exists (select 1 from ot_tramos tr where tr.tarea_id = t.id and tr.inicio < h
                                   and coalesce(tr.fin, now()) > d)) as unidades,
                 (select coalesce(round(sum(extract(epoch from (least(coalesce(tr.fin, now()), h) - greatest(tr.inicio, d))) / 60)), 0)
                    from ot_tramos tr where tr.mecanico_id = pt.id and tr.inicio < h and coalesce(tr.fin, now()) > d)
                   as minutos_trabajados,
                 (select coalesce(round(sum(extract(epoch from (coalesce(tr.fin, now()) - tr.inicio)) / 60)), 0)
                    from ot_tramos tr join ot_tareas t on t.id = tr.tarea_id
                   where t.mecanico_id = pt.id and t.estado = 'aprobada' and t.aprobada_en >= d and t.aprobada_en < h)
                   as minutos_tareas_terminadas,
                 (select coalesce(sum(t.minutos_estimados), 0) from ot_tareas t where t.mecanico_id = pt.id
                     and t.estado = 'aprobada' and t.aprobada_en >= d and t.aprobada_en < h and t.minutos_estimados is not null)
                   as minutos_estimados,
                 (select coalesce(round(sum(extract(epoch from (coalesce(tr.fin, now()) - tr.inicio)) / 60)), 0)
                    from ot_tramos tr join ot_tareas t on t.id = tr.tarea_id
                   where t.mecanico_id = pt.id and t.estado = 'aprobada' and t.aprobada_en >= d and t.aprobada_en < h
                     and t.minutos_estimados is not null) as minutos_reales_con_estimado,
                 (select count(*) from ot_tramos tr where tr.mecanico_id = pt.id and tr.motivo like 'Pausa:%'
                     and tr.fin >= d and tr.fin < h) as pausas,
                 (select substr(tr.motivo, 8) from ot_tramos tr where tr.mecanico_id = pt.id and tr.motivo like 'Pausa:%'
                     and tr.fin >= d and tr.fin < h group by tr.motivo order by count(*) desc limit 1) as pausa_frecuente,
                 (select coalesce(sum(t.veces_regresada), 0) from ot_tareas t where t.mecanico_id = pt.id
                     and t.aprobada_en >= d and t.aprobada_en < h) as veces_regresada
            from personal_taller pt) x
       where x.activo or x.tareas_terminadas > 0 or x.minutos_trabajados > 0) y), '[]'::jsonb);
end $$;
