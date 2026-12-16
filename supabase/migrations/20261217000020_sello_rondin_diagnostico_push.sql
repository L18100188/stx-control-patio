-- =====================================================================
-- STX Control de Patio — Migración 20 (v1.7)
--
-- 1. Caja cargada que entra con un sello que no está ÍNTEGRO (dañado,
--    violado o sin sello): es anomalía y queda en espera de autorización.
-- 2. Rondín de instalaciones (formato STX-FO-014) dentro del conteo de
--    patio: 14 áreas × 4 revisiones. Sin rondín completo no se cierra el
--    conteo.
-- 3. Diagnóstico de notificaciones para la app.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Sello no íntegro = anomalía
-- ---------------------------------------------------------------------
alter table movimientos add column anomalia_sello text;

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
  v_sello_mal text;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar movimientos');
  perform _exigir(v_id is not null, 'El movimiento no tiene id');

  -- Idempotencia: si ya llegó, devolver el resultado original
  select * into v_existente from movimientos where id = v_id;
  if found then
    return jsonb_build_object('id', v_id, 'estado', v_existente.estado, 'motivo_conflicto', v_existente.motivo_conflicto,
                              'motivo_retencion', v_existente.motivo_retencion,
                              'anomalia_sello', v_existente.anomalia_sello, 'duplicado', true);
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

  -- Caja cargada que entra: solo se acepta sin autorización con TODOS los sellos íntegros
  if v_tipo = 'entrada' and v_cond = 'cargada' then
    select string_agg(case s.condicion when 'sin_sello' then 'Sin sello'
                                       when 'danado'    then 'Sello ' || s.numero || ' dañado'
                                       when 'violado'   then 'Sello ' || s.numero || ' violado' end, '; ')
      into v_sello_mal
      from sellos s where s.movimiento_id = v_id and s.condicion <> 'integro';
  end if;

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
                   when v_anomalia or v_retencion is not null or v_sello_mal is not null then 'pendiente_autorizacion'
                   else 'confirmado' end;
  update movimientos set estado = v_estado, motivo_retencion = v_retencion, anomalia_sello = v_sello_mal where id = v_id;

  if v_estado = 'confirmado' then
    perform _aplicar_movimiento(v_id);
  end if;

  perform _auditar('registrar_movimiento', 'movimientos', v_id,
                   jsonb_build_object('estado', v_estado, 'anomalia', v_anomalia, 'sello', v_sello_mal, 'conflicto', v_conflicto));

  return jsonb_build_object('id', v_id, 'estado', v_estado, 'tiene_anomalia', v_anomalia,
                            'motivo_conflicto', v_conflicto, 'motivo_retencion', v_retencion,
                            'anomalia_sello', v_sello_mal, 'duplicado', false);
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
    perform _exigir_ubicacion(m.caja_id, m.tipo_movimiento);
    perform _exigir_ubicacion(m.tractocamion_id, m.tipo_movimiento);
    select coalesce(bool_or(tiene_anomalia), false) into v_anom from inspecciones where movimiento_id = m.id;
    v_estado := case when v_anom or m.motivo_retencion is not null or m.anomalia_sello is not null
                     then 'pendiente_autorizacion' else 'confirmado' end;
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

-- Pendientes y pase muestran el problema del sello (columna nueva al final)
create or replace view v_pendientes as
select m.id, m.estado, m.tipo_movimiento, m.tipo_operacion,
       cj.numero as caja, tr.numero as tractocamion,
       m.motivo_conflicto, m.fecha_local, p.nombre as registrado_por,
       exists (select 1 from inspecciones i where i.movimiento_id = m.id and i.tiene_anomalia) as tiene_anomalia,
       m.motivo_retencion,
       m.anomalia_sello
  from movimientos m
  left join unidades cj on cj.id = m.caja_id
  left join unidades tr on tr.id = m.tractocamion_id
  left join perfiles p  on p.id = m.registrado_por
 where m.estado in ('pendiente_autorizacion', 'conflicto');
alter view v_pendientes set (security_invoker = true);

