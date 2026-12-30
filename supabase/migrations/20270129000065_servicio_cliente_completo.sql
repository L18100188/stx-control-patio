-- =====================================================================
-- 3.5.0 · Servicio a cliente completo
--
-- · Catálogo de clientes (contactos, WhatsApp, correos, lugares,
--   instrucciones fijas). Servicio a cliente los da de alta uno a uno.
-- · Tarifas por cliente y ruta (flete del carrier y cruce), se importan
--   del Excel que comparte Facturación.
-- · Plantillas de servicio por cliente.
-- · Precio por movimiento, documentos (POD, carta porte, factura,
--   evidencias), listo para facturar y facturado.
-- · Bitácora de llamadas del cliente.
-- · Indicadores por cliente.
-- =====================================================================

-- Quien maneja clientes, tarifas y precios: servicio a cliente, supervisor, manager y admin
create or replace function _ops_comercial() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo
                   and (p.rol in ('admin', 'direccion') or p.modulos && array['ops_servicio', 'ops_supervisor', 'ops_manager']))
$$;

-- Facturación (consulta de operaciones), supervisor, manager y admin marcan lo facturado
create or replace function _ops_factura() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo
                   and (p.rol in ('admin', 'direccion') or p.modulos && array['ops_consulta', 'ops_supervisor', 'ops_manager']))
$$;

create table if not exists ops_clientes (
  id            uuid primary key default gen_random_uuid(),
  nombre        text not null,
  razon_social  text,
  rfc           text,
  contactos     jsonb not null default '[]'::jsonb,   -- [{nombre, puesto, telefono, whatsapp, correo, recibe_estatus}]
  whatsapp      text,
  correos       text,                                  -- correos para el estatus, separados por coma
  direccion     text,
  lugares       uuid[] not null default '{}',          -- lugares habituales (ops_lugares)
  instrucciones text,
  notas         text,
  activo        boolean not null default true,
  creado_por    uuid references perfiles (id),
  creado_en     timestamptz not null default now(),
  actualizado_en timestamptz
);
create unique index if not exists ops_clientes_nombre on ops_clientes (upper(trim(nombre)));

create table if not exists ops_tarifas (
  id          uuid primary key default gen_random_uuid(),
  cliente_id  uuid not null references ops_clientes (id) on delete cascade,
  origen      text not null,
  edo_origen  text,
  destino     text not null,
  edo_destino text,
  flete       numeric(12, 2),        -- columna "Carrier" del Excel de facturación
  cruce       numeric(12, 2),
  moneda      text not null default 'USD' check (moneda in ('USD', 'MXN')),
  notas       text,
  activo      boolean not null default true,
  por         uuid references perfiles (id),
  actualizado_en timestamptz not null default now()
);
create unique index if not exists ops_tarifas_ruta on ops_tarifas (cliente_id, upper(trim(origen)), upper(trim(destino)));

