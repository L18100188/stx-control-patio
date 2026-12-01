-- =====================================================================
-- STX Control de Patio — Seguridad (Row Level Security)
--
--   * Toda tabla tiene RLS activo.
--   * Lectura: cualquier usuario activo (excepto auditoría y errores).
--   * Operación (movimientos, inspecciones, accesos...): SOLO por RPC.
--     No existe ninguna política de insert/update/delete directo.
--   * Catálogos: el administrador los gestiona; caseta y despachador
--     pueden dar de alta clientes, empresas y operadores nuevos.
--   * Nada se borra desde la app (no hay políticas de delete).
-- =====================================================================

alter table perfiles              enable row level security;
alter table dispositivos          enable row level security;
alter table clientes              enable row level security;
alter table empresas              enable row level security;
alter table operadores            enable row level security;
alter table empleados             enable row level security;
alter table unidades              enable row level security;
alter table plantillas_inspeccion enable row level security;
alter table plantilla_puntos      enable row level security;
alter table movimientos           enable row level security;
alter table sellos                enable row level security;
alter table estado_actual         enable row level security;
alter table inspecciones          enable row level security;
alter table inspeccion_puntos     enable row level security;
alter table autorizaciones        enable row level security;
alter table evidencias            enable row level security;
alter table accesos               enable row level security;
alter table auditoria             enable row level security;
alter table sync_errors           enable row level security;

-- Lectura para usuarios activos
do $$
declare t text;
begin
  foreach t in array array['perfiles', 'dispositivos', 'clientes', 'empresas', 'operadores', 'empleados',
                           'unidades', 'plantillas_inspeccion', 'plantilla_puntos', 'movimientos', 'sellos',
                           'estado_actual', 'inspecciones', 'inspeccion_puntos', 'autorizaciones',
                           'evidencias', 'accesos'] loop
    execute format('create policy lectura_usuarios_activos on %I for select to authenticated using (mi_rol() is not null)', t);
  end loop;
end $$;

-- Auditoría y errores: solo administrador
create policy lectura_admin on auditoria   for select to authenticated using (mi_rol() = 'admin');
create policy lectura_admin on sync_errors for select to authenticated using (mi_rol() = 'admin');

-- Catálogos que el personal de operación puede ampliar
create policy alta_operacion on clientes   for insert to authenticated with check (puedo_operar());
create policy alta_operacion on empresas   for insert to authenticated with check (puedo_operar());
create policy alta_operacion on operadores for insert to authenticated with check (puedo_operar());

-- Catálogos que solo modifica el administrador
create policy admin_edita on clientes     for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_edita on empresas     for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_edita on operadores   for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_alta  on empleados    for insert to authenticated with check (mi_rol() = 'admin');
create policy admin_edita on empleados    for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_edita on unidades     for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_edita on dispositivos for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_edita on perfiles     for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_alta  on plantillas_inspeccion for insert to authenticated with check (mi_rol() = 'admin');
create policy admin_edita on plantillas_inspeccion for update to authenticated using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy admin_alta  on plantilla_puntos      for insert to authenticated with check (mi_rol() = 'admin');

-- Evidencias (registro de la foto ya subida a Storage)
create policy alta_operacion on evidencias for insert to authenticated
  with check (puedo_operar() and subido_por = auth.uid());

-- Un administrador no puede quitarse a sí mismo el rol de admin por accidente
create or replace function _proteger_admin() returns trigger
language plpgsql as $$
begin
  if old.id = auth.uid() and old.rol = 'admin' and (new.rol <> 'admin' or not new.activo) then
    raise exception 'No puedes quitarte tu propio rol de administrador';
  end if;
  return new;
end $$;
create trigger proteger_admin before update on perfiles
  for each row execute function _proteger_admin();

-- ---------------------------------------------------------------------
-- Funciones: solo usuarios autenticados; las internas (_*) nadie.
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant  execute on function registrar_movimiento(jsonb), registrar_cambio(jsonb), registrar_acceso(jsonb),
                           autorizar_movimiento(uuid, text), resolver_conflicto(uuid, text, text),
                           registrar_dispositivo(uuid, text), reportar_error_sync(uuid, jsonb, text),
                           mi_rol(), puedo_operar(), puedo_supervisar(), puedo_autorizar()
  to authenticated;
revoke execute on function _obtener_unidad(tipo_unidad, text, uuid), _conflicto_unidad(uuid, tipo_movimiento, timestamptz),
                           _aplicar_movimiento(uuid), _guardar_inspeccion(uuid, uuid, elemento_inspeccion, jsonb, timestamptz),
                           _auditar(text, text, uuid, jsonb), _crear_perfil()
  from authenticated;

-- El rol anónimo no ve nada
revoke all on all tables in schema public from anon;

-- ---------------------------------------------------------------------
-- Storage: bucket privado para fotografías (solo si existe Storage)
-- Ruta sugerida: evidencias/{yyyy}/{mm}/{uuid}.jpg
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('evidencias', 'evidencias', false, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
    on conflict (id) do nothing;

    execute $p$create policy evidencias_subir on storage.objects for insert to authenticated
               with check (bucket_id = 'evidencias' and public.puedo_operar())$p$;
    execute $p$create policy evidencias_ver on storage.objects for select to authenticated
               using (bucket_id = 'evidencias' and public.mi_rol() is not null)$p$;
  end if;
end $$;
