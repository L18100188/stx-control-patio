-- =====================================================================
-- Taller Fase 1C (conexión con caseta) y 1E (avisos y reportes)
--
-- 1C
--  * Si al ENTRAR una unidad de STX el guardia marca anomalías en la
--    inspección o daños en el intercambio, se abre sola una solicitud de
--    OT (origen caseta). Si la unidad ya tiene una OT abierta, se anota en
--    su historial. Taller recibe el aviso.
--  * Una unidad de STX con OT abierta no puede SALIR por caseta hasta que
--    taller la libere, o marque "Puede salir mientras se repara".
--  * Al liberar la OT de una unidad que está dentro, caseta recibe aviso.
-- 1E
--  * Aviso a taller, la directora y el admin cuando una OT pasa de N días
--    abierta (Ajustes de taller, 30 por omisión). Una vez por OT.
--  * Reportes: por mecánico, por unidad y diésel por operador.
--  * Expediente de taller de cada unidad: sus OT, gasto y diésel.
-- Además: capacidad del tanque de diésel 25,000 L si no estaba capturada.
-- =====================================================================

update configuracion set valor = jsonb_set(valor, '{tanque_capacidad_l}', '25000')
 where clave = 'taller' and valor ->> 'tanque_capacidad_l' is null;

alter table ordenes_trabajo
  add column permite_salida       boolean not null default false,
  add column movimiento_origen_id uuid references movimientos (id),
  add column aviso_dias_en        timestamptz;

-- ---------------------------------------------------------------------
-- 1C. Solicitud de OT desde la entrada en caseta
-- ---------------------------------------------------------------------
-- Fallas que anotó el guardia para esta unidad en este movimiento
create or replace function _fallas_en_caseta(p_mov uuid, p_unidad uuid) returns text
language sql stable security definer set search_path = public as $$
  select nullif(concat_ws(' · ',
    (select string_agg(pp.descripcion || coalesce(' (' || nullif(ip.observaciones, '') || ')', ''), ' · '
                       order by pp.orden)
       from inspecciones i
       join inspeccion_puntos ip on ip.inspeccion_id = i.id and ip.resultado = 'anomalia'
       join plantilla_puntos pp on pp.id = ip.plantilla_punto_id
      where i.movimiento_id = p_mov and i.unidad_id = p_unidad),
    (select nullif(concat_ws(' · ',
              (select string_agg(z.zona || ': ' || z.descripcion, ' · ')
                 from jsonb_to_recordset(coalesce(it.datos_entrada -> 'danos', '[]')) as z(zona text, descripcion text)),
              (select string_agg('Llanta ' || l.posicion || coalesce(': ' || nullif(l.nota, ''), ''), ' · ')
                 from jsonb_to_recordset(coalesce(it.datos_entrada -> 'llantas', '[]')) as l(posicion int, nota text)),
              (select string_agg(replace(a.key, '_', ' ') || ' ' || case a.value when 'falta' then 'FALTA' else 'DAÑADO' end, ' · ')
                 from jsonb_each_text(coalesce(it.datos_entrada -> 'accesorios', '{}')) a where a.value <> 'ok')), '')
       from intercambios it
      where it.entrada_movimiento_id = p_mov and it.caja_id = p_unidad
      limit 1)), '')
$$;

create or replace function _ot_desde_caseta(p_mov uuid) returns int
language plpgsql security definer set search_path = public as $$
declare
  m        movimientos;
  v_unidad uuid;
  v_falla  text;
  v_ot     ordenes_trabajo;
  v_folio  int;
  v_id     uuid;
  v_num    text;
  n        int := 0;
