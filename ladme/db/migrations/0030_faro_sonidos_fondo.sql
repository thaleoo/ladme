-- 0030 · Faro 0.9.0: sonidos y fondo con el número del puesto
-- Ejecutar después de 0029. Idempotente.
--
--   A. Sonidos: la isla avisa con un sonido corto al confirmar la llegada, 5 minutos antes del fin,
--      con un anuncio del personal y 1 minuto antes de bloquear la pantalla.
--      * Política faro_sonidos_volumen (0 a 100; 0 = sin sonido en toda la sala).
--      * Interruptor por equipo (agentes.sonidos), con faro_sonidos(equipos, activo), del personal.
--      * Quien tiene la reserva (con la llegada confirmada) silencia su equipo desde la isla hasta que
--        la reserva termine: faro_accion(..., 'silenciar', {silencio}).
--      * Durante una clase no suena nada.
--      faro_estado devuelve «sonidos» {volumen, silencio}, o nada si no debe sonar.
--   B. Fondo: Faro pone en la cuenta compartida un fondo con el número del equipo y un QR a su ficha,
--      y lo vuelve a poner en cada inicio de sesión.
--      * faro_fondo: 0 = no cambiar el fondo · 1 = matriz · 2 = anillo · 3 = cifra · 4 = claro.
--      * faro_fondo_qr: 1 = con QR. faro_fondo_cuentas: cuentas del sistema donde se pone, separadas
--        por comas (por defecto «estudiantes»).
--      faro_estado devuelve «fondo» {estilo, qr, cuentas}, o nada si está apagado.
--   C. faro_panel informa el interruptor de sonidos de cada equipo.
begin;

-- ===================================================================== Políticas
insert into politicas (clave, valor, descripcion) values
  ('faro_sonidos_volumen', '100', 'Faro: volumen de los avisos sonoros de la isla, de 0 a 100 (0 = sin sonido en toda la sala).'),
  ('faro_fondo',           '1',   'Faro: fondo de escritorio con el número del puesto (0 = no cambiar · 1 = matriz · 2 = anillo · 3 = cifra · 4 = claro).'),
  ('faro_fondo_qr',        '1',   'Faro: el fondo lleva un QR a la ficha del equipo (1 = sí, 0 = no).'),
  ('faro_fondo_cuentas',   '"estudiantes"', 'Faro: cuentas del sistema donde se pone el fondo, separadas por comas.')
on conflict (clave) do nothing;

-- ===================================================================== A. Sonidos
alter table agentes add column if not exists sonidos boolean not null default true;
-- La reserva cuyo titular silenció el equipo: el silencio termina con ella.
alter table agentes add column if not exists silencio_reserva uuid;
-- Nuevo evento «sonidos»: el personal encendió o apagó los sonidos de un equipo.
alter table agente_eventos drop constraint if exists agente_eventos_tipo_check;
alter table agente_eventos add constraint agente_eventos_tipo_check check (tipo in (
  'vinculado', 'desvinculado', 'inicio', 'uso_sin_reserva', 'llegada_detectada', 'bloqueo', 'desbloqueo',
  'desbloqueo_personal', 'desbloqueo_emergencia', 'cierre_intentado', 'modo', 'cierre_forzado', 'actualizado',
  'clase_inicio', 'clase_fin', 'llegada_qr', 'comando', 'retirado', 'accion', 'suspension', 'reanudado',
  'codigos_fallidos', 'sonidos'));

create or replace function faro_sonidos(p_equipos text[], p_activo boolean) returns int
language plpgsql security definer set search_path = public as $$
declare v uuid := _faro_staff(); n int; begin
  with c as (
    update agentes a set sonidos = p_activo
      from equipos e
     where e.id = a.equipo_id and a.sonidos <> p_activo
       and (p_equipos is null or e.codigo = any (select upper(x) from unnest(p_equipos) x))
    returning a.equipo_id
  ), ev as (
    insert into agente_eventos (equipo_id, tipo, detalle, actor)
    select equipo_id, 'sonidos', jsonb_build_object('activo', p_activo), v from c
  )
  select count(*) into n from c;
  return n;
end $$;

do $$ begin
  if not exists (select 1 from pg_proc where proname = '_faro_accion_0027') then
    alter function faro_accion(text, text, jsonb) rename to _faro_accion_0027;
  end if;
end $$;
revoke execute on function _faro_accion_0027(text, text, jsonb) from public, anon, authenticated;

