-- 3.6.1: correcciones después de probar 3.6.0.
--  * Jornada y asignación: solo operadores dados de alta en taller (propios) y marcados para operaciones.
--  * Despacho americano solo crea cruces de líneas "excepción" (Millennial, Jigsaw…) y trompos.
--  * Despacho no cambia tipo, sentido, carga, línea, cliente, referencia, ruta ni cita de lo que no creó;
--    un stop nuevo lo pide y lo autoriza servicio a cliente o el supervisor.
--  * B1 puede ir con un solo operador.
--  * Estatus de las aduanas mexicana y americana dentro de CROSSING.
--  * Entrega de turno: todo lo pendiente, docs pendientes y citas de 48 h; aviso al iniciar sesión.

update operadores set opera_stx = (propio and activo and baja_en is null);

alter table ops_historial drop constraint if exists ops_historial_campo_check;
alter table ops_historial add constraint ops_historial_campo_check
  check (campo in ('docs', 'op', 'asignacion', 'marca', 'alta', 'seguimiento', 'oferta', 'hito', 'aduana_mx', 'aduana_us'));
alter table ops_movimientos add column if not exists aduana_mx jsonb;
alter table ops_movimientos add column if not exists aduana_us jsonb;

create table if not exists ops_solicitudes (
  id           uuid primary key default gen_random_uuid(),
  mov_id       uuid not null references ops_movimientos (id) on delete cascade,
  tipo         text not null default 'stop' check (tipo in ('stop')),
  lugar_id     uuid not null references ops_lugares (id),
  nota         text,
  estado       text not null default 'pendiente' check (estado in ('pendiente', 'autorizada', 'rechazada')),
  pedida_por   uuid not null references perfiles (id),
  pedida_en    timestamptz not null default now(),
  resuelta_por uuid references perfiles (id),
  resuelta_en  timestamptz,
  motivo       text
);
create index if not exists ops_solicitudes_mov on ops_solicitudes (mov_id, estado);
alter table ops_solicitudes enable row level security;
revoke all on ops_solicitudes from anon, authenticated;

-- B1 puede ir con un solo operador
create or replace function _ops_completo(m ops_movimientos) returns boolean
language sql stable as $$
  select m.caja_id is not null and m.unidad_id is not null and m.operador_id is not null
$$;

