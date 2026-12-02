-- =====================================================================
-- STX Control de Patio — Vistas para reportes
--
-- Solo para administrador, despachador y consulta (caseta no las ve).
-- Las fechas por día se calculan en hora de Nuevo Laredo.
-- =====================================================================

create or replace function puedo_ver_reportes() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(mi_rol() in ('admin', 'despachador', 'consulta'), false)
$$;
revoke execute on function puedo_ver_reportes() from public, anon;
grant execute on function puedo_ver_reportes() to authenticated;

-- ---------------------------------------------------------------------
-- 1. Movimientos de unidades
-- ---------------------------------------------------------------------
create view v_rep_movimientos as
select m.id,
       m.fecha_local                                         as fecha,
       m.tipo_movimiento,
       m.tipo_operacion,
       m.estado,
       cj.numero                                             as caja,
       tr.numero                                             as tractocamion,
       m.condicion_caja                                      as condicion,
       cl.nombre                                             as cliente,
       em.nombre                                             as empresa,
       coalesce(op.nombre, fo.nombre)                        as operador,
       (select string_agg(case when s.condicion = 'sin_sello' then 'Sin sello'
                               else s.numero || ' (' || case s.condicion when 'integro' then 'íntegro' when 'danado' then 'dañado'
                                                         else s.condicion::text end || ')' end, ', ')
          from sellos s where s.movimiento_id = m.id)        as sellos,
       (select count(*) from inspecciones i join inspeccion_puntos ip on ip.inspeccion_id = i.id
         where i.movimiento_id = m.id and ip.resultado = 'anomalia')::int as anomalias,
       au.decision,
       pa.nombre                                             as decidio,
       it.folio                                              as folio_intercambio,
       pr.nombre                                             as registro,
       m.observaciones,
       m.motivo_conflicto
  from movimientos m
  left join unidades cj    on cj.id = m.caja_id
  left join unidades tr    on tr.id = m.tractocamion_id
  left join clientes cl    on cl.id = m.cliente_id
  left join empresas em    on em.id = m.empresa_id
  left join operadores op  on op.id = m.operador_id
  left join firmas fo      on fo.movimiento_id = m.id and fo.firmante = 'operador'
  left join autorizaciones au on au.movimiento_id = m.id
  left join perfiles pa    on pa.id = au.autorizado_por
  left join intercambios it on m.id in (it.entrada_movimiento_id, it.salida_movimiento_id)
  left join perfiles pr    on pr.id = m.registrado_por
 where m.tipo_movimiento in ('entrada', 'salida')
   and puedo_ver_reportes();
alter view v_rep_movimientos set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 2. Accesos de personas y vehículos particulares
-- ---------------------------------------------------------------------
create view v_rep_accesos as
select a.id,
       a.fecha_local                         as fecha,
       a.tipo,
       a.sentido,
       coalesce(e.nombre, a.nombre)          as nombre,
       coalesce(a.empresa, e.departamento)   as empresa,
       array_to_string(a.acompanantes, ', ') as acompanantes,
       a.observaciones,
       p.nombre                              as registro
  from accesos a
  left join empleados e on e.id = a.empleado_id
  left join perfiles p  on p.id = a.registrado_por
 where puedo_ver_reportes();
alter view v_rep_accesos set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 3. Asistencia de empleados (por empleado y por día)
--    Cada entrada se empareja con la salida siguiente del mismo empleado.
-- ---------------------------------------------------------------------
create view v_rep_asistencia as
with pares as (
  select a.empleado_id,
         a.sentido,
         a.fecha_local,
         lead(a.sentido)     over w as sig_sentido,
         lead(a.fecha_local) over w as sig_fecha
    from accesos a
   where a.tipo = 'empleado'
  window w as (partition by a.empleado_id order by a.fecha_local)
)
select e.id                                                         as empleado_id,
       e.nombre,
       e.numero_empleado,
       e.departamento,
       (p.fecha_local at time zone 'America/Matamoros')::date        as dia,
       min(p.fecha_local) filter (where p.sentido = 'entrada')       as primera_entrada,
       max(p.sig_fecha)   filter (where p.sentido = 'entrada' and p.sig_sentido = 'salida') as ultima_salida,
       count(*) filter (where p.sentido = 'entrada')::int            as entradas,
       round(extract(epoch from coalesce(sum(p.sig_fecha - p.fecha_local)
               filter (where p.sentido = 'entrada' and p.sig_sentido = 'salida'), interval '0')) / 3600.0, 2)
                                                                     as horas_dentro,
       bool_or(p.sentido = 'entrada' and p.sig_sentido is null)      as sigue_dentro
  from pares p
  join empleados e on e.id = p.empleado_id
 where p.sentido = 'entrada'
   and puedo_ver_reportes()
 group by e.id, e.nombre, e.numero_empleado, e.departamento, (p.fecha_local at time zone 'America/Matamoros')::date;
alter view v_rep_asistencia set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 4. Anomalías y decisiones
-- ---------------------------------------------------------------------
create view v_rep_anomalias as
select ip.id,
       m.fecha_local                                       as fecha,
       m.id                                                as movimiento_id,
       m.tipo_movimiento,
       coalesce(cj.numero, tr.numero)                      as unidad,
       case i.elemento when 'caja' then 'Remolque' else 'Tractocamión' end as elemento,
       case i.elemento when 'caja' then pp.orden + 7 else pp.orden end     as punto,
       pp.descripcion,
       ip.observaciones,
       pi.nombre                                           as inspector,
       case when au.decision is not null then au.decision
            when m.estado = 'pendiente_autorizacion' then 'pendiente'
            else m.estado::text end                        as decision,
       pa.nombre                                           as decidio,
       au.motivo,
       au.fecha                                            as fecha_decision
  from inspeccion_puntos ip
  join inspecciones i         on i.id = ip.inspeccion_id
  join plantilla_puntos pp    on pp.id = ip.plantilla_punto_id
  join movimientos m          on m.id = i.movimiento_id
  left join unidades cj       on cj.id = m.caja_id
  left join unidades tr       on tr.id = m.tractocamion_id
  left join perfiles pi       on pi.id = i.inspector_id
  left join autorizaciones au on au.movimiento_id = m.id
  left join perfiles pa       on pa.id = au.autorizado_por
 where ip.resultado = 'anomalia'
   and puedo_ver_reportes();
alter view v_rep_anomalias set (security_invoker = true);

revoke all on v_rep_movimientos, v_rep_accesos, v_rep_asistencia, v_rep_anomalias from anon;

-- Índices para consultar por fechas
create index if not exists accesos_empleado_fecha_idx on accesos (empleado_id, fecha_local) where tipo = 'empleado';