begin
  select * into m from movimientos where id = p_mov;
  if m.tipo_movimiento <> 'entrada' then
    return 0;
  end if;
  foreach v_unidad in array array_remove(array[m.tractocamion_id, m.caja_id], null) loop
    continue when not exists (select 1 from unidades where id = v_unidad and propia and baja_en is null);
    v_falla := _fallas_en_caseta(p_mov, v_unidad);
    continue when v_falla is null;
    select numero into v_num from unidades where id = v_unidad;
    select * into v_ot from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
    if v_ot.id is not null then
      insert into ot_historial (ot_id, estado_anterior, estado, nota)
      values (v_ot.id, v_ot.estado, v_ot.estado, 'Caseta reportó al entrar: ' || left(v_falla, 400));
      perform _push(null, array['taller'], 'Caseta reportó fallas: unidad ' || v_num,
        _etiqueta_ot(v_ot.id) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_ot.id));
    else
      perform pg_advisory_xact_lock(hashtext('folio_ot'));
      select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
        into v_folio from ordenes_trabajo;
      insert into ordenes_trabajo (folio, unidad_id, origen, falla, estado, movimiento_origen_id)
      values (v_folio, v_unidad, 'caseta', 'Reportado en caseta al entrar: ' || left(v_falla, 1000), 'solicitud', p_mov)
      returning id into v_id;
      insert into ot_historial (ot_id, estado, nota) values (v_id, 'solicitud', 'Solicitud abierta desde caseta');
      perform _push(null, array['taller'], '🔧 Solicitud de OT desde caseta: unidad ' || v_num,
        _folio_ot(v_folio) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Unidades que caseta no puede sacar: retenidas por diésel o con OT abierta
create or replace function _bloqueo_salida(p_unidad uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select 'RETENIDA por taller: ' || r.motivo from retenciones_taller r
      where r.unidad_id = p_unidad and r.liberada_en is null),
    (select 'EN TALLER con la ' || _folio_ot(o.folio) || ' abierta' from ordenes_trabajo o
      where o.unidad_id = p_unidad and _ot_abierta(o.estado) and not o.permite_salida
        and exists (select 1 from unidades u where u.id = o.unidad_id and u.propia)))
$$;

create or replace function bloqueos_salida() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('unidad_id', x.unidad_id, 'motivo', x.motivo)), '[]'::jsonb)
    from (select u.id as unidad_id, _bloqueo_salida(u.id) as motivo
            from unidades u
           where mi_rol() is not null
             and (u.id in (select unidad_id from retenciones_taller where liberada_en is null)
                  or u.id in (select unidad_id from ordenes_trabajo where _ot_abierta(estado) and not permite_salida))) x
   where x.motivo is not null
$$;

-- Caseta: bloqueo de salida y solicitud de OT en la entrada
alter function registrar_movimiento(jsonb) rename to _registrar_movimiento_v37;
revoke execute on function _registrar_movimiento_v37(jsonb) from public, anon, authenticated;

create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_nuevo  boolean := v_id is not null and not exists (select 1 from movimientos where id = v_id);
  v_unidad uuid;
  v_motivo text;
  r        jsonb;
begin
  if p->>'tipo_movimiento' = 'salida' and v_nuevo then
    foreach v_unidad in array array_remove(array[
        coalesce(nullif(p->>'tractocamion_id', '')::uuid,
                 (select id from unidades where tipo = 'tractocamion' and propia
                     and upper(trim(numero)) = upper(trim(p->>'tractocamion_numero')))),
        coalesce(nullif(p->>'caja_id', '')::uuid,
                 (select id from unidades where tipo = 'caja' and propia
                     and upper(trim(numero)) = upper(trim(p->>'caja_numero'))))], null) loop
      v_motivo := _bloqueo_salida(v_unidad);
      if v_motivo is not null then
        raise exception 'La unidad % está %. No puede salir hasta que taller, la directora o el administrador la liberen.',
          (select numero from unidades where id = v_unidad), v_motivo using errcode = 'P0001';
      end if;
    end loop;
  end if;

  r := _registrar_movimiento_v37(p);

  if v_nuevo and p->>'tipo_movimiento' = 'entrada' and not coalesce((r->>'duplicado')::boolean, false) then
    begin
      perform _ot_desde_caseta(v_id);
    exception when others then
      raise warning 'No se pudo abrir la solicitud de OT desde caseta: %', sqlerrm;
    end;
  end if;
  return r;
end $$;

