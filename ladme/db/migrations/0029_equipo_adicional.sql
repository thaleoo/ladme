-- 0029 · Solicitud de un equipo adicional
-- Ejecutar después de 0028. Idempotente.
--
--   A. Una reserva a la vez sigue siendo la regla, pero quien necesite otro equipo al mismo tiempo
--      puede pedirlo: la solicitud llega al personal, que la aprueba o la rechaza. Se usa la misma
--      tabla de las solicitudes de reserva larga, con dos marcas: «larga» (supera la duración máxima)
--      y «adicional» (la persona ya tiene el máximo de reservas a la vez). Una solicitud puede ser
--      las dos cosas. Cada solicitud pide un equipo; no hay tope fijo, decide el personal.
--      Las de equipo adicional las resuelve cualquier persona del personal; las de reserva larga,
--      como hasta ahora, solo la administración. La reserva aprobada queda marcada como adicional.
--   B. Arreglos de paso:
--      * Con una sanción por inasistencias vigente no se puede enviar una solicitud, y aprobarla
--        tampoco la salta (antes el personal la aprobaba sin ver la sanción).
--      * Una solicitud no se puede enviar para un equipo fuera de servicio, ni repetida para el mismo
--        equipo y horario mientras la anterior espera respuesta.
--      * confirmar_llegada acepta el código de cualquiera de las reservas que estén empezando: con
--        dos equipos, la persona escribe el de la isla del equipo donde se sentó.
--   C. El chat del personal y el Registro distinguen el tipo de solicitud.
begin;

-- ===================================================================== A. Equipo adicional
alter table solicitudes_excepcion add column if not exists larga boolean not null default true;
alter table solicitudes_excepcion add column if not exists adicional boolean not null default false;
alter table reservas add column if not exists adicional boolean not null default false;

-- Qué se pide, en palabras: «reserva larga», «equipo adicional» o las dos.
create or replace function _solicitud_que(p_larga boolean, p_adicional boolean) returns text
language sql immutable as $$
  select case when p_larga and p_adicional then 'reserva larga y equipo adicional'
              when p_adicional then 'equipo adicional' else 'reserva larga' end $$;

-- La misma firma que en 0018 (la PWA anterior sigue funcionando). El servidor decide qué tipo de
-- solicitud es: larga si supera la duración máxima; adicional si la persona ya llegó al máximo de
-- reservas a la vez. Si no es ninguna de las dos, se reserva directamente.
create or replace function solicitar_excepcion(p_equipo text, p_inicio timestamptz, p_fin timestamptz,
                                               p_actividad text, p_detalle text, p_justificacion text,
                                               p_docente text default null)