create table if not exists ops_plantillas (
  id          uuid primary key default gen_random_uuid(),
  cliente_id  uuid references ops_clientes (id) on delete cascade,
  nombre      text not null,
  datos       jsonb not null,
  creado_por  uuid references perfiles (id),
  creado_en   timestamptz not null default now()
);
create unique index if not exists ops_plantillas_nombre on ops_plantillas (coalesce(cliente_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(trim(nombre)));

create table if not exists ops_documentos (
  id      uuid primary key default gen_random_uuid(),
  mov_id  uuid not null references ops_movimientos (id) on delete cascade,
  tipo    text not null check (tipo in ('pod', 'carta_porte', 'factura', 'evidencia', 'otro')),
  nombre  text not null,
  ruta    text not null,
  por     uuid references perfiles (id),
  en      timestamptz not null default now()
);
create index if not exists ops_documentos_mov on ops_documentos (mov_id);

create table if not exists ops_llamadas (
  id          uuid primary key default gen_random_uuid(),
  cliente_id  uuid references ops_clientes (id) on delete set null,
  cliente     text not null,
  mov_id      uuid references ops_movimientos (id) on delete set null,
  tipo        text not null check (tipo in ('pedido', 'reclamo', 'consulta', 'seguimiento', 'otro')),
  nota        text not null,
  resuelta    boolean not null default false,
  resuelta_en timestamptz,
  por         uuid references perfiles (id),
  en          timestamptz not null default now()
);
create index if not exists ops_llamadas_en on ops_llamadas (en desc);

alter table ops_movimientos add column if not exists precio numeric(12, 2);
alter table ops_movimientos add column if not exists moneda text check (moneda in ('USD', 'MXN'));
alter table ops_movimientos add column if not exists listo_facturar_en timestamptz;
alter table ops_movimientos add column if not exists listo_facturar_por uuid references perfiles (id);
alter table ops_movimientos add column if not exists facturado_en timestamptz;
alter table ops_movimientos add column if not exists factura_folio text;
create index if not exists ops_mov_cliente on ops_movimientos (upper(trim(cliente)), fecha);

do $$
declare t text;
begin
  foreach t in array array['ops_clientes', 'ops_tarifas', 'ops_plantillas', 'ops_documentos', 'ops_llamadas'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists lectura_ops on %I', t);
    execute format('create policy lectura_ops on %I for select to authenticated using (_ops_veo())', t);
  end loop;
end $$;

-- Almacenamiento: bucket privado 'operaciones' (POD, carta porte, facturas, evidencias; hasta 5 MB)
--   mov/{mov_id}/{id}.{ext}
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('operaciones', 'operaciones', false, 5242880, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
    on conflict (id) do nothing;
    if not exists (select 1 from pg_policies where schemaname = 'storage' and policyname = 'operaciones_subir') then
      execute $p$create policy operaciones_subir on storage.objects for insert to authenticated
                 with check (bucket_id = 'operaciones' and name like 'mov/%' and public._ops_veo())$p$;
      execute $p$create policy operaciones_ver on storage.objects for select to authenticated
                 using (bucket_id = 'operaciones' and public._ops_veo())$p$;
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Clientes
-- ---------------------------------------------------------------------
create or replace function _ops_cliente_json(c ops_clientes) returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(c) || jsonb_build_object(
    'lugares_nombres', coalesce((select jsonb_agg(l.nombre order by l.nombre) from ops_lugares l where l.id = any (c.lugares)), '[]'::jsonb),
    'tarifas', (select count(*) from ops_tarifas t where t.cliente_id = c.id and t.activo),
    'plantillas', (select count(*) from ops_plantillas p where p.cliente_id = c.id),
    'servicios_30', (select count(*) from ops_movimientos m where upper(trim(m.cliente)) = upper(trim(c.nombre))
                        and m.fecha >= current_date - 30 and m.estado_op <> 'cancelado'),
    'llamadas_abiertas', (select count(*) from ops_llamadas l where l.cliente_id = c.id and not l.resuelta))
$$;

create or replace function ops_clientes() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(_ops_cliente_json(c) order by c.nombre) from ops_clientes c), '[]'::jsonb);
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
    'lista_llamadas', coalesce((select jsonb_agg(to_jsonb(l) || jsonb_build_object('por_nombre', (select nombre from perfiles where id = l.por))
                                                 order by l.en desc)
                                 from (select * from ops_llamadas where cliente_id = c.id order by en desc limit 30) l), '[]'::jsonb));
end $$;