-- ¿Despacho (sin permiso de STX) puede crear / editar todo en este movimiento?
create or replace function _ops_desp_crea(p_tipo text, p_linea uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_tipo = 'trompo' or (_ops_es_cruce(p_tipo) and p_linea is not null and _grupo_linea(p_linea) = 'excepcion')
$$;


create or replace function _ops_guardar_mov(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  m        ops_movimientos;
  v_tipo   text := coalesce(p ->> 'tipo', 'cruce_transfer');
  v_area   text;
  v_linea  uuid := nullif(p ->> 'linea_id', '')::uuid;
  v_caja   uuid := nullif(p ->> 'caja_id', '')::uuid;
  v_carga  text;
  v_disp   jsonb;
  v_forzar text := nullif(trim(coalesce(p ->> 'forzar_motivo', '')), '');
  v_asign  boolean;
  v_antes  text;
begin
  perform _exigir(v_tipo in ('cruce_transfer', 'cruce_b1', 'colocacion', 'trompo', 'viaje_nacional', 'recepcion_externo',
                             'entrega_externo'), 'Tipo de movimiento no válido');
  v_area := coalesce(nullif(p ->> 'area', ''), case when v_tipo in ('viaje_nacional', 'recepcion_externo', 'entrega_externo')
                                                    then 'nacional' else 'americano' end);
  perform _exigir(v_tipo not in ('recepcion_externo', 'entrega_externo') or (nullif(p ->> 'unidad_id', '') is null and nullif(p ->> 'operador_id', '') is null),
                  'La recepción o entrega a un transfer externo no lleva tracto ni operador de STX');
  perform _exigir(_ops_opero(v_area) or _ops_tramo_de_orden(p, v_id) or _ops_servicio_puede(p, v_id),
                  'No tienes permiso para operar esa área');
  if not _ops_opero(v_area) then
    -- Servicio a cliente: solo da de alta la solicitud; despacho asigna y mueve estatus
    -- Desde 3.6.0 tampoco asigna: se conserva lo que ya puso despacho
    p := (p - 'estado_docs' - 'forzar_motivo' - 'autorizo' - 'autorizo_medio' - 'unidad_id' - 'operador_id' - 'operador2_id')
         || coalesce((select jsonb_strip_nulls(jsonb_build_object('unidad_id', x.unidad_id, 'operador_id', x.operador_id,
                                                                  'operador2_id', x.operador2_id))
                        from ops_movimientos x where x.id = v_id), '{}'::jsonb);
  end if;
  -- Servicios STX nuevos: los crean servicio a cliente, supervisor y manager. Despacho crea trompos
  -- y cruces de Millennial y Jigsaw (vienen autorizados por correo); lo demás lo completa y despacha.
  if v_id is null and nullif(p ->> 'orden_id', '') is null then
    perform _exigir(_ops_crea_stx() or _ops_desp_crea(v_tipo, v_linea),
                    'Los servicios de STX los crea servicio a cliente o el supervisor; despacho los completa y despacha');
  end if;
  v_carga := case when v_tipo = 'trompo' then 'trompo' else coalesce(nullif(p ->> 'carga', ''), 'cargada') end;
  perform _exigir(v_carga in ('cargada', 'vacia', 'trompo'), 'Carga no válida');
  -- La caja puede quedar pendiente: despacho la completa antes de avanzar de LAYOUT PENDING
  perform _exigir(coalesce(p ->> 'sentido', 'expo') in ('expo', 'impo'), 'Sentido no válido');
  if v_caja is null and nullif(trim(coalesce(p ->> 'caja', '')), '') is not null and v_carga <> 'trompo' then
    v_caja := _obtener_unidad('caja', p ->> 'caja', v_linea);
  end if;
  if v_carga = 'trompo' then v_caja := null; end if;
  -- Placas y VIN de la caja (vienen en la lista de Millennial): solo si no los tiene
  if v_caja is not null and (_texto(p, 'caja_placas') is not null or _texto(p, 'caja_vin') is not null) then
    update unidades set placas = coalesce(nullif(placas, ''), upper(_texto(p, 'caja_placas'))),
                        vin = coalesce(nullif(vin, ''), upper(_texto(p, 'caja_vin')))
     where id = v_caja and not propia;
  end if;
  p := p || jsonb_build_object('caja_id', v_caja, 'tipo', v_tipo, 'area', v_area,
                               'origen_id', coalesce(nullif(p ->> 'origen_id', '')::uuid, _ops_lugar(p ->> 'origen', true)),
                               'destino_id', coalesce(nullif(p ->> 'destino_id', '')::uuid, _ops_lugar(p ->> 'destino', true)));

  -- Disponibilidad: con bloqueos no se guarda, salvo supervisor con motivo
  v_disp := ops_disponibilidad(p);
  if not (v_disp ->> 'puede')::boolean then
    perform _exigir(v_forzar is not null and _ops_superviso(),
      'No se puede asignar: ' || (select string_agg(x, '; ') from jsonb_array_elements_text(v_disp -> 'bloqueos') x)
      || case when _ops_superviso() then '. Para asignar de todos modos escribe el motivo.' else '. Pide autorización al supervisor.' end);
  end if;

  v_asign := nullif(p ->> 'unidad_id', '') is not null and nullif(p ->> 'operador_id', '') is not null;

  if v_id is null then
    insert into ops_movimientos (area, tipo, sentido, carga, linea_id, cliente, caja_id, guia, origen_id, destino_id,
                                 unidad_id, operador_id, operador2_id, fecha, hora_cita, estado_docs, estado_op,
                                 avc_tipo, avc_fecha, avc_vence, autorizo, autorizo_medio, forzado_motivo, despachador_id,
                                 notas, creado_por, orden_id, orden_paso, corto, redondo, regreso_de, carta_porte_folio,
                                 carta_porte_lista, ref_externa)
    values (v_area, v_tipo, case when v_carga = 'trompo' and p ->> 'sentido' is null then null else coalesce(p ->> 'sentido', 'expo') end,
            v_carga, v_linea, _texto(p, 'cliente'), v_caja, _texto(p, 'guia'),
            (p ->> 'origen_id')::uuid, (p ->> 'destino_id')::uuid,
            nullif(p ->> 'unidad_id', '')::uuid, nullif(p ->> 'operador_id', '')::uuid, nullif(p ->> 'operador2_id', '')::uuid,
            coalesce(nullif(p ->> 'fecha', '')::date, (now() at time zone 'America/Matamoros')::date),
            nullif(p ->> 'hora_cita', '')::time,
            case when _ops_es_cruce(v_tipo) then coalesce(nullif(p ->> 'estado_docs', ''), 'layout_pending') end,
            case when v_asign then 'asignado' else 'pendiente' end,
            nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date,
            _ops_avc_vence(nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date),
            _texto(p, 'autorizo'), _texto(p, 'autorizo_medio'),
            case when not (v_disp ->> 'puede')::boolean then v_forzar end,
            case when v_asign then auth.uid() end, _texto(p, 'notas'), auth.uid(),
            nullif(p ->> 'orden_id', '')::uuid,
            case when nullif(p ->> 'orden_id', '') is not null then
              coalesce(nullif(p ->> 'orden_paso', '')::int,
                       (select coalesce(max(x.orden_paso), 0) + 1 from ops_movimientos x where x.orden_id = nullif(p ->> 'orden_id', '')::uuid))
            end,
            v_tipo = 'viaje_nacional' and coalesce((p ->> 'corto')::boolean, false),
            v_tipo = 'viaje_nacional' and coalesce((p ->> 'redondo')::boolean, false),
            nullif(p ->> 'regreso_de', '')::uuid,
            _texto(p, 'carta_porte_folio'), coalesce((p ->> 'carta_porte_lista')::boolean, false), _texto(p, 'ref_externa'))
    returning * into m;
    perform _exigir(m.orden_id is null or exists (select 1 from ops_ordenes o where o.id = m.orden_id and o.estado <> 'cancelada'),
                    'La orden no existe o está cancelada');
    perform _exigir(m.estado_docs is null or m.estado_docs = any (_ops_estados_docs()), 'Estatus de documentos no válido');
    perform _exigir(coalesce(m.estado_docs, 'layout_pending') = 'layout_pending' or _ops_completo(m),
                    'Para avanzar de LAYOUT PENDING primero completa caja, tracto y operador');
    perform _ops_hist(m.id, 'alta', null, m.estado_op, case when m.forzado_motivo is not null then 'Forzado: ' || m.forzado_motivo end);
  else
    select * into m from ops_movimientos where id = v_id for update;
    perform _exigir(m.id is not null, 'El movimiento no existe');
    perform _exigir(_ops_opero(m.area) or _ops_servicio_puede(p, v_id), 'No tienes permiso para operar esa área');
    perform _exigir(m.estado_op not in ('entregado', 'cancelado'), 'El movimiento ya está terminado');
    v_antes := concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                         (select nombre from operadores where id = m.operador_id),
                         (select nombre from operadores where id = m.operador2_id));
    update ops_movimientos set
           tipo = v_tipo, area = v_area,
           sentido = case when v_carga = 'trompo' and p ->> 'sentido' is null then null else coalesce(p ->> 'sentido', 'expo') end,
           carga = v_carga, linea_id = v_linea, cliente = _texto(p, 'cliente'), caja_id = v_caja, guia = _texto(p, 'guia'),
           origen_id = (p ->> 'origen_id')::uuid, destino_id = (p ->> 'destino_id')::uuid,
           unidad_id = nullif(p ->> 'unidad_id', '')::uuid, operador_id = nullif(p ->> 'operador_id', '')::uuid,
           operador2_id = nullif(p ->> 'operador2_id', '')::uuid,
           fecha = coalesce(nullif(p ->> 'fecha', '')::date, fecha), hora_cita = nullif(p ->> 'hora_cita', '')::time,
           estado_docs = case when _ops_es_cruce(v_tipo) then coalesce(estado_docs, 'layout_pending') end,
           estado_op = case when estado_op in ('pendiente', 'asignado') then case when v_asign then 'asignado' else 'pendiente' end
                            else estado_op end,
           avc_tipo = nullif(p ->> 'avc_tipo', ''), avc_fecha = nullif(p ->> 'avc_fecha', '')::date,
           avc_vence = _ops_avc_vence(nullif(p ->> 'avc_tipo', ''), nullif(p ->> 'avc_fecha', '')::date),
           autorizo = case when p ? 'autorizo' then _texto(p, 'autorizo') else autorizo end,
           autorizo_medio = case when p ? 'autorizo_medio' then _texto(p, 'autorizo_medio') else autorizo_medio end,
           forzado_motivo = case when not (v_disp ->> 'puede')::boolean then v_forzar else forzado_motivo end,
           despachador_id = case when v_asign then coalesce(despachador_id, auth.uid()) end,
           notas = _texto(p, 'notas'),
           corto = v_tipo = 'viaje_nacional' and coalesce((p ->> 'corto')::boolean, corto),
           carta_porte_folio = case when p ? 'carta_porte_folio' then _texto(p, 'carta_porte_folio') else carta_porte_folio end,
           carta_porte_lista = coalesce((p ->> 'carta_porte_lista')::boolean, carta_porte_lista),
           ref_externa = case when p ? 'ref_externa' then _texto(p, 'ref_externa') else ref_externa end,
           actualizado_en = now()
     where id = v_id
    returning * into m;
    if v_antes is distinct from concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                                          (select nombre from operadores where id = m.operador_id),
                                          (select nombre from operadores where id = m.operador2_id)) then
      perform _ops_hist(m.id, 'asignacion', nullif(v_antes, ''),
                        nullif(concat_ws(' / ', (select numero from unidades where id = m.unidad_id),
                                         (select nombre from operadores where id = m.operador_id),
                                         (select nombre from operadores where id = m.operador2_id)), ''),
                        case when m.forzado_motivo is not null and not (v_disp ->> 'puede')::boolean then 'Forzado: ' || m.forzado_motivo end);
    end if;
  end if;
  if p ? 'paradas' then
    perform _ops_guardar_paradas(m.id, p -> 'paradas');
  end if;
  -- Viaje redondo: el regreso queda como su propio tramo (vacío, por asignar)
  if v_id is null and m.redondo and m.regreso_de is null then
    perform ops_guardar_movimiento(jsonb_build_object(
      'tipo', 'viaje_nacional', 'area', m.area, 'carga', coalesce(nullif(p ->> 'carga_regreso', ''), 'vacia'),
      'linea_id', m.linea_id, 'cliente', m.cliente, 'caja_id', m.caja_id, 'origen_id', m.destino_id, 'destino_id', m.origen_id,
      'fecha', m.fecha, 'corto', m.corto, 'orden_id', m.orden_id, 'regreso_de', m.id, 'notas', 'Regreso de ' || _ops_folio(m.folio)));
  end if;
  if m.orden_id is not null then
    perform _ops_actualizar_orden(m.orden_id);
  end if;
  -- Asignado ese día = trabajando
  if m.operador_id is not null then
    insert into ops_jornadas (operador_id, fecha, estado, registrado_por) values (m.operador_id, m.fecha, 'trabajando', auth.uid())
    on conflict do nothing;
  end if;
  if m.operador2_id is not null then
    insert into ops_jornadas (operador_id, fecha, estado, registrado_por) values (m.operador2_id, m.fecha, 'trabajando', auth.uid())
    on conflict do nothing;
  end if;
  perform _auditar('ops_guardar_movimiento', 'ops_movimientos', m.id, p);
  return jsonb_build_object('id', m.id, 'folio', _ops_folio(m.folio), 'estado_op', m.estado_op, 'avisos', v_disp -> 'avisos');