create or replace function pase_movimiento(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', m.id, 'tipo_movimiento', m.tipo_movimiento, 'tipo_operacion', m.tipo_operacion, 'estado', m.estado,
    'caja', cj.numero, 'tractocamion', tr.numero, 'condicion', m.condicion_caja,
    'operador', coalesce(op.nombre, fo.nombre), 'empresa', em.nombre,
    'fecha', m.fecha_local, 'registro', pr.nombre,
    'motivo_retencion', m.motivo_retencion, 'motivo_conflicto', m.motivo_conflicto,
    'anomalia_sello', m.anomalia_sello,
    'tiene_anomalia', exists (select 1 from inspecciones i where i.movimiento_id = m.id and i.tiene_anomalia),
    'decision', au.decision, 'decidio', pa.nombre, 'motivo_decision', au.motivo, 'fecha_decision', au.fecha,
    'folio_intercambio', it.folio)
    from movimientos m
    left join unidades cj on cj.id = m.caja_id
    left join unidades tr on tr.id = m.tractocamion_id
    left join operadores op on op.id = m.operador_id
    left join firmas fo on fo.movimiento_id = m.id and fo.firmante = 'operador'
    left join empresas em on em.id = m.empresa_id
    left join perfiles pr on pr.id = m.registrado_por
    left join autorizaciones au on au.movimiento_id = m.id
    left join perfiles pa on pa.id = au.autorizado_por
    left join intercambios it on m.id in (it.entrada_movimiento_id, it.salida_movimiento_id)
   where m.id = p_id and mi_rol() is not null
$$;

-- ---------------------------------------------------------------------
-- 2. Rondín de instalaciones (STX-FO-014 · Criterio 2-OEA, 9-CTPAT)
-- ---------------------------------------------------------------------
create table rondin_areas (
  id     int primary key,
  orden  int  not null,
  nombre text not null,
  activa boolean not null default true
);
alter table rondin_areas enable row level security;
create policy lectura_usuarios_activos on rondin_areas for select to authenticated using (mi_rol() is not null);
revoke all on rondin_areas from anon;

insert into rondin_areas (id, orden, nombre) values
  (1, 1, 'Portón'),
  (2, 2, 'Entrada'),
  (3, 3, 'Barda lado sur'),
  (4, 4, 'Barda lado oeste'),
  (5, 5, 'Barda lado norte'),
  (6, 6, 'Barda lado este'),
  (7, 7, 'Oficina'),
  (8, 8, 'Bodega'),
  (9, 9, 'Taller'),
  (10, 10, 'Área de descanso de operadores'),
  (11, 11, 'Estacionamiento de cajas 1'),
  (12, 12, 'Crossdock'),
  (13, 13, 'Estacionamiento de cajas 2'),
  (14, 14, 'Caseta')
on conflict (id) do nothing;

create table conteo_rondin (
  conteo_id    uuid not null references conteos (id),
  area_id      int  not null references rondin_areas (id),
  area         text not null,                 -- nombre al momento del rondín
  buen_estado  boolean not null,
  iluminacion  boolean not null,
  camara       boolean not null,
  limpia       boolean not null,
  comentario   text,
  marcado_por  uuid not null references perfiles (id),
  marcado_en   timestamptz not null default now(),
  primary key (conteo_id, area_id),
  constraint rondin_falla_con_comentario check (
    (buen_estado and iluminacion and camara and limpia) or length(trim(coalesce(comentario, ''))) > 0)
);
alter table conteo_rondin enable row level security;
create policy lectura_usuarios_activos on conteo_rondin for select to authenticated using (mi_rol() is not null);
revoke all on conteo_rondin from anon;