create or replace function faro_accion(p_token text, p_accion text, p_datos jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a agentes; r reservas; v_silencio boolean;
begin
  if p_accion <> 'silenciar' then return _faro_accion_0027(p_token, p_accion, p_datos); end if;
  select * into a from agentes where token_hash = _faro_hash_token(p_token) and token_hash is not null;
  if not found then raise exception 'Faro no está vinculado a ningún equipo.' using errcode = '28000'; end if;
  r := _reserva_vigente(a.equipo_id);
  if r.id is null then raise exception 'Este equipo no tiene una reserva vigente.'; end if;
  if r.llegada_en is null then raise exception 'Primero confirme su asistencia en este equipo.'; end if;
  if (select count(*) from agente_eventos where equipo_id = a.equipo_id and tipo = 'accion' and creado_en > now() - interval '1 hour') >= 20 then
    raise exception 'Demasiadas acciones desde este equipo. Intente más tarde.';
  end if;
  v_silencio := coalesce((p_datos ->> 'silencio')::boolean, true);
  update agentes set silencio_reserva = case when v_silencio then r.id end where equipo_id = a.equipo_id;
  insert into agente_eventos (equipo_id, tipo, detalle)
  values (a.equipo_id, 'accion', jsonb_build_object('accion', 'silenciar', 'silencio', v_silencio));
  return jsonb_build_object('ok', true, 'texto',
    case when v_silencio then 'Sonidos apagados hasta que termine tu reserva.' else 'Sonidos encendidos.' end);
end $$;

-- ===================================================================== A y B. Estado para Faro
do $$ begin
  if not exists (select 1 from pg_proc where proname = '_faro_estado_0028') then
    alter function faro_estado(text, jsonb) rename to _faro_estado_0028;
  end if;
end $$;
revoke execute on function _faro_estado_0028(text, jsonb) from public, anon, authenticated;

create or replace function faro_estado(p_token text, p_info jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v jsonb; a agentes; r reservas;
        v_volumen int := least(greatest(coalesce(politica_int('faro_sonidos_volumen'), 0), 0), 100);
        v_fondo int := coalesce(politica_int('faro_fondo'), 0);
begin
  v := _faro_estado_0028(p_token, p_info);
  select * into a from agentes where token_hash = _faro_hash_token(p_token) and token_hash is not null;
  if not found then return v; end if;
  -- Sin sonido si está apagado en la sala o en el equipo, o si hay una clase en curso.
  if v_volumen > 0 and a.sonidos and not exists (
       select 1 from reservas x where x.equipo_id = a.equipo_id and x.estado = 'activa' and x.clase_id is not null
          and x.inicio <= now() and x.fin > now()) then
    r := _reserva_vigente(a.equipo_id);
    v := v || jsonb_build_object('sonidos', jsonb_build_object(
           'volumen', v_volumen, 'silencio', coalesce(r.id is not null and a.silencio_reserva = r.id, false)));
  end if;
  if v_fondo between 1 and 4 then
    v := v || jsonb_build_object('fondo', jsonb_build_object(
           'estilo', (array['matriz', 'anillo', 'cifra', 'claro'])[v_fondo],
           'qr', coalesce(politica_int('faro_fondo_qr'), 1) = 1,
           'cuentas', coalesce((select jsonb_agg(c) from (
                        select lower(btrim(x)) as c
                          from unnest(string_to_array((select valor #>> '{}' from politicas where clave = 'faro_fondo_cuentas'), ',')) x
                         where btrim(x) <> '') q), '[]'::jsonb)));
  end if;
  return v;
end $$;

-- ===================================================================== C. Panel del personal
do $$ begin
  if not exists (select 1 from pg_proc where proname = '_faro_panel_0028') then
    alter function faro_panel() rename to _faro_panel_0028;
  end if;
end $$;
revoke execute on function _faro_panel_0028() from public, anon, authenticated;

create or replace function faro_panel() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb := _faro_panel_0028();
begin
  return jsonb_set(v, '{equipos}', coalesce((
           select jsonb_agg(x || jsonb_build_object(
                    'sonidos', coalesce((select a.sonidos from agentes a join equipos e on e.id = a.equipo_id
                                          where e.codigo = x ->> 'codigo'), true))
                  order by o)
             from jsonb_array_elements(v -> 'equipos') with ordinality t(x, o)), '[]'::jsonb));
end $$;

-- ===================================================================== Permisos
revoke execute on function faro_sonidos(text[], boolean), faro_panel() from public, anon;
grant execute on function faro_sonidos(text[], boolean), faro_panel() to authenticated;
revoke execute on function faro_accion(text, text, jsonb), faro_estado(text, jsonb) from public;
grant execute on function faro_accion(text, text, jsonb), faro_estado(text, jsonb) to anon, authenticated;

commit;
