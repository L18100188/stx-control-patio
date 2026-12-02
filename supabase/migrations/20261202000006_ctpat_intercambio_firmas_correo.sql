-- =====================================================================
-- STX Control de Patio — Formato CTPAT 17 puntos, Intercambio, firmas
-- y cola de correos.
--
--  * Los checklists usan los textos del formato CTPAT de STX
--    (1–7 tractocamión, 8–17 remolque).
--  * Cada entrada/salida guarda los datos extra del formato CTPAT
--    (placas, tipo de remolque, plagas, acción requerida…).
--  * Firma del guardia y del operador (imagen en Storage).
--  * Intercambio "2 en 1": se abre en la entrada de la caja (lado
--    izquierdo) y se cierra en la salida (lado derecho). Folio automático.
--  * Cada entrada/salida de caja deja un correo pendiente que envía
--    la función del servidor "enviar-correo".
-- =====================================================================

-- ---------------------------------------------------------------------
-- Textos de los checklists igual que el formato CTPAT de STX
-- ---------------------------------------------------------------------
update plantillas_inspeccion set nombre = 'Tractocamión — puntos 1 a 7' where codigo = 'tractocamion_7';
update plantillas_inspeccion set nombre = 'Remolque — puntos 8 a 17'   where codigo = 'caja_10';

update plantilla_puntos pp set descripcion = v.descripcion
  from plantillas_inspeccion p, (values
    ('tractocamion_7', 1, 'Defensa y llantas'),
    ('tractocamion_7', 2, 'Puertas y compartimentos de herramientas'),
    ('tractocamion_7', 3, 'Caja de la batería'),
    ('tractocamion_7', 4, 'Respirador de aire'),
    ('tractocamion_7', 5, 'Tanque del combustible'),
    ('tractocamion_7', 6, 'Cabina / camarote'),
    ('tractocamion_7', 7, 'Sección del pasajero y techo'),
    ('caja_10', 1,  'Quinta rueda (compartimento natural, placa del patín)'),
    ('caja_10', 2,  'Exterior – frente / costados'),
    ('caja_10', 3,  'Posterior – defensa / puertas'),
    ('caja_10', 4,  'Pared delantera'),
    ('caja_10', 5,  'Lado izquierdo'),
    ('caja_10', 6,  'Lado derecho'),
    ('caja_10', 7,  'Piso'),
    ('caja_10', 8,  'Techo interior / exterior'),
    ('caja_10', 9,  'Puertas interiores / exteriores'),
    ('caja_10', 10, 'Exterior / sección inferior')
  ) as v(codigo, orden, descripcion)
 where p.codigo = v.codigo and pp.plantilla_id = p.id and pp.orden = v.orden;

-- ---------------------------------------------------------------------
-- Datos extra del formato CTPAT por movimiento
-- ---------------------------------------------------------------------
create table ctpat_datos (
  movimiento_id     uuid primary key references movimientos (id),
  placas            text,
  localizacion      text,
  numero_chasis     text,
  tipo_remolque     text check (tipo_remolque in ('caja', 'plataforma', 'semi_low_boy', 'low_boy', 'contenedor', 'popis')),
  largo_pies        numeric(5, 1) check (largo_pies > 0),
  libre_larvas      boolean not null,   -- larvas, gusanos, hormigas, abejas, etc.
  libre_maleza      boolean not null,   -- maleza, escombro
  libre_aranas      boolean not null,   -- arañas y telarañas
  libre_tarimas     boolean not null,   -- tarimas sin fumigar
  accion_requerida  text[] not null default '{}'
    check (accion_requerida <@ array['limpieza', 'lavado', 'fumigacion'])
);

-- ---------------------------------------------------------------------
-- Firmas (imagen PNG en el bucket 'evidencias', carpeta firmas/)
-- ---------------------------------------------------------------------
create table firmas (
  id            uuid primary key default gen_random_uuid(),
  movimiento_id uuid not null references movimientos (id),
  firmante      text not null check (firmante in ('guardia', 'operador')),
  nombre        text not null check (length(trim(nombre)) > 0),
  ruta_storage  text not null check (ruta_storage like 'firmas/%'),
  creado_en     timestamptz not null default now(),
  unique (movimiento_id, firmante)
);

-- ---------------------------------------------------------------------
-- Intercambio de cajas (2 en 1: entrada a la izquierda, salida a la derecha)
-- ---------------------------------------------------------------------
create sequence intercambio_folio_seq start 1;