create or replace function marcar_rondin(p_conteo uuid, p_area int, p_buen_estado boolean, p_iluminacion boolean,
                                         p_camara boolean, p_limpia boolean, p_comentario text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_area rondin_areas;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  perform _exigir(exists (select 1 from conteos where id = p_conteo and cerrado_en is null), 'El conteo ya está cerrado');
  select * into v_area from rondin_areas where id = p_area and activa;
  perform _exigir(v_area.id is not null, 'Área no válida');
  perform _exigir(num_nulls(p_buen_estado, p_iluminacion, p_camara, p_limpia) = 0, 'Marca las 4 revisiones del área');
  perform _exigir((p_buen_estado and p_iluminacion and p_camara and p_limpia)
                  or length(trim(coalesce(p_comentario, ''))) > 0,
                  format('%s: escribe qué está mal', v_area.nombre));
  insert into conteo_rondin (conteo_id, area_id, area, buen_estado, iluminacion, camara, limpia, comentario, marcado_por)
  values (p_conteo, p_area, v_area.nombre, p_buen_estado, p_iluminacion, p_camara, p_limpia,
          nullif(trim(p_comentario), ''), auth.uid())
  on conflict (conteo_id, area_id) do update
    set buen_estado = excluded.buen_estado, iluminacion = excluded.iluminacion, camara = excluded.camara,
        limpia = excluded.limpia, comentario = excluded.comentario, marcado_por = excluded.marcado_por,
        marcado_en = now();
end $$;

-- Cerrar el conteo ahora exige el rondín completo
create or replace function cerrar_conteo(p_conteo uuid, p_notas text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  faltan int;
  no_encontradas int;
  sin_registro int;
  areas_faltan int;
  fallas int;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no puede hacer conteos');
  select count(*) filter (where encontrada is null),
         count(*) filter (where en_sistema and encontrada = false),
         count(*) filter (where not en_sistema)
    into faltan, no_encontradas, sin_registro
    from conteo_items where conteo_id = p_conteo;
  perform _exigir(faltan = 0, format('Faltan %s unidades por revisar', faltan));
  select count(*) into areas_faltan
    from rondin_areas a
   where a.activa and not exists (select 1 from conteo_rondin r where r.conteo_id = p_conteo and r.area_id = a.id);
  perform _exigir(areas_faltan = 0, format('Faltan %s áreas del rondín de instalaciones', areas_faltan));
  select count(*) into fallas from conteo_rondin
   where conteo_id = p_conteo and not (buen_estado and iluminacion and camara and limpia);

  update conteos set cerrado_por = auth.uid(), cerrado_en = now(), notas = nullif(trim(p_notas), '')
   where id = p_conteo and cerrado_en is null;
  perform _exigir(found, 'El conteo ya estaba cerrado');
  insert into correos_avisos (tipo, referencia) values ('conteo', jsonb_build_object('conteo_id', p_conteo));
  perform _auditar('cerrar_conteo', 'conteos', p_conteo,
                   jsonb_build_object('no_encontradas', no_encontradas, 'sin_registro', sin_registro, 'rondin_fallas', fallas));
  return jsonb_build_object('no_encontradas', no_encontradas, 'sin_registro', sin_registro, 'rondin_fallas', fallas);
end $$;

-- Resumen de conteos con el rondín (columnas nuevas al final)
create or replace view v_conteos as
select c.id, c.iniciado_en, c.cerrado_en, c.notas,
       pi.nombre as iniciado_por, pc.nombre as cerrado_por,
       count(i.*) filter (where i.en_sistema)                             as en_sistema,
       count(i.*) filter (where i.en_sistema and i.encontrada)            as encontradas,
       count(i.*) filter (where i.en_sistema and i.encontrada = false)    as no_encontradas,
       count(i.*) filter (where not i.en_sistema)                         as sin_registro,
       count(i.*) filter (where i.encontrada is null)                     as por_revisar,
       (select count(*) from conteo_rondin r where r.conteo_id = c.id)    as rondin_revisadas,
       (select count(*) from conteo_rondin r where r.conteo_id = c.id
          and not (r.buen_estado and r.iluminacion and r.camara and r.limpia)) as rondin_fallas
  from conteos c
  left join conteo_items i on i.conteo_id = c.id
  left join perfiles pi on pi.id = c.iniciado_por
  left join perfiles pc on pc.id = c.cerrado_por
 group by c.id, pi.nombre, pc.nombre;
alter view v_conteos set (security_invoker = true);

-- ---------------------------------------------------------------------
-- 3. Diagnóstico de notificaciones (para el usuario que pregunta)
-- ---------------------------------------------------------------------
create or replace function estado_push()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'activo', coalesce((select (valor->>'activo')::boolean from configuracion where clave = 'push'), true),
    'telefonos', (select count(*) from push_tokens where usuario_id = auth.uid()),
    'servidor_listo', exists (select 1 from ajustes_servidor where clave = 'url_funcion'),
    'ultimos', coalesce((
      select jsonb_agg(x order by x.creado_en desc) from (
        select c.titulo, c.creado_en, c.enviado_en, c.intentos, c.ultimo_error
          from push_cola c
         where c.usuario_id = auth.uid()
            or (c.roles is not null and (select rol::text from perfiles where id = auth.uid()) = any (c.roles))
         order by c.creado_en desc
         limit 5) x), '[]'))
   where mi_rol() is not null
$$;

-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function _registrar_movimiento_base(jsonb) from public, anon, authenticated;
revoke execute on function marcar_rondin(uuid, int, boolean, boolean, boolean, boolean, text), estado_push()
  from public, anon;
grant execute on function marcar_rondin(uuid, int, boolean, boolean, boolean, boolean, text), estado_push()
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table conteo_rondin;
  end if;
end $$;
