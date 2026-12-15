-- =====================================================================
-- STX Control de Patio — Correcciones de las pruebas en caseta
--
--  1. Una caja se identifica por NÚMERO + LÍNEA (dueña). Caja 1001 de STX
--     y caja 1001 de PURE son unidades distintas.
--  2. Se BLOQUEA (no se guarda) la entrada de una unidad que ya está en
--     patio y la salida de una unidad que no está en patio.
--  3. En la salida la unidad se elige de la lista (por id).
--  4. Corrige el error al descartar o rechazar la salida de una unidad
--     cuyo intercambio no tenía entrada.
--  5. Incidencias: el guardia reporta al despachador (unidad saliendo sin
--     registro, falla mecánica, etc.). Aviso por correo.
--  6. Conteo: se marca por unidad (no por número), detalle visible y
--     recordatorio diario si no se hizo antes de la hora límite.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Identidad de la unidad: tipo + número + línea
-- ---------------------------------------------------------------------
drop index unidades_tipo_numero_uq;
create unique index unidades_tipo_numero_linea_uq
  on unidades (tipo, upper(trim(numero)), coalesce(empresa_id, '00000000-0000-0000-0000-000000000000'::uuid));

create or replace function _obtener_unidad(p_tipo tipo_unidad, p_numero text, p_empresa uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(length(trim(coalesce(p_numero, ''))) > 0, 'Falta el número de ' || p_tipo::text);
  select id into v_id from unidades
   where tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero))
     and empresa_id is not distinct from p_empresa;
  if v_id is null then
    insert into unidades (tipo, numero, empresa_id)
    values (p_tipo, upper(trim(p_numero)), p_empresa)
    on conflict do nothing
    returning id into v_id;
    if v_id is null then  -- otro dispositivo la creó al mismo tiempo
      select id into v_id from unidades
       where tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero))
         and empresa_id is not distinct from p_empresa;
    end if;
  end if;
  return v_id;
end $$;

-- "Caja 1001 (PURE)" para los mensajes
create or replace function _etiqueta_unidad(p_unidad uuid) returns text
language sql stable security definer set search_path = public as $$
  select case u.tipo when 'caja' then 'Caja ' else 'Tracto ' end || u.numero || coalesce(' (' || e.nombre || ')', '')
    from unidades u left join empresas e on e.id = u.empresa_id where u.id = p_unidad
$$;

-- Entrada: la unidad no debe estar dentro. Salida: debe estar dentro.
create or replace function _exigir_ubicacion(p_unidad uuid, p_tipo tipo_movimiento)
returns void language plpgsql stable security definer set search_path = public as $$
declare dentro boolean;
begin
  if p_unidad is null or p_tipo not in ('entrada', 'salida') then return; end if;
  select coalesce(e.ubicacion <> 'fuera', false) into dentro from estado_actual e where e.unidad_id = p_unidad;
  dentro := coalesce(dentro, false);
  if p_tipo = 'entrada' and dentro then
    perform _exigir(false, format('%s ya está registrada dentro de STX. No se puede registrar otra entrada. '
                                  'Si es otra unidad con el mismo número, revisa la línea.', _etiqueta_unidad(p_unidad)));
  elsif p_tipo = 'salida' and not dentro then
    perform _exigir(false, format('%s no está registrada en patio. Primero debe registrarse su entrada. '
                                  'Si está saliendo físicamente, repórtalo al despachador.', _etiqueta_unidad(p_unidad)));
  end if;
end $$;

-- Salida: la unidad viene elegida de la lista (id). Por compatibilidad,
-- si llega solo el número, se acepta si hay exactamente una dentro.
create or replace function _unidad_para_salida(p_tipo tipo_unidad, p_id text, p_numero text)
returns uuid language plpgsql stable security definer set search_path = public as $$
declare
  v_id uuid;
  n int;
