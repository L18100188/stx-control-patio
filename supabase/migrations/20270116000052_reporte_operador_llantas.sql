-- =====================================================================
-- 2.17.0 · Reporte de falla del operador (sin cuenta) y revisión de llantas
--
--  A. Reporte de falla del operador
--   * Link público de la app web (?reportar) o botón en el inicio de sesión.
--     Sin usuario ni contraseña.
--   * Solo para unidades que están en el patio STX (o en taller).
--   * Se identifica con nombre y teléfono; si el teléfono es de un operador
--     dado de alta, sale como registrado.
--   * Crea una solicitud de OT (origen 'operador'); si la unidad ya tiene
--     OT abierta, se agrega a esa OT. Aviso a taller.
--   * Límites: 3 por unidad por hora, 6 por teléfono por día, 40 al día.
--   * Taller puede apagar los reportes en línea.
--
--  B. Revisión de llantas (dentro de Preventivo)
--   * Servicio "Revisión de llantas" cada 30 días para tractos y cajas.
--   * Se registra por eje: bien, regular o cambiar (presión y dibujo
--     opcionales). Lo marcado "cambiar" puede abrir una OT.
--   * Sin control de cada llanta por número de serie.
-- =====================================================================

-- ---------------------------------------------------------------------
-- A. Reporte de falla del operador
-- ---------------------------------------------------------------------
create table if not exists reportes_operador (
  id           uuid primary key default gen_random_uuid(),
  unidad_id    uuid not null references unidades (id),
  ot_id        uuid references ordenes_trabajo (id),
  nueva_ot     boolean not null default true,
  nombre       text not null,
  telefono     text not null,
  operador_id  uuid references operadores (id),
  sistema      text,
  falla        text not null,
  puede_rodar  boolean,
  fotos        int not null default 0,
  creado_en    timestamptz not null default now()
);
create index if not exists reportes_operador_unidad on reportes_operador (unidad_id, creado_en desc);
create index if not exists reportes_operador_tel on reportes_operador (telefono, creado_en desc);
alter table reportes_operador enable row level security;
drop policy if exists lectura_taller on reportes_operador;
create policy lectura_taller on reportes_operador for select to authenticated using (administro_taller());

create or replace function _solo_digitos(p text) returns text
language sql immutable as $$ select right(regexp_replace(coalesce(p, ''), '\D', '', 'g'), 10) $$;

-- ¿Están abiertos los reportes en línea?
create or replace function reportes_operador_activo() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((ajustes_taller() ->> 'reportes_operador')::boolean, true)
$$;