returns solicitudes_excepcion language plpgsql security definer set search_path = public as $$
declare v uuid := _perfil_activo(); v_eq equipos; v_s solicitudes_excepcion; v_p perfiles; v_docente text;
        v_max int := coalesce(politica_int('reservas_activas_max'), 0); v_larga boolean; v_adicional boolean;
        v_sancion timestamptz; v_que text; begin
  select * into v_p from perfiles where id = v;
  if v_p.tipo_usuario is null or nullif(trim(coalesce(v_p.programa, '')), '') is null then
    raise exception 'Complete su perfil antes de enviar una solicitud.';
  end if;
  if not _actividad_valida(p_actividad) then raise exception 'Seleccione el tipo de actividad.'; end if;
  v_docente := _docente_para(p_actividad, p_docente);
  select * into v_eq from equipos where codigo = upper(p_equipo) and not archivado;
  if not found then raise exception 'Equipo no encontrado.'; end if;
  if v_eq.estado <> 'activo' then raise exception 'El equipo no está disponible (%).', replace(v_eq.estado::text, '_', ' '); end if;
  if p_inicio < now() - interval '5 minutes' then raise exception 'La hora de inicio no puede estar en el pasado.'; end if;
  if p_fin <= p_inicio then raise exception 'El fin debe ser posterior al inicio.'; end if;

  -- El mismo candado de crear_reserva: el conteo no cambia mientras se decide.
  perform pg_advisory_xact_lock(hashtextextended('ladme:reservas:' || v::text, 0));
  v_larga := p_fin - p_inicio > make_interval(hours => politica_int('duracion_max_horas'));
  v_adicional := v_max > 0 and not es_staff() and
                 (select count(*) from reservas r
                   where r.usuario_id = v and r.tipo = 'reserva' and r.estado = 'activa' and r.liberada_en is null
                     and r.fin > now()) >= v_max;
  if not v_larga and not v_adicional then
    raise exception 'Esa reserva no necesita solicitud: resérvela directamente.';
  end if;
  if char_length(trim(coalesce(p_justificacion, ''))) < 10 then
    raise exception '%', case when v_larga then 'Explique por qué necesita más tiempo (mínimo 10 caracteres).'
                              else 'Explique por qué necesita otro equipo (mínimo 10 caracteres).' end;
  end if;
  if v_larga and p_fin - p_inicio > make_interval(hours => politica_int('excepcion_max_horas')) then
    raise exception 'Una solicitud admite como máximo % h.', politica_int('excepcion_max_horas');
  end if;
  -- Un equipo adicional se pide con la misma anticipación que una reserva normal.
  if not v_larga and p_inicio > now() + make_interval(days => politica_int('anticipacion_max_dias')) then
    raise exception 'Solo se puede reservar con % días de anticipación.', politica_int('anticipacion_max_dias');
  end if;
  select max(sancion_hasta) into v_sancion from inasistencias
   where usuario_id = v and estado = 'vigente' and sancion_hasta > now();
  if v_sancion is not null then
    raise exception 'No puede enviar solicitudes hasta el % por inasistencias. Si alguna fue un error, apélela desde Mis reservas.', _fmt(v_sancion);
  end if;
  if (select count(*) from solicitudes_excepcion where usuario_id = v and estado = 'pendiente') >= 3 then
    raise exception 'Ya tiene 3 solicitudes pendientes. Espere la respuesta o retire una.';
  end if;
  if exists (select 1 from solicitudes_excepcion
              where usuario_id = v and equipo_id = v_eq.id and estado = 'pendiente' and inicio < p_fin and fin > p_inicio) then
    raise exception 'Ya pidió % para ese horario. Espere la respuesta o retire esa solicitud.', v_eq.codigo;
  end if;

  insert into solicitudes_excepcion (usuario_id, equipo_id, inicio, fin, actividad, detalle, justificacion, docente, larga, adicional)
  values (v, v_eq.id, p_inicio, p_fin, p_actividad, nullif(trim(p_detalle), ''), trim(p_justificacion), v_docente, v_larga, v_adicional)
  returning * into v_s;
  v_que := _solicitud_que(v_larga, v_adicional);
  -- Las largas las resuelve la administración; las de equipo adicional, todo el personal.
  perform _avisar_staff('solicitud_excepcion', 'sol:' || v_s.id,
                        'Solicitud de ' || v_que || ': ' || v_eq.codigo,
                        v_p.nombre || ' pide el equipo ' || v_eq.codigo ||
                        case when v_adicional then ', además de su reserva,' else '' end ||
                        ' del ' || _fmt(p_inicio) || ' al ' || _fmt(p_fin) || '. Revísela en el panel de administración.',
                        '/admin?tab=solicitudes', null, null, v_larga);
  return v_s;
end $$;

