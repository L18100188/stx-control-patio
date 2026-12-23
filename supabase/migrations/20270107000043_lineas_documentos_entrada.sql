-- =====================================================================
-- STX Control de Patio — Versión 2.9.0
--
-- 1. Líneas del grupo (STX, MILLENNIAL, JIGSAW): sus unidades son "de casa"
--    (expediente, diésel, OT) aunque las registre caseta.
-- 2. Caseta ⇄ taller para TODAS las unidades: "Enviar a taller" desde Patio
--    y las anomalías de entrada abren una solicitud de OT. Si la unidad es de
--    otra línea, la OT queda como servicio a esa línea.
-- 3. Documentos de operadores por tipo (permisionario, nacional, B1, transfer).
-- 4. Unidades: servicio nacional o B1/transfer, línea y documentos nuevos
--    (aseguranza MX y USA, TAGs).
-- 5. Entrada registrada por taller con fecha (los días cuentan desde ahí).
-- 6. Reporte avanzado: sin datos dudosos y costo por km correcto.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Líneas del grupo
-- ---------------------------------------------------------------------
create or replace function _lineas_grupo() returns uuid[]
language sql stable security definer set search_path = public as $$
  select array(
    select distinct x from (
      select nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid as x
      union all
      select (jsonb_array_elements_text(coalesce(ajustes_taller() -> 'lineas_grupo', '[]'::jsonb)))::uuid
    ) l where x is not null)
$$;

create or replace function _es_linea_grupo(p_empresa uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_empresa is not null and p_empresa = any(_lineas_grupo())
$$;

-- Para las pantallas: líneas del grupo con su nombre
create or replace function lineas_grupo() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre) order by e.nombre), '[]'::jsonb)
    from empresas e where e.id = any(_lineas_grupo()) and mi_rol() is not null
$$;

-- Las líneas del grupo existen como empresas y quedan en ajustes
do $$
declare
  v_ids  uuid[] := '{}';
  v_id   uuid;
  v_stx  uuid;
  r      record;
begin
  for r in select * from (values ('STX', '%STX%'), ('MILLENNIAL', '%MIL%NIAL%'), ('JIGSAW', '%JIGSAW%')) t(nombre, patron) loop
    select id into v_id from empresas where upper(nombre) like r.patron order by activo desc, creado_en limit 1;
    if v_id is null then
      insert into empresas (nombre) values (r.nombre) returning id into v_id;
    end if;
    v_ids := v_ids || v_id;
    if r.nombre = 'STX' then v_stx := v_id; end if;
  end loop;
  insert into configuracion (clave, valor) values ('taller', '{}'::jsonb) on conflict (clave) do nothing;
  update configuracion
     set valor = jsonb_set(
                   case when nullif(valor ->> 'empresa_propia_id', '') is null
                        then jsonb_set(valor, '{empresa_propia_id}', to_jsonb(v_stx)) else valor end,
                   '{lineas_grupo}',
                   case when jsonb_typeof(valor -> 'lineas_grupo') = 'array' then valor -> 'lineas_grupo'
                        else to_jsonb(v_ids) end)
   where clave = 'taller';
end $$;

-- Unidad de una línea del grupo = de casa
create or replace function _unidad_linea_grupo() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not new.propia and _es_linea_grupo(new.empresa_id) then
    new.propia := true;
  end if;
  return new;
end $$;
drop trigger if exists unidad_linea_grupo on unidades;
create trigger unidad_linea_grupo before insert or update of empresa_id on unidades
  for each row execute function _unidad_linea_grupo();

update unidades set propia = true where not propia and empresa_id = any(_lineas_grupo());

-- Al cambiar las líneas en ajustes
create or replace function _linea_propia_unidades() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_linea uuid := nullif(new.valor ->> 'empresa_propia_id', '')::uuid;
begin
  if new.clave <> 'taller' then
    return null;
  end if;
  if v_linea is not null and v_linea is distinct from nullif(old.valor ->> 'empresa_propia_id', '')::uuid then
    update unidades u set empresa_id = v_linea
     where u.propia and u.empresa_id is null
       and not exists (select 1 from unidades o where o.tipo = u.tipo and upper(trim(o.numero)) = upper(trim(u.numero))
                         and o.empresa_id = v_linea);
  end if;
  update unidades set propia = true where not propia and empresa_id = any(_lineas_grupo());
  return null;
end $$;

-- Caseta: una unidad de cualquier línea del grupo se relaciona con la de taller
create or replace function _obtener_unidad(p_tipo tipo_unidad, p_numero text, p_empresa uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(length(trim(coalesce(p_numero, ''))) > 0, 'Falta el número de ' || p_tipo::text);
  select id into v_id from unidades
   where tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero))
     and empresa_id is not distinct from p_empresa;
  if v_id is null and (p_empresa is null or _es_linea_grupo(p_empresa)) then
    select id into v_id from unidades
     where propia and tipo = p_tipo and upper(trim(numero)) = upper(trim(p_numero))
       and (empresa_id is null or _es_linea_grupo(empresa_id))
     order by (empresa_id is null) limit 1;
    if v_id is not null and p_empresa is not null then
      update unidades set empresa_id = p_empresa where id = v_id and empresa_id is null;
    end if;
  end if;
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