create table intercambios (
  id                    uuid primary key default gen_random_uuid(),
  folio                 bigint not null unique default nextval('intercambio_folio_seq'),
  caja_id               uuid not null references unidades (id),
  entrada_movimiento_id uuid unique references movimientos (id),
  salida_movimiento_id  uuid unique references movimientos (id),
  datos_entrada         jsonb,   -- lado izquierdo del formato
  datos_salida          jsonb,   -- lado derecho del formato
  creado_en             timestamptz not null default now(),
  cerrado_en            timestamptz,
  constraint intercambio_con_movimiento check (num_nonnulls(entrada_movimiento_id, salida_movimiento_id) >= 1)
);
alter sequence intercambio_folio_seq owned by intercambios.folio;
create index intercambios_abiertos_idx on intercambios (caja_id) where salida_movimiento_id is null;

-- ---------------------------------------------------------------------
-- Correos
-- ---------------------------------------------------------------------
create table correo_destinatarios (
  id     uuid primary key default gen_random_uuid(),
  email  text not null unique check (email like '%_@_%._%'),
  activo boolean not null default true
);

create table correos_pendientes (
  id            bigint generated always as identity primary key,
  movimiento_id uuid not null unique references movimientos (id),
  creado_en     timestamptz not null default now(),
  enviado_en    timestamptz,
  intentos      int not null default 0,
  ultimo_error  text
);
create index correos_por_enviar_idx on correos_pendientes (creado_en) where enviado_en is null;

-- ---------------------------------------------------------------------
-- Seguridad
-- ---------------------------------------------------------------------
alter table ctpat_datos          enable row level security;
alter table firmas               enable row level security;
alter table intercambios         enable row level security;
alter table correo_destinatarios enable row level security;
alter table correos_pendientes   enable row level security;

create policy lectura_usuarios_activos on ctpat_datos  for select to authenticated using (mi_rol() is not null);
create policy lectura_usuarios_activos on firmas       for select to authenticated using (mi_rol() is not null);
create policy lectura_usuarios_activos on intercambios for select to authenticated using (mi_rol() is not null);
create policy admin_todo on correo_destinatarios for all to authenticated
  using (mi_rol() = 'admin') with check (mi_rol() = 'admin');
create policy lectura_supervision on correos_pendientes for select to authenticated using (puedo_supervisar());

revoke all on ctpat_datos, firmas, intercambios, correo_destinatarios, correos_pendientes from anon;

-- Firmas: permitir reemplazar el archivo si el guardia reintenta el envío
do $$
begin
  if to_regclass('storage.objects') is not null then
    execute $p$create policy firmas_reemplazar on storage.objects for update to authenticated
               using (bucket_id = 'evidencias' and name like 'firmas/%' and public.puedo_operar())
               with check (bucket_id = 'evidencias' and name like 'firmas/%' and public.puedo_operar())$p$;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- registrar_movimiento ahora también guarda CTPAT, firmas e intercambio.
-- La función anterior queda como base interna y se llama dentro de la
-- misma transacción: si algo falla, no se guarda nada.
--
-- Campos nuevos del payload:
--   "ctpat": {"placas","localizacion","numero_chasis","tipo_remolque","largo_pies",
--             "libre_larvas","libre_maleza","libre_aranas","libre_tarimas",
--             "accion_requerida": ["limpieza","lavado","fumigacion"]}
--   "firmas": {"guardia":  {"ruta": "firmas/<id>/guardia.png"},
--              "operador": {"nombre": "...", "ruta": "firmas/<id>/operador.png"}}
--   "intercambio": { ...datos del lado izquierdo (entrada) o derecho (salida)... }   -- solo cajas
-- ---------------------------------------------------------------------
alter function registrar_movimiento(jsonb) rename to _registrar_movimiento_base;
revoke execute on function _registrar_movimiento_base(jsonb) from authenticated;

create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_ctpat  jsonb := p->'ctpat';
  v_firmas jsonb := p->'firmas';
  r        jsonb;
  m        movimientos;
  v_int    intercambios;
  v_folio  bigint;
  v_bool   text;
