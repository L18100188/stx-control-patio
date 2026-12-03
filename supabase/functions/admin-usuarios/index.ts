// =============================================================================
// STX Control de Patio — Función "admin-usuarios"
//
// Permite al ADMINISTRADOR, desde la app, crear y administrar guardias y
// despachadores. Los administradores solo se crean desde Supabase.
//
// La clave service_role vive solo aquí (en el servidor), nunca en la app.
// Al desplegar: desactivar "Enforce JWT verification"; esta función valida
// ella misma el token del usuario que llama y que sea admin activo.
//
// Acciones (POST JSON):
//   {"accion":"listar"}
//   {"accion":"crear","usuario":"guardia1","nombre":"...","contrasena":"...","rol":"caseta|despachador","puede_autorizar":false}
//   {"accion":"contrasena","id":"...","contrasena":"..."}
//   {"accion":"editar","id":"...","nombre":"...","rol":"caseta|despachador","puede_autorizar":true,"activo":true}
// =============================================================================

import { createClient } from 'npm:@supabase/supabase-js@2.49.1';

/** Terminación que se agrega a los usuarios sin correo (debe coincidir con la app). */
const DOMINIO = Deno.env.get('DOMINIO_USUARIOS') ?? 'usuarios.stx-patio.invalid';
const ROLES_PERMITIDOS = ['caseta', 'despachador'];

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

      // 1. ¿Quién llama? Debe ser un administrador activo.
      const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
      const { data: quien, error: eAuth } = await db.auth.getUser(token);
      if (eAuth || !quien?.user) return responder({ error: 'Sesión no válida. Vuelve a iniciar sesión.' }, 401);
      const { data: yo } = await db.from('perfiles').select('rol, activo').eq('id', quien.user.id).single();
      if (!yo || yo.rol !== 'admin' || !yo.activo) {
        return responder({ error: 'Solo un administrador puede administrar usuarios' }, 403);
      }

      const p = await req.json();

      // Ningún cambio desde la app puede tocar a un administrador
      const exigirNoAdmin = async (id: string) => {
        const { data: obj } = await db.from('perfiles').select('rol').eq('id', id).single();
        if (!obj) throw new ErrorUsuario('Usuario no encontrado');
        if (obj.rol === 'admin') throw new ErrorUsuario('Los administradores solo se administran desde Supabase');
      };

      switch (p.accion) {
        case 'listar': {
          const { data: perfiles, error } = await db.from('perfiles')
            .select('id, nombre, rol, puede_autorizar, activo, creado_en').order('nombre');
          if (error) throw error;
          const correos = new Map<string, string>();
          for (let pagina = 1; pagina < 20; pagina++) {
            const { data } = await db.auth.admin.listUsers({ page: pagina, perPage: 200 });
            for (const u of data?.users ?? []) correos.set(u.id, u.email ?? '');
            if ((data?.users?.length ?? 0) < 200) break;
          }
          return responder({
            usuarios: perfiles.map((x) => ({ ...x, usuario: aUsuario(correos.get(x.id)) })),
          });
        }

        case 'crear': {
          const rol = String(p.rol);
          if (!ROLES_PERMITIDOS.includes(rol)) throw new ErrorUsuario('Desde la app solo se crean guardias y despachadores');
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
          const { error: e2 } = await db.from('perfiles').update({
            nombre, rol, activo: true, puede_autorizar: rol === 'despachador' && p.puede_autorizar === true,
          }).eq('id', data.user.id);
          if (e2) throw e2;
          await db.from('auditoria').insert({
            accion: 'crear_usuario', tabla: 'perfiles', registro_id: data.user.id,
            usuario_id: quien.user.id, datos: { rol, nombre },
          });
          return responder({ id: data.user.id });
        }

        case 'contrasena': {
          await exigirNoAdmin(p.id);
          const { error } = await db.auth.admin.updateUserById(p.id, { password: validarContrasena(p.contrasena) });
          if (error) throw error;
          await db.from('auditoria').insert({
            accion: 'cambiar_contrasena', tabla: 'perfiles', registro_id: p.id, usuario_id: quien.user.id,
          });
          return responder({ ok: true });
        }

        case 'editar': {
          await exigirNoAdmin(p.id);
          const cambios: Record<string, unknown> = {};
          if (p.nombre !== undefined) {
            const n = String(p.nombre).trim();
            if (!n) throw new ErrorUsuario('Escribe el nombre');
            cambios.nombre = n;
          }
          if (p.rol !== undefined) {
            if (!ROLES_PERMITIDOS.includes(p.rol)) throw new ErrorUsuario('Rol no permitido');
            cambios.rol = p.rol;
          }
          if (p.puede_autorizar !== undefined) cambios.puede_autorizar = p.puede_autorizar === true;
          if (p.activo !== undefined) cambios.activo = p.activo === true;
          if (cambios.rol === 'caseta') cambios.puede_autorizar = false;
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
