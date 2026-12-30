// =============================================================================
// STX Control de Patio — Función "admin-usuarios"
//
// Permite al ADMINISTRADOR, desde la app, crear y administrar usuarios de
// caseta y de taller. El personal de TALLER (jefe y asistente) administra
// solo a los mecánicos. Los administradores solo se crean desde Supabase.
//
// La clave service_role vive solo aquí (en el servidor), nunca en la app.
// Al desplegar: desactivar "Enforce JWT verification"; esta función valida
// ella misma el token del usuario que llama y que sea admin activo.
//
// Acciones (POST JSON):
//   {"accion":"listar"}
//   {"accion":"crear","usuario":"guardia1","nombre":"...","contrasena":"...","rol":"caseta","puede_autorizar":false,"modulos":["taller"]}
//   {"accion":"contrasena","id":"...","contrasena":"..."}
//   {"accion":"editar","id":"...","nombre":"...","rol":"...","puede_autorizar":true,"activo":true,"modulos":["taller"]}
// =============================================================================

import { createClient } from 'npm:@supabase/supabase-js@2.49.1';

/** Terminación que se agrega a los usuarios sin correo (debe coincidir con la app). */
const DOMINIO = Deno.env.get('DOMINIO_USUARIOS') ?? 'usuarios.stx-patio.invalid';
/** Roles que el administrador asigna desde la app. */
export const ROLES_ADMIN = ['caseta', 'despachador', 'consulta', 'taller', 'direccion', 'mecanico'];
/** Roles viejos que ya no se asignan, pero sus usuarios se pueden editar. */
export const ROLES_RETIRADOS = ['gerencia'];
/** Roles con permisos de administrador (la directora controla todo). */
export const ROLES_SUPER = ['admin', 'direccion'];
/** Roles que el personal de taller asigna (solo mecánicos). */
export const ROLES_TALLER = ['mecanico'];
/** Módulos que se pueden dar además de los del rol. */
export const MODULOS = ['taller', 'diesel', 'ops_nacional', 'ops_americano', 'ops_supervisor', 'ops_manager', 'ops_servicio', 'ops_consulta'];

export function validarModulos(m: unknown): string[] {
  if (!Array.isArray(m)) throw new ErrorUsuario('Módulos no válidos');
  const lista = [...new Set(m.map(String))];
  for (const x of lista) if (!MODULOS.includes(x)) throw new ErrorUsuario(`Módulo no válido: ${x}`);
  return lista;
}

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

class ErrorUsuario extends Error {}