create or replace function activar_reportes_operador(p_activo boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  update configuracion set valor = jsonb_set(coalesce(valor, '{}'::jsonb), '{reportes_operador}', to_jsonb(coalesce(p_activo, true)))
   where clave = 'taller';
  perform _auditar('activar_reportes_operador', 'configuracion', null, jsonb_build_object('activo', p_activo));
end $$;

-- p: tipo ('tractocamion'|'caja'), numero, nombre, telefono, sistema, falla, puede_rodar, fotos[] (rutas reportes/...)
create or replace function reportar_falla(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_tipo   text := p ->> 'tipo';
  v_num    text := upper(trim(coalesce(p ->> 'numero', '')));
  v_nombre text := _texto(p, 'nombre');
  v_tel    text := _solo_digitos(p ->> 'telefono');
  v_falla  text := _texto(p, 'falla');
  v_sist   text := _texto(p, 'sistema');
  v_unidad uuid;
  v_op     operadores;
  v_ot     ordenes_trabajo;
  v_id     uuid;
  v_folio  int;
  v_aut    uuid;
  v_quien  text;
  v_texto  text;
  v_fotos  text[] := '{}';
  v_f      text;
  v_nueva  boolean := true;
begin
  perform _exigir(reportes_operador_activo(), 'Por ahora los reportes en línea están apagados. Avisa en despacho.');
  perform _exigir(v_tipo in ('tractocamion', 'caja'), 'Elige si es tracto o caja');
  perform _exigir(length(v_num) > 0, 'Escribe el número de la unidad');
  perform _exigir(length(coalesce(v_nombre, '')) >= 3, 'Escribe tu nombre');
  perform _exigir(length(v_tel) = 10, 'Escribe tu teléfono a 10 dígitos');
  perform _exigir(length(coalesce(v_falla, '')) >= 5, 'Describe la falla');
  perform _exigir(length(v_falla) <= 1000 and length(v_nombre) <= 80, 'El texto es muy largo');

  -- La unidad debe estar en el patio STX (o en taller)
  select u.id into v_unidad
    from unidades u join estado_actual e on e.unidad_id = u.id
   where u.tipo = v_tipo::tipo_unidad and upper(trim(u.numero)) = v_num and u.baja_en is null
     and e.ubicacion <> 'fuera'
   order by u.propia desc
   limit 1;
  perform _exigir(v_unidad is not null,
    'La ' || case v_tipo when 'caja' then 'caja ' else 'unidad ' end || v_num
    || ' no está en el patio STX. El reporte se hace con la unidad en el patio; si estás en otro lugar, llama a despacho.');

  -- Límites contra abuso
  perform _exigir((select count(*) from reportes_operador where unidad_id = v_unidad and creado_en > now() - interval '1 hour') < 3,
                  'Esta unidad ya se reportó hace poco. Si es otra falla, avisa en despacho.');
  perform _exigir((select count(*) from reportes_operador where telefono = v_tel and creado_en > now() - interval '1 day') < 6,
                  'Ya enviaste varios reportes hoy. Avisa en despacho.');
  perform _exigir((select count(*) from reportes_operador where creado_en > now() - interval '1 day') < 40,
                  'Por hoy ya no se reciben más reportes en línea. Avisa en despacho.');

  -- Fotos: hasta 3, ya subidas a reportes/
  if jsonb_typeof(p -> 'fotos') = 'array' then
    perform _exigir(jsonb_array_length(p -> 'fotos') <= 3, 'Máximo 3 fotos');
    for v_f in select jsonb_array_elements_text(p -> 'fotos') loop
      perform _exigir(v_f ~ '^reportes/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$', 'Foto no válida');
      v_fotos := v_fotos || v_f;
    end loop;
  end if;

  -- ¿Es un operador registrado?
  select * into v_op from operadores where activo and _solo_digitos(telefono) = v_tel limit 1;
  v_quien := v_nombre || ' (tel. ' || v_tel || ', '
             || case when v_op.id is null then 'no registrado'
                     else 'operador registrado' || case when upper(v_op.nombre) <> upper(v_nombre) then ': ' || v_op.nombre else '' end
                end || ')';
  v_texto := coalesce('[' || v_sist || '] ', '') || v_falla;

  select * into v_ot from ordenes_trabajo where unidad_id = v_unidad and _ot_abierta(estado);
  if v_ot.id is not null then
    v_nueva := false;
    v_id := v_ot.id;
    insert into ot_historial (ot_id, estado_anterior, estado, nota)
    values (v_ot.id, v_ot.estado, v_ot.estado, 'Falla reportada por el operador ' || v_quien || ': ' || left(v_texto, 600)
            || case when (p ->> 'puede_rodar')::boolean is false then '. NO PUEDE RODAR' else '' end);
    v_folio := v_ot.folio;
  else
    v_aut := _autoriza_para(_linea_viaje(v_unidad), v_unidad);
    perform pg_advisory_xact_lock(hashtext('folio_ot'));
    select greatest(coalesce(max(folio), 0) + 1, coalesce((ajustes_taller() ->> 'folio_ot_inicial')::int, 1))
      into v_folio from ordenes_trabajo;
    insert into ordenes_trabajo (folio, unidad_id, origen, prioridad, sistema, falla, puede_rodar, estado,
                                 cliente_empresa_id, autoriza_empresa_id)
    values (v_folio, v_unidad, 'operador', case when (p ->> 'puede_rodar')::boolean is false then 'urgente' else 'normal' end,
            v_sist, v_falla || E'\n— Reportó: ' || v_quien, (p ->> 'puede_rodar')::boolean, 'solicitud', v_aut, v_aut)
    returning id into v_id;
    insert into ot_historial (ot_id, estado, nota)
    values (v_id, 'solicitud', 'Solicitud del operador ' || v_quien || ' desde el link de reportes'
            || coalesce('. La reparación la autoriza ' || (select nombre from empresas where id = v_aut), ''));
  end if;

  foreach v_f in array v_fotos loop
    insert into ot_documentos (ot_id, tipo, momento, archivo, archivo_tipo, nota)
    values (v_id, 'foto', 'antes', v_f, 'image/jpeg', 'Foto del operador ' || v_nombre);
  end loop;

  insert into reportes_operador (unidad_id, ot_id, nueva_ot, nombre, telefono, operador_id, sistema, falla, puede_rodar, fotos)
  values (v_unidad, v_id, v_nueva, v_nombre, v_tel, v_op.id, v_sist, v_falla, (p ->> 'puede_rodar')::boolean,
          coalesce(array_length(v_fotos, 1), 0));

  perform _push(null, array['taller'],
    case when (p ->> 'puede_rodar')::boolean is false then '🚨 ' else '🔧 ' end || 'Falla reportada por operador: '
      || case v_tipo when 'caja' then 'caja ' else 'unidad ' end || _nombre_unidad(v_unidad),
    v_nombre || ': ' || left(v_texto, 120), jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
  perform _auditar('reportar_falla', 'ordenes_trabajo', v_id, p - 'fotos');
  return jsonb_build_object('folio_texto', _folio_ot(v_folio), 'nueva', v_nueva);
end $$;

revoke execute on function reportar_falla(jsonb), reportes_operador_activo() from public;
grant execute on function reportar_falla(jsonb), reportes_operador_activo() to anon, authenticated;
revoke execute on function activar_reportes_operador(boolean) from public, anon;
grant execute on function activar_reportes_operador(boolean) to authenticated;

-- Fotos del operador: cualquiera puede subir a reportes/ (solo imágenes, 5 MB, bucket privado);
-- verlas es solo para taller (política taller_ver).
do $$
begin
  if to_regclass('storage.objects') is not null then
    execute 'drop policy if exists reportes_subir on storage.objects';
    execute $p$create policy reportes_subir on storage.objects for insert to anon, authenticated
               with check (bucket_id = 'taller' and name ~ '^reportes/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$')$p$;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- B. Revisión de llantas
-- ---------------------------------------------------------------------
alter table servicios_preventivos add column if not exists clave text;

insert into servicios_preventivos (nombre, tipo_unidad, cada_km, cada_dias, sistema, tareas, orden, clave)
select 'Revisión de llantas', t::tipo_unidad, null, 30, 'Llantas',
       array['Revisar presión, dibujo y daños de cada eje'], 0, 'revision_llantas'
  from unnest(array['tractocamion', 'caja']) t
 where not exists (select 1 from servicios_preventivos s where s.tipo_unidad = t::tipo_unidad and upper(s.nombre) = 'REVISIÓN DE LLANTAS');
update servicios_preventivos set clave = 'revision_llantas' where upper(nombre) = 'REVISIÓN DE LLANTAS' and clave is null;

create table if not exists revisiones_llantas (
  id             uuid primary key default gen_random_uuid(),
  unidad_id      uuid not null references unidades (id) on delete cascade,
  fecha          date not null default (now() at time zone 'America/Matamoros')::date,
  km             numeric check (km is null or km >= 0),
  ejes           jsonb not null,           -- [{eje, estado: bien|regular|cambiar, presion, profundidad}]
  nota           text,
  ot_id          uuid references ordenes_trabajo (id),
  registrado_por uuid references perfiles (id) default auth.uid(),
  creado_en      timestamptz not null default now()
);
create index if not exists revisiones_llantas_unidad on revisiones_llantas (unidad_id, fecha desc);
alter table revisiones_llantas enable row level security;
drop policy if exists lectura_taller on revisiones_llantas;
create policy lectura_taller on revisiones_llantas for select to authenticated using (tengo_modulo('taller'));

-- p: unidad_id, km, ejes[], nota, crear_ot (boolean)
create or replace function registrar_revision_llantas(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  u        unidades;
  e        jsonb;
  v_id     uuid;
  v_ot     uuid;
  v_ot_ab  uuid;
  v_km     numeric := nullif(p ->> 'km', '')::numeric;
  v_cambiar text[] := '{}';
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  select * into u from unidades where id = (p ->> 'unidad_id')::uuid and propia and baja_en is null;
  perform _exigir(u.id is not null, 'Elige una unidad de STX activa');
  perform _exigir(jsonb_typeof(p -> 'ejes') = 'array' and jsonb_array_length(p -> 'ejes') > 0, 'Marca cómo está cada eje');
  for e in select * from jsonb_array_elements(p -> 'ejes') loop
    perform _exigir(nullif(trim(coalesce(e ->> 'eje', '')), '') is not null, 'Falta el nombre del eje');
    perform _exigir(e ->> 'estado' in ('bien', 'regular', 'cambiar'), 'Marca ' || (e ->> 'eje') || ': bien, regular o cambiar');
    perform _exigir((e ->> 'presion') is null or (e ->> 'presion')::numeric between 0 and 200, 'Presión no válida en ' || (e ->> 'eje'));
    perform _exigir((e ->> 'profundidad') is null or (e ->> 'profundidad')::numeric between 0 and 40, 'Dibujo no válido en ' || (e ->> 'eje'));
    if e ->> 'estado' = 'cambiar' then
      v_cambiar := v_cambiar || (e ->> 'eje');
    end if;
  end loop;
  perform _exigir(u.tipo = 'tractocamion' or v_km is null, 'Las cajas no llevan km');

  insert into revisiones_llantas (unidad_id, km, ejes, nota)
  values (u.id, v_km, p -> 'ejes', _texto(p, 'nota'))
  returning id into v_id;

  -- Cuenta como el servicio "Revisión de llantas" hecho hoy
  insert into preventivo_unidad (unidad_id, servicio_id, ultimo_km, ultima_fecha, aplica)
  select u.id, s.id, null, (now() at time zone 'America/Matamoros')::date, true
    from servicios_preventivos s where s.clave = 'revision_llantas' and s.tipo_unidad = u.tipo
  on conflict (unidad_id, servicio_id) do update
     set ultima_fecha = excluded.ultima_fecha, aplica = true, avisado_en = null,
         actualizado_por = auth.uid(), actualizado_en = now();

  if v_km is not null then
    update unidades set km_actual = v_km, km_actualizado_en = now() where id = u.id and (km_actual is null or km_actual < v_km);
  end if;

  -- Lo que hay que cambiar, a una OT
  if coalesce((p ->> 'crear_ot')::boolean, false) and array_length(v_cambiar, 1) > 0 then
    select id into v_ot_ab from ordenes_trabajo where unidad_id = u.id and _ot_abierta(estado) and estado <> 'terminada' limit 1;
    if v_ot_ab is not null then
      v_ot := v_ot_ab;
    else
      perform _exigir(not exists (select 1 from ordenes_trabajo where unidad_id = u.id and _ot_abierta(estado)),
                      'La unidad tiene una OT terminada sin liberar: libérala antes de abrir otra');
      v_ot := crear_ot(jsonb_build_object('unidad_id', u.id, 'km', v_km, 'sistema', 'Llantas',
                                          'falla', 'Revisión de llantas: cambiar ' || array_to_string(v_cambiar, ', ')));
    end if;
    for e in select to_jsonb(x) from unnest(v_cambiar) x loop
      perform agregar_tarea(jsonb_build_object('ot_id', v_ot, 'descripcion', 'Cambiar llantas: ' || (e #>> '{}')));
    end loop;
    update revisiones_llantas set ot_id = v_ot where id = v_id;
  end if;

  perform _auditar('registrar_revision_llantas', 'revisiones_llantas', v_id, p);
  return jsonb_build_object('id', v_id, 'ot_id', v_ot,
                            'folio_texto', (select _folio_ot(folio) from ordenes_trabajo where id = v_ot));
end $$;

create or replace function revisiones_llantas_de(p_unidad uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when _veo_panel_taller() then coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'fecha', r.fecha, 'km', r.km, 'ejes', r.ejes, 'nota', r.nota,
                                        'ot_id', r.ot_id, 'ot', _folio_ot(o.folio), 'registro', pf.nombre)
                     order by r.fecha desc, r.creado_en desc)
      from (select * from revisiones_llantas where unidad_id = p_unidad order by fecha desc, creado_en desc limit 20) r
      left join ordenes_trabajo o on o.id = r.ot_id
      left join perfiles pf on pf.id = r.registrado_por), '[]'::jsonb) end
$$;

-- Preventivo de la unidad: cuál servicio es la revisión de llantas y las últimas revisiones
do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('preventivo_de_unidad(uuid)'::regprocedure) into v_def;
  if position('revisiones_llantas' in v_def) = 0 then
    v_nuevo := replace(v_def, '''historial'', coalesce((select jsonb_agg(jsonb_build_object(',
      '''llantas_servicio_id'', (select s.id from servicios_preventivos s join unidades u on u.tipo = s.tipo_unidad
                                  where u.id = p_unidad and s.clave = ''revision_llantas'' limit 1),
    ''revisiones_llantas'', revisiones_llantas_de(p_unidad),
    ''historial'', coalesce((select jsonb_agg(jsonb_build_object(');
    if v_nuevo = v_def then
      raise exception 'No se pudo actualizar preventivo_de_unidad';
    end if;
    execute v_nuevo;
  end if;
end $$;

revoke execute on function registrar_revision_llantas(jsonb), revisiones_llantas_de(uuid) from public, anon;
grant execute on function registrar_revision_llantas(jsonb), revisiones_llantas_de(uuid) to authenticated;

-- Últimos reportes de operadores (para la pantalla del link)
create or replace function reportes_operador_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  return jsonb_build_object(
    'activo', reportes_operador_activo(),
    'reportes', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'creado_en', r.creado_en, 'unidad', u.numero, 'unidad_tipo', u.tipo, 'nombre', r.nombre,
        'telefono', r.telefono, 'registrado', r.operador_id is not null, 'operador', op.nombre, 'sistema', r.sistema,
        'falla', r.falla, 'puede_rodar', r.puede_rodar, 'fotos', r.fotos, 'nueva_ot', r.nueva_ot,
        'ot_id', r.ot_id, 'ot', _folio_ot(o.folio)) order by r.creado_en desc)
      from (select * from reportes_operador order by creado_en desc limit 50) r
      join unidades u on u.id = r.unidad_id
      left join operadores op on op.id = r.operador_id
      left join ordenes_trabajo o on o.id = r.ot_id), '[]'::jsonb));
end $$;
revoke execute on function reportes_operador_lista() from public, anon;
grant execute on function reportes_operador_lista() to authenticated;