-- Equipo adicional: cualquier persona del personal. Reserva larga: solo la administración.
create or replace function resolver_excepcion(p_id uuid, p_aprobar boolean, p_respuesta text default null)
returns solicitudes_excepcion language plpgsql security definer set search_path = public as $$
declare v uuid := _perfil_activo(); v_s solicitudes_excepcion; v_res reservas; v_p perfiles; v_cod text;
        v_sancion timestamptz; v_que text; begin
  if not es_staff() then raise exception 'Solo el personal del laboratorio puede resolver solicitudes.' using errcode = '42501'; end if;
  select * into v_s from solicitudes_excepcion where id = p_id for update;
  if not found then raise exception 'Solicitud no encontrada.'; end if;
  if v_s.larga and not es_admin() then
    raise exception 'Solo un administrador puede resolver solicitudes de reserva larga.' using errcode = '42501';
  end if;
  if v_s.estado <> 'pendiente' then raise exception 'La solicitud ya fue resuelta.'; end if;
  select codigo into v_cod from equipos where id = v_s.equipo_id;
  v_que := _solicitud_que(v_s.larga, v_s.adicional);

  if p_aprobar then
    if v_s.fin <= now() then raise exception 'El intervalo solicitado ya pasó.'; end if;
    -- La reserva la inserta el personal, así que el disparador de sanciones no la frena: se mira aquí.
    select max(sancion_hasta) into v_sancion from inasistencias
     where usuario_id = v_s.usuario_id and estado = 'vigente' and sancion_hasta > now();
    if v_sancion is not null then
      raise exception 'No se puede aprobar: la persona tiene una sanción por inasistencias hasta el %.', _fmt(v_sancion);
    end if;
    select * into v_p from perfiles where id = v_s.usuario_id;
    begin
      insert into reservas (tipo, equipo_id, usuario_id, inicio, fin, actividad, detalle, programa, matricula, tipo_usuario,
                            excepcion, adicional, docente)
      values ('reserva', v_s.equipo_id, v_s.usuario_id, v_s.inicio, v_s.fin, v_s.actividad, v_s.detalle,
              v_p.programa, v_p.matricula, v_p.tipo_usuario, v_s.larga, v_s.adicional, v_s.docente)
      returning * into v_res;
    exception when exclusion_violation then
      raise exception 'No se puede aprobar: el equipo ya tiene otra reserva o bloqueo en ese intervalo.' using errcode = 'P0001';
    end;
    update solicitudes_excepcion
       set estado = 'aprobada', respuesta = nullif(trim(p_respuesta), ''), resuelto_por = v, resuelto_en = now(), reserva_id = v_res.id
     where id = p_id returning * into v_s;
    -- El aviso (y el correo) de confirmación lo genera la propia reserva.
  else
    if char_length(trim(coalesce(p_respuesta, ''))) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update solicitudes_excepcion
       set estado = 'rechazada', respuesta = trim(p_respuesta), resuelto_por = v, resuelto_en = now()
     where id = p_id returning * into v_s;
    perform _avisar(v_s.usuario_id, 'solicitud_rechazada', 'sol_rech:' || v_s.id,
                    'Solicitud de ' || v_que || ' no aprobada',
                    'Su solicitud del equipo ' || v_cod || ' (' || _fmt(v_s.inicio) || ' a ' || _fmt(v_s.fin) ||
                    ') no fue aprobada. Motivo: ' || trim(p_respuesta),
                    '/mis-reservas');
  end if;
  return v_s;
end $$;