begin
  if nullif(p_id, '') is not null then
    select id into v_id from unidades where id = p_id::uuid and tipo = p_tipo;
    perform _exigir(v_id is not null, 'La unidad elegida no existe');
    return v_id;
  end if;
  select count(*), min(u.id::text)::uuid into n, v_id
    from unidades u join estado_actual e on e.unidad_id = u.id
   where u.tipo = p_tipo and upper(trim(u.numero)) = upper(trim(coalesce(p_numero, ''))) and e.ubicacion <> 'fuera';
  perform _exigir(n > 0, format('%s %s no está registrada en patio. Primero debe registrarse su entrada.',
                                case p_tipo when 'caja' then 'La caja' else 'El tracto' end, upper(trim(coalesce(p_numero, '')))));
  perform _exigir(n = 1, 'Hay varias unidades con ese número en patio: elígela de la lista');
  return v_id;
end $$;

-- Intercambio abierto de una unidad específica (para la salida)
create or replace function intercambio_abierto_unidad(p_caja uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('folio', i.folio, 'datos_entrada', i.datos_entrada, 'creado_en', i.creado_en)
    from intercambios i
   where i.caja_id = p_caja and i.salida_movimiento_id is null and not i.cancelado and mi_rol() is not null
   order by i.creado_en desc
   limit 1
$$;

-- ---------------------------------------------------------------------
-- 2 y 3. Registro con bloqueos y salida por id
-- ---------------------------------------------------------------------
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
    if v_tipo = 'salida' then
      v_caja := _unidad_para_salida('caja', p->>'caja_id', p->>'caja_numero');
    else
      -- Una caja se identifica por número + línea (dueña): 1001 de STX ≠ 1001 de PURE
      perform _exigir(p->>'linea_id' is not null, 'Elige la línea (dueña) de la caja');
      v_caja := _obtener_unidad('caja', p->>'caja_numero', (p->>'linea_id')::uuid);
    end if;
    v_cond := coalesce(v_cond, 'no_especificada');
  else
    perform _exigir(p->>'caja_numero' is null, 'Un trompo no lleva caja');
    perform _exigir(jsonb_array_length(coalesce(p->'sellos', '[]')) = 0, 'Un trompo no lleva sello');
    v_cond := null;
  end if;
  if v_oper = 'trompo' or nullif(trim(p->>'tractocamion_numero'), '') is not null or p->>'tractocamion_id' is not null then
    if v_tipo = 'salida' then
      v_tracto := _unidad_para_salida('tractocamion', p->>'tractocamion_id', p->>'tractocamion_numero');
    else
      v_tracto := _obtener_unidad('tractocamion', p->>'tractocamion_numero', v_empresa);
    end if;
  end if;

  -- Bloqueos: no se registra la entrada de algo que ya está dentro,
  -- ni la salida de algo que no está en patio
  perform _exigir_ubicacion(v_caja, v_tipo);
  perform _exigir_ubicacion(v_tracto, v_tipo);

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
    -- No se acepta la salida de una unidad que no está en patio (ni la entrada de una que ya está)
    perform _exigir_ubicacion(m.caja_id, m.tipo_movimiento);
    perform _exigir_ubicacion(m.tractocamion_id, m.tipo_movimiento);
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



-- ---------------------------------------------------------------------
-- 4. Descartar o rechazar una salida cuyo intercambio no tenía entrada
--    (antes daba error): ese intercambio se cancela.
-- ---------------------------------------------------------------------
create or replace function _liberar_intercambio_salida(p_mov uuid)
returns void language sql security definer set search_path = public as $$
  update intercambios set cancelado = true, cerrado_en = now()
   where salida_movimiento_id = p_mov and entrada_movimiento_id is null;
  update intercambios set salida_movimiento_id = null, datos_salida = null, cerrado_en = null
   where salida_movimiento_id = p_mov and entrada_movimiento_id is not null;
$$;

create or replace function _cancelar_intercambio_descartado() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.estado = 'descartado' and old.estado <> 'descartado' then
    if new.tipo_movimiento = 'entrada' then
      update intercambios set cancelado = true, cerrado_en = now() where entrada_movimiento_id = new.id;
    elsif new.tipo_movimiento = 'salida' then
      perform _liberar_intercambio_salida(new.id);
    end if;
  end if;
  return new;
end $$;

create or replace function rechazar_movimiento(p_movimiento uuid, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m movimientos;
begin
  perform _exigir(puedo_autorizar(), 'Tu usuario no tiene permiso para rechazar movimientos');
  perform _exigir(length(trim(coalesce(p_motivo, ''))) > 0, 'Escribe el motivo del rechazo');
  select * into m from movimientos where id = p_movimiento for update;
  perform _exigir(m.id is not null, 'Movimiento no encontrado');
  perform _exigir(m.estado = 'pendiente_autorizacion', 'Solo se rechazan movimientos pendientes de autorización');
  insert into autorizaciones (movimiento_id, autorizado_por, motivo, decision)
  values (m.id, auth.uid(), trim(p_motivo), 'rechazado');
  update movimientos set estado = 'rechazado', resuelto_por = auth.uid(), resuelto_en = now() where id = m.id;
  if m.tipo_movimiento = 'entrada' then
    update intercambios set cancelado = true, cerrado_en = now() where entrada_movimiento_id = m.id;
  else
    perform _liberar_intercambio_salida(m.id);
  end if;
  perform _auditar('rechazar_movimiento', 'movimientos', m.id, jsonb_build_object('motivo', p_motivo));
  return jsonb_build_object('id', m.id, 'estado', 'rechazado');
end $$;

-- ---------------------------------------------------------------------
-- 5. Incidencias reportadas por la caseta
-- ---------------------------------------------------------------------
create table incidencias (
  id            uuid primary key,                -- generado en el teléfono
  tipo          text not null check (tipo in ('unidad_sin_registro', 'falla_mecanica', 'dano', 'otro')),
  unidad_id     uuid references unidades (id),
  numero        text,                            -- número escrito si la unidad no está en el sistema
  linea         text,
  descripcion   text not null check (length(trim(descripcion)) > 0),
  origen        text,                            -- 'salida', 'conteo', 'menu'
  reportado_por uuid not null references perfiles (id),
  fecha         timestamptz not null default now(),
  atendida_por  uuid references perfiles (id),
  atendida_en   timestamptz,
  resolucion    text
);
create index incidencias_abiertas_idx on incidencias (fecha) where atendida_en is null;
alter table incidencias enable row level security;
create policy lectura_usuarios_activos on incidencias for select to authenticated using (mi_rol() is not null);
revoke all on incidencias from anon;

alter table correos_avisos drop constraint correos_avisos_tipo_check;
alter table correos_avisos add constraint correos_avisos_tipo_check
  check (tipo in ('recordatorio', 'conteo', 'incidencia', 'conteo_faltante'));

create or replace function reportar_incidencia(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid := (p->>'id')::uuid;
begin
  perform _exigir(mi_rol() is not null, 'Tu usuario no está activo');
  perform _exigir(v_id is not null, 'La incidencia no tiene id');
  if exists (select 1 from incidencias where id = v_id) then
    return jsonb_build_object('id', v_id, 'duplicado', true);
  end if;
  insert into incidencias (id, tipo, unidad_id, numero, linea, descripcion, origen, reportado_por)
  values (v_id, coalesce(p->>'tipo', 'otro'), (p->>'unidad_id')::uuid,
          nullif(upper(trim(p->>'numero')), ''), nullif(trim(p->>'linea'), ''),
          trim(p->>'descripcion'), p->>'origen', auth.uid());
  insert into correos_avisos (tipo, referencia) values ('incidencia', jsonb_build_object('incidencia_id', v_id));
  perform _auditar('reportar_incidencia', 'incidencias', v_id, p - 'id');
  return jsonb_build_object('id', v_id, 'duplicado', false);
end $$;

create or replace function atender_incidencia(p_id uuid, p_resolucion text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(puedo_supervisar(), 'Solo el despachador o el administrador atienden incidencias');
  perform _exigir(length(trim(coalesce(p_resolucion, ''))) > 0, 'Escribe qué se hizo');
  update incidencias set atendida_por = auth.uid(), atendida_en = now(), resolucion = trim(p_resolucion)
   where id = p_id and atendida_en is null;
  perform _exigir(found, 'La incidencia no existe o ya fue atendida');
  perform _auditar('atender_incidencia', 'incidencias', p_id, jsonb_build_object('resolucion', p_resolucion));
  return jsonb_build_object('id', p_id);
end $$;

create view v_incidencias as
select i.id, i.tipo, i.descripcion, i.origen, i.fecha, i.atendida_en, i.resolucion,
       coalesce(u.numero, i.numero) as numero,
       coalesce(e.nombre, i.linea)  as linea,
       u.tipo as tipo_unidad,
       pr.nombre as reportado_por, pa.nombre as atendida_por
  from incidencias i
  left join unidades u  on u.id = i.unidad_id
  left join empresas e  on e.id = u.empresa_id
  left join perfiles pr on pr.id = i.reportado_por
  left join perfiles pa on pa.id = i.atendida_por;
alter view v_incidencias set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 6. Conteo por unidad, con línea, y conteo diario
-- ---------------------------------------------------------------------
alter table conteo_items drop constraint conteo_items_conteo_id_numero_key;
alter table conteo_items add column linea text;
create unique index conteo_items_unidad_uq on conteo_items (conteo_id, unidad_id) where unidad_id is not null;
create unique index conteo_items_extra_uq on conteo_items (conteo_id, upper(numero), coalesce(linea, ''))
  where unidad_id is null;

create or replace function iniciar_conteo()
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  select id into v_id from conteos where cerrado_en is null;
  if v_id is not null then return v_id; end if;
  insert into conteos (iniciado_por) values (auth.uid()) returning id into v_id;
  insert into conteo_items (conteo_id, unidad_id, numero, tipo, linea, en_sistema)
  select v_id, u.id, u.numero, u.tipo, em.nombre, true
    from estado_actual e
    join unidades u on u.id = e.unidad_id
    left join empresas em on em.id = u.empresa_id
   where e.ubicacion <> 'fuera';
  return v_id;
end $$;

create or replace function marcar_conteo_item(p_item uuid, p_encontrada boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  update conteo_items ci set encontrada = p_encontrada, marcado_por = auth.uid(), marcado_en = now()
    from conteos c
   where ci.id = p_item and c.id = ci.conteo_id and c.cerrado_en is null and ci.en_sistema;
  perform _exigir(found, 'El conteo ya está cerrado o la unidad no es parte de él');
end $$;

create or replace function agregar_conteo_extra(p_conteo uuid, p_numero text, p_tipo text, p_linea text)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  perform _exigir(exists (select 1 from conteos where id = p_conteo and cerrado_en is null), 'El conteo ya está cerrado');
  perform _exigir(length(trim(coalesce(p_numero, ''))) > 0, 'Escribe el número');
  insert into conteo_items (conteo_id, numero, tipo, linea, en_sistema, encontrada, marcado_por, marcado_en)
  values (p_conteo, upper(trim(p_numero)), p_tipo::tipo_unidad, nullif(trim(p_linea), ''), false, true, auth.uid(), now())
  on conflict do nothing;
end $$;

insert into configuracion (clave, valor) values ('conteo_diario', '{"activo": true, "hora_limite": "12:00"}')
on conflict (clave) do nothing;

create or replace function guardar_conteo_diario(p_activo boolean, p_hora text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia esta configuración');
  perform _exigir(p_hora ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$', 'Hora no válida (usa HH:MM)');
  update configuracion set valor = jsonb_build_object('activo', p_activo, 'hora_limite', p_hora)
   where clave = 'conteo_diario';
  return jsonb_build_object('activo', p_activo, 'hora_limite', p_hora);
end $$;

-- ¿Ya se hizo el conteo de hoy? (para el aviso del menú)
create or replace function estado_conteo_hoy()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'activo', coalesce((c.valor->>'activo')::boolean, true),
    'hora_limite', coalesce(c.valor->>'hora_limite', '12:00'),
    'hecho', exists (select 1 from conteos k where k.cerrado_en is not null
                      and (k.cerrado_en at time zone 'America/Matamoros')::date = (now() at time zone 'America/Matamoros')::date),
    'abierto', exists (select 1 from conteos k where k.cerrado_en is null),
    'vencido', (now() at time zone 'America/Matamoros')::time > coalesce(c.valor->>'hora_limite', '12:00')::time)
    from configuracion c where c.clave = 'conteo_diario' and mi_rol() is not null
$$;

-- Si pasó la hora límite y no hay conteo de hoy: un aviso por correo al día
create or replace function _aviso_conteo_diario()
returns int language plpgsql security definer set search_path = public as $$
declare
  cfg jsonb := (select valor from configuracion where clave = 'conteo_diario');
  hoy date := (now() at time zone 'America/Matamoros')::date;
begin
  if cfg is null or not coalesce((cfg->>'activo')::boolean, true) then return 0; end if;
  if (now() at time zone 'America/Matamoros')::time <= (cfg->>'hora_limite')::time then return 0; end if;
  if exists (select 1 from conteos k where k.cerrado_en is not null
              and (k.cerrado_en at time zone 'America/Matamoros')::date = hoy) then return 0; end if;
  if exists (select 1 from correos_avisos where tipo = 'conteo_faltante' and referencia->>'fecha' = hoy::text) then return 0; end if;
  insert into correos_avisos (tipo, referencia) values ('conteo_faltante', jsonb_build_object('fecha', hoy, 'hora_limite', cfg->>'hora_limite'));
  return 1;
end $$;

create or replace function _tick_correos(p_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  nuevos int := _inventarios_programados();
  recordatorios int := _recordatorios_pendientes();
  conteo int := _aviso_conteo_diario();
  pendientes int;
begin
  select (select count(*) from correos_inventario where enviado_en is null and intentos < 5)
       + (select count(*) from correos_pendientes where enviado_en is null and intentos < 5)
       + (select count(*) from correos_avisos where enviado_en is null and intentos < 5)
    into pendientes;
  if pendientes > 0 and p_url is not null and to_regproc('net.http_post') is not null then
    perform net.http_post(url := p_url, body := '{}'::jsonb, headers := '{"Content-Type": "application/json"}'::jsonb);
  end if;
  return jsonb_build_object('inventarios_nuevos', nuevos, 'recordatorios', recordatorios,
                            'aviso_conteo', conteo, 'pendientes', pendientes);
end $$;

-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function _obtener_unidad(tipo_unidad, text, uuid), _etiqueta_unidad(uuid),
  _exigir_ubicacion(uuid, tipo_movimiento), _unidad_para_salida(tipo_unidad, text, text),
  _liberar_intercambio_salida(uuid), _registrar_movimiento_base(jsonb), _aviso_conteo_diario(), _tick_correos(text)
  from public, anon, authenticated;
revoke execute on function intercambio_abierto_unidad(uuid), reportar_incidencia(jsonb), atender_incidencia(uuid, text),
  marcar_conteo_item(uuid, boolean), agregar_conteo_extra(uuid, text, text, text), guardar_conteo_diario(boolean, text),
  estado_conteo_hoy()
  from public, anon;
grant execute on function intercambio_abierto_unidad(uuid), reportar_incidencia(jsonb), atender_incidencia(uuid, text),
  marcar_conteo_item(uuid, boolean), agregar_conteo_extra(uuid, text, text, text), guardar_conteo_diario(boolean, text),
  estado_conteo_hoy()
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table incidencias;
  end if;
end $$;