end $$;


-- Entrada pública: despacho completa (caja, tracto, operadores, carta porte, AVC, notas) pero no cambia
-- lo que capturó servicio a cliente o el supervisor.
create or replace function ops_guardar_movimiento(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  if nullif(p ->> 'id', '') is not null and not _ops_crea_stx() then
    select * into m from ops_movimientos where id = (p ->> 'id')::uuid;
    if m.id is not null and not _ops_desp_crea(m.tipo, m.linea_id) then
      p := (p - 'paradas' - 'origen' - 'destino') || jsonb_build_object(
             'tipo', m.tipo, 'area', m.area, 'sentido', m.sentido, 'carga', m.carga, 'linea_id', m.linea_id,
             'cliente', m.cliente, 'guia', m.guia, 'origen_id', m.origen_id, 'destino_id', m.destino_id,
             'fecha', m.fecha, 'hora_cita', m.hora_cita, 'corto', m.corto, 'ref_externa', m.ref_externa);
    end if;
  end if;
  perform _exigir(nullif(p ->> 'operador_id', '') is null or nullif(p ->> 'operador2_id', '') is null
                  or p ->> 'operador_id' <> p ->> 'operador2_id', 'El operador 2 no puede ser el mismo que el operador 1');
  return _ops_guardar_mov(p);
end $$;


create or replace function ops_cambiar_estado(p_id uuid, p_campo text, p_estado text, p_nota text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m     ops_movimientos;
  v_de  text;
  v_disp jsonb;
  v_ahora timestamptz := now();
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op <> 'cancelado', 'El movimiento está cancelado');
  if p_campo = 'docs' then
    perform _exigir(_ops_es_cruce(m.tipo), 'Solo los cruces llevan estatus de documentos');
    perform _exigir(p_estado = any (_ops_estados_docs()), 'Estatus de documentos no válido');
    perform _exigir(p_estado = 'layout_pending' or _ops_completo(m),
                    'Para avanzar de LAYOUT PENDING primero completa ' ||
                    concat_ws(', ', case when m.caja_id is null then 'la caja' end, case when m.unidad_id is null then 'el tracto' end,
                              case when m.operador_id is null then 'el operador' end));
    v_de := m.estado_docs;
    if v_de is not distinct from p_estado then
      return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
    end if;
    update ops_movimientos set estado_docs = p_estado, actualizado_en = v_ahora,
           estado_op = case when p_estado = 'crossing' and estado_op in ('asignado', 'en_camino', 'en_aduana') then 'cruzando'
                            when p_estado = 'closed' and estado_op <> 'entregado' and operador_id is not null then 'entregado'
                            else estado_op end,
           hora_aduana_mx = case when p_estado = 'crossing' then coalesce(hora_aduana_mx, v_ahora) else hora_aduana_mx end,
           hora_llegada = case when p_estado = 'closed' then coalesce(hora_llegada, v_ahora) else hora_llegada end
     where id = p_id returning * into m;
    perform _ops_hist(m.id, 'docs', v_de, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
  elsif p_campo = 'op' then
    perform _exigir(p_estado in ('pendiente', 'asignado', 'en_camino', 'en_aduana', 'cruzando', 'entregado'), 'Estatus no válido');
    perform _exigir(p_estado in ('pendiente') or m.tipo in ('recepcion_externo', 'entrega_externo') or (m.unidad_id is not null and m.operador_id is not null),
                    'Primero asigna tracto y operador');
    perform _exigir(m.tipo not in ('recepcion_externo', 'entrega_externo') or p_estado in ('pendiente', 'entregado'),
                    'La recepción o entrega a un transfer externo solo se marca como hecha');
    perform _exigir(p_estado <> 'cruzando' or _ops_es_cruce(m.tipo) or m.tipo in ('trompo', 'colocacion'),
                    'Ese movimiento no cruza');
    if p_estado = 'en_camino' and m.estado_op in ('pendiente', 'asignado') then
      v_disp := ops_disponibilidad(to_jsonb(m));
      perform _exigir((v_disp ->> 'puede')::boolean or m.forzado_motivo is not null,
        'No puede salir: ' || (select string_agg(x, '; ') from jsonb_array_elements_text(v_disp -> 'bloqueos') x));
    end if;
    v_de := m.estado_op;
    if v_de = p_estado then
      return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
    end if;
    update ops_movimientos set estado_op = p_estado, actualizado_en = v_ahora,
           hora_salida = case when p_estado = 'en_camino' then coalesce(hora_salida, v_ahora) else hora_salida end,
           hora_aduana_mx = case when p_estado in ('en_aduana') then coalesce(hora_aduana_mx, v_ahora) else hora_aduana_mx end,
           hora_aduana_us = case when p_estado = 'cruzando' then coalesce(hora_aduana_us, v_ahora) else hora_aduana_us end,
           hora_llegada = case when p_estado = 'entregado' then coalesce(hora_llegada, v_ahora) else hora_llegada end,
           estado_docs = case when estado_docs is null then null
                              when p_estado = 'cruzando' and estado_docs in ('paper_ready', 'ready') then 'crossing'
                              when p_estado = 'entregado' then 'closed'
                              else estado_docs end
     where id = p_id returning * into m;
    perform _ops_hist(m.id, 'op', v_de, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
    if m.orden_id is not null then
      perform _ops_actualizar_orden(m.orden_id);
    end if;
  else
    perform _exigir(false, 'Campo no válido');
  end if;
  return jsonb_build_object('id', m.id, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op);
end $$;

create or replace function ops_recursos(p_fecha date, p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return jsonb_build_object(
    'operadores', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'linea_id', o.empresa_id, 'tipo', o.tipo_operador,
        'jornada', j.estado, 'jornada_nota', j.nota,
        'jornada_desde', case when j.estado is not null then
          (select coalesce(max(d)::date + 1, p_fecha - 92) from generate_series(p_fecha - 92, p_fecha - 1, interval '1 day') d
            where not exists (select 1 from ops_jornadas x where x.operador_id = o.id and x.fecha = d::date and x.estado = j.estado)) end,
        'jornada_hasta', case when j.estado is not null then
          (select coalesce(min(d)::date - 1, p_fecha + 92) from generate_series(p_fecha + 1, p_fecha + 92, interval '1 day') d
            where not exists (select 1 from ops_jornadas x where x.operador_id = o.id and x.fecha = d::date and x.estado = j.estado)) end,
        'movimientos', (select count(*) from ops_movimientos m where (m.operador_id = o.id or m.operador2_id = o.id)
                          and m.fecha = p_fecha and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_operador(o.id, p_fecha, null)) order by o.nombre)
        from operadores o left join empresas e on e.id = o.empresa_id
        left join ops_jornadas j on j.operador_id = o.id and j.fecha = p_fecha
       where o.activo and o.baja_en is null and o.propio and o.opera_stx and (p_area is null or _ops_area_operador(o) = p_area)), '[]'::jsonb),
    'unidades', coalesce((select jsonb_agg(jsonb_build_object(
        'id', u.id, 'numero', u.numero, 'linea', e.nombre, 'linea_id', u.empresa_id, 'propia', u.propia,
        'ubicacion', ea.ubicacion,
        'operador_asignado', (select oa.nombre from asignaciones_operador a join operadores oa on oa.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null),
        'operador_asignado_id', (select a.operador_id from asignaciones_operador a where a.unidad_id = u.id and a.hasta is null),
        'movimientos', (select count(*) from ops_movimientos m where m.unidad_id = u.id and m.fecha = p_fecha
                          and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_unidad(u.id, p_fecha, null, p_area = 'americano'),
        'permisionario', not u.propia and not _es_linea_grupo(u.empresa_id),
        -- Libre fuera de patio: entregó su último viaje en otra ciudad (para planear el regreso)
        'libre_en', (select coalesce(l.ciudad, l.nombre) from ops_movimientos m join ops_lugares l on l.id = m.destino_id
                      where m.unidad_id = u.id and m.estado_op <> 'cancelado'
                        and coalesce(ea.ubicacion::text, 'fuera') = 'fuera' and l.tipo <> 'patio_stx'
                        and m.estado_op = 'entregado'
                        and not exists (select 1 from ops_movimientos y where y.unidad_id = u.id
                                          and y.estado_op in ('asignado', 'en_camino', 'en_aduana', 'cruzando'))
                        and m.hora_llegada > coalesce((select max(mv.fecha_local) from movimientos mv
                                                        where mv.tractocamion_id = u.id and mv.tipo_movimiento = 'entrada'
                                                          and mv.estado = 'confirmado'), '-infinity')
                      order by m.hora_llegada desc limit 1)) order by u.numero)
        from unidades u left join empresas e on e.id = u.empresa_id left join estado_actual ea on ea.unidad_id = u.id
       where u.tipo = 'tractocamion' and u.baja_en is null
         and (p_area is null or _ops_area_unidad(u) = p_area)
         and (u.propia or _es_linea_grupo(u.empresa_id)
              or (coalesce(p_area, 'nacional') = 'nacional'
                  and exists (select 1 from asignaciones_operador a join operadores o on o.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null and o.tipo_operador = 'permisionario')))), '[]'::jsonb),
    'lugares', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre, 'tipo', l.tipo, 'lado', l.lado,
                                                             'estado', l.estado, 'ciudad', l.ciudad, 'direccion', l.direccion, 'notas', l.notas,
                                                             'activo', l.activo, 'horas_traslado', l.horas_traslado) order by l.nombre)
                          from ops_lugares l), '[]'::jsonb),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre, 'grupo', _grupo_linea(e.id)) order by e.nombre)
                         from empresas e where e.id = any (_lineas_caseta())), '[]'::jsonb),
    'alias', coalesce((select jsonb_agg(jsonb_build_object('tipo', a.tipo, 'texto', a.texto, 'ref_id', a.ref_id))
                        from ops_alias a), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(distinct m.cliente) from ops_movimientos m where m.cliente is not null), '[]'::jsonb),
    'areas', to_jsonb(_ops_areas()),
    'superviso', _ops_superviso(),
    'servicio', _ops_servicio() and cardinality(coalesce(_ops_areas(), '{}')) = 0,
    'linea_stx', (select id from empresas where upper(trim(nombre)) = 'STX' limit 1));
