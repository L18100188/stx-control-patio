-- =====================================================================
-- 2.12.0: panel de taller, flota con asignaciones, baja formal de
-- unidades y reportes de diésel (pipas, rellenos, unidades, operadores)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Quién ve el panel y la flota: taller, admin y dirección con módulo
-- ---------------------------------------------------------------------
create or replace function _veo_panel_taller() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(mi_rol()::text in ('admin', 'taller', 'direccion'), false) and tengo_modulo('taller')
$$;

-- ---------------------------------------------------------------------
-- 2. Baja formal: tipo, fecha, sin OT abierta, cierra asignación
-- ---------------------------------------------------------------------
alter table unidades add column if not exists baja_tipo text
  check (baja_tipo in ('venta', 'siniestro', 'robo', 'chatarra', 'devolucion', 'otro'));

drop function if exists baja_unidad(uuid, text);
create or replace function baja_unidad(p_id uuid, p_motivo text, p_tipo text default 'otro', p_fecha date default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  u     unidades;
  v_ot  text;
  v_hoy date := (now() at time zone 'America/Matamoros')::date;
  v_en  timestamptz;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de baja unidades');
  select * into u from unidades where id = p_id for update;
  perform _exigir(u.id is not null and u.propia, 'La unidad no está registrada en taller');
  perform _exigir(u.baja_en is null, 'La unidad ya está dada de baja');
  perform _exigir(coalesce(p_tipo, '') in ('venta', 'siniestro', 'robo', 'chatarra', 'devolucion', 'otro'),
                  'Elige el tipo de baja');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la baja');
  perform _exigir(p_fecha is null or p_fecha <= v_hoy, 'La fecha de baja no puede ser futura');
  select _folio_ot(folio) into v_ot from ordenes_trabajo where unidad_id = p_id and _ot_abierta(estado) limit 1;
  perform _exigir(v_ot is null, 'La unidad tiene abierta la ' || coalesce(v_ot, '') || '. Ciérrala o cancélala antes de darla de baja.');

  v_en := case when p_fecha is null or p_fecha = v_hoy then now()
               else (p_fecha::timestamp + interval '12 hours') at time zone 'America/Matamoros' end;
  update unidades set baja_en = v_en, baja_motivo = trim(p_motivo), baja_tipo = p_tipo, actualizado_en = now()
   where id = p_id;
  -- El operador queda libre y la retención de diésel ya no aplica
  update asignaciones_operador set hasta = now() where unidad_id = p_id and hasta is null;
  update retenciones_taller set liberada_en = now(), liberada_por = auth.uid(), nota_liberacion = 'Unidad dada de baja'
   where unidad_id = p_id and liberada_en is null;
  perform _auditar('baja_unidad', 'unidades', p_id,
                   jsonb_build_object('motivo', trim(p_motivo), 'tipo', p_tipo, 'fecha', coalesce(p_fecha, v_hoy)));
end $$;

create or replace function reactivar_unidad(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para reactivar unidades');
  perform _exigir(exists (select 1 from unidades where id = p_id and propia and baja_en is not null),
                  'La unidad no está dada de baja');
  update unidades set baja_en = null, baja_motivo = null, baja_tipo = null, actualizado_en = now()
   where id = p_id and propia;
  perform _auditar('reactivar_unidad', 'unidades', p_id, null);
end $$;

-- La vista del expediente muestra el tipo de baja (columna al final)
create or replace view v_unidades_propias as
select u.id, u.tipo, u.numero, u.placas, u.vin, u.marca, u.modelo, u.anio, u.motor, u.transmision,
       u.capacidad_tanque_l, u.fecha_compra, u.notas, u.km_actual, u.km_actualizado_en,
       u.baja_en, u.baja_motivo, (u.baja_en is null) as activa,
       coalesce(e.ubicacion::text, 'sin_registro') as ubicacion,
       e.ultima_fecha as ultimo_movimiento_fecha,
       op.nombre as ultimo_operador,
       coalesce(doc.vencidos, 0)   as documentos_vencidos,
       coalesce(doc.por_vencer, 0) as documentos_por_vencer,
       doc.proximo_vence,
       asg.operador_id, oa.nombre as operador_asignado, asg.desde as operador_desde,
       (select _folio_ot(ot.folio) from ordenes_trabajo ot where ot.unidad_id = u.id and _ot_abierta(ot.estado)) as ot_abierta,
       u.servicio, u.empresa_id, li.nombre as linea,
       to_jsonb(array(select r from unnest(_documentos_requeridos(u.servicio)) r
                       where not exists (select 1 from unidad_documentos d where d.unidad_id = u.id and d.tipo = r)))
         as documentos_faltantes,
       u.baja_tipo
  from unidades u
  left join estado_actual e on e.unidad_id = u.id
  left join empresas li on li.id = u.empresa_id
  left join lateral (
    select o.nombre from movimientos m join operadores o on o.id = m.operador_id
     where u.id in (m.caja_id, m.tractocamion_id) and m.estado = 'confirmado'
     order by m.fecha_local desc limit 1
  ) op on true
  left join lateral (
    select count(*) filter (where estado = 'vencido')::int    as vencidos,
           count(*) filter (where estado = 'por_vencer')::int as por_vencer,
           min(vence) filter (where estado in ('vencido', 'por_vencer', 'vigente')) as proximo_vence
      from v_documentos_unidad d where d.unidad_id = u.id
  ) doc on true
  left join asignaciones_operador asg on asg.unidad_id = u.id and asg.hasta is null
  left join operadores oa on oa.id = asg.operador_id
 where u.propia;
alter view v_unidades_propias set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 3. Flota: cada unidad registrada, su operador y si está en taller,
--    en taller externo o libre
-- ---------------------------------------------------------------------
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
-- 4. Panel de taller: cifras, lo urgente y unidades en taller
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

-- ---------------------------------------------------------------------
-- 5. Reporte de diésel del periodo: pipas, rellenos, unidades, operadores
-- ---------------------------------------------------------------------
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

revoke execute on function _veo_panel_taller() from public, anon;
revoke execute on function baja_unidad(uuid, text, text, date) from public, anon;
revoke execute on function flota_taller() from public, anon;
revoke execute on function panel_taller() from public, anon;
revoke execute on function reporte_diesel(date, date) from public, anon;
grant execute on function _veo_panel_taller() to authenticated;
grant execute on function baja_unidad(uuid, text, text, date) to authenticated;
grant execute on function flota_taller() to authenticated;
grant execute on function panel_taller() to authenticated;
grant execute on function reporte_diesel(date, date) to authenticated;
