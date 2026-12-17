-- =====================================================================
-- La directora decide si recibe los avisos de caseta en su teléfono
-- ---------------------------------------------------------------------
-- Los avisos de caseta (unidad esperando autorización, incidencia) van
-- a admin y despachadores. La directora los recibe solo si los activa
-- con el interruptor de su sección Caseta. Vienen apagados.
-- =====================================================================

alter table perfiles add column if not exists avisos_caseta boolean not null default false;

-- ¿Le llega a este perfil un push dirigido a estos roles?
create or replace function _push_le_llega(p_rol rol_usuario, p_avisos_caseta boolean, p_roles text[])
returns boolean language sql immutable as $$
  select p_roles is not null
     and (p_rol::text = any (p_roles)
          or (p_rol = 'direccion' and p_avisos_caseta and 'admin' = any (p_roles)))
$$;

create or replace function mis_avisos_caseta() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select avisos_caseta from perfiles where id = auth.uid() and activo), false)
$$;

create or replace function cambiar_avisos_caseta(p_activo boolean) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir((select rol from perfiles where id = auth.uid() and activo) = 'direccion',
                  'Solo la directora elige si recibe los avisos de caseta');
  update perfiles set avisos_caseta = coalesce(p_activo, false) where id = auth.uid();
  perform _auditar('perfiles', 'avisos_caseta', auth.uid(), jsonb_build_object('activo', coalesce(p_activo, false)));
  return coalesce(p_activo, false);
end $$;

-- Para la función del servidor: toma un lote sin repetir y lo resuelve a tokens
create or replace function tomar_push(p_limite int default 50)
returns table (id bigint, titulo text, cuerpo text, datos jsonb, tokens text[])
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  return query
  with lote as (
    select c.id from push_cola c
     where c.enviado_en is null and c.intentos < 5
       and (c.tomado_en is null or c.tomado_en < now() - interval '2 minutes')
     order by c.creado_en
     limit p_limite
     for update skip locked
  ), marcado as (
    update push_cola c set tomado_en = now(), intentos = c.intentos + 1
      from lote where c.id = lote.id
    returning c.*
  )
  select k.id, k.titulo, k.cuerpo, k.datos,
         coalesce((select array_agg(distinct t.token)
                     from push_tokens t
                     join perfiles pf on pf.id = t.usuario_id and pf.activo
                    where t.usuario_id = k.usuario_id
                       or _push_le_llega(pf.rol, pf.avisos_caseta, k.roles)), '{}')
    from marcado k;
end $$;

-- Diagnóstico: los últimos avisos que le tocaban a este usuario
create or replace function estado_push()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'activo', coalesce((select (valor->>'activo')::boolean from configuracion where clave = 'push'), true),
    'telefonos', (select count(*) from push_tokens where usuario_id = auth.uid()),
    'servidor_listo', exists (select 1 from ajustes_servidor where clave = 'url_funcion'),
    'ultimos', coalesce((
      select jsonb_agg(x order by x.creado_en desc) from (
        select c.titulo, c.creado_en, c.enviado_en, c.intentos, c.ultimo_error
          from push_cola c, perfiles yo
         where yo.id = auth.uid()
           and (c.usuario_id = auth.uid() or _push_le_llega(yo.rol, yo.avisos_caseta, c.roles))
         order by c.creado_en desc
         limit 5) x), '[]'))
   where mi_rol() is not null
$$;

revoke execute on function _push_le_llega(rol_usuario, boolean, text[]) from public, anon, authenticated;
revoke execute on function mis_avisos_caseta(), cambiar_avisos_caseta(boolean) from public, anon;
grant execute on function mis_avisos_caseta(), cambiar_avisos_caseta(boolean) to authenticated;