create or replace function ops_guardar_cliente(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid;
begin
  perform _exigir(_ops_comercial(), 'Solo servicio a cliente da de alta clientes');
  perform _exigir(_texto(p, 'nombre') is not null, 'Escribe el nombre del cliente');
  perform _exigir(jsonb_typeof(coalesce(p -> 'contactos', '[]'::jsonb)) = 'array', 'Contactos no válidos');
  if v_id is null then
    insert into ops_clientes (nombre, razon_social, rfc, contactos, whatsapp, correos, direccion, lugares, instrucciones, notas, creado_por)
    values (upper(trim(p ->> 'nombre')), _texto(p, 'razon_social'), upper(_texto(p, 'rfc')), coalesce(p -> 'contactos', '[]'::jsonb),
            _texto(p, 'whatsapp'), _texto(p, 'correos'), _texto(p, 'direccion'),
            coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(p -> 'lugares', '[]'::jsonb)) x), '{}'),
            _texto(p, 'instrucciones'), _texto(p, 'notas'), auth.uid())
    returning id into v_id;
  else
    update ops_clientes set nombre = upper(trim(p ->> 'nombre')), razon_social = _texto(p, 'razon_social'), rfc = upper(_texto(p, 'rfc')),
           contactos = coalesce(p -> 'contactos', contactos), whatsapp = _texto(p, 'whatsapp'), correos = _texto(p, 'correos'),
           direccion = _texto(p, 'direccion'),
           lugares = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p -> 'lugares') x), case when p ? 'lugares' then '{}' else lugares end),
           instrucciones = _texto(p, 'instrucciones'), notas = _texto(p, 'notas'),
           activo = coalesce((p ->> 'activo')::boolean, activo), actualizado_en = now()
     where id = v_id;
    perform _exigir(found, 'El cliente no existe');
  end if;
  perform _auditar('ops_guardar_cliente', 'ops_clientes', v_id, p - 'contactos');
  return v_id;
exception when unique_violation then
  raise exception using message = 'Ya existe el cliente ' || upper(trim(p ->> 'nombre')), errcode = 'P0001';
end $$;

