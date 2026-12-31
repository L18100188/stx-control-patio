-- =====================================================================
-- 3.8.0 · Aviso cuando llega la caja y revisión de documentos en la salida
-- • "Avisarme cuando llegue la caja": al entrar esa caja por caseta, notificación
--   a quien capturó y a los despachadores del área.
-- • Operaciones sube las fotos de los documentos que se le dan al operador
--   (tipo 'salida'). En la salida, caseta las ve y palomea que coincidan
--   cliente, línea de la caja, número de caja y placas.
-- • Si algo no coincide (o no hay fotos) la salida se detiene y se avisa a
--   operaciones, que corrige (caseta vuelve a revisar) o autoriza con motivo.
-- • Se puede apagar con configuracion 'ops_revision_salida' {"activo": false}.
-- =====================================================================

alter table ops_movimientos add column if not exists avisar_caja boolean not null default false;
alter table ops_movimientos add column if not exists caja_llego_en timestamptz;
alter table ops_movimientos add column if not exists revision_salida text
  check (revision_salida in ('ok', 'detenida', 'autorizada'));
alter table ops_movimientos add column if not exists revision_datos jsonb;
alter table ops_movimientos add column if not exists revision_nota text;
alter table ops_movimientos add column if not exists revision_motivo text;
alter table ops_movimientos add column if not exists revision_por uuid references perfiles (id);
alter table ops_movimientos add column if not exists revision_en timestamptz;

-- Documentos de salida
alter table ops_documentos drop constraint if exists ops_documentos_tipo_check;
alter table ops_documentos add constraint ops_documentos_tipo_check
  check (tipo in ('pod', 'carta_porte', 'factura', 'evidencia', 'otro', 'salida'));

alter table ops_historial drop constraint if exists ops_historial_campo_check;
alter table ops_historial add constraint ops_historial_campo_check
  check (campo in ('docs', 'op', 'asignacion', 'marca', 'alta', 'seguimiento', 'oferta', 'hito', 'aduana_mx', 'aduana_us', 'caja', 'revision'));

insert into configuracion (clave, valor) values ('ops_revision_salida', '{"activo": true}') on conflict (clave) do nothing;

-- Caseta puede ver las fotos de los documentos de salida
do $$
begin
  if to_regclass('storage.buckets') is not null
     and not exists (select 1 from pg_policies where schemaname = 'storage' and policyname = 'operaciones_ver_caseta') then
    execute $p$create policy operaciones_ver_caseta on storage.objects for select to authenticated
               using (bucket_id = 'operaciones' and public.mi_rol() in ('caseta', 'admin')
                      and exists (select 1 from public.ops_documentos d where d.ruta = name and d.tipo = 'salida'))$p$;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Notificación a operaciones de un área (y a quien capturó)