-- Taller permite (o ya no) que la unidad salga mientras sigue la OT
create or replace function permitir_salida_ot(p_id uuid, p_permite boolean, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(_ot_abierta(o.estado), 'La OT ya está cerrada');
  perform _exigir(not coalesce(p_permite, false) or nullif(trim(coalesce(p_nota, '')), '') is not null,
                  'Escribe por qué puede salir (por ejemplo, espera refacción y la unidad puede rodar)');
  update ordenes_trabajo set permite_salida = coalesce(p_permite, false), actualizado_en = now() where id = p_id;
  insert into ot_historial (ot_id, estado_anterior, estado, nota)
  values (p_id, o.estado, o.estado, case when coalesce(p_permite, false)
                                         then 'Puede salir de caseta mientras se repara: ' || trim(p_nota)
                                         else 'Ya no puede salir de caseta hasta liberar la OT' end);
  if coalesce(p_permite, false) then
    perform _push(null, array['caseta'], 'Unidad ' || (select numero from unidades where id = o.unidad_id) || ' puede salir',
      'Taller permite su salida aunque la ' || _folio_ot(o.folio) || ' sigue abierta.', '{}'::jsonb);
  end if;
  perform _auditar('permitir_salida_ot', 'ordenes_trabajo', p_id, jsonb_build_object('permite', p_permite, 'nota', p_nota));
end $$;

-- Al liberar la OT de una unidad que está dentro, se avisa a caseta
create or replace function _avisar_caseta_liberada() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.estado = 'liberada' and old.estado <> 'liberada'
     and exists (select 1 from unidades u where u.id = new.unidad_id and u.propia)
     and exists (select 1 from estado_actual e where e.unidad_id = new.unidad_id and e.ubicacion <> 'fuera') then
    perform _push(null, array['caseta'], '🔓 Unidad ' || (select numero from unidades where id = new.unidad_id) || ' liberada',
      'Taller liberó la ' || _folio_ot(new.folio) || ': ya puede salir.', '{}'::jsonb);
  end if;
  return null;
end $$;

create trigger avisar_caseta_liberada after update of estado on ordenes_trabajo
  for each row execute function _avisar_caseta_liberada();

-- ---------------------------------------------------------------------
-- 1E. Aviso de OT con muchos días abierta
-- ---------------------------------------------------------------------
create or replace function _aviso_ot_vencidas() returns int
language plpgsql security definer set search_path = public as $$
declare
  v_dias int := coalesce((ajustes_taller() ->> 'dias_aviso_gerencia')::int, 30);
  o record;
  n int := 0;
begin
  for o in
    select ot.id, ot.folio, u.numero, ot.falla, ot.estado
      from ordenes_trabajo ot join unidades u on u.id = ot.unidad_id
     where _ot_abierta(ot.estado) and ot.aviso_dias_en is null
       and ot.creado_en < now() - make_interval(days => v_dias)
     for update of ot skip locked
  loop
    update ordenes_trabajo set aviso_dias_en = now() where id = o.id;
    perform _push(null, array['taller', 'direccion', 'admin'], '⏰ OT con más de ' || v_dias || ' días',
      _folio_ot(o.folio) || ' · unidad ' || o.numero || ' sigue abierta (' || o.estado || '): ' || left(o.falla, 80),
      jsonb_build_object('pantalla', 'ot', 'ot_id', o.id));
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function _tick_correos(p_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  nuevos int := _inventarios_programados();
  recordatorios int := _recordatorios_pendientes();
  conteo int := _aviso_conteo_diario();
  ot_vencidas int := _aviso_ot_vencidas();
  pendientes int;
begin
  if p_url is not null then
    insert into ajustes_servidor (clave, valor) values ('url_funcion', p_url)
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  select (select count(*) from correos_inventario where enviado_en is null and intentos < 5)
       + (select count(*) from correos_pendientes where enviado_en is null and intentos < 5)
       + (select count(*) from correos_avisos where enviado_en is null and intentos < 5)
       + (select count(*) from push_cola where enviado_en is null and intentos < 5)
       + (select count(*) from evidencias_por_borrar(1))
    into pendientes;
  if pendientes > 0 and p_url is not null and to_regproc('net.http_post') is not null then
    perform net.http_post(url := p_url, body := '{}'::jsonb, headers := '{"Content-Type": "application/json"}'::jsonb);
  end if;
  return jsonb_build_object('inventarios_nuevos', nuevos, 'recordatorios', recordatorios,
                            'aviso_conteo', conteo, 'ot_vencidas', ot_vencidas, 'pendientes', pendientes);
end $$;

-- ---------------------------------------------------------------------
-- 1E. Reportes
-- ---------------------------------------------------------------------
-- Por mecánico: tareas terminadas, tiempo trabajado, estimado contra real, pausas
create or replace function reporte_taller_mecanicos(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  d timestamptz := p_desde::timestamptz;
  h timestamptz := (p_hasta + 1)::timestamptz;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  return coalesce((
    select jsonb_agg(x order by x.minutos_trabajados desc, x.nombre) from (
      select pt.id, pt.nombre, pt.especialidad, pt.activo,
             (select count(*) from ot_tareas t where t.mecanico_id = pt.id and t.estado = 'aprobada'
                 and t.aprobada_en >= d and t.aprobada_en < h) as tareas_terminadas,
             (select coalesce(round(sum(extract(epoch from (least(coalesce(tr.fin, now()), h) - greatest(tr.inicio, d))) / 60)), 0)
                from ot_tramos tr where tr.mecanico_id = pt.id and tr.inicio < h and coalesce(tr.fin, now()) > d)
               as minutos_trabajados,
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
     where x.activo or x.tareas_terminadas > 0 or x.minutos_trabajados > 0), '[]'::jsonb);
end $$;

-- Por unidad: OT del periodo, gasto, facturado y días en taller
create or replace function reporte_taller_unidades(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  return coalesce((
    select jsonb_agg(x order by x.gasto desc, x.unidad) from (
      select u.id as unidad_id, u.numero as unidad, u.tipo as unidad_tipo, e.nombre as cliente,
             count(*) as ots,
             count(*) filter (where _ot_abierta(o.estado)) as abiertas,
             coalesce(sum(o.costo_final) filter (where o.estado in ('terminada', 'liberada')), 0) as gasto,
             coalesce(sum((select sum(total_mxn) from ot_documentos dd where dd.ot_id = o.id
                             and dd.tipo = 'factura' and dd.anulado_en is null)), 0) as facturado,
             sum(extract(day from (coalesce(o.cerrada_en, now()) - o.creado_en)))::int as dias_en_taller,
             max(o.creado_en) as ultima_ot
        from ordenes_trabajo o
        join unidades u on u.id = o.unidad_id
        left join empresas e on e.id = o.cliente_empresa_id
       where o.creado_en >= p_desde::timestamptz and o.creado_en < (p_hasta + 1)::timestamptz
         and o.estado not in ('cancelada', 'rechazada')
       group by u.id, u.numero, u.tipo, e.nombre) x), '[]'::jsonb);
end $$;

-- Diésel por operador
create or replace function reporte_diesel_operadores(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_min numeric := coalesce((ajustes_taller() ->> 'rendimiento_minimo')::numeric, 2.8);
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  return coalesce((
    select jsonb_agg(x order by x.rendimiento nulls last, x.operador) from (
      select coalesce(o.nombre, 'Sin operador') as operador, c.operador_id,
             count(*) as cargas,
             round(sum(c.litros), 1) as litros,
             round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)) as km,
             round(sum(c.km - c.km_anterior) filter (where c.rendimiento is not null)
                   / nullif(sum(c.litros) filter (where c.rendimiento is not null), 0), 2) as rendimiento,
             count(*) filter (where c.rendimiento < v_min) as rellenos_bajos,
             (select count(*) from retenciones_taller r join diesel_cargas c2 on c2.id = r.carga_id
               where c2.operador_id is not distinct from c.operador_id
                 and r.creado_en >= p_desde::timestamptz and r.creado_en < (p_hasta + 1)::timestamptz) as retenciones,
             string_agg(distinct u.numero, ', ') as unidades
        from diesel_cargas c
        join unidades u on u.id = c.unidad_id
        left join operadores o on o.id = c.operador_id
       where c.anulada_en is null
         and c.creado_en >= p_desde::timestamptz and c.creado_en < (p_hasta + 1)::timestamptz
       group by o.nombre, c.operador_id) x), '[]'::jsonb);
end $$;

-- Expediente de taller de una unidad: todas sus OT y su diésel
create or replace function expediente_taller_unidad(p_unidad uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_min numeric := coalesce((ajustes_taller() ->> 'rendimiento_minimo')::numeric, 2.8);
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  return jsonb_build_object(
    'unidad', (select jsonb_build_object('id', u.id, 'numero', u.numero, 'tipo', u.tipo, 'marca', u.marca,
                                         'modelo', u.modelo, 'km_actual', u.km_actual, 'propia', u.propia,
                                         'linea', e.nombre)
                 from unidades u left join empresas e on e.id = u.empresa_id where u.id = p_unidad),
    'ots', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', o.id, 'folio_texto', _folio_ot(o.folio), 'estado', o.estado, 'origen', o.origen, 'falla', o.falla,
        'creado_en', o.creado_en, 'cerrada_en', o.cerrada_en, 'costo_final', o.costo_final,
        'dias', extract(day from (coalesce(o.cerrada_en, now()) - o.creado_en))::int,
        'facturado', (select coalesce(sum(total_mxn), 0) from ot_documentos d
                       where d.ot_id = o.id and d.tipo = 'factura' and d.anulado_en is null),
        'fotos', (select count(*) from ot_documentos d where d.ot_id = o.id and d.tipo = 'foto'
                    and d.anulado_en is null and d.archivo_borrado_en is null),
        'facturas', (select count(*) from ot_documentos d where d.ot_id = o.id and d.tipo = 'factura' and d.anulado_en is null),
        'tareas', (select string_agg(t.descripcion, ' · ' order by t.creada_en) from ot_tareas t
                    where t.ot_id = o.id and t.estado <> 'cancelada'))
        order by o.creado_en desc)
        from ordenes_trabajo o where o.unidad_id = p_unidad), '[]'::jsonb),
    'gasto_total', (select coalesce(sum(costo_final), 0) from ordenes_trabajo
                     where unidad_id = p_unidad and estado in ('terminada', 'liberada')),
    'dias_en_taller', (select coalesce(sum(extract(day from (coalesce(cerrada_en, now()) - creado_en))), 0)::int
                        from ordenes_trabajo where unidad_id = p_unidad and estado not in ('cancelada', 'rechazada')),
    'diesel', (select jsonb_build_object(
                 'cargas', count(*), 'litros', round(coalesce(sum(litros), 0), 1),
                 'rendimiento', round(sum(km - km_anterior) filter (where rendimiento is not null)
                                      / nullif(sum(litros) filter (where rendimiento is not null), 0), 2),
                 'bajos', count(*) filter (where rendimiento < v_min),
                 'ultimas', coalesce((select jsonb_agg(z order by z.folio desc) from (
                     select c2.folio, c2.creado_en, c2.galones, c2.rendimiento, o2.nombre as operador
                       from diesel_cargas c2 left join operadores o2 on o2.id = c2.operador_id
                      where c2.unidad_id = p_unidad and c2.anulada_en is null
                      order by c2.folio desc limit 10) z), '[]'::jsonb))
                 from diesel_cargas where unidad_id = p_unidad and anulada_en is null));
end $$;

-- v_ordenes_trabajo con permite_salida y origen de caseta (columnas al final)
create or replace view v_ordenes_trabajo as
select o.id, o.folio, _folio_ot(o.folio) as folio_texto, o.unidad_id, u.tipo as unidad_tipo, u.numero as unidad_numero,
       u.marca, u.modelo, o.km, o.origen, o.prioridad, o.tipo, o.sistema, o.falla, o.puede_rodar, o.diagnostico,
       o.trabajo_realizado, o.externo, o.proveedor_id, pr.nombre as proveedor,
       o.costo_estimado, o.costo_final, o.monto_autorizado, o.estado, o.motivo,
       _requiere_direccion(greatest(coalesce(o.costo_final, 0), coalesce(o.costo_estimado, 0)), o.externo)
         as requiere_direccion,
       o.autorizada_por, pa.nombre as autorizada_por_nombre, o.autorizada_en,
       o.terminada_en, o.liberada_en, o.cerrada_en, o.creado_por, pc.nombre as creado_por_nombre, o.creado_en,
       o.actualizado_en,
       extract(day from (coalesce(o.cerrada_en, now()) - o.creado_en))::int as dias_abierta,
       coalesce(tt.total, 0) as tareas_total,
       coalesce(tt.aprobadas, 0) as tareas_aprobadas,
       coalesce(tt.por_revisar, 0) as tareas_por_revisar,
       coalesce(tt.en_curso, 0) as tareas_en_curso,
       coalesce(tt.libres, 0) as tareas_libres,
       o.cliente_empresa_id, ce.nombre as cliente, o.cobro_monto, o.cobrada_en, o.cobro_nota,
       o.permite_salida, u.propia as unidad_propia, o.movimiento_origen_id
  from ordenes_trabajo o
  join unidades u on u.id = o.unidad_id
  left join proveedores pr on pr.id = o.proveedor_id
  left join perfiles pa on pa.id = o.autorizada_por
  left join perfiles pc on pc.id = o.creado_por
  left join empresas ce on ce.id = o.cliente_empresa_id
  left join lateral (
    select count(*) filter (where estado <> 'cancelada') as total,
           count(*) filter (where estado = 'aprobada') as aprobadas,
           count(*) filter (where estado = 'por_revisar') as por_revisar,
           count(*) filter (where estado = 'en_curso') as en_curso,
           count(*) filter (where estado = 'libre') as libres
      from ot_tareas where ot_id = o.id
  ) tt on true;
alter view v_ordenes_trabajo set (security_invoker = true);

revoke execute on function _fallas_en_caseta(uuid, uuid), _ot_desde_caseta(uuid), _bloqueo_salida(uuid),
  _avisar_caseta_liberada(), _aviso_ot_vencidas(), _tick_correos(text) from public, anon, authenticated;
revoke execute on function bloqueos_salida(), registrar_movimiento(jsonb), permitir_salida_ot(uuid, boolean, text),
  reporte_taller_mecanicos(date, date), reporte_taller_unidades(date, date), reporte_diesel_operadores(date, date),
  expediente_taller_unidad(uuid) from public, anon;
grant execute on function bloqueos_salida(), registrar_movimiento(jsonb), permitir_salida_ot(uuid, boolean, text),
  reporte_taller_mecanicos(date, date), reporte_taller_unidades(date, date), reporte_diesel_operadores(date, date),
  expediente_taller_unidad(uuid) to authenticated;
