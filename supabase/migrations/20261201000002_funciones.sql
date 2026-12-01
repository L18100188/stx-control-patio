-- =====================================================================
-- STX Control de Patio — Funciones de operación (RPC)
--
-- La app NUNCA escribe directo en movimientos, inspecciones, sellos,
-- accesos ni estado_actual. Todo pasa por estas funciones, que:
--   * validan rol y reglas de negocio en el servidor,
--   * son idempotentes (mismo id = no se duplica),
--   * detectan conflictos sin perder el registro,
--   * guardan todo en una sola transacción.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Ayudantes de identidad
-- ---------------------------------------------------------------------
create or replace function mi_rol() returns rol_usuario
language sql stable security definer set search_path = public as $$
  select rol from perfiles where id = auth.uid() and activo
$$;

create or replace function puedo_operar() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(mi_rol() in ('admin', 'despachador', 'caseta'), false)
$$;

create or replace function puedo_supervisar() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(mi_rol() in ('admin', 'despachador'), false)
$$;

create or replace function puedo_autorizar() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from perfiles
    where id = auth.uid() and activo
      and (rol = 'admin' or (rol = 'despachador' and puede_autorizar))
  )
$$;

create or replace function _exigir(condicion boolean, mensaje text) returns void
language plpgsql immutable as $$
begin
  if not coalesce(condicion, false) then
    raise exception using message = mensaje, errcode = 'P0001';
  end if;
end $$;

create or replace function _auditar(p_accion text, p_tabla text, p_registro uuid, p_datos jsonb)
returns void language sql security definer set search_path = public as $$
  insert into auditoria (accion, tabla, registro_id, usuario_id, datos)
  values (p_accion, p_tabla, p_registro, auth.uid(), p_datos)
$$;

-- Busca la unidad por número (sin importar mayúsculas/espacios) o la crea.
create or replace function _obtener_unidad(p_tipo tipo_unidad, p_numero text, p_empresa uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(length(trim(coalesce(p_numero, ''))) > 0, 'Falta el número de ' || p_tipo::text);
  select id into v_id from unidades
   where tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero));
  if v_id is null then
    insert into unidades (tipo, numero, empresa_id)
    values (p_tipo, upper(trim(p_numero)), p_empresa)
    on conflict do nothing
    returning id into v_id;
    if v_id is null then  -- otro dispositivo la creó al mismo tiempo
      select id into v_id from unidades
       where tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero));
    end if;
  end if;
  return v_id;
end $$;

-- Revisa si un movimiento es coherente con el estado actual de la unidad.
-- Devuelve el motivo del conflicto o null.
create or replace function _conflicto_unidad(p_unidad uuid, p_tipo tipo_movimiento, p_fecha timestamptz)
returns text language plpgsql stable security definer set search_path = public as $$
declare
  e estado_actual;
  v_num text;
begin
  if p_unidad is null then return null; end if;
  select * into e from estado_actual where unidad_id = p_unidad;
  select numero into v_num from unidades where id = p_unidad;

  if e.unidad_id is not null and p_fecha < e.ultima_fecha then
    return format('%s: el registro tiene fecha anterior a su último movimiento (%s)', v_num, e.ultima_fecha);
  end if;

  if p_tipo = 'entrada' and e.unidad_id is not null and e.ubicacion in ('patio', 'taller') then
    return format('%s: ya está registrada dentro de STX (%s)', v_num, e.ubicacion);
  elsif p_tipo = 'salida' and (e.unidad_id is null or e.ubicacion = 'fuera') then
    return format('%s: no está registrada dentro de STX', v_num);
  elsif p_tipo = 'cambio_ubicacion' and (e.unidad_id is null or e.ubicacion = 'fuera') then
    return format('%s: no está dentro de STX', v_num);
  end if;
  return null;
end $$;