end $$;

create or replace function ops_operadores_stx() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_superviso(), 'Solo supervisor o manager');
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'tipo', o.tipo_operador,
                                                       'numero_empleado', o.numero_empleado, 'opera_stx', o.opera_stx)
                                    order by o.opera_stx desc, o.nombre)
                     from operadores o left join empresas e on e.id = o.empresa_id
                    where o.activo and o.baja_en is null and o.propio), '[]'::jsonb);
end $$;


-- Aduanas mexicana y americana (verde, rojo, DOT, rayos X, K9, otra) y hora de liberación
create or replace function ops_aduana(p_id uuid, p_lado text, p_resultado text, p_liberado timestamptz default null,
                                      p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos; v jsonb; v_antes jsonb;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area), 'No tienes permiso para operar esa área');
  perform _exigir(_ops_es_cruce(m.tipo) or m.tipo in ('trompo', 'colocacion'), 'Ese movimiento no cruza');
  perform _exigir(p_lado in ('mx', 'us'), 'Elige la aduana');
  perform _exigir(p_resultado is null or p_resultado in ('verde', 'rojo', 'dot', 'rayos_x', 'k9', 'otra'), 'Resultado no válido');
  perform _exigir(p_resultado is null or p_resultado = 'verde' or nullif(trim(coalesce(p_nota, '')), '') is not null
                  or p_resultado in ('rojo', 'dot', 'rayos_x', 'k9'), 'Escribe qué inspección fue');
  v := case when p_resultado is null then null else jsonb_build_object(
         'resultado', p_resultado, 'liberado', p_liberado, 'nota', nullif(trim(coalesce(p_nota, '')), ''),
         'por', auth.uid(), 'en', now()) end;
  v_antes := case when p_lado = 'mx' then m.aduana_mx else m.aduana_us end;
  update ops_movimientos set
         aduana_mx = case when p_lado = 'mx' then v else aduana_mx end,
         aduana_us = case when p_lado = 'us' then v else aduana_us end,
         inspeccionada = inspeccionada or coalesce(p_resultado, 'verde') <> 'verde',
         hora_aduana_mx = case when p_lado = 'mx' and p_resultado is not null then coalesce(hora_aduana_mx, now()) else hora_aduana_mx end,
         hora_aduana_us = case when p_lado = 'us' and p_resultado is not null then coalesce(hora_aduana_us, now()) else hora_aduana_us end,
         actualizado_en = now()
   where id = p_id;
  perform _ops_hist(p_id, 'aduana_' || p_lado, v_antes ->> 'resultado', p_resultado,
                    concat_ws(' · ', case when p_liberado is not null then 'liberado ' ||
                                to_char(p_liberado at time zone 'America/Matamoros', 'DD/MM HH24:MI') end,
                              nullif(trim(coalesce(p_nota, '')), '')));
