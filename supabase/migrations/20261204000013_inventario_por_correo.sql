-- =====================================================================
-- STX Control de Patio — Inventario del patio por correo, programado
--
--  * El admin define en la app si está activo y a qué horas se envía
--    (hora de Nuevo Laredo). Ej.: {"activo": true, "horas": ["07:00","15:00","23:00"]}
--  * Un reloj (pg_cron, cada 5 min) llama a _tick_correos(url):
--      - crea el envío de inventario cuando llega una hora programada
--      - si hay correos pendientes (inventario o movimientos), llama a la
--        función enviar-correo. Así también se reintentan los fallidos.
-- =====================================================================

insert into configuracion (clave, valor)
values ('reporte_inventario', '{"activo": false, "horas": ["07:00", "15:00", "23:00"]}')
on conflict (clave) do nothing;

create table correos_inventario (
  id              bigint generated always as identity primary key,
  programado_para timestamptz not null unique,   -- hora programada (o el momento, si fue manual)
  manual          boolean not null default false,
  solicitado_por  uuid references perfiles (id),
  creado_en       timestamptz not null default now(),
  enviado_en      timestamptz,
  intentos        int not null default 0,
  ultimo_error    text
);
create index correos_inventario_pend_idx on correos_inventario (creado_en) where enviado_en is null;

alter table correos_inventario enable row level security;
create policy lectura_admin on correos_inventario for select to authenticated using (mi_rol() = 'admin');
revoke all on correos_inventario from anon;

-- Valida y guarda la programación (solo admin)
create or replace function guardar_programacion_inventario(p_activo boolean, p_horas text[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  h text;
  limpias text[];
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia la programación');
  perform _exigir(cardinality(coalesce(p_horas, '{}')) <= 24, 'Máximo 24 envíos al día');
  foreach h in array coalesce(p_horas, '{}') loop
    perform _exigir(h ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$', format('Hora no válida: %s (usa HH:MM)', h));
  end loop;
  select coalesce(array_agg(distinct x order by x), '{}') into limpias from unnest(p_horas) x;
  perform _exigir(not p_activo or cardinality(limpias) > 0, 'Agrega al menos una hora para activar el envío');

  update configuracion
     set valor = jsonb_build_object('activo', p_activo, 'horas', to_jsonb(limpias))
   where clave = 'reporte_inventario';
  perform _auditar('programar_inventario', 'configuracion', null,
                   jsonb_build_object('activo', p_activo, 'horas', limpias));
  return jsonb_build_object('activo', p_activo, 'horas', to_jsonb(limpias));
end $$;

-- "Enviar ahora" desde la app (solo admin)
create or replace function solicitar_inventario()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador puede pedir el inventario');
  insert into correos_inventario (programado_para, manual, solicitado_por)
  values (now(), true, auth.uid())
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end $$;

-- Crea los envíos cuyo horario ya llegó (ventana de 20 minutos)
create or replace function _inventarios_programados()
returns int language plpgsql security definer set search_path = public as $$
declare
  cfg  jsonb := (select valor from configuracion where clave = 'reporte_inventario');
  hoy  date := (now() at time zone 'America/Matamoros')::date;
  h    text;
  slot timestamptz;
  n    int := 0;
begin
  if cfg is null or not coalesce((cfg->>'activo')::boolean, false) then
    return 0;
  end if;
  for h in select jsonb_array_elements_text(coalesce(cfg->'horas', '[]')) loop
    slot := (hoy + h::time) at time zone 'America/Matamoros';
    if slot <= now() and slot > now() - interval '20 minutes' then
      insert into correos_inventario (programado_para) values (slot) on conflict (programado_para) do nothing;
      if found then n := n + 1; end if;
    end if;
  end loop;
  return n;
end $$;

-- Lo que ejecuta el reloj cada 5 minutos
create or replace function _tick_correos(p_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  nuevos int := _inventarios_programados();
  pendientes int;
begin
  select (select count(*) from correos_inventario where enviado_en is null and intentos < 5)
       + (select count(*) from correos_pendientes where enviado_en is null and intentos < 5)
    into pendientes;
  if pendientes > 0 and p_url is not null and to_regproc('net.http_post') is not null then
    perform net.http_post(url := p_url, body := '{}'::jsonb, headers := '{"Content-Type": "application/json"}'::jsonb);
  end if;
  return jsonb_build_object('inventarios_nuevos', nuevos, 'pendientes', pendientes);
end $$;

revoke execute on function guardar_programacion_inventario(boolean, text[]), solicitar_inventario(),
                           _inventarios_programados(), _tick_correos(text)
  from public, anon;
grant execute on function guardar_programacion_inventario(boolean, text[]), solicitar_inventario() to authenticated;
revoke execute on function _inventarios_programados(), _tick_correos(text) from authenticated;
