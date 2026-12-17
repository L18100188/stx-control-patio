-- =====================================================================
-- Director(a) con permisos de administrador
-- ---------------------------------------------------------------------
-- La directora controla todo: tiene los mismos permisos que el admin.
-- Su rol sigue siendo 'direccion' (para saber a quién mandarle las
-- autorizaciones de OT), pero para los permisos cuenta como 'admin'.
--
-- mi_rol() devuelve el rol "efectivo": 'admin' para dirección. Todas las
-- reglas que ya revisan mi_rol() = 'admin' la incluyen sin tocarlas.
--
-- Gerencia deja de ofrecerse al crear usuarios (se queda en el tipo para
-- no romper usuarios existentes).
-- =====================================================================

create or replace function mi_rol() returns rol_usuario
language sql stable security definer set search_path = public as $$
  select case when rol = 'direccion' then 'admin'::rol_usuario else rol end
    from perfiles where id = auth.uid() and activo
$$;

create or replace function puedo_autorizar() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from perfiles
    where id = auth.uid() and activo
      and (rol in ('admin', 'direccion') or (rol = 'despachador' and puede_autorizar))
  )
$$;

create or replace function tengo_modulo(p_modulo text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from perfiles
     where id = auth.uid() and activo
       and (rol in ('admin', 'direccion') or p_modulo = any (modulos))
  )
$$;

-- Ni el admin ni la directora se quitan su propio rol por accidente
create or replace function _proteger_admin() returns trigger
language plpgsql as $$
begin
  if old.id = auth.uid() and old.rol in ('admin', 'direccion')
     and (new.rol <> old.rol or not new.activo) then
    raise exception 'No puedes quitarte tu propio rol de administrador';
  end if;
  return new;
end $$;