end $$;

-- Despacho pide un stop; servicio a cliente o el supervisor lo autoriza
create or replace function ops_solicitar_stop(p_mov uuid, p_lugar text, p_nota text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos; v_id uuid;
begin
  select * into m from ops_movimientos where id = p_mov;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area) or _ops_crea_stx(), 'No tienes permiso');
  perform _exigir(m.estado_op not in ('entregado', 'cancelado'), 'El movimiento ya está terminado');
  perform _exigir(nullif(trim(coalesce(p_lugar, '')), '') is not null, 'Elige el lugar del stop');
  insert into ops_solicitudes (mov_id, lugar_id, nota, pedida_por)
  values (p_mov, _ops_lugar(p_lugar, true), nullif(trim(coalesce(p_nota, '')), ''), auth.uid()) returning id into v_id;
  perform _ops_hist(p_mov, 'marca', null, 'stop_solicitado', 'Stop solicitado: ' || upper(trim(p_lugar))
                    || coalesce(' · ' || nullif(trim(coalesce(p_nota, '')), ''), ''));
  return v_id;
end $$;

create or replace function ops_resolver_solicitud(p_id uuid, p_autorizar boolean, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare s ops_solicitudes; v_lugar text;
begin
  select * into s from ops_solicitudes where id = p_id for update;
  perform _exigir(s.id is not null, 'La solicitud no existe');
  perform _exigir(_ops_crea_stx(), 'Solo servicio a cliente o el supervisor autoriza');
  perform _exigir(s.estado = 'pendiente', 'La solicitud ya se resolvió');
  perform _exigir(p_autorizar or nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe por qué no se autoriza');
  update ops_solicitudes set estado = case when p_autorizar then 'autorizada' else 'rechazada' end,
         resuelta_por = auth.uid(), resuelta_en = now(), motivo = nullif(trim(coalesce(p_motivo, '')), '')
   where id = p_id;
  select nombre into v_lugar from ops_lugares where id = s.lugar_id;
  if p_autorizar then
    insert into ops_paradas (mov_id, orden, lugar_id, nota)
    values (s.mov_id, (select coalesce(max(orden), 0) + 1 from ops_paradas where mov_id = s.mov_id), s.lugar_id, s.nota);
  end if;
  perform _ops_hist(s.mov_id, 'marca', null, case when p_autorizar then 'stop_autorizado' else 'stop_rechazado' end,
                    case when p_autorizar then 'Stop autorizado: ' else 'Stop rechazado: ' end || v_lugar
                    || coalesce(' · ' || nullif(trim(coalesce(p_motivo, '')), ''), ''));
end $$;

-- Entregas de turno que me faltan por recibir (aviso al iniciar sesión)
create or replace function ops_turno_pendiente() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'area', e.area, 'entrega', pf.nombre, 'notas', e.notas,
                                                       'en', e.creado_en, 'resumen', e.resumen) order by e.creado_en)
                     from ops_entregas_turno e join perfiles pf on pf.id = e.entrega_por
                    where e.recibe_por = auth.uid() and e.recibido_en is null), '[]'::jsonb);