-- ===================================================================== B. Llegada con dos equipos
-- Igual que en 0015, pero el código se compara con cada reserva que esté empezando, no solo con una.
create or replace function confirmar_llegada(p_codigo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v uuid := _perfil_activo(); r reservas; v_eq text; a agentes; v_cod text := regexp_replace(coalesce(p_codigo, ''), '\D', '', 'g');
  v_vent bigint := floor(extract(epoch from now()) / 30)::bigint; n int;
  v_ya text; v_pend text[] := '{}'; v_con_faro int := 0;
begin
  select count(*) into n from llegada_intentos where usuario_id = v and creado_en > now() - interval '10 minutes';
  if n >= 5 then
    return jsonb_build_object('ok', false, 'error', 'Demasiados códigos equivocados. Espere unos minutos o pida al personal que registre su llegada.');
  end if;
  for r in select * from reservas
            where usuario_id = v and tipo = 'reserva' and estado = 'activa' and liberada_en is null
              and inicio <= now() + interval '15 minutes' and fin > now()
            order by inicio desc for update loop
    select codigo into v_eq from equipos where id = r.equipo_id;
    if r.llegada_en is not null then
      v_ya := coalesce(v_ya, v_eq);
      continue;
    end if;
    v_pend := v_pend || v_eq;
    select * into a from agentes where equipo_id = r.equipo_id and token_hash is not null;
    if not found then continue; end if;
    v_con_faro := v_con_faro + 1;
    if length(v_cod) = 6 and v_cod in (_faro_codigo_numero(a.qr_secreto, v_eq, v_vent), _faro_codigo_numero(a.qr_secreto, v_eq, v_vent - 1),
                                       _faro_codigo_numero(a.qr_secreto, v_eq, v_vent - 2), _faro_codigo_numero(a.qr_secreto, v_eq, v_vent + 1)) then
      update reservas set llegada_en = now() where id = r.id;
      insert into agente_eventos (equipo_id, tipo, detalle) values (r.equipo_id, 'llegada_qr', jsonb_build_object('reserva', r.codigo_legible, 'via', 'codigo'));
      delete from llegada_intentos where usuario_id = v;
      return jsonb_build_object('ok', true, 'equipo', v_eq);
    end if;
  end loop;
  if cardinality(v_pend) = 0 then
    if v_ya is not null then return jsonb_build_object('ok', true, 'equipo', v_ya, 'ya', true); end if;
    return jsonb_build_object('ok', false, 'error', 'No tiene una reserva que esté empezando ahora.');
  end if;
  if v_con_faro = 0 then
    return jsonb_build_object('ok', false, 'error', array_to_string(v_pend, ' y ') ||
      case when cardinality(v_pend) = 1 then ' no tiene' else ' no tienen' end || ' Faro activo: pida al personal que registre su llegada.');
  end if;
  insert into llegada_intentos (usuario_id) values (v);
  return jsonb_build_object('ok', false, 'error',
    'Ese no es el código de ' || array_to_string(v_pend, ' ni de ') ||
    '. Escriba el que muestra ahora la isla de Faro en el equipo donde está (cambia cada 30 s).');
end $$;

-- ===================================================================== C. Chat y Registro
create or replace function trg_chat_solicitud() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _avisar_chat('solicitud', 'solicitud:' || new.id,
    'Nueva solicitud de ' || _solicitud_que(new.larga, new.adicional) || ' para ' ||
    (select codigo from equipos where id = new.equipo_id) || ' (' ||
    case when new.larga then round(extract(epoch from new.fin - new.inicio) / 86400.0, 1) || ' días'
         else round(extract(epoch from new.fin - new.inicio) / 3600.0, 1) || ' h' end || ').',
    '/admin?tab=solicitudes');
  return new;
end $$;

-- La vista de 0010 con el tipo de solicitud en el texto (el resto queda igual).
create or replace view registro_v as
-- Reservas y bloqueos: cada creación, extensión, liberación, cancelación o cambio.
select h.creado_en as en,
       'reservas'::text as fuente,
       h.accion as tipo,
       e.codigo as equipo,
       (case when coalesce(h.despues ->> 'tipo', r.tipo::text) = 'bloqueo' then 'Bloqueo ' else 'Reserva ' end) ||
       coalesce(h.despues ->> 'codigo_legible', r.codigo_legible, '') || ' ' || h.accion || ' · ' ||
       to_char((h.despues ->> 'inicio')::timestamptz at time zone 'America/Bogota', 'DD/MM HH24:MI') || '–' ||
       to_char((h.despues ->> 'fin')::timestamptz at time zone 'America/Bogota', 'DD/MM HH24:MI') as texto,
       pt.nombre as persona,
       pa.nombre as actor
  from reservas_historial h
  left join reservas r on r.id = h.reserva_id
  left join equipos e on e.id = coalesce((h.despues ->> 'equipo_id')::uuid, r.equipo_id)
  left join perfiles pt on pt.id = coalesce((h.despues ->> 'usuario_id')::uuid, r.usuario_id)
  left join perfiles pa on pa.id = h.actor
union all
-- Faro: vinculación, bloqueos, desbloqueos, órdenes, llegadas, uso sin reserva…
select v.creado_en, 'faro', v.tipo, e.codigo,
       (case v.tipo
          when 'vinculado' then 'Faro vinculado'
          when 'desvinculado' then 'Faro desvinculado'
          when 'inicio' then 'Faro inició'
          when 'uso_sin_reserva' then 'Uso sin reserva'
          when 'llegada_detectada' then 'Llegada detectada por Faro'
          when 'llegada_qr' then 'Llegada con el QR de la isla'
          when 'bloqueo' then 'Pantalla bloqueada'
          when 'desbloqueo' then 'Pantalla desbloqueada'
          when 'desbloqueo_personal' then 'Desbloqueo por el personal'
          when 'desbloqueo_emergencia' then 'Clave de emergencia usada'
          when 'cierre_intentado' then 'Faro cerrado a la fuerza'
          when 'modo' then 'Modo de Faro cambiado'
          when 'comando' then 'Orden remota'
          when 'retirado' then 'Faro retirado del equipo'
          else v.tipo end) ||
       coalesce(' · ' || coalesce(v.detalle ->> 'modo', v.detalle ->> 'orden', v.detalle ->> 'reserva', v.detalle ->> 'por',
                                  v.detalle ->> 'motivo'), ''),
       null, pa.nombre
  from agente_eventos v
  join equipos e on e.id = v.equipo_id
  left join perfiles pa on pa.id = v.actor
union all
-- Resultado de las órdenes remotas.
select c.completado_en, 'faro', 'orden_resultado', e.codigo,
       'Orden «' || c.tipo || '» ' || case when c.ok then 'cumplida' else 'falló' end || coalesce(' · ' || c.resultado, ''),
       null, pa.nombre
  from agente_comandos c
  join equipos e on e.id = c.equipo_id
  left join perfiles pa on pa.id = c.creado_por
 where c.completado_en is not null
union all
-- Fallas reportadas (la descripción no se muestra aquí: puede traer datos personales).
select f.creado_en, 'fallas', 'reporte', e.codigo, 'Falla reportada: ' || f.categoria, p.nombre, p.nombre
  from reportes f join equipos e on e.id = f.equipo_id left join perfiles p on p.id = f.usuario_id
union all
select f.resuelto_en, 'fallas', f.estado, e.codigo,
       'Falla ' || replace(f.estado, '_', ' ') || ': ' || f.categoria || coalesce(' · ' || left(f.respuesta, 160), ''),
       p.nombre, pr.nombre
  from reportes f join equipos e on e.id = f.equipo_id
  left join perfiles p on p.id = f.usuario_id left join perfiles pr on pr.id = f.resuelto_por
 where f.resuelto_en is not null
union all
-- Mantenimientos.
select m.creado_en, 'mantenimiento', m.tipo, e.codigo,
       'Mantenimiento ' || m.tipo || ' · ' ||
       to_char(m.inicio at time zone 'America/Bogota', 'DD/MM HH24:MI') || '–' ||
       to_char(m.fin at time zone 'America/Bogota', 'DD/MM HH24:MI') || ' · ' || left(m.descripcion, 160),
       m.responsable, pc.nombre
  from mantenimientos m join equipos e on e.id = m.equipo_id left join perfiles pc on pc.id = m.creado_por
union all
select m.validado_en, 'mantenimiento', 'validado', e.codigo, 'Mantenimiento validado · ' || left(m.descripcion, 160),
       m.responsable, pv.nombre
  from mantenimientos m join equipos e on e.id = m.equipo_id left join perfiles pv on pv.id = m.validado_por
 where m.validado_en is not null
union all
-- Solicitudes de reserva larga y de equipo adicional.
select s.creado_en, 'solicitudes', 'pendiente', e.codigo,
       'Solicitud de ' || _solicitud_que(s.larga, s.adicional) || ' · ' ||
       case when s.larga then round(extract(epoch from s.fin - s.inicio) / 86400.0, 1) || ' días'
            else to_char(s.inicio at time zone 'America/Bogota', 'DD/MM HH24:MI') || '–' ||
                 to_char(s.fin at time zone 'America/Bogota', 'DD/MM HH24:MI') end,
       p.nombre, p.nombre
  from solicitudes_excepcion s join equipos e on e.id = s.equipo_id left join perfiles p on p.id = s.usuario_id
union all
select s.resuelto_en, 'solicitudes', s.estado, e.codigo,
       'Solicitud ' || s.estado || coalesce(' · ' || left(s.respuesta, 160), ''), p.nombre, pr.nombre
  from solicitudes_excepcion s join equipos e on e.id = s.equipo_id
  left join perfiles p on p.id = s.usuario_id left join perfiles pr on pr.id = s.resuelto_por
 where s.resuelto_en is not null
union all
-- Errores de la app (para soporte).
select x.creado_en, 'errores', x.tipo, null,
       'Error de la app: ' || left(x.mensaje, 180) || coalesce(' · ' || x.ruta, ''), p.nombre, null
  from errores_app x left join perfiles p on p.id = x.usuario_id
union all
-- Comandos de la consola.
select k.creado_en, 'consola', case when k.ok then 'ok' else 'error' end, null,
       '> ' || k.comando || coalesce(' · ' || k.resultado, ''), null, p.nombre
  from consola_registro k left join perfiles p on p.id = k.actor;

revoke all on registro_v from public, anon, authenticated;

-- ===================================================================== Permisos
-- create or replace conserva los permisos de solicitar_excepcion, resolver_excepcion y confirmar_llegada.
revoke execute on function _solicitud_que(boolean, boolean) from public, anon, authenticated;

commit;