function responder(datos: unknown, status = 200) {
  return new Response(JSON.stringify(datos), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
}

/** "Guardia 1 " -> "guardia1@dominio"; un correo completo se respeta. */
export function aCorreo(usuario: string): string {
  const u = usuario.trim().toLowerCase();
  if (u.includes('@')) return u;
  if (!/^[a-z0-9._-]{3,40}$/.test(u)) {
    throw new ErrorUsuario('El usuario debe tener de 3 a 40 letras, números, punto, guion o guion bajo, sin espacios ni acentos');
  }
  return `${u}@${DOMINIO}`;
}

/** Muestra "guardia1" en lugar de "guardia1@usuarios..." */
export function aUsuario(correo: string | undefined): string {
  if (!correo) return '';
  return correo.endsWith(`@${DOMINIO}`) ? correo.slice(0, -(DOMINIO.length + 1)) : correo;
}

function validarContrasena(c: unknown): string {
  const s = String(c ?? '');
  if (s.length < 8) throw new ErrorUsuario('La contraseña debe tener al menos 8 caracteres');
  return s;
}

if (!Deno.env.get('STX_PRUEBA')) {
  Deno.serve(async (req) => {
    if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
    try {
      const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
        auth: { persistSession: false, autoRefreshToken: false },
      });

      // 1. ¿Quién llama? Admin o director(a) activo, o taller (solo mecánicos).
      const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
      const { data: quien, error: eAuth } = await db.auth.getUser(token);
      if (eAuth || !quien?.user) return responder({ error: 'Sesión no válida. Vuelve a iniciar sesión.' }, 401);
      const { data: yo } = await db.from('perfiles').select('rol, activo, modulos').eq('id', quien.user.id).single();
      const esAdmin = yo?.activo && ROLES_SUPER.includes(yo.rol);
      const esTaller = yo?.activo && yo.rol === 'taller' && (yo.modulos ?? []).includes('taller');
      if (!esAdmin && !esTaller) {
        return responder({ error: 'No tienes permiso para administrar usuarios' }, 403);
      }
      const rolesPermitidos = esAdmin ? ROLES_ADMIN : ROLES_TALLER;

      const p = await req.json();

      // Desde la app nadie toca a un administrador; taller solo a mecánicos
      const exigirPermitido = async (id: string) => {
        const { data: obj } = await db.from('perfiles').select('rol').eq('id', id).single();
        if (!obj) throw new ErrorUsuario('Usuario no encontrado');
        if (obj.rol === 'admin') throw new ErrorUsuario('Los administradores solo se administran desde Supabase');
        const editables = esAdmin ? [...ROLES_ADMIN, ...ROLES_RETIRADOS] : ROLES_TALLER;
        if (!editables.includes(obj.rol)) throw new ErrorUsuario('Solo puedes administrar mecánicos');
      };

      switch (p.accion) {
        case 'listar': {
          const { data: perfiles, error } = await db.from('perfiles')
            .select('id, nombre, rol, puede_autorizar, activo, modulos, creado_en').order('nombre');
          if (error) throw error;
          const visibles = esAdmin ? perfiles : perfiles.filter((x) => ROLES_TALLER.includes(x.rol));
          const correos = new Map<string, string>();
          for (let pagina = 1; pagina < 20; pagina++) {
            const { data } = await db.auth.admin.listUsers({ page: pagina, perPage: 200 });
            for (const u of data?.users ?? []) correos.set(u.id, u.email ?? '');
            if ((data?.users?.length ?? 0) < 200) break;
          }
          return responder({
            usuarios: visibles.map((x) => ({ ...x, usuario: aUsuario(correos.get(x.id)) })),
          });
        }

        case 'crear': {
          const rol = String(p.rol);
          if (!rolesPermitidos.includes(rol)) throw new ErrorUsuario(esAdmin ? 'Rol no permitido' : 'Solo puedes crear mecánicos');
          const modulos = esAdmin && p.modulos !== undefined ? validarModulos(p.modulos) : undefined;
          const nombre = String(p.nombre ?? '').trim();
          if (!nombre) throw new ErrorUsuario('Escribe el nombre');
          const { data, error } = await db.auth.admin.createUser({
            email: aCorreo(String(p.usuario ?? '')),
            password: validarContrasena(p.contrasena),
            email_confirm: true,
            user_metadata: { nombre },
          });
          if (error) {
            if (/already|registered|exists/i.test(error.message)) throw new ErrorUsuario('Ese usuario ya existe');
            throw error;
          }
          // El perfil lo crea un trigger; aquí se activa con su rol
          // Los módulos del rol los pone la base; el admin puede agregar más
          const { error: e2 } = await db.from('perfiles').update({
            nombre, rol, activo: true, puede_autorizar: rol === 'despachador' && p.puede_autorizar === true,
          }).eq('id', data.user.id);
          if (!e2 && modulos) {
            await db.from('perfiles').update({ modulos }).eq('id', data.user.id);
          }
          if (e2) throw e2;
          await db.from('auditoria').insert({
            accion: 'crear_usuario', tabla: 'perfiles', registro_id: data.user.id,
            usuario_id: quien.user.id, datos: { rol, nombre },
          });
          return responder({ id: data.user.id });
        }

        case 'contrasena': {
          await exigirPermitido(p.id);
          const { error } = await db.auth.admin.updateUserById(p.id, { password: validarContrasena(p.contrasena) });
          if (error) throw error;
          await db.from('auditoria').insert({
            accion: 'cambiar_contrasena', tabla: 'perfiles', registro_id: p.id, usuario_id: quien.user.id,
          });
          return responder({ ok: true });
        }

        case 'editar': {
          await exigirPermitido(p.id);
          const cambios: Record<string, unknown> = {};
          if (p.nombre !== undefined) {
            const n = String(p.nombre).trim();
            if (!n) throw new ErrorUsuario('Escribe el nombre');
            cambios.nombre = n;
          }
          if (p.rol !== undefined) {
            if (!rolesPermitidos.includes(p.rol)) throw new ErrorUsuario('Rol no permitido');
            cambios.rol = p.rol;
          }
          if (p.modulos !== undefined) {
            if (!esAdmin) throw new ErrorUsuario('Solo el administrador cambia los módulos');
            cambios.modulos = validarModulos(p.modulos);
          }
          if (p.puede_autorizar !== undefined) cambios.puede_autorizar = p.puede_autorizar === true;
          if (p.activo !== undefined) cambios.activo = p.activo === true;
          if (cambios.rol !== undefined && cambios.rol !== 'despachador') cambios.puede_autorizar = false;
          const { error } = await db.from('perfiles').update(cambios).eq('id', p.id);
          if (error) throw error;
          // Un usuario desactivado deja de ver datos de inmediato (los permisos lo bloquean)
          await db.from('auditoria').insert({
            accion: 'editar_usuario', tabla: 'perfiles', registro_id: p.id, usuario_id: quien.user.id, datos: cambios,
          });
          return responder({ ok: true });
        }

        default:
          throw new ErrorUsuario('Acción no válida');
      }
    } catch (e) {
      if (e instanceof ErrorUsuario) return responder({ error: e.message }, 400);
      console.error('admin-usuarios:', e);
      return responder({ error: e instanceof Error ? e.message : String(e) }, 500);
    }
  });
}