-- ---------------------------------------------------------------------
create or replace function _ops_avisar(p_area text, p_usuario uuid, p_titulo text, p_cuerpo text, p_datos jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare u uuid;
begin
  for u in
    select p.id from perfiles p
     where p.activo
       and (p.id = p_usuario
            or p.modulos && array['ops_supervisor', 'ops_manager']
            or ('ops_' || p_area) = any (p.modulos))
  loop
    perform _push(u, null, p_titulo, p_cuerpo, p_datos);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 1. Avisar cuando llegue la caja
-- ---------------------------------------------------------------------
create or replace function ops_guardar_movimiento(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos; v jsonb;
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
  v := _ops_guardar_mov(p);
  -- Las solicitudes de STX llevan cliente (se revisa después: los demás errores tienen prioridad)
  if nullif(p ->> 'id', '') is null and nullif(p ->> 'orden_id', '') is null and _ops_crea_stx()
     and coalesce(p ->> 'tipo', '') not in ('trompo', 'recepcion_externo', 'entrega_externo')
     and coalesce(p ->> 'carga', '') <> 'trompo' then
    perform _exigir(_texto(p, 'cliente') is not null, 'Escribe el cliente');
  end if;
  -- Avisarme cuando llegue la caja (3.8.0)
  if p ? 'avisar_caja' and (v ->> 'id') is not null then
    update ops_movimientos
       set avisar_caja = coalesce((p ->> 'avisar_caja')::boolean, false),
           caja_llego_en = case when coalesce((p ->> 'avisar_caja')::boolean, false) then caja_llego_en end
     where id = (v ->> 'id')::uuid and avisar_caja is distinct from coalesce((p ->> 'avisar_caja')::boolean, false);
  end if;
  return v;
end $$;

create or replace function _ops_caja_llego() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  m   ops_movimientos;
  num text;
begin
  if new.estado <> 'confirmado' or new.caja_id is null or new.tipo_movimiento <> 'entrada'
     or (tg_op = 'UPDATE' and old.estado = 'confirmado') then
    return new;
  end if;
  select upper(trim(numero)) into num from unidades where id = new.caja_id;
  for m in
    select * from ops_movimientos o
     where o.avisar_caja and o.caja_llego_en is null and o.estado_op not in ('entregado', 'cancelado')
       and o.caja_id in (select c.id from unidades c where c.tipo = 'caja' and upper(trim(c.numero)) = num)
  loop
    update ops_movimientos set caja_llego_en = new.fecha_local, actualizado_en = now() where id = m.id;
    insert into ops_historial (mov_id, campo, de, a, nota, por)
    values (m.id, 'caja', null, 'llego', 'La caja llegó a STX (entrada en caseta)', new.registrado_por);
    perform _ops_avisar(m.area, m.creado_por, 'Llegó la caja ' || num,
                        _ops_folio(m.folio) || coalesce(' · ' || m.cliente, '') || ': la caja ya entró a STX',
                        jsonb_build_object('tipo', 'ops_caja', 'pantalla', 'ops_movimiento', 'ops_id', m.id));
  end loop;
  return new;
end $$;

drop trigger if exists ops_caja_llego on movimientos;
create trigger ops_caja_llego after insert or update of estado on movimientos
  for each row execute function _ops_caja_llego();

-- ---------------------------------------------------------------------
-- 2. Revisión de documentos en la salida
-- ---------------------------------------------------------------------
-- ¿Este movimiento pide revisión en la salida? Viajes y cruces que salen de un patio STX.
create or replace function _ops_revision_requerida(m ops_movimientos) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select (valor ->> 'activo')::boolean from configuracion where clave = 'ops_revision_salida'), true)
     and m.tipo in ('viaje_nacional', 'cruce_transfer', 'cruce_b1')
     and m.estado_op not in ('entregado', 'cancelado')
     and exists (select 1 from ops_lugares l where l.id = m.origen_id and l.tipo = 'patio_stx')
$$;

-- El movimiento que se va a poner en camino con la salida de este tracto (igual que _ops_desde_caseta)
create or replace function _ops_mov_de_salida(p_tracto uuid, p_caja uuid) returns ops_movimientos
language sql stable security definer set search_path = public as $$
  select m.* from ops_movimientos m
   where m.unidad_id = p_tracto and m.estado_op = 'asignado'
     and m.fecha between (now() at time zone 'America/Matamoros')::date - 1 and (now() at time zone 'America/Matamoros')::date
     and (m.caja_id is null or p_caja is null or m.caja_id = p_caja)
   order by (m.caja_id is not distinct from p_caja) desc, m.fecha, m.hora_cita nulls last, m.folio
   limit 1
$$;

-- Texto del bloqueo si la salida de este tracto debe esperar la revisión; null si puede salir
create or replace function _ops_salida_detenida(p_tracto uuid, p_caja uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare m ops_movimientos;
begin
  if p_tracto is null then
    return null;
  end if;
  m := _ops_mov_de_salida(p_tracto, p_caja);
  if m.id is null or not _ops_revision_requerida(m) or m.revision_salida in ('ok', 'autorizada') then
    return null;
  end if;
  if m.revision_salida = 'detenida' then
    return 'Salida detenida (' || _ops_folio(m.folio) || '): ' || coalesce(m.revision_nota, 'los documentos no coinciden')
           || '. Operaciones debe corregir o autorizar.';
  end if;
  return 'Falta revisar los documentos del ' || _ops_folio(m.folio)
         || ' (cliente, línea, caja y placas) antes de registrar la salida.';
end $$;

-- Lo que caseta debe comparar
create or replace function _ops_revision_json(m ops_movimientos) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', m.id, 'folio', _ops_folio(m.folio), 'tipo', m.tipo, 'area', m.area, 'sentido', m.sentido,
    'estado', coalesce(m.revision_salida, 'pendiente'),
    'cliente', m.cliente,
    'linea', (select nombre from empresas where id = m.linea_id),
    'caja', c.numero, 'caja_placas', c.placas,
    'tracto', t.numero, 'placas', t.placas,
    'operador', (select nombre from operadores where id = m.operador_id),
    'destino', (select nombre from ops_lugares where id = m.destino_id),
    'datos', m.revision_datos, 'nota', m.revision_nota, 'motivo', m.revision_motivo,
    'revisado_por', (select nombre from perfiles where id = m.revision_por), 'revisado_en', m.revision_en,
    'documentos', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'nombre', d.nombre, 'ruta', d.ruta, 'en', d.en)
                                             order by d.en)
                              from ops_documentos d where d.mov_id = m.id and d.tipo = 'salida'), '[]'::jsonb))
    from (select 1) z
    left join unidades c on c.id = m.caja_id
    left join unidades t on t.id = m.unidad_id