end $$;


create or replace function ops_resumen_turno(p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_hoy date := (now() at time zone 'America/Matamoros')::date;
begin
  perform _exigir(p_area = any (coalesce(_ops_areas(), '{}')), 'No tienes permiso para esa área');
  return jsonb_build_object(
    'area', p_area,
    'por_asignar', coalesce((select jsonb_agg(_ops_fila(m) order by m.fecha, m.hora_cita nulls last, m.folio) from ops_movimientos m
                              where m.area = p_area and m.estado_op = 'pendiente' and m.fecha >= v_hoy - 7), '[]'::jsonb),
    'docs', coalesce((select jsonb_agg(_ops_fila(m) order by m.fecha, m.hora_cita nulls last, m.folio) from ops_movimientos m
                       where m.area = p_area and m.estado_op = 'asignado' and m.estado_docs is not null
                         and m.estado_docs not in ('paper_ready', 'ready', 'crossing', 'closed')), '[]'::jsonb),
    'en_ruta', coalesce((select jsonb_agg(_ops_fila(m) order by m.hora_salida nulls last, m.folio) from ops_movimientos m
                          where m.area = p_area and m.estado_op in ('asignado', 'en_camino', 'en_aduana', 'cruzando')), '[]'::jsonb),
    'citas', coalesce((select jsonb_agg(_ops_fila(m) order by m.fecha, m.hora_cita) from ops_movimientos m
                        where m.area = p_area and m.estado_op in ('pendiente', 'asignado') and m.hora_cita is not null
                          and (m.fecha + m.hora_cita) at time zone 'America/Matamoros' between now() - interval '2 hours'
                                                                                        and now() + interval '48 hours'), '[]'::jsonb),
    'imprevistos', coalesce((select jsonb_agg(jsonb_build_object('folio', _ops_folio(m.folio), 'mov_id', m.id, 'tipo', h.a,
                                                                  'nota', h.nota, 'en', h.en) order by h.en desc)
                              from ops_historial h join ops_movimientos m on m.id = h.mov_id
                             where m.area = p_area and h.campo = 'seguimiento' and h.a in ('imprevisto', 'rojo')
                               and h.en > now() - interval '12 hours'), '[]'::jsonb),
    'recibe', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.nombre)
                         from perfiles p
                        where p.activo and p.id <> auth.uid()
                          and (p.modulos && array['ops_' || p_area, 'ops_supervisor', 'ops_manager']
                               or p.rol in ('admin', 'direccion'))), '[]'::jsonb),
    'pendiente_recibir', (select jsonb_build_object('id', e.id, 'entrega', pf.nombre, 'notas', e.notas, 'en', e.creado_en,
                                                    'resumen', e.resumen)
                            from ops_entregas_turno e join perfiles pf on pf.id = e.entrega_por
                           where e.area = p_area and e.recibe_por = auth.uid() and e.recibido_en is null
                           order by e.creado_en desc limit 1),
    'ultimas', coalesce((select jsonb_agg(x order by x ->> 'en' desc) from (
                           select jsonb_build_object('id', e.id, 'entrega', a.nombre, 'recibe', b.nombre, 'notas', e.notas,
                                                     'en', e.creado_en, 'recibido_en', e.recibido_en) x
                             from ops_entregas_turno e join perfiles a on a.id = e.entrega_por join perfiles b on b.id = e.recibe_por
                            where e.area = p_area order by e.creado_en desc limit 10) t), '[]'::jsonb));