-- Cliente por nombre (lo crea si no existe; para la importación de tarifas)
create or replace function _ops_cliente_por_nombre(p_nombre text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  select id into v_id from ops_clientes where upper(trim(nombre)) = upper(trim(p_nombre));
  if v_id is null then
    insert into ops_clientes (nombre, creado_por) values (upper(trim(p_nombre)), auth.uid()) returning id into v_id;
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- Tarifas
-- ---------------------------------------------------------------------
create or replace function ops_guardar_tarifa(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid;
begin
  perform _exigir(_ops_comercial(), 'No tienes permiso para cambiar tarifas');
  perform _exigir(nullif(p ->> 'cliente_id', '') is not null, 'Falta el cliente');
  perform _exigir(_texto(p, 'origen') is not null and _texto(p, 'destino') is not null, 'Falta el origen o el destino');
  perform _exigir(coalesce(p ->> 'moneda', 'USD') in ('USD', 'MXN'), 'Moneda no válida');
  perform _exigir(coalesce(nullif(p ->> 'flete', '')::numeric, 0) >= 0 and coalesce(nullif(p ->> 'cruce', '')::numeric, 0) >= 0, 'Importe no válido');
  if v_id is null then
    insert into ops_tarifas (cliente_id, origen, edo_origen, destino, edo_destino, flete, cruce, moneda, notas, por)
    values ((p ->> 'cliente_id')::uuid, upper(trim(p ->> 'origen')), upper(_texto(p, 'edo_origen')), upper(trim(p ->> 'destino')),
            upper(_texto(p, 'edo_destino')), nullif(p ->> 'flete', '')::numeric, nullif(p ->> 'cruce', '')::numeric,
            coalesce(p ->> 'moneda', 'USD'), _texto(p, 'notas'), auth.uid())
    on conflict (cliente_id, upper(trim(origen)), upper(trim(destino))) do update
      set edo_origen = excluded.edo_origen, edo_destino = excluded.edo_destino, flete = excluded.flete, cruce = excluded.cruce,
          moneda = excluded.moneda, notas = excluded.notas, activo = true, por = auth.uid(), actualizado_en = now()
    returning id into v_id;
  else
    update ops_tarifas set origen = upper(trim(p ->> 'origen')), edo_origen = upper(_texto(p, 'edo_origen')),
           destino = upper(trim(p ->> 'destino')), edo_destino = upper(_texto(p, 'edo_destino')),
           flete = nullif(p ->> 'flete', '')::numeric, cruce = nullif(p ->> 'cruce', '')::numeric,
           moneda = coalesce(p ->> 'moneda', moneda), notas = _texto(p, 'notas'),
           activo = coalesce((p ->> 'activo')::boolean, activo), por = auth.uid(), actualizado_en = now()
     where id = v_id;
    perform _exigir(found, 'La tarifa no existe');
  end if;
  return v_id;
end $$;

-- Importa el Excel de facturación: [{cliente, origen, edo_origen, destino, edo_destino, flete, cruce, moneda}]
create or replace function ops_importar_tarifas(p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  x jsonb;
  v_cli uuid;
  v_nuevas int := 0;
  v_cambiadas int := 0;
  v_clientes int := (select count(*) from ops_clientes);
  v_omitidas int := 0;
  v_existe boolean;
begin
  perform _exigir(_ops_comercial(), 'No tienes permiso para cambiar tarifas');
  perform _exigir(jsonb_typeof(p_filas) = 'array' and jsonb_array_length(p_filas) <= 5000, 'Lista no válida (máximo 5000 renglones)');
  for x in select * from jsonb_array_elements(p_filas) loop
    if _texto(x, 'cliente') is null or _texto(x, 'origen') is null or _texto(x, 'destino') is null then
      v_omitidas := v_omitidas + 1;
      continue;
    end if;
    v_cli := _ops_cliente_por_nombre(x ->> 'cliente');
    v_existe := exists (select 1 from ops_tarifas where cliente_id = v_cli and upper(trim(origen)) = upper(trim(x ->> 'origen'))
                          and upper(trim(destino)) = upper(trim(x ->> 'destino')));
    perform ops_guardar_tarifa(x || jsonb_build_object('cliente_id', v_cli));
    if v_existe then v_cambiadas := v_cambiadas + 1; else v_nuevas := v_nuevas + 1; end if;
  end loop;
  perform _auditar('ops_importar_tarifas', 'ops_tarifas', null, jsonb_build_object('renglones', jsonb_array_length(p_filas)));
  return jsonb_build_object('nuevas', v_nuevas, 'actualizadas', v_cambiadas, 'omitidas', v_omitidas,
                            'clientes_nuevos', (select count(*) from ops_clientes) - v_clientes);
end $$;

create or replace function ops_tarifas() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object('cliente', c.nombre) order by c.nombre, t.origen, t.destino)
                     from ops_tarifas t join ops_clientes c on c.id = t.cliente_id where t.activo), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- Plantillas
-- ---------------------------------------------------------------------
create or replace function ops_guardar_plantilla(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(_ops_comercial() or cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  perform _exigir(_texto(p, 'nombre') is not null, 'Escribe el nombre de la plantilla');
  perform _exigir(jsonb_typeof(p -> 'datos') = 'object', 'Faltan los datos de la plantilla');
  insert into ops_plantillas (cliente_id, nombre, datos, creado_por)
  values (nullif(p ->> 'cliente_id', '')::uuid, trim(p ->> 'nombre'), p -> 'datos', auth.uid())
  on conflict (coalesce(cliente_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(trim(nombre)))
  do update set datos = excluded.datos, creado_por = auth.uid(), creado_en = now()
  returning id into v_id;
  return v_id;
end $$;

create or replace function ops_borrar_plantilla(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(_ops_comercial() or cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  delete from ops_plantillas where id = p_id;
end $$;

create or replace function ops_plantillas() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object('cliente', c.nombre) order by c.nombre nulls first, p.nombre)
                     from ops_plantillas p left join ops_clientes c on c.id = p.cliente_id), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- Precio, documentos y facturación
-- ---------------------------------------------------------------------
create or replace function ops_precio(p_id uuid, p_precio numeric, p_moneda text) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_comercial(), 'Solo servicio a cliente pone el precio');
  perform _exigir(m.facturado_en is null, 'Ya está facturado');
  perform _exigir(p_precio is null or p_precio >= 0, 'Importe no válido');
  perform _exigir(coalesce(p_moneda, 'USD') in ('USD', 'MXN'), 'Moneda no válida');
  update ops_movimientos set precio = p_precio, moneda = case when p_precio is null then null else coalesce(p_moneda, 'USD') end,
         actualizado_en = now() where id = p_id;
  perform _ops_hist(p_id, 'marca', m.precio::text, p_precio::text, 'Precio ' || coalesce(p_moneda, 'USD'));
end $$;

create or replace function ops_agregar_documento(p_mov uuid, p_tipo text, p_nombre text, p_ruta text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_mov;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  perform _exigir(_ops_comercial() or _ops_opero(m.area), 'No tienes permiso');
  perform _exigir(p_tipo in ('pod', 'carta_porte', 'factura', 'evidencia', 'otro'), 'Tipo de documento no válido');
  perform _exigir(p_ruta like 'mov/' || p_mov || '/%', 'Ruta no válida');
  insert into ops_documentos (mov_id, tipo, nombre, ruta, por) values (p_mov, p_tipo, coalesce(nullif(trim(p_nombre), ''), p_tipo), p_ruta, auth.uid())
  returning id into v_id;
  if p_tipo = 'pod' and not coalesce(m.pod_recibido, false) then
    update ops_movimientos set pod_recibido = true, pod_en = now(), actualizado_en = now() where id = p_mov;
  end if;
  perform _ops_hist(p_mov, 'marca', null, p_tipo, 'Documento: ' || coalesce(nullif(trim(p_nombre), ''), p_tipo));
  return v_id;
end $$;

create or replace function ops_borrar_documento(p_id uuid) returns text
language plpgsql security definer set search_path = public as $$
declare d ops_documentos; m ops_movimientos;
begin
  select * into d from ops_documentos where id = p_id;
  perform _exigir(d.id is not null, 'El documento no existe');
  select * into m from ops_movimientos where id = d.mov_id;
  perform _exigir(_ops_comercial() or _ops_opero(m.area), 'No tienes permiso');
  perform _exigir(m.facturado_en is null, 'Ya está facturado');
  delete from ops_documentos where id = p_id;
  return d.ruta;
end $$;

create or replace function ops_documentos(p_mov uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(to_jsonb(d) || jsonb_build_object('por_nombre', (select nombre from perfiles where id = d.por)) order by d.en)
                     from ops_documentos d where d.mov_id = p_mov), '[]'::jsonb);
end $$;

-- listo: servicio a cliente cierra el servicio (entregado y con POD)
-- quitar_listo · facturado (folio) · quitar_facturado: facturación
create or replace function ops_facturacion(p_id uuid, p_accion text, p_folio text default null) returns void
language plpgsql security definer set search_path = public as $$
declare m ops_movimientos;
begin
  select * into m from ops_movimientos where id = p_id for update;
  perform _exigir(m.id is not null, 'El movimiento no existe');
  if p_accion = 'listo' then
    perform _exigir(_ops_comercial(), 'Solo servicio a cliente lo cierra');
    perform _exigir(m.estado_op = 'entregado', 'Todavía no está entregado');
    perform _exigir(coalesce(m.pod_recibido, false) or m.tipo in ('trompo', 'recepcion_externo', 'entrega_externo')
                    or exists (select 1 from ops_documentos where mov_id = p_id and tipo = 'pod'), 'Falta el POD');
    update ops_movimientos set listo_facturar_en = now(), listo_facturar_por = auth.uid(), actualizado_en = now() where id = p_id;
  elsif p_accion = 'quitar_listo' then
    perform _exigir(_ops_comercial() or _ops_factura(), 'No tienes permiso');
    perform _exigir(m.facturado_en is null, 'Ya está facturado');
    update ops_movimientos set listo_facturar_en = null, listo_facturar_por = null, actualizado_en = now() where id = p_id;
  elsif p_accion = 'facturado' then
    perform _exigir(_ops_factura(), 'Solo facturación lo marca como facturado');
    perform _exigir(m.listo_facturar_en is not null, 'Servicio a cliente aún no lo cierra');
    perform _exigir(nullif(trim(coalesce(p_folio, '')), '') is not null, 'Escribe el folio de la factura');
    update ops_movimientos set facturado_en = now(), factura_folio = upper(trim(p_folio)), actualizado_en = now() where id = p_id;
  elsif p_accion = 'quitar_facturado' then
    perform _exigir(_ops_factura(), 'No tienes permiso');
    update ops_movimientos set facturado_en = null, factura_folio = null, actualizado_en = now() where id = p_id;
  else
    perform _exigir(false, 'Acción no válida');
  end if;
  perform _ops_hist(p_id, 'marca', null, p_accion, p_folio);
end $$;

-- ---------------------------------------------------------------------
-- Llamadas del cliente
-- ---------------------------------------------------------------------
create or replace function ops_guardar_llamada(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_cli ops_clientes;
begin
  perform _exigir(_ops_veo() and (_ops_comercial() or cardinality(coalesce(_ops_areas(), '{}')) > 0), 'No tienes permiso');
  perform _exigir(_texto(p, 'nota') is not null, 'Escribe qué pidió o reclamó el cliente');
  perform _exigir(coalesce(p ->> 'tipo', 'consulta') in ('pedido', 'reclamo', 'consulta', 'seguimiento', 'otro'), 'Tipo no válido');
  select * into v_cli from ops_clientes where id = nullif(p ->> 'cliente_id', '')::uuid;
  perform _exigir(v_cli.id is not null or _texto(p, 'cliente') is not null, 'Falta el cliente');
  insert into ops_llamadas (cliente_id, cliente, mov_id, tipo, nota, por)
  values (v_cli.id, coalesce(v_cli.nombre, upper(trim(p ->> 'cliente'))), nullif(p ->> 'mov_id', '')::uuid,
          coalesce(p ->> 'tipo', 'consulta'), trim(p ->> 'nota'), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

create or replace function ops_resolver_llamada(p_id uuid, p_resuelta boolean default true) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(_ops_comercial() or cardinality(coalesce(_ops_areas(), '{}')) > 0, 'No tienes permiso');
  update ops_llamadas set resuelta = p_resuelta, resuelta_en = case when p_resuelta then now() end where id = p_id;
  perform _exigir(found, 'La llamada no existe');
end $$;

create or replace function ops_llamadas(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  return coalesce((select jsonb_agg(to_jsonb(l) || jsonb_build_object(
                     'por_nombre', (select nombre from perfiles where id = l.por),
                     'folio', (select _ops_folio(m.folio) from ops_movimientos m where m.id = l.mov_id)) order by l.resuelta, l.en desc)
                     from ops_llamadas l
                    where (l.en at time zone 'America/Matamoros')::date between p_desde and p_hasta or not l.resuelta), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- Indicadores por cliente
-- ---------------------------------------------------------------------
create or replace function ops_indicadores_clientes(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(_ops_veo(), 'No tienes permiso');
  perform _exigir(p_hasta >= p_desde, 'La fecha final debe ser después de la inicial');
  perform _exigir(p_hasta - p_desde <= 366, 'El periodo máximo es de un año');
  return coalesce((
    select jsonb_agg(x order by (x ->> 'servicios')::int desc, x ->> 'cliente') from (
      select jsonb_build_object(
        'cliente', m.cli,
        'servicios', count(*) filter (where m.estado_op <> 'cancelado'),
        'entregados', count(*) filter (where m.estado_op = 'entregado'),
        'cancelados', count(*) filter (where m.estado_op = 'cancelado'),
        'con_cita', count(*) filter (where m.estado_op = 'entregado' and m.hora_cita is not null),
        'a_tiempo', count(*) filter (where m.estado_op = 'entregado' and m.hora_cita is not null
                                       and coalesce(m.hora_llega_destino, m.hora_llegada)
                                           <= ((m.fecha + m.hora_cita)::timestamp at time zone 'America/Matamoros') + interval '15 minutes'),
        'rojos', count(*) filter (where exists (select 1 from ops_historial h where h.mov_id = m.id and h.campo = 'seguimiento' and h.a = 'rojo')),
        'imprevistos', count(*) filter (where exists (select 1 from ops_historial h where h.mov_id = m.id and h.campo = 'seguimiento' and h.a = 'imprevisto')),
        'espera_horas', round((avg(extract(epoch from (m.hora_sale_carga - m.hora_llega_carga)) / 3600.0)
                                 filter (where m.hora_sale_carga is not null and m.hora_llega_carga is not null))::numeric, 1),
        'sin_pod', count(*) filter (where m.estado_op = 'entregado' and not coalesce(m.pod_recibido, false)
                                      and m.tipo not in ('trompo', 'recepcion_externo', 'entrega_externo')),
        'por_cerrar', count(*) filter (where m.estado_op = 'entregado' and m.listo_facturar_en is null),
        'listos', count(*) filter (where m.listo_facturar_en is not null and m.facturado_en is null),
        'facturados', count(*) filter (where m.facturado_en is not null),
        'importe_usd', coalesce(sum(m.precio) filter (where m.moneda = 'USD' and m.estado_op <> 'cancelado'), 0),
        'importe_mxn', coalesce(sum(m.precio) filter (where m.moneda = 'MXN' and m.estado_op <> 'cancelado'), 0),
        'llamadas', (select count(*) from ops_llamadas l where upper(l.cliente) = m.cli
                       and (l.en at time zone 'America/Matamoros')::date between p_desde and p_hasta),
        'reclamos', (select count(*) from ops_llamadas l where upper(l.cliente) = m.cli and l.tipo = 'reclamo'
                       and (l.en at time zone 'America/Matamoros')::date between p_desde and p_hasta),
        'semanas', (select jsonb_object_agg(s, n) from (
                      select to_char(m2.fecha, 'IYYY-IW') s, count(*) n from ops_movimientos m2
                       where upper(trim(m2.cliente)) = m.cli and m2.fecha between p_desde and p_hasta
                         and m2.estado_op <> 'cancelado' group by 1) w)) x
        from (select m0.*, upper(trim(m0.cliente)) as cli from ops_movimientos m0
               where m0.fecha between p_desde and p_hasta and nullif(trim(coalesce(m0.cliente, '')), '') is not null) m
       group by m.cli) q), '[]'::jsonb);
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
    || jsonb_build_object(
    'precio', m.precio, 'moneda', m.moneda, 'pod_recibido', m.pod_recibido,
    'listo_facturar', m.listo_facturar_en is not null, 'listo_facturar_en', m.listo_facturar_en,
    'facturado', m.facturado_en is not null, 'facturado_en', m.facturado_en, 'factura_folio', m.factura_folio,
    'documentos', (select count(*) from ops_documentos d where d.mov_id = m.id),
    'hora_llega_destino', m.hora_llega_destino)
    from (select 1) z
    left join unidades c on c.id = m.caja_id
    left join unidades t on t.id = m.unidad_id
$$;

revoke execute on function _ops_cliente_json(ops_clientes), _ops_cliente_por_nombre(text) from public, anon, authenticated;
revoke execute on function _ops_comercial(), _ops_factura() from public, anon;
grant execute on function _ops_comercial(), _ops_factura() to authenticated;
do $$
declare f text;
begin
  foreach f in array array['ops_clientes()', 'ops_cliente(uuid)', 'ops_guardar_cliente(jsonb)', 'ops_guardar_tarifa(jsonb)',
                           'ops_importar_tarifas(jsonb)', 'ops_tarifas()', 'ops_guardar_plantilla(jsonb)', 'ops_borrar_plantilla(uuid)',
                           'ops_plantillas()', 'ops_precio(uuid, numeric, text)', 'ops_agregar_documento(uuid, text, text, text)',
                           'ops_borrar_documento(uuid)', 'ops_documentos(uuid)', 'ops_facturacion(uuid, text, text)',
                           'ops_guardar_llamada(jsonb)', 'ops_resolver_llamada(uuid, boolean)', 'ops_llamadas(date, date)',
                           'ops_indicadores_clientes(date, date)'] loop
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table ops_llamadas;
    exception when duplicate_object then null;
    end;
  end if;
end $$;
