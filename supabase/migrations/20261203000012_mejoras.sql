-- =====================================================================
-- STX Control de Patio — Mejoras
--   1. El despachador también puede mandar unidades a taller
--   2. Correo cuando se autoriza o rechaza una anomalía
--   3. Alerta de unidades con muchos días en patio (configurable)
--   4. Historial completo de una unidad
--   5. Datos para gráficas
--   6. Actualización en tiempo real
-- =====================================================================

-- =====================================================================
-- 1. Taller también para el despachador
-- =====================================================================
create or replace function registrar_cambio(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id        uuid := (p->>'id')::uuid;
  v_tipo      tipo_movimiento := (p->>'tipo')::tipo_movimiento;
  v_unidad    unidades;
  v_destino   ubicacion_unidad := (p->>'ubicacion_destino')::ubicacion_unidad;
  v_fecha     timestamptz := coalesce((p->>'fecha_local')::timestamptz, now());
  v_conflicto text;
  v_estado    estado_movimiento;
  v_existente movimientos;
begin
  -- Guardia y admin registran cambios; el despachador puede mandar a taller y cambiar la situación
  perform _exigir(puedo_operar() or (puedo_supervisar() and (p->>'tipo' = 'cambio_ubicacion'
                                     or (p->>'tipo' = 'actualizacion'
                                         and p->>'condicion_caja' is null and p->>'cliente_id' is null))),
                  'Tu usuario no tiene permiso para registrar este cambio');
  perform _exigir(v_id is not null, 'El cambio no tiene id');
  select * into v_existente from movimientos where id = v_id;
  if found then
    return jsonb_build_object('id', v_id, 'estado', v_existente.estado, 'duplicado', true);
  end if;

  perform _exigir(v_tipo in ('cambio_ubicacion', 'actualizacion'), 'tipo debe ser cambio_ubicacion o actualizacion');
  select * into v_unidad from unidades where id = (p->>'unidad_id')::uuid;
  perform _exigir(v_unidad.id is not null, 'Unidad no encontrada');

  if v_tipo = 'cambio_ubicacion' then
    perform _exigir(v_destino in ('patio', 'taller'),
                    'El cambio de ubicación es entre patio y taller; para salir use una salida');
    v_conflicto := _conflicto_unidad(v_unidad.id, v_tipo, v_fecha);
  else
    perform _exigir(num_nonnulls(p->>'condicion_caja', p->>'cliente_id', p->>'situacion') > 0,
                    'No hay datos que actualizar');
    perform _exigir(p->>'situacion' is null or puedo_supervisar(),
                    'Solo el despachador o administrador cambia la situación operativa');
    perform _exigir(v_unidad.tipo = 'caja' or (p->>'condicion_caja' is null and p->>'cliente_id' is null),
                    'Condición y cliente aplican solo a cajas');
    perform _exigir(exists (select 1 from estado_actual where unidad_id = v_unidad.id),
                    'La unidad no tiene estado registrado');
  end if;

  v_estado := case when v_conflicto is not null then 'conflicto' else 'confirmado' end;

  insert into movimientos (id, tipo_movimiento, caja_id, tractocamion_id, cliente_id, condicion_caja,
                           ubicacion_destino, situacion_nueva, observaciones, estado, motivo_conflicto,
                           registrado_por, dispositivo_id, fecha_local)
  values (v_id, v_tipo,
          case when v_unidad.tipo = 'caja' then v_unidad.id end,
          case when v_unidad.tipo = 'tractocamion' then v_unidad.id end,
          (p->>'cliente_id')::uuid, (p->>'condicion_caja')::condicion_caja,
          v_destino, (p->>'situacion')::situacion_operativa, p->>'observaciones',
          v_estado, v_conflicto, auth.uid(), (p->>'dispositivo_id')::uuid, v_fecha);

  if v_estado = 'confirmado' then
    perform _aplicar_movimiento(v_id);
  end if;
  perform _auditar('registrar_cambio', 'movimientos', v_id, p);
  return jsonb_build_object('id', v_id, 'estado', v_estado, 'motivo_conflicto', v_conflicto, 'duplicado', false);
end $$;


-- =====================================================================
-- 2. Correo cuando se autoriza o rechaza una anomalía
-- =====================================================================
alter table correos_pendientes add column tipo text not null default 'movimiento'
  check (tipo in ('movimiento', 'decision'));
alter table correos_pendientes drop constraint correos_pendientes_movimiento_id_key;
alter table correos_pendientes add constraint correos_pendientes_mov_tipo_key unique (movimiento_id, tipo);

create or replace function _correo_decision() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into correos_pendientes (movimiento_id, tipo) values (new.movimiento_id, 'decision')
  on conflict do nothing;
  return new;
end $$;

create trigger correo_decision after insert on autorizaciones
  for each row execute function _correo_decision();

-- La limpieza de firmas solo considera el correo del movimiento
create or replace function firmas_por_borrar(p_limite int default 200)
returns table (id uuid, ruta_storage text)
language sql stable security definer set search_path = public as $$
  select f.id, f.ruta_storage
    from firmas f
    join correos_pendientes c on c.movimiento_id = f.movimiento_id
                             and c.tipo = 'movimiento' and c.enviado_en is not null
   where f.ruta_storage is not null
     and not exists (
       select 1 from intercambios i
        where i.entrada_movimiento_id = f.movimiento_id
          and i.salida_movimiento_id is null
          and not i.cancelado)
   order by f.creado_en
   limit p_limite
$$;

-- =====================================================================
-- 3. Configuración: días en patio para alertar
-- =====================================================================
create table configuracion (
  clave text primary key,
  valor jsonb not null
);
insert into configuracion (clave, valor) values ('dias_alerta_patio', '7');

alter table configuracion enable row level security;
create policy lectura_usuarios_activos on configuracion for select to authenticated using (mi_rol() is not null);
create policy admin_edita on configuracion for update to authenticated
  using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
revoke all on configuracion from anon;

create or replace function dias_alerta_patio() returns int
language sql stable security definer set search_path = public as $$
  select coalesce((select (valor #>> '{}')::int from configuracion where clave = 'dias_alerta_patio'), 7)
$$;

-- Resumen con cuántas unidades rebasan los días de alerta (columna nueva al final)
create or replace view v_resumen_patio as
select
  count(*) filter (where tipo = 'caja' and ubicacion = 'patio')                          as cajas_en_patio,
  count(*) filter (where tipo = 'caja' and ubicacion = 'patio' and condicion = 'cargada') as cajas_cargadas,
  count(*) filter (where tipo = 'caja' and ubicacion = 'patio' and condicion = 'vacia')   as cajas_vacias,
  count(*) filter (where tipo = 'tractocamion' and ubicacion = 'patio')                  as tractos_en_patio,
  count(*) filter (where ubicacion = 'taller')                                           as en_taller,
  count(*) filter (where ubicacion <> 'fuera' and situacion = 'retenida')                as retenidas,
  (select count(*) from movimientos where estado = 'pendiente_autorizacion')             as pendientes_autorizacion,
  (select count(*) from movimientos where estado = 'conflicto')                          as conflictos,
  now() as actualizado_en,
  count(*) filter (where ubicacion <> 'fuera'
                     and fecha_ingreso < now() - make_interval(days => dias_alerta_patio())) as con_alerta,
  dias_alerta_patio()                                                                    as dias_alerta
from v_unidades;
alter view v_resumen_patio set (security_invoker = true);

-- =====================================================================
-- 4. Historial completo de una unidad (línea de tiempo)
-- =====================================================================
create or replace function historial_unidad(p_numero text)
returns table (
  id uuid, fecha timestamptz, tipo_movimiento text, tipo_operacion text, estado text,
  condicion text, cliente text, empresa text, operador text, sellos text, anomalias int,
  detalle_anomalias text, decision text, decidio text, motivo text, ubicacion_destino text,
  situacion_nueva text, folio_intercambio bigint, registro text, observaciones text, motivo_conflicto text
)
language sql stable security definer set search_path = public as $$
  select m.id, m.fecha_local, m.tipo_movimiento::text, m.tipo_operacion::text, m.estado::text,
         m.condicion_caja::text, cl.nombre, em.nombre, coalesce(op.nombre, fo.nombre),
         (select string_agg(case when s.condicion = 'sin_sello' then 'Sin sello'
                                 else s.numero || ' (' || s.condicion::text || ')' end, ', ')
            from sellos s where s.movimiento_id = m.id),
         (select count(*) from inspecciones i join inspeccion_puntos ip on ip.inspeccion_id = i.id
           where i.movimiento_id = m.id and ip.resultado = 'anomalia')::int,
         (select string_agg(case i.elemento when 'caja' then pp.orden + 7 else pp.orden end || '. ' || pp.descripcion
                            || coalesce(': ' || ip.observaciones, ''), ' · ')
            from inspecciones i join inspeccion_puntos ip on ip.inspeccion_id = i.id
            join plantilla_puntos pp on pp.id = ip.plantilla_punto_id
           where i.movimiento_id = m.id and ip.resultado = 'anomalia'),
         au.decision, pa.nombre, au.motivo,
         m.ubicacion_destino::text, m.situacion_nueva::text, it.folio, pr.nombre, m.observaciones, m.motivo_conflicto
    from unidades u
    join movimientos m on u.id in (m.caja_id, m.tractocamion_id)
    left join clientes cl on cl.id = m.cliente_id
    left join empresas em on em.id = m.empresa_id
    left join operadores op on op.id = m.operador_id
    left join firmas fo on fo.movimiento_id = m.id and fo.firmante = 'operador'
    left join autorizaciones au on au.movimiento_id = m.id
    left join perfiles pa on pa.id = au.autorizado_por
    left join intercambios it on m.id in (it.entrada_movimiento_id, it.salida_movimiento_id)
    left join perfiles pr on pr.id = m.registrado_por
   where upper(trim(u.numero)) = upper(trim(p_numero))
     and mi_rol() is not null
   order by m.fecha_local desc
   limit 500
$$;

-- =====================================================================
-- 5. Datos para las gráficas (admin, despachador y consulta)
-- =====================================================================
create or replace function datos_graficas(p_desde date, p_hasta date)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini timestamptz := (p_desde::timestamp at time zone 'America/Matamoros');
  v_fin timestamptz := ((p_hasta + 1)::timestamp at time zone 'America/Matamoros');
  r jsonb;
begin
  perform _exigir(puedo_ver_reportes(), 'Tu usuario no puede ver las gráficas');

  with validos as (
    select m.*, (m.fecha_local at time zone 'America/Matamoros')::date as dia
      from movimientos m
     where m.tipo_movimiento in ('entrada', 'salida')
       and m.estado not in ('descartado', 'rechazado')
       and m.fecha_local >= v_ini and m.fecha_local < v_fin
  )
  select jsonb_build_object(
    'por_dia', coalesce((
      select jsonb_agg(jsonb_build_object('dia', d.dia, 'entradas', d.entradas, 'salidas', d.salidas) order by d.dia)
        from (select g::date as dia,
                     (select count(*) from validos v where v.dia = g::date and v.tipo_movimiento = 'entrada') as entradas,
                     (select count(*) from validos v where v.dia = g::date and v.tipo_movimiento = 'salida') as salidas
                from generate_series(p_desde, p_hasta, interval '1 day') g) d), '[]'),
    'tiempo_patio', coalesce((
      select jsonb_agg(jsonb_build_object('dia', t.dia, 'horas', t.horas, 'cajas', t.cajas) order by t.dia)
        from (select (s.fecha_local at time zone 'America/Matamoros')::date as dia,
                     round(avg(extract(epoch from s.fecha_local - e.fecha_local) / 3600.0)::numeric, 1) as horas,
                     count(*) as cajas
                from intercambios i
                join movimientos e on e.id = i.entrada_movimiento_id and e.estado = 'confirmado'
                join movimientos s on s.id = i.salida_movimiento_id and s.estado = 'confirmado'
               where s.fecha_local >= v_ini and s.fecha_local < v_fin
               group by 1) t), '[]'),
    'anomalias_empresa', coalesce((
      select jsonb_agg(jsonb_build_object('empresa', a.empresa, 'movimientos', a.movimientos, 'con_anomalia', a.con_anomalia)
                       order by a.con_anomalia desc, a.movimientos desc)
        from (select coalesce(em.nombre, 'Sin empresa') as empresa,
                     count(*) as movimientos,
                     count(*) filter (where exists (
                       select 1 from inspecciones i where i.movimiento_id = v.id and i.tiene_anomalia)) as con_anomalia
                from validos v left join empresas em on em.id = v.empresa_id
               group by 1
               order by 3 desc, 2 desc
               limit 8) a), '[]'),
    'patio_por_cliente', coalesce((
      select jsonb_agg(jsonb_build_object('cliente', c.cliente, 'cajas', c.cajas) order by c.cajas desc)
        from (select coalesce(cliente, 'Sin cliente') as cliente, count(*) as cajas
                from v_unidades where tipo = 'caja' and ubicacion <> 'fuera'
               group by 1 order by 2 desc limit 8) c), '[]'),
    'totales', jsonb_build_object(
      'entradas', (select count(*) from validos where tipo_movimiento = 'entrada'),
      'salidas',  (select count(*) from validos where tipo_movimiento = 'salida'),
      'con_anomalia', (select count(*) from validos v where exists (
                         select 1 from inspecciones i where i.movimiento_id = v.id and i.tiene_anomalia)),
      'horas_promedio_patio', (
        select round(avg(extract(epoch from s.fecha_local - e.fecha_local) / 3600.0)::numeric, 1)
          from intercambios i
          join movimientos e on e.id = i.entrada_movimiento_id and e.estado = 'confirmado'
          join movimientos s on s.id = i.salida_movimiento_id and s.estado = 'confirmado'
         where s.fecha_local >= v_ini and s.fecha_local < v_fin))
  ) into r;
  return r;
end $$;

revoke execute on function historial_unidad(text), datos_graficas(date, date), dias_alerta_patio(), _correo_decision()
  from public, anon;
grant execute on function historial_unidad(text), datos_graficas(date, date), dias_alerta_patio() to authenticated;

-- =====================================================================
-- 6. Tiempo real: avisar a la app cuando cambian estas tablas
-- =====================================================================
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table estado_actual, movimientos, accesos, autorizaciones;
  end if;
end $$;