end $$;

create or replace function ops_cliente(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c ops_clientes;
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  select * into c from ops_clientes where id = p_id;
  perform _exigir(c.id is not null, 'El cliente no existe');
  return _ops_cliente_json(c) || jsonb_build_object(
    'lista_tarifas', coalesce((select jsonb_agg(to_jsonb(t) order by t.origen, t.destino) from ops_tarifas t
                                where t.cliente_id = c.id and t.activo), '[]'::jsonb),
    'lista_plantillas', coalesce((select jsonb_agg(to_jsonb(p) order by p.nombre) from ops_plantillas p
                                   where p.cliente_id = c.id), '[]'::jsonb),
    'ultimos', coalesce((select jsonb_agg(_ops_fila(m) order by m.fecha desc, m.folio desc)
                          from (select * from ops_movimientos x
                                 where upper(trim(x.cliente)) = upper(trim(c.nombre)) and x.estado_op <> 'cancelado'
                                 order by x.fecha desc, x.folio desc limit 15) m), '[]'::jsonb),
    'lista_llamadas', coalesce((select jsonb_agg(to_jsonb(l) || jsonb_build_object('por_nombre', (select nombre from perfiles where id = l.por))
                                                 order by l.en desc)
                                 from (select * from ops_llamadas where cliente_id = c.id order by en desc limit 30) l), '[]'::jsonb));
end $$;

create or replace function _ops_fila(m ops_movimientos) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', m.id, 'folio', _ops_folio(m.folio), 'area', m.area, 'tipo', m.tipo, 'sentido', m.sentido, 'carga', m.carga,
    'linea_id', m.linea_id, 'linea', (select nombre from empresas where id = m.linea_id), 'cliente', m.cliente,
    'caja_id', m.caja_id, 'caja', c.numero, 'placas', c.placas, 'vin', c.vin, 'guia', m.guia,
    'origen_id', m.origen_id, 'origen', (select nombre from ops_lugares where id = m.origen_id),
    'destino_id', m.destino_id, 'destino', (select nombre from ops_lugares where id = m.destino_id),
    'unidad_id', m.unidad_id, 'unidad', t.numero,
    'operador_id', m.operador_id, 'operador', (select nombre from operadores where id = m.operador_id),
    'operador2_id', m.operador2_id, 'operador2', (select nombre from operadores where id = m.operador2_id),
    'fecha', m.fecha, 'hora_cita', m.hora_cita, 'estado_docs', m.estado_docs, 'estado_op', m.estado_op,
    'avc_tipo', m.avc_tipo, 'avc_fecha', m.avc_fecha, 'avc_vence', m.avc_vence, 'avc_estado', _ops_avc_estado(m),
    'avc_rectificacion', m.avc_rectificacion, 'inspeccionada', m.inspeccionada,
    'autorizo', m.autorizo, 'autorizo_medio', m.autorizo_medio, 'forzado_motivo', m.forzado_motivo,
    'despachador', (select nombre from perfiles where id = m.despachador_id),
    'hora_salida', m.hora_salida, 'hora_aduana_mx', m.hora_aduana_mx, 'hora_aduana_us', m.hora_aduana_us,
    'hora_llegada', m.hora_llegada, 'notas', m.notas, 'cancelado_motivo', m.cancelado_motivo,
    'creado_en', m.creado_en, 'actualizado_en', coalesce(m.actualizado_en, m.creado_en),
    'docs_desde', (select max(h.en) from ops_historial h where h.mov_id = m.id and h.campo in ('docs', 'alta'))) || jsonb_build_object(
    'orden_id', m.orden_id, 'orden_paso', m.orden_paso,
    'orden', (select _ops_folio_orden(o.folio) from ops_ordenes o where o.id = m.orden_id),
    'orden_tramos', (select count(*) from ops_movimientos x where x.orden_id = m.orden_id and x.estado_op <> 'cancelado'),
    'espera_tramo', exists (select 1 from ops_movimientos y where y.orden_id = m.orden_id and y.orden_paso < m.orden_paso
                              and y.estado_op not in ('entregado', 'cancelado')),
    'corto', m.corto, 'redondo', m.redondo, 'regreso_de', m.regreso_de,
    'carta_porte_folio', m.carta_porte_folio, 'carta_porte_lista', m.carta_porte_lista, 'ref_externa', m.ref_externa,
    'cita_estado', _ops_cita_estado(m),
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('id', pa.id, 'orden', pa.orden, 'lugar_id', pa.lugar_id,
                                 'lugar', (select nombre from ops_lugares where id = pa.lugar_id), 'cita', pa.cita,
                                 'llegada', pa.llegada, 'salida', pa.salida, 'nota', pa.nota) order by pa.orden)
                           from ops_paradas pa where pa.mov_id = m.id), '[]'::jsonb),
    'ultimo_seguimiento', (select jsonb_build_object('tipo', h.a, 'nota', h.nota, 'en', h.en) from ops_historial h
                            where h.mov_id = m.id and h.campo = 'seguimiento' order by h.en desc, h.id desc limit 1),
    'oferta', (select jsonb_build_object('id', ofe.id, 'operador', (select nombre from operadores where id = ofe.operador_id),
                                         'respuesta', ofe.respuesta, 'en', ofe.ofrecido_en)
                 from ops_ofertas ofe where ofe.mov_id = m.id order by ofe.ofrecido_en desc limit 1))
    || jsonb_build_object('aduana_mx', m.aduana_mx, 'aduana_us', m.aduana_us,
         'solicitudes', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'lugar', l.nombre, 'nota', s.nota,
                                                  'por', (select nombre from perfiles where id = s.pedida_por), 'en', s.pedida_en)
                                  order by s.pedida_en)
                                  from ops_solicitudes s join ops_lugares l on l.id = s.lugar_id
                                 where s.mov_id = m.id and s.estado = 'pendiente'), '[]'::jsonb)) || jsonb_build_object('amarre', m.amarre) || jsonb_build_object(
    'precio', m.precio, 'moneda', m.moneda, 'pod_recibido', m.pod_recibido,
    'listo_facturar', m.listo_facturar_en is not null, 'listo_facturar_en', m.listo_facturar_en,
    'facturado', m.facturado_en is not null, 'facturado_en', m.facturado_en, 'factura_folio', m.factura_folio,
    'documentos', (select count(*) from ops_documentos d where d.mov_id = m.id),
    'hora_llega_destino', m.hora_llega_destino)
    from (select 1) z
    left join unidades c on c.id = m.caja_id
    left join unidades t on t.id = m.unidad_id
