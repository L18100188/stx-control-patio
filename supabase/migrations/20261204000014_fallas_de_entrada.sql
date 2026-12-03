-- =====================================================================
-- Las fallas con las que entró una unidad la acompañan mientras está
-- en patio: anomalías de la inspección de entrada, quién la autorizó y
-- los daños anotados en el intercambio de entrada.
-- (Columnas nuevas al final de v_unidades.)
-- =====================================================================

create or replace view v_unidades as
select u.id, u.tipo, u.numero,
       e.ubicacion, e.condicion, e.situacion,
       c.nombre  as cliente,
       em.nombre as empresa,
       e.fecha_ingreso,
       case when e.ubicacion <> 'fuera' then now() - e.fecha_ingreso end as tiempo_en_patio,
       e.ultima_fecha as ultimo_movimiento_fecha,
       m.tipo_movimiento as ultimo_movimiento,
       p.nombre as registrado_por,
       -- Fallas de la entrada vigente
       coalesce(fa.cantidad, 0) as anomalias_entrada,
       fa.detalle               as detalle_anomalias_entrada,
       pa.nombre                as autorizo_entrada,
       au.motivo                as motivo_autorizacion,
       di.detalle               as danos_entrada,
       ent.id                   as entrada_id
  from unidades u
  join estado_actual e on e.unidad_id = u.id
  left join clientes c   on c.id = e.cliente_id
  left join empresas em  on em.id = u.empresa_id
  left join movimientos m on m.id = e.ultimo_movimiento_id
  left join perfiles p    on p.id = e.actualizado_por
  -- Entrada confirmada con la que la unidad está dentro
  left join lateral (
    select m2.id from movimientos m2
     where u.id in (m2.caja_id, m2.tractocamion_id)
       and m2.tipo_movimiento = 'entrada' and m2.estado = 'confirmado'
     order by m2.fecha_local desc
     limit 1
  ) ent on e.ubicacion <> 'fuera'
  -- Anomalías de la inspección de ESTA unidad en esa entrada
  left join lateral (
    select count(*)::int as cantidad,
           string_agg((case i.elemento when 'caja' then pp.orden + 7 else pp.orden end) || '. ' || pp.descripcion
                      || coalesce(' (' || ip.observaciones || ')', ''), ' · '
                      order by i.elemento, pp.orden) as detalle
      from inspecciones i
      join inspeccion_puntos ip on ip.inspeccion_id = i.id and ip.resultado = 'anomalia'
      join plantilla_puntos pp  on pp.id = ip.plantilla_punto_id
     where i.movimiento_id = ent.id and i.unidad_id = u.id
  ) fa on true
  left join autorizaciones au on au.movimiento_id = ent.id and au.decision = 'autorizado'
  left join perfiles pa on pa.id = au.autorizado_por
  -- Daños anotados en el intercambio de entrada (solo cajas)
  left join lateral (
    select nullif(concat_ws(' · ',
             (select string_agg(
                       case z.zona when 'lado_izquierdo' then 'Lado izquierdo' when 'lado_derecho' then 'Lado derecho'
                                   when 'frente' then 'Frente' when 'techo' then 'Techo' when 'piso' then 'Piso'
                                   when 'atras' then 'Atrás/puertas' else z.zona end || ': ' || z.descripcion, ' · ')
                from jsonb_to_recordset(coalesce(it.datos_entrada->'danos', '[]')) as z(zona text, descripcion text)),
             (select string_agg('Llanta ' || l.posicion || coalesce(': ' || nullif(l.nota, ''), ''), ' · ')
                from jsonb_to_recordset(coalesce(it.datos_entrada->'llantas', '[]')) as l(posicion int, nota text)),
             (select string_agg(replace(a.key, '_', ' ') || ' ' || case a.value when 'falta' then 'FALTA' else 'DAÑADO' end, ' · ')
                from jsonb_each_text(coalesce(it.datos_entrada->'accesorios', '{}')) a
               where a.value <> 'ok')
           ), '') as detalle
      from intercambios it
     where it.entrada_movimiento_id = ent.id and it.caja_id = u.id
  ) di on true;
alter view v_unidades set (security_invoker = true);