-- Aplica un movimiento confirmado al estado actual de sus unidades.
create or replace function _aplicar_movimiento(p_mov uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  m movimientos;
  u uuid;
begin
  select * into m from movimientos where id = p_mov;

  foreach u in array array_remove(array[m.caja_id, m.tractocamion_id], null) loop
    if m.tipo_movimiento in ('entrada', 'salida') then
      insert into estado_actual as ea (unidad_id, ubicacion, condicion, situacion, cliente_id,
                                       fecha_ingreso, ultimo_movimiento_id, ultima_fecha, actualizado_por)
      values (u,
              case m.tipo_movimiento when 'entrada' then 'patio' else 'fuera' end::ubicacion_unidad,
              case when u = m.caja_id then m.condicion_caja end,
              'disponible',
              case when u = m.caja_id then m.cliente_id end,
              case when m.tipo_movimiento = 'entrada' then m.fecha_local end,
              m.id, m.fecha_local, m.registrado_por)
      on conflict (unidad_id) do update set
        ubicacion            = excluded.ubicacion,
        condicion            = coalesce(excluded.condicion, ea.condicion),
        situacion            = 'disponible',
        cliente_id           = case when u = m.caja_id then excluded.cliente_id else ea.cliente_id end,
        fecha_ingreso        = coalesce(excluded.fecha_ingreso, ea.fecha_ingreso),
        ultimo_movimiento_id = excluded.ultimo_movimiento_id,
        ultima_fecha         = excluded.ultima_fecha,
        actualizado_por      = excluded.actualizado_por;

    elsif m.tipo_movimiento = 'cambio_ubicacion' then
      update estado_actual set
        ubicacion = m.ubicacion_destino,
        ultimo_movimiento_id = m.id, ultima_fecha = greatest(ultima_fecha, m.fecha_local),
        actualizado_por = m.registrado_por
      where unidad_id = u;

    elsif m.tipo_movimiento = 'actualizacion' then
      update estado_actual set
        condicion  = coalesce(m.condicion_caja, condicion),
        cliente_id = coalesce(m.cliente_id, cliente_id),
        situacion  = coalesce(m.situacion_nueva, situacion),
        ultimo_movimiento_id = m.id, ultima_fecha = greatest(ultima_fecha, m.fecha_local),
        actualizado_por = m.registrado_por
      where unidad_id = u;
    end if;
  end loop;
end $$;

-- Guarda una inspección completa y devuelve si tiene anomalías.
create or replace function _guardar_inspeccion(p_mov uuid, p_unidad uuid, p_elemento elemento_inspeccion,
                                               p_insp jsonb, p_fecha timestamptz)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_plantilla plantillas_inspeccion;
  v_insp_id   uuid := (p_insp->>'id')::uuid;
  v_total     int;
  v_recibidos int;
  v_anomalia  boolean;
  pt          jsonb;
  v_punto     uuid;
begin
  perform _exigir(v_insp_id is not null, 'La inspección no tiene id');
  select * into v_plantilla from plantillas_inspeccion
   where codigo = p_insp->>'plantilla' and elemento = p_elemento and activa;
  perform _exigir(v_plantilla.id is not null,
                  format('Plantilla de inspección inválida para %s: %s', p_elemento, p_insp->>'plantilla'));

  select count(*) into v_total from plantilla_puntos where plantilla_id = v_plantilla.id;
  select count(distinct (x->>'orden')::int) into v_recibidos
    from jsonb_array_elements(coalesce(p_insp->'puntos', '[]')) x
    join plantilla_puntos pp on pp.plantilla_id = v_plantilla.id and pp.orden = (x->>'orden')::int;
  perform _exigir(v_recibidos = v_total,
                  format('Inspección de %s incompleta: %s de %s puntos', p_elemento, v_recibidos, v_total));

  select bool_or(x->>'resultado' = 'anomalia') into v_anomalia
    from jsonb_array_elements(p_insp->'puntos') x;

  insert into inspecciones (id, movimiento_id, plantilla_id, elemento, unidad_id, inspector_id,
                            fecha_local, tiene_anomalia, observaciones)
  values (v_insp_id, p_mov, v_plantilla.id, p_elemento, p_unidad, auth.uid(),
          coalesce((p_insp->>'fecha_local')::timestamptz, p_fecha), v_anomalia, p_insp->>'observaciones');

  for pt in select * from jsonb_array_elements(p_insp->'puntos') loop
    select id into v_punto from plantilla_puntos
     where plantilla_id = v_plantilla.id and orden = (pt->>'orden')::int;
    insert into inspeccion_puntos (inspeccion_id, plantilla_punto_id, resultado, observaciones)
    values (v_insp_id, v_punto, (pt->>'resultado')::resultado_punto, pt->>'observaciones')
    on conflict (inspeccion_id, plantilla_punto_id) do nothing;
  end loop;

  return v_anomalia;
end $$;

-- =====================================================================
-- RPC: registrar entrada o salida de caja / trompo con sus inspecciones
--
-- Ejemplo de payload:
-- {
--   "id": "uuid generado en el teléfono",
--   "tipo_movimiento": "entrada" | "salida",
--   "tipo_operacion": "caja" | "trompo",
--   "caja_numero": "STX-1234",            -- caja
--   "tractocamion_numero": "T-55",        -- opcional en caja, obligatorio en trompo
--   "condicion_caja": "cargada" | "vacia" | "no_especificada",
--   "cliente_id": "...", "empresa_id": "...", "operador_id": "...",
--   "observaciones": "...", "dispositivo_id": "...",
--   "fecha_local": "2026-12-01T10:15:00-06:00",
--   "sellos": [{"tipo": "botella", "numero": "A123", "condicion": "integro"}],
--   "inspecciones": [
--     {"id": "...", "elemento": "caja", "plantilla": "caja_10",
--      "puntos": [{"orden": 1, "resultado": "correcto"}, ...]}
--   ]
-- }
-- =====================================================================
create or replace function registrar_movimiento(p jsonb)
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
begin
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar movimientos');
  perform _exigir(v_id is not null, 'El movimiento no tiene id');

  -- Idempotencia: si ya llegó, devolver el resultado original
  select * into v_existente from movimientos where id = v_id;
  if found then
    return jsonb_build_object('id', v_id, 'estado', v_existente.estado,
                              'motivo_conflicto', v_existente.motivo_conflicto, 'duplicado', true);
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

  v_estado := case when v_conflicto is not null then 'conflicto'
                   when v_anomalia then 'pendiente_autorizacion'
                   else 'confirmado' end;
  update movimientos set estado = v_estado where id = v_id;

  if v_estado = 'confirmado' then
    perform _aplicar_movimiento(v_id);
  end if;

  perform _auditar('registrar_movimiento', 'movimientos', v_id,
                   jsonb_build_object('estado', v_estado, 'anomalia', v_anomalia, 'conflicto', v_conflicto));

  return jsonb_build_object('id', v_id, 'estado', v_estado, 'tiene_anomalia', v_anomalia,
                            'motivo_conflicto', v_conflicto, 'duplicado', false);
end $$;

-- =====================================================================
-- RPC: cambio de ubicación (patio <-> taller) o actualización de datos
-- de una unidad (aclarar condición, asignar cliente, retener/liberar).
--
-- { "id": "...", "tipo": "cambio_ubicacion" | "actualizacion",
--   "unidad_id": "...",
--   "ubicacion_destino": "patio" | "taller",          -- cambio_ubicacion
--   "condicion_caja": "...", "cliente_id": "...",     -- actualizacion
--   "situacion": "disponible" | "en_operacion" | "retenida",
--   "observaciones": "...", "fecha_local": "...", "dispositivo_id": "..." }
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
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar cambios');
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
-- RPC: autorizar un movimiento con anomalía
-- La inspección original no se modifica; se agrega la autorización.
-- =====================================================================
create or replace function autorizar_movimiento(p_movimiento uuid, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m movimientos;
begin
  perform _exigir(puedo_autorizar(), 'Tu usuario no tiene permiso para autorizar anomalías');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo de la autorización');

  select * into m from movimientos where id = p_movimiento for update;
  perform _exigir(m.id is not null, 'Movimiento no encontrado');
  perform _exigir(m.estado = 'pendiente_autorizacion', 'El movimiento no está pendiente de autorización');

  insert into autorizaciones (movimiento_id, autorizado_por, motivo)
  values (m.id, auth.uid(), trim(p_motivo));

  update movimientos set estado = 'confirmado', resuelto_por = auth.uid(), resuelto_en = now()
   where id = m.id;
  perform _aplicar_movimiento(m.id);
  perform _auditar('autorizar_movimiento', 'movimientos', m.id, jsonb_build_object('motivo', p_motivo));
  return jsonb_build_object('id', m.id, 'estado', 'confirmado');
end $$;

-- =====================================================================
-- RPC: resolver un conflicto (despachador / administrador)
--   accion = 'aplicar'   -> se acepta el registro y actualiza el estado
--                           (si tiene anomalía sin autorizar, pasa a pendiente)
--   accion = 'descartar' -> queda en el historial como descartado
-- =====================================================================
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
    v_estado := case when v_anom then 'pendiente_autorizacion' else 'confirmado' end;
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

-- =====================================================================
-- RPC: accesos de empleados, visitantes/mecánicos y vehículos particulares
--
-- Entrada visitante: {"id","tipo":"visitante","sentido":"entrada","nombre","empresa","verificado":true}
-- Entrada vehículo:  {"id","tipo":"vehiculo_particular","sentido":"entrada","nombre":"conductor",
--                     "empresa","acompanantes":["...","..."],"verificado":true}
-- Empleado:          {"id","tipo":"empleado","sentido":"entrada"|"salida","empleado_id","verificado":true}
-- Salida visitante/vehículo: {"id","tipo",...,"sentido":"salida","entrada_id","verificado":true}
-- =====================================================================
create or replace function registrar_acceso(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id      uuid := (p->>'id')::uuid;
  v_tipo    tipo_acceso := (p->>'tipo')::tipo_acceso;
  v_sentido sentido_acceso := (p->>'sentido')::sentido_acceso;
  v_entrada accesos;
  v_acomp   text[];
begin
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar accesos');
  perform _exigir(v_id is not null, 'El acceso no tiene id');
  if exists (select 1 from accesos where id = v_id) then
    return jsonb_build_object('id', v_id, 'duplicado', true);
  end if;
  perform _exigir(coalesce((p->>'verificado')::boolean, false), 'Falta la verificación de seguridad');

  select coalesce(array_agg(trim(x)) filter (where length(trim(x)) > 0), '{}')
    into v_acomp from jsonb_array_elements_text(coalesce(p->'acompanantes', '[]')) x;

  if v_sentido = 'salida' and v_tipo <> 'empleado' then
    select * into v_entrada from accesos
     where id = (p->>'entrada_id')::uuid and sentido = 'entrada' and tipo = v_tipo;
    perform _exigir(v_entrada.id is not null, 'No se encontró la entrada correspondiente');
    perform _exigir(not exists (select 1 from accesos where entrada_id = v_entrada.id),
                    'La salida de esta entrada ya fue registrada');
  end if;

  insert into accesos (id, tipo, sentido, entrada_id, empleado_id, nombre, empresa, acompanantes,
                       verificado, observaciones, registrado_por, dispositivo_id, fecha_local)
  values (v_id, v_tipo, v_sentido, v_entrada.id,
          coalesce((p->>'empleado_id')::uuid, v_entrada.empleado_id),
          coalesce(nullif(trim(p->>'nombre'), ''), v_entrada.nombre),
          coalesce(nullif(trim(p->>'empresa'), ''), v_entrada.empresa),
          case when v_sentido = 'salida' and v_tipo <> 'empleado' and cardinality(v_acomp) = 0
               then v_entrada.acompanantes else v_acomp end,
          true, p->>'observaciones', auth.uid(), (p->>'dispositivo_id')::uuid,
          coalesce((p->>'fecha_local')::timestamptz, now()));

  return jsonb_build_object('id', v_id, 'duplicado', false);
end $$;

-- ---------------------------------------------------------------------
-- RPC: registrar el teléfono la primera vez que se usa
-- ---------------------------------------------------------------------
create or replace function registrar_dispositivo(p_id uuid, p_nombre text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d dispositivos;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede registrar dispositivos');
  insert into dispositivos (id, nombre) values (p_id, coalesce(nullif(trim(p_nombre), ''), 'Teléfono'))
  on conflict (id) do nothing;
  select * into d from dispositivos where id = p_id;
  return jsonb_build_object('id', d.id, 'autorizado', d.autorizado);
end $$;

-- ---------------------------------------------------------------------
-- RPC: la app reporta registros que no pudo enviar
-- ---------------------------------------------------------------------
create or replace function reportar_error_sync(p_dispositivo uuid, p_payload jsonb, p_error text)
returns void language sql security definer set search_path = public as $$
  insert into sync_errors (usuario_id, dispositivo_id, payload, error)
  select auth.uid(), d.id, p_payload, left(p_error, 2000)
    from (select (select id from dispositivos where id = p_dispositivo) as id) d
   where mi_rol() is not null
$$;

-- ---------------------------------------------------------------------
-- Alta automática de perfil al crear un usuario en Supabase Auth.
-- Nace DESACTIVADO con rol 'consulta': no ve nada hasta que el
-- administrador lo active y le asigne su rol.
-- ---------------------------------------------------------------------
create or replace function _crear_perfil() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into perfiles (id, nombre, activo)
  values (new.id, coalesce(nullif(new.raw_user_meta_data->>'nombre', ''), new.email, 'Usuario'), false)
  on conflict (id) do nothing;
  return new;
end $$;

create trigger crear_perfil_al_registrar
  after insert on auth.users
  for each row execute function _crear_perfil();

-- =====================================================================
-- Vistas para el panel del despachador
-- (security_invoker: respetan los permisos del usuario que consulta)
-- =====================================================================
create view v_unidades as
select u.id, u.tipo, u.numero,
       e.ubicacion, e.condicion, e.situacion,
       c.nombre  as cliente,
       em.nombre as empresa,
       e.fecha_ingreso,
       case when e.ubicacion <> 'fuera' then now() - e.fecha_ingreso end as tiempo_en_patio,
       e.ultima_fecha as ultimo_movimiento_fecha,
       m.tipo_movimiento as ultimo_movimiento,
       p.nombre as registrado_por
  from unidades u
  join estado_actual e on e.unidad_id = u.id
  left join clientes c   on c.id = e.cliente_id
  left join empresas em  on em.id = u.empresa_id
  left join movimientos m on m.id = e.ultimo_movimiento_id
  left join perfiles p    on p.id = e.actualizado_por;
alter view v_unidades set (security_invoker = true);

create view v_resumen_patio as
select
  count(*) filter (where tipo = 'caja' and ubicacion = 'patio')                          as cajas_en_patio,
  count(*) filter (where tipo = 'caja' and ubicacion = 'patio' and condicion = 'cargada') as cajas_cargadas,
  count(*) filter (where tipo = 'caja' and ubicacion = 'patio' and condicion = 'vacia')   as cajas_vacias,
  count(*) filter (where tipo = 'tractocamion' and ubicacion = 'patio')                  as tractos_en_patio,
  count(*) filter (where ubicacion = 'taller')                                           as en_taller,
  count(*) filter (where ubicacion <> 'fuera' and situacion = 'retenida')                as retenidas,
  (select count(*) from movimientos where estado = 'pendiente_autorizacion')             as pendientes_autorizacion,
  (select count(*) from movimientos where estado = 'conflicto')                          as conflictos,
  now() as actualizado_en
from v_unidades;
alter view v_resumen_patio set (security_invoker = true);

-- Personas y vehículos particulares dentro de STX en este momento
create view v_personas_dentro as
select a.id as entrada_id, a.tipo, a.nombre, a.empresa, a.acompanantes, a.fecha_local as hora_entrada, null::uuid as empleado_id
  from accesos a
 where a.tipo in ('visitante', 'vehiculo_particular') and a.sentido = 'entrada'
   and not exists (select 1 from accesos s where s.entrada_id = a.id)
union all
select ult.id, 'empleado'::tipo_acceso, emp.nombre, emp.departamento, '{}', ult.fecha_local, emp.id
  from empleados emp
  join lateral (select * from accesos a where a.empleado_id = emp.id
                 order by a.fecha_local desc limit 1) ult on true
 where ult.sentido = 'entrada';
alter view v_personas_dentro set (security_invoker = true);

-- Lo que requiere atención del despachador
create view v_pendientes as
select m.id, m.estado, m.tipo_movimiento, m.tipo_operacion,
       cj.numero as caja, tr.numero as tractocamion,
       m.motivo_conflicto, m.fecha_local, p.nombre as registrado_por,
       exists (select 1 from inspecciones i where i.movimiento_id = m.id and i.tiene_anomalia) as tiene_anomalia
  from movimientos m
  left join unidades cj on cj.id = m.caja_id
  left join unidades tr on tr.id = m.tractocamion_id
  left join perfiles p  on p.id = m.registrado_por
 where m.estado in ('pendiente_autorizacion', 'conflicto');
alter view v_pendientes set (security_invoker = true);