-- Ajustes: + líneas del grupo
create or replace function guardar_ajustes_taller(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_actual jsonb := ajustes_taller();
  v_nuevo  jsonb := v_actual;
  k text;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia los ajustes de taller');
  foreach k in array array['monto_autorizacion', 'dias_aviso_gerencia', 'dias_aviso_documentos',
                           'rendimiento_minimo', 'folio_ot_inicial', 'rendimiento_maximo',
                           'diesel_folio_inicial', 'diesel_dias_imagenes', 'dias_fotos_ot'] loop
    if p ? k then
      perform _exigir(jsonb_typeof(p -> k) = 'number' and (p ->> k)::numeric > 0,
                      'El valor de ' || replace(k, '_', ' ') || ' debe ser un número mayor a cero');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  foreach k in array array['tanque_capacidad_l', 'tanque_minimo_l'] loop
    if p ? k then
      perform _exigir(p -> k = 'null'::jsonb or (jsonb_typeof(p -> k) = 'number' and (p ->> k)::numeric > 0),
                      'El valor de ' || replace(k, '_', ' ') || ' debe ser un número mayor a cero');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  perform _exigir(coalesce((v_nuevo ->> 'rendimiento_maximo')::numeric, 99) > coalesce((v_nuevo ->> 'rendimiento_minimo')::numeric, 0),
                  'El rendimiento máximo debe ser mayor al mínimo');
  perform _exigir((v_nuevo ->> 'tanque_minimo_l') is null or (v_nuevo ->> 'tanque_capacidad_l') is null
                  or (v_nuevo ->> 'tanque_minimo_l')::numeric < (v_nuevo ->> 'tanque_capacidad_l')::numeric,
                  'El mínimo del tanque debe ser menor a su capacidad');
  if p ? 'empresa_propia_id' then
    perform _exigir(p -> 'empresa_propia_id' = 'null'::jsonb
                    or exists (select 1 from empresas where id = (p ->> 'empresa_propia_id')::uuid),
                    'La línea seleccionada no existe');
    v_nuevo := jsonb_set(v_nuevo, '{empresa_propia_id}', p -> 'empresa_propia_id');
  end if;
  if p ? 'lineas_grupo' then
    perform _exigir(jsonb_typeof(p -> 'lineas_grupo') = 'array'
                    and not exists (select 1 from jsonb_array_elements_text(p -> 'lineas_grupo') x
                                     where not exists (select 1 from empresas where id::text = x)),
                    'Alguna línea del grupo no existe');
    v_nuevo := jsonb_set(v_nuevo, '{lineas_grupo}', p -> 'lineas_grupo');
  end if;
  update configuracion set valor = v_nuevo where clave = 'taller';
  perform _auditar('ajustes_taller', 'configuracion', null, jsonb_build_object('antes', v_actual, 'despues', v_nuevo));
  return v_nuevo;
end $$;

-- ---------------------------------------------------------------------
-- 2. Caseta ⇄ taller para todas las unidades
-- ---------------------------------------------------------------------
create or replace function _nombre_unidad(p_unidad uuid) returns text
language sql stable security definer set search_path = public as $$
  select u.numero || case when u.propia then '' else ' (' || coalesce(e.nombre, 'otra línea') || ')' end
    from unidades u left join empresas e on e.id = u.empresa_id where u.id = p_unidad
$$;

-- Otra línea: la OT es un servicio a esa línea
create or replace function _cliente_de(p_unidad uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select case when u.propia then null else u.empresa_id end from unidades u where u.id = p_unidad
$$;

create or replace function _bloqueo_salida(p_unidad uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select 'RETENIDA por taller: ' || r.motivo from retenciones_taller r
      where r.unidad_id = p_unidad and r.liberada_en is null),
    (select 'EN TALLER con la ' || _folio_ot(o.folio) || ' abierta' from ordenes_trabajo o
      where o.unidad_id = p_unidad and _ot_abierta(o.estado) and not o.permite_salida
        -- otra línea: solo bloquea cuando taller ya aceptó
        and (o.estado <> 'solicitud' or exists (select 1 from unidades u where u.id = o.unidad_id and u.propia))))
$$;

-- La salida de cualquier unidad revisa el bloqueo (antes solo las de STX).
-- Se revisa ya registrada: si está bloqueada, el error deshace todo.
create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_nuevo  boolean := v_id is not null and not exists (select 1 from movimientos where id = v_id);
  v_unidad uuid;
  v_motivo text;
  r        jsonb;
begin
  r := _registrar_movimiento_v37(p);
  if not v_nuevo or coalesce((r->>'duplicado')::boolean, false) then
    return r;
  end if;

  if p->>'tipo_movimiento' = 'salida' then
    foreach v_unidad in array (select array_remove(array[m.tractocamion_id, m.caja_id], null)
                                 from movimientos m where m.id = v_id) loop
      v_motivo := _bloqueo_salida(v_unidad);
      if v_motivo is not null then
        raise exception 'La unidad % está %. No puede salir hasta que taller, la directora o el administrador la liberen.',
          (select numero from unidades where id = v_unidad), v_motivo using errcode = 'P0001';
      end if;
    end loop;
  elsif p->>'tipo_movimiento' = 'entrada' then
    begin
      perform _ot_desde_caseta(v_id);
    exception when others then
      raise warning 'No se pudo abrir la solicitud de OT desde caseta: %', sqlerrm;
    end;
  end if;
  return r;
end $$;

-- Anomalías al entrar: solicitud de OT para cualquier unidad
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
    continue when exists (select 1 from unidades where id = v_unidad and baja_en is not null);
    v_falla := _fallas_en_caseta(p_mov, v_unidad);
    continue when v_falla is null;
    v_num := _nombre_unidad(v_unidad);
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
      insert into ordenes_trabajo (folio, unidad_id, origen, falla, estado, movimiento_origen_id, cliente_empresa_id)
      values (v_folio, v_unidad, 'caseta', 'Reportado en caseta al entrar: ' || left(v_falla, 1000), 'solicitud', p_mov,
              _cliente_de(v_unidad))
      returning id into v_id;
      insert into ot_historial (ot_id, estado, nota) values (v_id, 'solicitud', 'Solicitud abierta desde caseta');
      perform _push(null, array['taller'], '🔧 Solicitud de OT desde caseta: unidad ' || v_num,
        _folio_ot(v_folio) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Patio: despacho o guardia piden la OT para cualquier unidad
create or replace function solicitar_ot(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_num    text;
  v_ot     ordenes_trabajo;
  v_folio  int;
  v_id     uuid;
  v_falla  text := _texto(p, 'falla');
  v_quien  text := (select nombre from perfiles where id = auth.uid());
begin
  perform _exigir(puedo_supervisar() or puedo_operar() or administro_taller(), 'No tienes permiso para pedir una OT');
  perform _exigir(exists (select 1 from unidades where id = v_unidad and baja_en is null), 'La unidad no existe o está dada de baja');
  perform _exigir(v_falla is not null, 'Describe la falla o lo que necesita la unidad');
  v_num := _nombre_unidad(v_unidad);

  select * into v_ot from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
  if v_ot.id is not null then
    insert into ot_historial (ot_id, estado_anterior, estado, nota)
    values (v_ot.id, v_ot.estado, v_ot.estado, 'Falla reportada por ' || coalesce(v_quien, 'despacho') || ': ' || left(v_falla, 400));
    perform _push(null, array['taller'], 'Falla nueva en la unidad ' || v_num,
      _etiqueta_ot(v_ot.id) || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_ot.id));
    return jsonb_build_object('ot_id', v_ot.id, 'folio_texto', _folio_ot(v_ot.folio), 'nueva', false);
  end if;

  perform pg_advisory_xact_lock(hashtext('folio_ot'));
  select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
    into v_folio from ordenes_trabajo;
  insert into ordenes_trabajo (folio, unidad_id, origen, prioridad, sistema, falla, puede_rodar, estado, cliente_empresa_id)
  values (v_folio, v_unidad, case when puedo_operar() and not puedo_supervisar() then 'caseta' else 'despacho' end,
          coalesce(_texto(p, 'prioridad'), 'normal'), _texto(p, 'sistema'), v_falla,
          (p ->> 'puede_rodar')::boolean, 'solicitud', _cliente_de(v_unidad))
  returning id into v_id;
  insert into ot_historial (ot_id, estado, nota)
  values (v_id, 'solicitud', 'Solicitud de ' || coalesce(v_quien, 'despacho'));
  perform _push(null, array['taller'], '🔧 Solicitud de OT: unidad ' || v_num,
    coalesce(v_quien, 'Despacho') || ': ' || left(v_falla, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
  perform _auditar('solicitar_ot', 'ordenes_trabajo', v_id, p);
  return jsonb_build_object('ot_id', v_id, 'folio_texto', _folio_ot(v_folio), 'nueva', true);
end $$;

-- Mandar a taller a mano ya no existe para nadie fuera de taller
create or replace function registrar_cambio(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_folio int;
begin
  if p ->> 'tipo' = 'cambio_ubicacion' and not administro_taller()
     and not exists (select 1 from movimientos where id = (p ->> 'id')::uuid) then
    if p ->> 'ubicacion_destino' = 'taller' then
      raise exception 'Las unidades pasan a taller con una solicitud de OT: toca «Solicitar OT a taller» y taller la acepta.'
        using errcode = 'P0001';
    end if;
    select folio into v_folio from ordenes_trabajo
     where unidad_id = (p ->> 'unidad_id')::uuid and _ot_abierta(estado) and estado <> 'solicitud';
    if v_folio is not null then
      raise exception 'La unidad tiene la % abierta: regresa al patio cuando taller la libere.', _folio_ot(v_folio)
        using errcode = 'P0001';
    end if;
  end if;
  return _registrar_cambio_v38(p);
end $$;

-- ---------------------------------------------------------------------
-- 3. Operadores: tipo, línea y documentos
-- ---------------------------------------------------------------------
alter table operadores
  add column if not exists tipo_operador      text not null default 'nacional'
    check (tipo_operador in ('permisionario', 'nacional', 'b1', 'transfer')),
  add column if not exists rfc                text,
  add column if not exists direccion          text,
  add column if not exists examen_medico_vence date,
  add column if not exists visa               text,
  add column if not exists visa_vence         date,
  add column if not exists fast               text,
  add column if not exists fast_vence         date,
  add column if not exists gafete_anam        text,
  add column if not exists gafete_anam_vence  date;

create or replace function _estado_vence(p_vence date) returns text
language sql stable security definer set search_path = public as $$
  select case
    when p_vence is null then 'sin_fecha'
    when p_vence < (now() at time zone 'America/Matamoros')::date then 'vencido'
    when p_vence <= (now() at time zone 'America/Matamoros')::date
                    + coalesce((ajustes_taller() ->> 'dias_aviso_documentos')::int, 30) then 'por_vencer'
    else 'vigente' end
$$;

-- Documentos que le tocan al operador según su tipo
create or replace function _documentos_operador(o operadores) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_agg(jsonb_build_object('documento', d.documento, 'numero', d.numero, 'vence', d.vence,
                                      'estado', _estado_vence(d.vence)) order by d.orden)
    from (values (1, 'Licencia', o.licencia, o.licencia_vence, true),
                 (2, 'Examen médico', null, o.examen_medico_vence, true),
                 (3, 'Visa', o.visa, o.visa_vence, o.tipo_operador in ('b1', 'transfer')),
                 (4, 'FAST', o.fast, o.fast_vence, o.tipo_operador in ('b1', 'transfer')),
                 (5, 'Gafete ANAM', o.gafete_anam, o.gafete_anam_vence, o.tipo_operador in ('b1', 'transfer')))
         d(orden, documento, numero, vence, aplica)
   where d.aplica
$$;

create or replace function guardar_operador(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_nombre text := _texto(p, 'nombre');
  v_num    text := upper(_texto(p, 'numero_empleado'));
  v_emp    uuid := nullif(p ->> 'empresa_id', '')::uuid;
  v_tipo   text := coalesce(_texto(p, 'tipo_operador'), 'nacional');
  v_rfc    text := upper(replace(_texto(p, 'rfc'), ' ', ''));
  v_cruza  boolean;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta operadores');
  perform _exigir(v_nombre is not null, 'Escribe el nombre del operador');
  perform _exigir(v_tipo in ('permisionario', 'nacional', 'b1', 'transfer'), 'Elige el tipo de operador');
  perform _exigir(v_num is not null or v_tipo = 'permisionario', 'Escribe el número de empleado');
  perform _exigir(v_num is null or not exists (select 1 from operadores where upper(trim(numero_empleado)) = v_num
                                                 and id is distinct from v_id),
                  'Ya existe un operador con el número de empleado ' || v_num);
  perform _exigir(v_rfc is null or v_rfc ~ '^[A-ZÑ&]{3,4}[0-9]{6}[A-Z0-9]{3}$', 'El RFC no es válido (12 o 13 caracteres)');
  perform _exigir(v_emp is null or _es_linea_grupo(v_emp), 'La línea debe ser una del grupo (STX, MILLENNIAL o JIGSAW)');
  v_cruza := v_tipo in ('b1', 'transfer');
  if v_id is null then
    insert into operadores (nombre, empresa_id, propio, numero_empleado)
    values (v_nombre, coalesce(v_emp, nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid), true, v_num)
    returning id into v_id;
  end if;
  update operadores set
    nombre = v_nombre, numero_empleado = v_num, propio = true,
    empresa_id = coalesce(v_emp, empresa_id, nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid),
    tipo_operador = v_tipo, rfc = v_rfc, direccion = _texto(p, 'direccion'),
    telefono = _texto(p, 'telefono'), licencia = upper(_texto(p, 'licencia')),
    licencia_vence = (p ->> 'licencia_vence')::date,
    examen_medico_vence = (p ->> 'examen_medico_vence')::date,
    visa = case when v_cruza then upper(_texto(p, 'visa')) end,
    visa_vence = case when v_cruza then (p ->> 'visa_vence')::date end,
    fast = case when v_cruza then upper(_texto(p, 'fast')) end,
    fast_vence = case when v_cruza then (p ->> 'fast_vence')::date end,
    gafete_anam = case when v_cruza then upper(_texto(p, 'gafete_anam')) end,
    gafete_anam_vence = case when v_cruza then (p ->> 'gafete_anam_vence')::date end,
    actualizado_en = now()
  where id = v_id;
  perform _exigir(found, 'El operador no existe');
  perform _auditar('guardar_operador', 'operadores', v_id, p);
  return v_id;
end $$;

create or replace view v_operadores_propios as
select o.id, o.nombre, o.numero_empleado, o.telefono, o.licencia, o.licencia_vence,
       o.activo, o.baja_en, o.baja_motivo, e.nombre as empresa,
       case
         when o.licencia_vence is null then 'sin_fecha'
         when o.licencia_vence < (now() at time zone 'America/Matamoros')::date then 'vencida'
         when o.licencia_vence <= (now() at time zone 'America/Matamoros')::date
                         + coalesce((ajustes_taller() ->> 'dias_aviso_documentos')::int, 30) then 'por_vencer'
         else 'vigente'
       end as estado_licencia,
       ul.fecha_local as ultimo_movimiento_fecha,
       ul.numero      as ultima_unidad,
       asg.unidad_id, ua.numero as unidad_asignada, asg.desde as unidad_desde,
       o.tipo_operador, o.empresa_id, o.rfc, o.direccion, o.examen_medico_vence,
       o.visa, o.visa_vence, o.fast, o.fast_vence, o.gafete_anam, o.gafete_anam_vence,
       docs.documentos,
       (select count(*) from jsonb_array_elements(docs.documentos) d where d ->> 'estado' = 'vencido')::int    as documentos_vencidos,
       (select count(*) from jsonb_array_elements(docs.documentos) d where d ->> 'estado' = 'por_vencer')::int as documentos_por_vencer,
       (select count(*) from jsonb_array_elements(docs.documentos) d where d ->> 'estado' = 'sin_fecha')::int  as documentos_sin_fecha
  from operadores o
  left join empresas e on e.id = o.empresa_id
  left join lateral (
    select m.fecha_local, coalesce(t.numero, c.numero) as numero
      from movimientos m
      left join unidades t on t.id = m.tractocamion_id
      left join unidades c on c.id = m.caja_id
     where m.operador_id = o.id and m.estado = 'confirmado'
     order by m.fecha_local desc limit 1
  ) ul on true
  left join asignaciones_operador asg on asg.operador_id = o.id and asg.hasta is null
  left join unidades ua on ua.id = asg.unidad_id
  cross join lateral (select coalesce(_documentos_operador(o), '[]'::jsonb) as documentos) docs
 where o.propio;
alter view v_operadores_propios set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 4. Unidades: servicio, línea y documentos nuevos
-- ---------------------------------------------------------------------
alter table unidades
  add column if not exists servicio text not null default 'nacional' check (servicio in ('nacional', 'b1_transfer'));

alter table unidad_documentos drop constraint if exists unidad_documentos_tipo_check;
alter table unidad_documentos add constraint unidad_documentos_tipo_check
  check (tipo in ('tarjeta_circulacion', 'verificacion_contaminantes', 'verificacion_fisicomecanica',
                  'poliza_seguro', 'permiso_sct', 'seguro_usa', 'tag_puente_colombia', 'tag_laredo_expo',
                  'tag_laredo_impo', 'tag_anam', 'otro'));

-- Documentos obligatorios según el servicio
create or replace function _documentos_requeridos(p_servicio text) returns text[]
language sql immutable as $$
  select case when p_servicio = 'b1_transfer'
              then array['poliza_seguro', 'seguro_usa', 'tag_puente_colombia', 'tag_laredo_expo', 'tag_laredo_impo', 'tag_anam']
              else array['poliza_seguro'] end
$$;

create or replace function guardar_unidad(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id       uuid := (p ->> 'id')::uuid;
  v_tipo     tipo_unidad;
  v_numero   text := upper(_texto(p, 'numero'));
  v_otro     uuid;
  v_emp      uuid := nullif(p ->> 'empresa_id', '')::uuid;
  v_propia   uuid := nullif(ajustes_taller() ->> 'empresa_propia_id', '')::uuid;
  v_servicio text := coalesce(_texto(p, 'servicio'), 'nacional');
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta unidades');
  perform _exigir(v_numero is not null, 'Escribe el número económico');
  begin
    v_tipo := (p ->> 'tipo')::tipo_unidad;
  exception when others then
    v_tipo := null;
  end;
  perform _exigir(v_tipo is not null, 'Indica si es tracto o caja');
  perform _exigir(v_servicio in ('nacional', 'b1_transfer'), 'Elige si es nacional o B1/transfer');
  perform _exigir(v_emp is null or _es_linea_grupo(v_emp), 'La línea debe ser una del grupo (STX, MILLENNIAL o JIGSAW)');

  -- Mismo número en el grupo (o sin línea): es la misma unidad
  select id into v_otro from unidades
   where tipo = v_tipo and upper(trim(numero)) = v_numero and (empresa_id is null or _es_linea_grupo(empresa_id))
   order by propia desc, (empresa_id is not distinct from coalesce(v_emp, v_propia)) desc limit 1;
  if v_id is null then
    v_id := v_otro;
  else
    perform _exigir(exists (select 1 from unidades where id = v_id), 'La unidad no existe');
    perform _exigir(v_otro is null or v_otro = v_id, 'Ya existe otra unidad con el número ' || v_numero);
  end if;

  if v_id is null then
    insert into unidades (tipo, numero, empresa_id, propia)
    values (v_tipo, v_numero, coalesce(v_emp, v_propia), true) returning id into v_id;
  end if;

  update unidades set
    tipo               = v_tipo,
    numero             = v_numero,
    propia             = true,
    empresa_id         = coalesce(v_emp, empresa_id, v_propia),
    servicio           = v_servicio,
    placas             = upper(_texto(p, 'placas')),
    vin                = upper(_texto(p, 'vin')),
    marca              = _texto(p, 'marca'),
    modelo             = _texto(p, 'modelo'),
    anio               = (p ->> 'anio')::int,
    motor              = _texto(p, 'motor'),
    transmision        = _texto(p, 'transmision'),
    capacidad_tanque_l = (p ->> 'capacidad_tanque_l')::numeric,
    fecha_compra       = (p ->> 'fecha_compra')::date,
    notas              = _texto(p, 'notas'),
    km_actual          = coalesce((p ->> 'km_actual')::numeric, km_actual),
    km_actualizado_en  = case when (p ->> 'km_actual') is not null
                                and (p ->> 'km_actual')::numeric is distinct from km_actual
                              then now() else km_actualizado_en end,
    actualizado_en     = now()
  where id = v_id;

  perform _auditar('guardar_unidad', 'unidades', v_id, p);
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe la unidad ' || v_numero || ' en esa línea', errcode = 'P0001';
end $$;

create or replace view v_unidades_propias as
select u.id, u.tipo, u.numero, u.placas, u.vin, u.marca, u.modelo, u.anio, u.motor, u.transmision,
       u.capacidad_tanque_l, u.fecha_compra, u.notas, u.km_actual, u.km_actualizado_en,
       u.baja_en, u.baja_motivo, (u.baja_en is null) as activa,
       coalesce(e.ubicacion::text, 'sin_registro') as ubicacion,
       e.ultima_fecha as ultimo_movimiento_fecha,
       op.nombre as ultimo_operador,
       coalesce(doc.vencidos, 0)   as documentos_vencidos,
       coalesce(doc.por_vencer, 0) as documentos_por_vencer,
       doc.proximo_vence,
       asg.operador_id, oa.nombre as operador_asignado, asg.desde as operador_desde,
       (select _folio_ot(ot.folio) from ordenes_trabajo ot where ot.unidad_id = u.id and _ot_abierta(ot.estado)) as ot_abierta,
       u.servicio, u.empresa_id, li.nombre as linea,
       to_jsonb(array(select r from unnest(_documentos_requeridos(u.servicio)) r
                       where not exists (select 1 from unidad_documentos d where d.unidad_id = u.id and d.tipo = r)))
         as documentos_faltantes
  from unidades u
  left join estado_actual e on e.unidad_id = u.id
  left join empresas li on li.id = u.empresa_id
  left join lateral (
    select o.nombre from movimientos m join operadores o on o.id = m.operador_id
     where u.id in (m.caja_id, m.tractocamion_id) and m.estado = 'confirmado'
     order by m.fecha_local desc limit 1
  ) op on true
  left join lateral (
    select count(*) filter (where estado = 'vencido')::int    as vencidos,
           count(*) filter (where estado = 'por_vencer')::int as por_vencer,
           min(vence) filter (where estado in ('vencido', 'por_vencer', 'vigente')) as proximo_vence
      from v_documentos_unidad d where d.unidad_id = u.id
  ) doc on true
  left join asignaciones_operador asg on asg.unidad_id = u.id and asg.hasta is null
  left join operadores oa on oa.id = asg.operador_id
 where u.propia;
alter view v_unidades_propias set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 5. Entrada registrada por taller: con fecha
-- ---------------------------------------------------------------------
create or replace function entrada_taller(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := coalesce((p ->> 'id')::uuid, gen_random_uuid());
  u        unidades;
  v_conf   text;
  v_cond   condicion_caja;
  v_km     numeric := nullif(p ->> 'km', '')::numeric;
  v_oper   uuid := nullif(p ->> 'operador_id', '')::uuid;
  v_taller boolean := coalesce((p ->> 'en_taller')::boolean, false);
  v_fecha  timestamptz := coalesce(nullif(p ->> 'fecha', '')::timestamptz, now());
  v_folio  int;
  v_ot     uuid;
begin
  perform _exigir(administro_taller(), 'Solo taller registra estas entradas');
  if exists (select 1 from movimientos where id = v_id) then
    return jsonb_build_object('id', v_id, 'duplicado', true);
  end if;
  perform _exigir(v_fecha <= now() + interval '5 minutes', 'La fecha de entrada no puede ser futura');
  perform _exigir(v_fecha >= now() - interval '1 year', 'La fecha de entrada es de hace más de un año');
  select * into u from unidades where id = (p ->> 'unidad_id')::uuid and propia and baja_en is null;
  perform _exigir(u.id is not null, 'Elige una unidad de STX activa');
  v_conf := _conflicto_unidad(u.id, 'entrada', v_fecha);
  perform _exigir(v_conf is null, v_conf);
  if u.tipo = 'caja' then
    begin
      v_cond := (p ->> 'condicion_caja')::condicion_caja;
    exception when others then v_cond := null;
    end;
    perform _exigir(v_cond is not null, 'Indica si la caja viene vacía o cargada');
    perform _exigir(v_cond <> 'cargada' or nullif(p ->> 'cliente_id', '') is not null, 'Elige el cliente de la carga');
  else
    perform _exigir(v_km is null or v_km > 0, 'El kilometraje debe ser mayor a cero');
    v_oper := coalesce(v_oper, _operador_de(u.id));
  end if;
  perform _exigir(not v_taller or _texto(p, 'falla') is not null, 'Describe las fallas con las que entró');

  insert into movimientos (id, tipo_movimiento, tipo_operacion, caja_id, tractocamion_id, operador_id, empresa_id,
                           cliente_id, condicion_caja, observaciones, estado, registrado_por, fecha_local, posicion_patio)
  values (v_id, 'entrada', case when u.tipo = 'caja' then 'caja' else 'trompo' end::tipo_operacion,
          case when u.tipo = 'caja' then u.id end, case when u.tipo = 'tractocamion' then u.id end,
          case when u.tipo = 'tractocamion' then v_oper end, u.empresa_id,
          case when v_cond = 'cargada' then (p ->> 'cliente_id')::uuid end, v_cond,
          'Entrada registrada por taller' || coalesce(': ' || _texto(p, 'observaciones'), ''),
          'confirmado', auth.uid(), v_fecha, _texto(p, 'posicion'));
  perform _aplicar_movimiento(v_id);

  if u.tipo = 'tractocamion' and v_km is not null then
    update unidades set km_actual = v_km, km_actualizado_en = now()
     where id = u.id and (km_actual is null or km_actual < v_km);
  end if;

  if v_taller then
    select id into v_ot from ordenes_trabajo where unidad_id = u.id and _ot_abierta(estado);
    if v_ot is null then
      perform pg_advisory_xact_lock(hashtext('folio_ot'));
      select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
        into v_folio from ordenes_trabajo;
      insert into ordenes_trabajo (folio, unidad_id, km, origen, prioridad, sistema, falla, puede_rodar, estado,
                                   movimiento_origen_id, creado_en)
      values (v_folio, u.id, case when u.tipo = 'tractocamion' then v_km end, 'taller',
              coalesce(_texto(p, 'prioridad'), 'normal'), _texto(p, 'sistema'), _texto(p, 'falla'),
              (p ->> 'puede_rodar')::boolean, 'diagnostico', v_id, v_fecha)
      returning id into v_ot;
      insert into ot_historial (ot_id, estado, nota) values (v_ot, 'diagnostico', 'OT abierta: entró con fallas');
    else
      perform _mover_ubicacion(u.id, 'taller', 'Entra a taller con su OT abierta');
    end if;
  end if;
  perform _auditar('entrada_taller', 'movimientos', v_id, p);
  return jsonb_build_object('id', v_id, 'ot_id', v_ot, 'duplicado', false);
end $$;

-- ---------------------------------------------------------------------
-- 6. Reporte avanzado: se excluyen rellenos dudosos y el costo por km
--    usa solo los km con precio de diésel
-- ---------------------------------------------------------------------
create or replace function reporte_taller_avanzado(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_ini   timestamptz := p_desde::timestamp at time zone 'America/Matamoros';
  v_fin   timestamptz := (p_hasta + 1)::timestamp at time zone 'America/Matamoros';
  v_dias  numeric := greatest(p_hasta - p_desde + 1, 1);
  v_min   numeric := coalesce((ajustes_taller() ->> 'rendimiento_minimo')::numeric, 2.8);
  v_max   numeric := coalesce((ajustes_taller() ->> 'rendimiento_maximo')::numeric, 6);
  v_tract int;
  r       jsonb;
begin
  perform _exigir(administro_taller(), 'Solo taller ve los reportes');
  perform _exigir(p_hasta >= p_desde, 'El rango de fechas no es válido');
  select count(*) into v_tract from unidades where propia and baja_en is null and tipo = 'tractocamion';

  with todas as (
    select c.*, u.numero, (c.km - c.km_anterior) as recorrido
      from diesel_cargas c join unidades u on u.id = c.unidad_id
     where c.anulada_en is null and c.creado_en >= v_ini and c.creado_en < v_fin
  ),
  -- Rendimiento creíble: entre 0.5 km/L y el máximo de ajustes
  cargas as (
    select t.*, (t.rendimiento between 0.5 and v_max) as valida from todas t
  ),
  ots as (
    select o.*, u.numero, u.tipo as unidad_tipo,
           -- días parada dentro del periodo; las que pueden salir no cuentan
           case when o.permite_salida then 0 else
           greatest(0, extract(epoch from (least(coalesce(o.cerrada_en, now()), v_fin)
                                           - greatest(o.creado_en, v_ini))) / 86400.0) end as dias_parada
      from ordenes_trabajo o join unidades u on u.id = o.unidad_id
     where u.propia and o.estado not in ('cancelada', 'rechazada', 'solicitud')
       and o.creado_en < v_fin and coalesce(o.cerrada_en, now()) >= v_ini
  ),
  ots_periodo as (select * from ots where creado_en >= v_ini),
  por_unidad as (
    select c.unidad_id, c.numero,
           count(*) as cargas, round(sum(c.litros), 1) as litros,
           round(sum(c.recorrido) filter (where c.valida)) as km,
           round(sum(c.recorrido) filter (where c.valida) / nullif(sum(c.litros) filter (where c.valida), 0), 2) as rendimiento,
           count(*) filter (where c.rendimiento < v_min) as bajos,
           count(*) filter (where c.rendimiento is not null and not c.valida) as dudosas,
           round(sum(c.litros * c.precio_litro), 2) as costo_diesel,
           round(sum(c.recorrido) filter (where c.valida and c.precio_litro is not null)) as km_con_precio,
           round(sum(c.litros * c.precio_litro) filter (where c.valida), 2) as costo_diesel_km
      from cargas c group by c.unidad_id, c.numero
  ),
  mant_unidad as (
    select unidad_id, numero, unidad_tipo,
           count(*) filter (where creado_en >= v_ini) as ots,
           count(*) filter (where creado_en >= v_ini and tipo = 'correctiva') as fallas,
           count(*) filter (where creado_en >= v_ini and tipo = 'preventiva') as preventivas,
           coalesce(sum(costo_final) filter (where creado_en >= v_ini and estado in ('terminada', 'liberada')), 0) as costo,
           round(sum(dias_parada)::numeric, 1) as dias_parada,
           (array_agg(sistema order by creado_en desc) filter (where sistema is not null))[1] as ultimo_sistema
      from ots group by unidad_id, numero, unidad_tipo
  ),
  meses as (
    select to_char(m, 'YYYY-MM') as mes from generate_series(date_trunc('month', p_desde::timestamp),
                                                            date_trunc('month', p_hasta::timestamp), interval '1 month') m
  ),
  mes_diesel as (
    select to_char(creado_en at time zone 'America/Matamoros', 'YYYY-MM') as mes,
           round(sum(litros), 1) as litros,
           round(sum(recorrido) filter (where valida) / nullif(sum(litros) filter (where valida), 0), 2) as rendimiento,
           round(sum(litros * precio_litro), 2) as costo_diesel,
           round(sum(recorrido) filter (where valida)) as km
      from cargas group by 1
  ),
  mes_mant as (
    select to_char(creado_en at time zone 'America/Matamoros', 'YYYY-MM') as mes,
           count(*) as ots, count(*) filter (where tipo = 'correctiva') as fallas,
           coalesce(sum(costo_final) filter (where estado in ('terminada', 'liberada')), 0) as costo_mant
      from ots_periodo group by 1
  ),
  sistemas as (
    select coalesce(sistema, 'Sin clasificar') as sistema, count(*) as fallas,
           coalesce(sum(costo_final) filter (where estado in ('terminada', 'liberada')), 0) as costo,
           count(distinct unidad_id) as unidades
      from ots_periodo where tipo = 'correctiva' group by 1
  ),
  operadores_r as (
    select coalesce(o.nombre, 'Sin operador') as operador, c.operador_id,
           count(*) as cargas, round(sum(c.litros), 1) as litros,
           round(sum(c.recorrido) filter (where c.valida)) as km,
           round(sum(c.recorrido) filter (where c.valida) / nullif(sum(c.litros) filter (where c.valida), 0), 2) as rendimiento,
           count(*) filter (where c.rendimiento < v_min) as bajos
      from cargas c left join operadores o on o.id = c.operador_id
     group by o.nombre, c.operador_id
  )
  select jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta, 'dias', v_dias, 'rendimiento_minimo', v_min, 'tractos', v_tract,
    'kpis', jsonb_build_object(
      'rendimiento', (select round(sum(recorrido) filter (where valida) / nullif(sum(litros) filter (where valida), 0), 2) from cargas),
      'litros', (select coalesce(round(sum(litros), 1), 0) from cargas),
      'km', (select coalesce(round(sum(recorrido) filter (where valida)), 0) from cargas),
      'costo_diesel', (select coalesce(round(sum(litros * precio_litro), 2), 0) from cargas),
      'costo_km_diesel', (select round(sum(litros * precio_litro) filter (where valida)
                                       / nullif(sum(recorrido) filter (where valida and precio_litro is not null), 0), 2) from cargas),
      'cargas', (select count(*) from cargas),
      'cargas_bajas', (select count(*) from cargas where rendimiento < v_min),
      'cargas_dudosas', (select count(*) from cargas where rendimiento is not null and not valida),
      'cargas_sin_precio', (select count(*) from cargas where precio_litro is null),
      'ots', (select count(*) from ots_periodo),
      'fallas', (select count(*) from ots_periodo where tipo = 'correctiva'),
      'preventivas', (select count(*) from ots_periodo where tipo = 'preventiva'),
      'abiertas', (select count(*) from ordenes_trabajo o join unidades u on u.id = o.unidad_id
                    where u.propia and _ot_abierta(o.estado) and o.estado <> 'solicitud'),
      'costo_mant', (select coalesce(sum(costo_final) filter (where estado in ('terminada', 'liberada')), 0) from ots_periodo),
      'dias_promedio_taller', (select round(avg(extract(epoch from (cerrada_en - creado_en)) / 86400.0)::numeric, 1)
                                 from ots_periodo where cerrada_en is not null and estado in ('terminada', 'liberada')),
      'dias_parada', (select round(coalesce(sum(dias_parada), 0)::numeric, 1) from ots where unidad_tipo = 'tractocamion'),
      'disponibilidad', case when v_tract > 0 then
          greatest(0, least(100, round(100 - 100 * (select coalesce(sum(dias_parada), 0) from ots
                                                     where unidad_tipo = 'tractocamion')::numeric / (v_tract * v_dias), 1))) end,
      'retenciones', (select count(*) from retenciones_taller where creado_en >= v_ini and creado_en < v_fin)),
    'rendimiento_unidades', coalesce((select jsonb_agg(to_jsonb(p) - 'km_con_precio' - 'costo_diesel_km' || jsonb_build_object(
        'costo_km', case when p.km_con_precio > 0 then round(p.costo_diesel_km / p.km_con_precio, 2) end)
        order by p.rendimiento desc nulls last) from por_unidad p), '[]'::jsonb),
    'rendimiento_operadores', coalesce((select jsonb_agg(to_jsonb(x) order by x.rendimiento desc nulls last)
                                          from operadores_r x), '[]'::jsonb),
    'fallas_unidades', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object(
        'dias_entre_fallas', case when m.fallas > 0 then round(v_dias / m.fallas, 1) end,
        'costo_diesel', p.costo_diesel, 'km', p.km,
        'costo_total_km', case when p.km > 0 then round((m.costo + coalesce(p.costo_diesel_km, 0)) / p.km, 2) end)
        order by m.fallas desc, m.costo desc)
        from mant_unidad m left join por_unidad p on p.unidad_id = m.unidad_id), '[]'::jsonb),
    'sin_fallas', coalesce((select jsonb_agg(u.numero order by u.numero) from unidades u
        where u.propia and u.baja_en is null and u.tipo = 'tractocamion'
          and not exists (select 1 from ots_periodo o where o.unidad_id = u.id and o.tipo = 'correctiva')), '[]'::jsonb),
    'sistemas', coalesce((select jsonb_agg(to_jsonb(s) order by s.fallas desc, s.costo desc) from sistemas s), '[]'::jsonb),
    'meses', coalesce((select jsonb_agg(jsonb_build_object(
        'mes', m.mes, 'rendimiento', d.rendimiento, 'litros', coalesce(d.litros, 0), 'km', coalesce(d.km, 0),
        'costo_diesel', coalesce(d.costo_diesel, 0), 'ots', coalesce(t.ots, 0), 'fallas', coalesce(t.fallas, 0),
        'costo_mant', coalesce(t.costo_mant, 0)) order by m.mes)
        from meses m left join mes_diesel d on d.mes = m.mes left join mes_mant t on t.mes = m.mes), '[]'::jsonb)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function _unidad_linea_grupo(), _linea_propia_unidades(), _cliente_de(uuid)
  from public, anon, authenticated;
revoke execute on function _documentos_operador(operadores), _estado_vence(date), _nombre_unidad(uuid),
                           _lineas_grupo(), _es_linea_grupo(uuid) from public, anon;
-- Las vistas llaman a estas funciones con el usuario que consulta
grant execute on function _documentos_operador(operadores), _estado_vence(date), _documentos_requeridos(text)
  to authenticated;
grant execute on function _lineas_grupo(), _es_linea_grupo(uuid), _nombre_unidad(uuid) to authenticated;
revoke execute on function lineas_grupo() from public, anon;
grant execute on function lineas_grupo() to authenticated;