begin
  perform _exigir(puedo_operar(), 'Tu usuario no tiene permiso para registrar movimientos');

  -- Validaciones de los datos nuevos (solo si el registro aún no existe)
  if v_id is not null and not exists (select 1 from movimientos where id = v_id) then
    perform _exigir(jsonb_typeof(v_ctpat) = 'object', 'Faltan los datos del formato CTPAT');
    foreach v_bool in array array['libre_larvas', 'libre_maleza', 'libre_aranas', 'libre_tarimas'] loop
      perform _exigir(jsonb_typeof(v_ctpat->v_bool) = 'boolean',
                      'Falta revisar la sección "El contenedor/unidad se encuentra libre de"');
    end loop;
    perform _exigir(nullif(v_firmas->'guardia'->>'ruta', '') is not null, 'Falta la firma del guardia');
    perform _exigir(nullif(v_firmas->'operador'->>'ruta', '') is not null, 'Falta la firma del operador');
    perform _exigir(length(trim(coalesce(v_firmas->'operador'->>'nombre', ''))) > 0, 'Falta el nombre del operador');
    perform _exigir(p->>'tipo_operacion' is distinct from 'caja' or jsonb_typeof(p->'intercambio') = 'object',
                    'Faltan los datos del intercambio');
  end if;

  r := _registrar_movimiento_base(p);

  if coalesce((r->>'duplicado')::boolean, false) then
    select folio into v_folio from intercambios where v_id in (entrada_movimiento_id, salida_movimiento_id);
    return r || jsonb_build_object('folio_intercambio', v_folio);
  end if;

  select * into m from movimientos where id = v_id;

  insert into ctpat_datos (movimiento_id, placas, localizacion, numero_chasis, tipo_remolque, largo_pies,
                           libre_larvas, libre_maleza, libre_aranas, libre_tarimas, accion_requerida)
  values (m.id,
          nullif(upper(trim(v_ctpat->>'placas')), ''),
          nullif(trim(v_ctpat->>'localizacion'), ''),
          nullif(upper(trim(v_ctpat->>'numero_chasis')), ''),
          nullif(v_ctpat->>'tipo_remolque', ''),
          (v_ctpat->>'largo_pies')::numeric,
          (v_ctpat->>'libre_larvas')::boolean, (v_ctpat->>'libre_maleza')::boolean,
          (v_ctpat->>'libre_aranas')::boolean, (v_ctpat->>'libre_tarimas')::boolean,
          coalesce((select array_agg(x) from jsonb_array_elements_text(v_ctpat->'accion_requerida') x), '{}'));

  insert into firmas (movimiento_id, firmante, nombre, ruta_storage)
  values (m.id, 'guardia', (select nombre from perfiles where id = auth.uid()), v_firmas->'guardia'->>'ruta'),
         (m.id, 'operador', trim(v_firmas->'operador'->>'nombre'), v_firmas->'operador'->>'ruta');

  if m.tipo_operacion = 'caja' then
    if m.tipo_movimiento = 'entrada' then
      insert into intercambios (caja_id, entrada_movimiento_id, datos_entrada)
      values (m.caja_id, m.id, p->'intercambio')
      returning folio into v_folio;
    else
      -- Busca el intercambio abierto de esta caja (su entrada no fue descartada)
      select i.* into v_int from intercambios i
       where i.caja_id = m.caja_id and i.salida_movimiento_id is null
         and (i.entrada_movimiento_id is null or exists (
               select 1 from movimientos e where e.id = i.entrada_movimiento_id and e.estado <> 'descartado'))
       order by i.creado_en desc
       limit 1
       for update;
      if v_int.id is not null then
        update intercambios set salida_movimiento_id = m.id, datos_salida = p->'intercambio', cerrado_en = now()
         where id = v_int.id
         returning folio into v_folio;
      else
        -- La caja entró antes de usar el sistema: intercambio solo con salida
        insert into intercambios (caja_id, salida_movimiento_id, datos_salida, cerrado_en)
        values (m.caja_id, m.id, p->'intercambio', now())
        returning folio into v_folio;
      end if;
    end if;

    insert into correos_pendientes (movimiento_id) values (m.id);
  end if;

  return r || jsonb_build_object('folio_intercambio', v_folio);
end $$;

revoke execute on function registrar_movimiento(jsonb) from public, anon;
grant execute on function registrar_movimiento(jsonb) to authenticated;

-- Intercambio abierto de una caja (para prellenar la salida)
create or replace function intercambio_abierto(p_caja_numero text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('folio', i.folio, 'datos_entrada', i.datos_entrada, 'creado_en', i.creado_en)
    from intercambios i
    join unidades u on u.id = i.caja_id
   where u.tipo = 'caja' and upper(trim(u.numero)) = upper(trim(p_caja_numero))
     and i.salida_movimiento_id is null
     and mi_rol() is not null
   order by i.creado_en desc
   limit 1
$$;
revoke execute on function intercambio_abierto(text) from public, anon;
grant execute on function intercambio_abierto(text) to authenticated;
