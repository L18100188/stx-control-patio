-- =====================================================================
-- 3.1.0 · Operaciones: puesto de Servicio a cliente (módulo ops_servicio)
--
-- Una persona, solo clientes de STX. Da de alta solicitudes (movimientos
-- sin asignar) de transfer STX, colocaciones y trompos, y las corrige
-- mientras están por asignar o las cancela. No asigna tracto ni operador
-- ni mueve estatus: eso es de despacho. Ve el tablero y los reportes.
-- =====================================================================

create or replace function _ops_veo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo
                   and (p.rol in ('admin', 'direccion')
                        or p.modulos && array['ops_nacional', 'ops_americano', 'ops_supervisor', 'ops_manager', 'ops_consulta', 'ops_servicio']))
$$;

create or replace function _ops_servicio() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo and 'ops_servicio' = any (p.modulos))
$$;

create or replace function _ops_es_stx(p_linea uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from empresas e where e.id = p_linea and upper(trim(e.nombre)) = 'STX')
$$;

-- ¿Servicio a cliente puede guardar esta solicitud?
create or replace function _ops_servicio_puede(p jsonb, p_id uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare m ops_movimientos;
begin
  if not _ops_servicio() then
    return false;
  end if;
  perform _exigir(_ops_es_stx(nullif(p ->> 'linea_id', '')::uuid), 'Servicio a cliente solo da de alta movimientos de STX');
  perform _exigir(coalesce(p ->> 'tipo', 'cruce_transfer') in ('cruce_transfer', 'colocacion', 'trompo'),
                  'Servicio a cliente da de alta transfer, colocaciones y trompos de STX');
  perform _exigir(nullif(p ->> 'unidad_id', '') is null and nullif(p ->> 'operador_id', '') is null
                  and nullif(p ->> 'operador2_id', '') is null, 'La asignación de tracto y operador la hace despacho');
  if p_id is not null then
    select * into m from ops_movimientos where id = p_id;
    perform _exigir(m.estado_op = 'pendiente' and _ops_es_stx(m.linea_id),
                    'Ya está asignado: los cambios los hace despacho');
  end if;
  return true;
end $$;

create or replace function ops_guardar_movimiento(p jsonb) returns jsonb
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
  perform _exigir(v_tipo in ('cruce_transfer', 'cruce_b1', 'colocacion', 'trompo', 'viaje_nacional'), 'Tipo de movimiento no válido');
  v_area := coalesce(p ->> 'area', case when v_tipo = 'viaje_nacional' then 'nacional' else 'americano' end);
  perform _exigir(_ops_opero(v_area) or _ops_servicio_puede(p, v_id), 'No tienes permiso para operar esa área');
  if not _ops_opero(v_area) then
    -- Servicio a cliente: solo da de alta la solicitud; despacho asigna y mueve estatus
    p := p - 'estado_docs' - 'forzar_motivo' - 'autorizo' - 'autorizo_medio';
  end if;
  v_carga := case when v_tipo = 'trompo' then 'trompo' else coalesce(nullif(p ->> 'carga', ''), 'cargada') end;
  perform _exigir(v_carga in ('cargada', 'vacia', 'trompo'), 'Carga no válida');
  perform _exigir(v_carga = 'trompo' or v_caja is not null or nullif(trim(coalesce(p ->> 'caja', '')), '') is not null,
                  'Falta la caja (o márcalo como trompo)');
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
                                 notas, creado_por)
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
            case when v_asign then auth.uid() end, _texto(p, 'notas'), auth.uid())
    returning * into m;
    perform _exigir(m.estado_docs is null or m.estado_docs = any (_ops_estados_docs()), 'Estatus de documentos no válido');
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
           notas = _texto(p, 'notas'), actualizado_en = now()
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

create or replace function ops_cancelar(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area) or (_ops_servicio() and m.estado_op = 'pendiente' and _ops_es_stx(m.linea_id)),
                  'No tienes permiso para operar esa área');
  perform _exigir(m.estado_op not in ('entregado', 'cancelado'), 'El movimiento ya está terminado');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la cancelación');
  update ops_movimientos set estado_op = 'cancelado', cancelado_motivo = trim(p_motivo), actualizado_en = now() where id = p_id;
  perform _ops_hist(p_id, 'op', m.estado_op, 'cancelado', trim(p_motivo));
end $$;

create or replace function ops_recursos(p_fecha date, p_area text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return jsonb_build_object(
    'operadores', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'nombre', o.nombre, 'linea', e.nombre, 'linea_id', o.empresa_id, 'tipo', o.tipo_operador,
        'jornada', j.estado, 'jornada_nota', j.nota,
        'movimientos', (select count(*) from ops_movimientos m where (m.operador_id = o.id or m.operador2_id = o.id)
                          and m.fecha = p_fecha and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_operador(o.id, p_fecha, null)) order by o.nombre)
        from operadores o left join empresas e on e.id = o.empresa_id
        left join ops_jornadas j on j.operador_id = o.id and j.fecha = p_fecha
       where o.activo and o.baja_en is null and (p_area is null or _ops_area_operador(o) = p_area)), '[]'::jsonb),
    'unidades', coalesce((select jsonb_agg(jsonb_build_object(
        'id', u.id, 'numero', u.numero, 'linea', e.nombre, 'linea_id', u.empresa_id, 'propia', u.propia,
        'ubicacion', ea.ubicacion,
        'operador_asignado', (select oa.nombre from asignaciones_operador a join operadores oa on oa.id = a.operador_id
                               where a.unidad_id = u.id and a.hasta is null),
        'operador_asignado_id', (select a.operador_id from asignaciones_operador a where a.unidad_id = u.id and a.hasta is null),
        'movimientos', (select count(*) from ops_movimientos m where m.unidad_id = u.id and m.fecha = p_fecha
                          and m.estado_op <> 'cancelado'),
        'revision', _ops_revisar_unidad(u.id, p_fecha, null, p_area = 'americano')) order by u.numero)
        from unidades u left join empresas e on e.id = u.empresa_id left join estado_actual ea on ea.unidad_id = u.id
       where u.tipo = 'tractocamion' and u.baja_en is null
         and (u.propia or _es_linea_grupo(u.empresa_id))), '[]'::jsonb),
    'lugares', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre, 'tipo', l.tipo, 'lado', l.lado,
                                                             'ciudad', l.ciudad, 'direccion', l.direccion, 'notas', l.notas,
                                                             'activo', l.activo) order by l.nombre)
                          from ops_lugares l), '[]'::jsonb),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.nombre)
                         from empresas e where e.activo), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(distinct m.cliente) from ops_movimientos m where m.cliente is not null), '[]'::jsonb),
    'areas', to_jsonb(_ops_areas()),
    'superviso', _ops_superviso(),
    'servicio', _ops_servicio() and cardinality(coalesce(_ops_areas(), '{}')) = 0,
    'linea_stx', (select id from empresas where upper(trim(nombre)) = 'STX' limit 1));
end $$;

revoke execute on function _ops_servicio(), _ops_es_stx(uuid), _ops_servicio_puede(jsonb, uuid) from public, anon, authenticated;
grant execute on function _ops_veo() to authenticated;