$$;


create or replace function ops_entregar_turno(p_area text, p_recibe uuid, p_notas text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; r jsonb := ops_resumen_turno(p_area);
begin
  perform _exigir(p_recibe <> auth.uid(), 'Elige a quien recibe el turno');
  perform _exigir(exists (select 1 from jsonb_array_elements(r -> 'recibe') x where (x ->> 'id')::uuid = p_recibe),
                  'Esa persona no despacha en esa área');
  insert into ops_entregas_turno (area, entrega_por, recibe_por, notas, resumen)
  values (p_area, auth.uid(), p_recibe, nullif(trim(coalesce(p_notas, '')), ''),
          jsonb_build_object('por_asignar', jsonb_array_length(r -> 'por_asignar'), 'en_ruta', jsonb_array_length(r -> 'en_ruta'),
                             'citas', jsonb_array_length(r -> 'citas'), 'docs', jsonb_array_length(r -> 'docs'), 'imprevistos', jsonb_array_length(r -> 'imprevistos'),
                             'folios_por_asignar', (select coalesce(jsonb_agg(x -> 'folio'), '[]'::jsonb) from jsonb_array_elements(r -> 'por_asignar') x),
                             'folios_en_ruta', (select coalesce(jsonb_agg(x -> 'folio'), '[]'::jsonb) from jsonb_array_elements(r -> 'en_ruta') x)))
  returning id into v;
  perform _auditar('ops_entregar_turno', 'ops_entregas_turno', v, jsonb_build_object('area', p_area, 'recibe', p_recibe));
  return v;
end $$;

revoke execute on function _ops_guardar_mov(jsonb), _ops_desp_crea(text, uuid) from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['ops_aduana(uuid, text, text, timestamptz, text)', 'ops_solicitar_stop(uuid, text, text)',
                           'ops_resolver_solicitud(uuid, boolean, text)', 'ops_turno_pendiente()',
                           'ops_guardar_movimiento(jsonb)'] loop
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;