$$;

-- Caseta: revisión para el tracto que va a salir (null si no hace falta)
create or replace function ops_revision_salida(p_tracto uuid, p_caja uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m ops_movimientos;
begin
  perform _exigir(mi_rol() in ('caseta', 'admin') or _ops_veo(), 'No tienes permiso');
  m := _ops_mov_de_salida(p_tracto, p_caja);
  if m.id is null or not _ops_revision_requerida(m) then
    return null;
  end if;
  return _ops_revision_json(m);
end $$;

-- Caseta: salidas del día que piden revisión (para tenerlas a la mano)
create or replace function ops_salidas_por_revisar() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(mi_rol() in ('caseta', 'admin') or _ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(_ops_revision_json(m) order by m.fecha, m.hora_cita nulls last, m.folio)
                     from ops_movimientos m
                    where m.estado_op = 'asignado' and m.unidad_id is not null
                      and m.fecha between (now() at time zone 'America/Matamoros')::date - 1
                                      and (now() at time zone 'America/Matamoros')::date
                      and _ops_revision_requerida(m)), '[]'::jsonb);
end $$;

-- Caseta palomea: p = {cliente, linea, caja, placas: true/false, nota}
create or replace function ops_revisar_salida(p_mov uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m     ops_movimientos;
  falta text[] := '{}';
  docs  int;
  nota  text;
begin
  perform _exigir(mi_rol() in ('caseta', 'admin'), 'Solo caseta revisa los documentos de salida');
  select * into m from ops_movimientos where id = p_mov for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(m.estado_op = 'asignado', 'El movimiento ya no está esperando salida');
  select count(*) into docs from ops_documentos d where d.mov_id = m.id and d.tipo = 'salida';
  if docs = 0 then
    falta := array['sin fotos de documentos'];
  else
    if not coalesce((p ->> 'cliente')::boolean, false) then falta := falta || 'cliente'::text; end if;
    if not coalesce((p ->> 'linea')::boolean, false) then falta := falta || 'línea de la caja'::text; end if;
    if not coalesce((p ->> 'caja')::boolean, false) then falta := falta || 'número de caja'::text; end if;
    if not coalesce((p ->> 'placas')::boolean, false) then falta := falta || 'placas'::text; end if;
  end if;
  nota := case when cardinality(falta) = 0 then _texto(p, 'nota')
               else (case when docs = 0 then 'Operaciones no ha subido las fotos de los documentos'
                          else 'No coincide: ' || array_to_string(falta, ', ') end)
                    || coalesce(' · ' || _texto(p, 'nota'), '') end;
  update ops_movimientos
     set revision_salida = case when cardinality(falta) = 0 then 'ok' else 'detenida' end,
         revision_datos = jsonb_build_object('cliente', (p ->> 'cliente')::boolean, 'linea', (p ->> 'linea')::boolean,
                                             'caja', (p ->> 'caja')::boolean, 'placas', (p ->> 'placas')::boolean),
         revision_nota = nota, revision_motivo = null, revision_por = auth.uid(), revision_en = now(),
         actualizado_en = now()
   where id = m.id;
  insert into ops_historial (mov_id, campo, de, a, nota, por)
  values (m.id, 'revision', m.revision_salida, case when cardinality(falta) = 0 then 'ok' else 'detenida' end,
          coalesce(nota, 'Documentos revisados en caseta: todo coincide'), auth.uid());
  if cardinality(falta) > 0 then
    perform _ops_avisar(m.area, m.creado_por, 'Salida detenida ' || _ops_folio(m.folio),
                        (select numero from unidades where id = m.unidad_id) || ': ' || nota,
                        jsonb_build_object('tipo', 'ops_revision', 'pantalla', 'ops_movimiento', 'ops_id', m.id));
  end if;
  return jsonb_build_object('estado', case when cardinality(falta) = 0 then 'ok' else 'detenida' end, 'nota', nota);
end $$;

-- Operaciones: autorizar con motivo, o pedir que caseta revise de nuevo (ya corrigió o subió las fotos)
create or replace function ops_resolver_salida(p_mov uuid, p_accion text, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_mov for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_opero(m.area) or _ops_superviso() or _ops_comercial(), 'No tienes permiso');
  perform _exigir(p_accion in ('autorizar', 'revisar'), 'Acción no válida');
  perform _exigir(m.estado_op = 'asignado', 'El movimiento ya no está esperando salida');
  if p_accion = 'autorizar' then
    perform _exigir(length(trim(coalesce(p_motivo, ''))) >= 5, 'Escribe el motivo de la autorización');
    update ops_movimientos set revision_salida = 'autorizada', revision_motivo = trim(p_motivo),
           revision_por = auth.uid(), revision_en = now(), actualizado_en = now()
     where id = m.id;
    insert into ops_historial (mov_id, campo, de, a, nota, por)
    values (m.id, 'revision', m.revision_salida, 'autorizada', 'Salida autorizada: ' || trim(p_motivo), auth.uid());
    perform _push(null, array['caseta'], 'Salida autorizada ' || _ops_folio(m.folio),
                  coalesce((select numero from unidades where id = m.unidad_id), '') || ' ya puede salir: ' || trim(p_motivo),
                  jsonb_build_object('tipo', 'ops_revision', 'pantalla', 'revision_salida', 'ops_id', m.id));
  else
    update ops_movimientos set revision_salida = null, revision_datos = null, revision_motivo = null,
           revision_nota = coalesce(nullif(trim(p_motivo), ''), 'Operaciones corrigió: revisa de nuevo'),
           revision_por = auth.uid(), revision_en = now(), actualizado_en = now()
     where id = m.id;
    insert into ops_historial (mov_id, campo, de, a, nota, por)
    values (m.id, 'revision', m.revision_salida, 'pendiente', coalesce(p_motivo, 'Revisar de nuevo'), auth.uid());
    perform _push(null, array['caseta'], 'Revisa de nuevo ' || _ops_folio(m.folio),
                  coalesce((select numero from unidades where id = m.unidad_id), '') || ': operaciones corrigió los documentos',
                  jsonb_build_object('tipo', 'ops_revision', 'pantalla', 'revision_salida', 'ops_id', m.id));
  end if;
end $$;

-- Si operaciones cambia cliente, línea, caja o tracto después de la revisión, caseta revisa de nuevo
create or replace function _ops_revision_reiniciar() returns trigger
language plpgsql as $$
begin
  if old.revision_salida is not null
     and (new.cliente, new.linea_id, new.caja_id, new.unidad_id)
         is distinct from (old.cliente, old.linea_id, old.caja_id, old.unidad_id)
     and new.revision_salida is not distinct from old.revision_salida then
    new.revision_salida := null;
    new.revision_datos := null;
    new.revision_motivo := null;
    new.revision_nota := 'Cambiaron los datos del movimiento: revisa de nuevo';
  end if;
  return new;
end $$;
drop trigger if exists ops_revision_reiniciar on ops_movimientos;
create trigger ops_revision_reiniciar before update of cliente, linea_id, caja_id, unidad_id on ops_movimientos
  for each row execute function _ops_revision_reiniciar();

-- Documentos de salida: los sube operaciones (y servicio a cliente)
create or replace function ops_agregar_documento(p_mov uuid, p_tipo text, p_nombre text, p_ruta text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_mov;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_comercial() or _ops_opero(m.area), 'No tienes permiso');
  perform _exigir(p_tipo in ('pod', 'carta_porte', 'factura', 'evidencia', 'otro', 'salida'), 'Tipo de documento no válido');
  perform _exigir(p_ruta like 'mov/' || p_mov || '/%', 'Ruta no válida');
  insert into ops_documentos (mov_id, tipo, nombre, ruta, por) values (p_mov, p_tipo, coalesce(nullif(trim(p_nombre), ''), p_tipo), p_ruta, auth.uid())
  returning id into v_id;
  if p_tipo = 'pod' and not coalesce(m.pod_recibido, false) then
    update ops_movimientos set pod_recibido = true, pod_en = now(), actualizado_en = now() where id = p_mov;
  end if;
  perform _ops_hist(p_mov, 'marca', null, p_tipo, 'Documento: ' || coalesce(nullif(trim(p_nombre), ''), p_tipo));
  return v_id;
end $$;

-- La salida en caseta se detiene si falta la revisión
create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_nuevo  boolean := v_id is not null and not exists (select 1 from movimientos where id = v_id);
  v_unidad uuid;
  v_motivo text;
  v_taller boolean;
  r        jsonb;
begin
  if v_nuevo and nullif(p->>'linea_id', '') is null and _texto(p, 'linea_nombre') is not null then
    p := p || jsonb_build_object('linea_id', _empresa_por_nombre(p->>'linea_nombre'));
  end if;
  if v_nuevo and nullif(p->>'empresa_id', '') is null and _texto(p, 'empresa_nombre') is not null then
    p := p || jsonb_build_object('empresa_id', _empresa_por_nombre(p->>'empresa_nombre'));
  end if;

  -- Revisión de documentos de operaciones: antes de registrar (la salida pone el movimiento en camino)
  if v_nuevo and p->>'tipo_movimiento' = 'salida' then
    v_unidad := coalesce(nullif(p->>'tractocamion_id', '')::uuid,
                         (select u.id from unidades u where u.tipo = 'tractocamion'
                             and upper(trim(u.numero)) = upper(trim(p->>'tractocamion_numero')) limit 1));
    v_motivo := _ops_salida_detenida(v_unidad,
                  coalesce(nullif(p->>'caja_id', '')::uuid,
                           (select u.id from unidades u where u.tipo = 'caja'
                               and upper(trim(u.numero)) = upper(trim(p->>'caja_numero')) limit 1)));
    if v_motivo is not null then
      raise exception '%', v_motivo using errcode = 'P0001';
    end if;
  end if;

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
  end if;

  v_taller := coalesce((p->>'enviar_taller')::boolean, p->>'tipo_movimiento' = 'entrada');
  if v_taller and p->>'tipo_movimiento' in ('entrada', 'salida')
     and (select estado from movimientos where id = v_id) = 'confirmado' then
    begin
      perform _ot_desde_caseta(v_id);
    exception when others then
      raise warning 'No se pudo abrir la solicitud de OT desde caseta: %', sqlerrm;
    end;
  end if;
  return r;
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
    || jsonb_build_object('avisar_caja', m.avisar_caja, 'caja_llego_en', m.caja_llego_en,
         'caja_en_patio', (select e.ubicacion::text = 'patio' from estado_actual e where e.unidad_id = m.caja_id),
         'revision_salida', m.revision_salida, 'revision_datos', m.revision_datos, 'revision_nota', m.revision_nota,
         'revision_motivo', m.revision_motivo, 'revision_en', m.revision_en,
         'revision_por', (select nombre from perfiles where id = m.revision_por),
         'docs_salida', (select count(*) from ops_documentos d where d.mov_id = m.id and d.tipo = 'salida'),
         'revision_requerida', _ops_revision_requerida(m))
    from (select 1) z
    left join unidades c on c.id = m.caja_id
    left join unidades t on t.id = m.unidad_id
$$;

revoke execute on function _ops_avisar(text, uuid, text, text, jsonb), _ops_caja_llego(), _ops_revision_requerida(ops_movimientos),
  _ops_mov_de_salida(uuid, uuid), _ops_salida_detenida(uuid, uuid), _ops_revision_json(ops_movimientos),
  _ops_revision_reiniciar() from public, anon, authenticated;
revoke execute on function ops_revision_salida(uuid, uuid), ops_salidas_por_revisar(), ops_revisar_salida(uuid, jsonb),
  ops_resolver_salida(uuid, text, text) from public, anon;
grant execute on function ops_revision_salida(uuid, uuid), ops_salidas_por_revisar(), ops_revisar_salida(uuid, jsonb),
  ops_resolver_salida(uuid, text, text) to authenticated;
