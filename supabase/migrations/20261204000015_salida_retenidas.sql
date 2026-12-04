-- =====================================================================
-- Salida de unidades retenidas o en taller
--
-- Si el guardia registra la salida de una caja o tracto que está
-- RETENIDO o EN TALLER, la salida se guarda como "pendiente de
-- autorización" (como una anomalía): la unidad no sale hasta que un
-- despachador autorizado o el admin la autorice. Si se rechaza, se queda.
-- =====================================================================

alter table movimientos add column motivo_retencion text;

create or replace function _registrar_movimiento_base(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id        uuid := (p->>'id')::uuid;
  v_tipo      tipo_movimiento := (p->>'tipo_movimiento')::tipo_movimiento;
  v_oper      tipo_operacion  := (p->>'tipo_operacion')::tipo_operacion;
  v_cond      condicion_caja  := (p->>'condicion_caja')::condicion_caja;
  v_empresa   uuid := (p->>'empresa_id')::uuid;
  v_fecha     timestamptz := coalesce((p->>'fecha_local')::timestamptz, now());
  v_caja      uuid;
  v_tracto    uuid;
  v_existente movimientos;
  v_conflicto text;
  v_anomalia  boolean := false;
  v_estado    estado_movimiento;
  v_insp      jsonb;
  v_sello     jsonb;
  v_retencion text;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar movimientos');
  perform _exigir(v_id is not null, 'El movimiento no tiene id');

  -- Idempotencia: si ya llegó, devolver el resultado original
  select * into v_existente from movimientos where id = v_id;
  if found then
    return jsonb_build_object('id', v_id, 'estado', v_existente.estado, 'motivo_conflicto', v_existente.motivo_conflicto,
                              'motivo_retencion', v_existente.motivo_retencion, 'duplicado', true);
  end if;

  perform _exigir(v_tipo in ('entrada', 'salida'), 'tipo_movimiento debe ser entrada o salida');
  perform _exigir(v_oper is not null, 'Falta tipo_operacion (caja o trompo)');
  perform _exigir(p->>'dispositivo_id' is null or exists (
                    select 1 from dispositivos where id = (p->>'dispositivo_id')::uuid and autorizado),
                  'Este dispositivo no está autorizado');

  -- Unidades
  if v_oper = 'caja' then
    v_caja := _obtener_unidad('caja', p->>'caja_numero', v_empresa);
    v_cond := coalesce(v_cond, 'no_especificada');
  else
    perform _exigir(p->>'caja_numero' is null, 'Un trompo no lleva caja');
    perform _exigir(jsonb_array_length(coalesce(p->'sellos', '[]')) = 0, 'Un trompo no lleva sello');
    v_cond := null;
  end if;
  if v_oper = 'trompo' or nullif(trim(p->>'tractocamion_numero'), '') is not null then
    v_tracto := _obtener_unidad('tractocamion', p->>'tractocamion_numero', v_empresa);
  end if;

  -- Reglas de caja cargada
  if v_cond = 'cargada' then
    perform _exigir(v_tipo = 'salida' or p->>'cliente_id' is not null,
                    'Una caja cargada requiere cliente');
    perform _exigir(jsonb_array_length(coalesce(p->'sellos', '[]')) > 0,
                    'Una caja cargada requiere registrar el sello (o marcar "sin sello")');
  end if;

  -- Inspecciones obligatorias
  perform _exigir(v_caja is null or exists (
                    select 1 from jsonb_array_elements(coalesce(p->'inspecciones', '[]')) x where x->>'elemento' = 'caja'),
                  'Falta la inspección de la caja');
  perform _exigir(v_tracto is null or exists (
                    select 1 from jsonb_array_elements(coalesce(p->'inspecciones', '[]')) x where x->>'elemento' = 'tractocamion'),
                  'Falta la inspección del tractocamión');

  -- Conflictos contra el estado actual (no se rechaza: se marca)
  v_conflicto := concat_ws('; ', _conflicto_unidad(v_caja, v_tipo, v_fecha),
                                 _conflicto_unidad(v_tracto, v_tipo, v_fecha));
  if v_conflicto = '' then v_conflicto := null; end if;

  insert into movimientos (id, tipo_movimiento, tipo_operacion, caja_id, tractocamion_id, operador_id,
                           empresa_id, cliente_id, condicion_caja, observaciones, estado, motivo_conflicto,
                           registrado_por, dispositivo_id, fecha_local)
  values (v_id, v_tipo, v_oper, v_caja, v_tracto, (p->>'operador_id')::uuid,
          v_empresa, (p->>'cliente_id')::uuid, v_cond, p->>'observaciones',
          'confirmado', v_conflicto, auth.uid(), (p->>'dispositivo_id')::uuid, v_fecha);

  for v_sello in select * from jsonb_array_elements(coalesce(p->'sellos', '[]')) loop
    insert into sellos (movimiento_id, tipo, numero, condicion, observaciones)
    values (v_id, (v_sello->>'tipo')::tipo_sello, nullif(trim(v_sello->>'numero'), ''),
            (v_sello->>'condicion')::condicion_sello, v_sello->>'observaciones');
  end loop;

  for v_insp in select * from jsonb_array_elements(p->'inspecciones') loop
    if v_insp->>'elemento' = 'caja' and v_caja is not null then
      v_anomalia := _guardar_inspeccion(v_id, v_caja, 'caja', v_insp, v_fecha) or v_anomalia;
    elsif v_insp->>'elemento' = 'tractocamion' and v_tracto is not null then
      v_anomalia := _guardar_inspeccion(v_id, v_tracto, 'tractocamion', v_insp, v_fecha) or v_anomalia;
    else
      perform _exigir(false, format('Inspección no corresponde a la operación: %s', v_insp->>'elemento'));
    end if;
  end loop;

  -- Salida de una unidad retenida o en taller: requiere autorización
  if v_tipo = 'salida' then
    select string_agg(u.numero || ': ' ||
                      case when e.situacion = 'retenida' and e.ubicacion = 'taller' then 'RETENIDA y EN TALLER'
                           when e.situacion = 'retenida' then 'RETENIDA'
                           else 'EN TALLER' end, '; ')
      into v_retencion
      from estado_actual e join unidades u on u.id = e.unidad_id
     where e.unidad_id in (v_caja, v_tracto)
       and (e.situacion = 'retenida' or e.ubicacion = 'taller');
  end if;

  v_estado := case when v_conflicto is not null then 'conflicto'
                   when v_anomalia or v_retencion is not null then 'pendiente_autorizacion'
                   else 'confirmado' end;
  update movimientos set estado = v_estado, motivo_retencion = v_retencion where id = v_id;

  if v_estado = 'confirmado' then
    perform _aplicar_movimiento(v_id);
  end if;

  perform _auditar('registrar_movimiento', 'movimientos', v_id,
                   jsonb_build_object('estado', v_estado, 'anomalia', v_anomalia, 'conflicto', v_conflicto));

  return jsonb_build_object('id', v_id, 'estado', v_estado, 'tiene_anomalia', v_anomalia,
                            'motivo_conflicto', v_conflicto, 'motivo_retencion', v_retencion, 'duplicado', false);
end $$;

create or replace function resolver_conflicto(p_movimiento uuid, p_accion text, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  m        movimientos;
  v_estado estado_movimiento;
  v_anom   boolean;
begin
  perform _exigir(puedo_supervisar(), 'Solo el despachador o administrador resuelve conflictos');
  perform _exigir(p_accion in ('aplicar', 'descartar'), 'La acción debe ser aplicar o descartar');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo');

  select * into m from movimientos where id = p_movimiento for update;
  perform _exigir(m.id is not null, 'Movimiento no encontrado');
  perform _exigir(m.estado = 'conflicto', 'El movimiento no está en conflicto');

  if p_accion = 'descartar' then
    v_estado := 'descartado';
  else
    select coalesce(bool_or(tiene_anomalia), false) into v_anom from inspecciones where movimiento_id = m.id;
    v_estado := case when v_anom or m.motivo_retencion is not null then 'pendiente_autorizacion' else 'confirmado' end;
  end if;

  update movimientos set estado = v_estado, resuelto_por = auth.uid(), resuelto_en = now()
   where id = m.id;
  if v_estado = 'confirmado' then
    perform _aplicar_movimiento(m.id);
  end if;
  perform _auditar('resolver_conflicto', 'movimientos', m.id,
                   jsonb_build_object('accion', p_accion, 'motivo', p_motivo, 'estado', v_estado));
  return jsonb_build_object('id', m.id, 'estado', v_estado);
end $$;


-- Pendientes muestra el motivo de la retención (columna nueva al final)
create or replace view v_pendientes as
select m.id, m.estado, m.tipo_movimiento, m.tipo_operacion,
       cj.numero as caja, tr.numero as tractocamion,
       m.motivo_conflicto, m.fecha_local, p.nombre as registrado_por,
       exists (select 1 from inspecciones i where i.movimiento_id = m.id and i.tiene_anomalia) as tiene_anomalia,
       m.motivo_retencion
  from movimientos m
  left join unidades cj on cj.id = m.caja_id
  left join unidades tr on tr.id = m.tractocamion_id
  left join perfiles p  on p.id = m.registrado_por
 where m.estado in ('pendiente_autorizacion', 'conflicto');
alter view v_pendientes set (security_invoker = true);

revoke execute on function _registrar_movimiento_base(jsonb) from public, anon, authenticated;
