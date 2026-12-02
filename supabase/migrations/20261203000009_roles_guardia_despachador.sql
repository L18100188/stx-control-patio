-- =====================================================================
-- Tres tipos de usuario
--   admin        todo
--   caseta       (guardia) entradas, salidas y consulta del patio
--   despachador  consulta del patio, pendientes y reportes; retener o
--                liberar unidades; autorizar o rechazar anomalías si
--                tiene puede_autorizar = true. NO registra entradas/salidas.
-- =====================================================================

create or replace function puedo_operar() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(mi_rol() in ('admin', 'caseta'), false)
$$;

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
  -- Guardia y admin registran cambios; el despachador solo cambia la situación operativa
  perform _exigir(puedo_operar() or (puedo_supervisar() and p->>'tipo' = 'actualizacion'
                                     and p->>'condicion_caja' is null and p->>'cliente_id' is null),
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

