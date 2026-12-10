-- Palmera Resort · base de datos
-- Pega TODO este texto en Supabase → SQL Editor → New query y pulsa "Run".

-- 1) Perfil público de cada jugador (lo que ven los amigos)
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  name text not null unique check (char_length(name) between 3 and 20),
  lvl int not null default 1,
  app int not null default 0,
  isl int not null default 0,
  n int not null default 1,
  b jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
create policy "Todos ven los perfiles" on public.profiles for select using (true);
create policy "Cada uno crea su perfil" on public.profiles for insert with check (auth.uid() = id);
create policy "Cada uno edita su perfil" on public.profiles for update using (auth.uid() = id) with check (auth.uid() = id);

-- 2) Partida guardada (privada: solo la ve su dueño)
create table if not exists public.saves (
  id uuid primary key references auth.users on delete cascade,
  data jsonb not null,
  pt double precision not null default 0,
  updated_at timestamptz not null default now()
);
alter table public.saves enable row level security;
create policy "Solo veo mi partida" on public.saves for select using (auth.uid() = id);
create policy "Solo creo mi partida" on public.saves for insert with check (auth.uid() = id);
create policy "Solo guardo mi partida" on public.saves for update using (auth.uid() = id) with check (auth.uid() = id);

-- 3) Regalos entre amigos
create table if not exists public.gifts (
  id bigint generated always as identity primary key,
  to_id uuid not null references auth.users on delete cascade,
  from_id uuid not null references auth.users on delete cascade,
  k text not null check (k in ('shells','fruit')),
  n int not null check (n between 1 and 5),
  created_at timestamptz not null default now()
);
alter table public.gifts enable row level security;
create policy "Envío regalos en mi nombre" on public.gifts for insert with check (auth.uid() = from_id and to_id <> from_id);
create policy "Veo mis regalos" on public.gifts for select using (auth.uid() = to_id or auth.uid() = from_id);
create policy "Recojo mis regalos" on public.gifts for delete using (auth.uid() = to_id);

-- 4) Permisos de acceso (necesarios en proyectos nuevos; las reglas de arriba siguen aplicando)
grant usage on schema public to anon, authenticated;
grant select on public.profiles to anon, authenticated;
grant insert, update on public.profiles to authenticated;
grant select, insert, update on public.saves to authenticated;
grant select, insert, delete on public.gifts to authenticated;

-- 5) Islas en directo y limpiar basura de amigos
alter table public.profiles add column if not exists t jsonb not null default '[]'::jsonb;
create table if not exists public.cleanups (
  id bigint generated always as identity primary key,
  to_id uuid not null references auth.users on delete cascade,
  from_id uuid not null references auth.users on delete cascade,
  x int not null,
  y int not null,
  created_at timestamptz not null default now()
);
alter table public.cleanups enable row level security;
create policy "Veo las limpiezas de mi isla" on public.cleanups for select using (auth.uid() = to_id);
create policy "Limpio islas de otros" on public.cleanups for insert with check (auth.uid() = from_id and from_id <> to_id);
create policy "Borro las limpiezas de mi isla" on public.cleanups for delete using (auth.uid() = to_id);
grant select, insert, delete on public.cleanups to authenticated;
grant usage on all sequences in schema public to authenticated;

-- 6) Avatar del jugador
alter table public.profiles add column if not exists av text not null default 'tiki';

-- 7) Nombre propio de la isla
alter table public.profiles add column if not exists iname text;

-- 8) Todas las islas del jugador (para las visitas)
alter table public.profiles add column if not exists isls jsonb;

-- 9) Ranking semanal
alter table public.profiles add column if not exists wk int;
alter table public.profiles add column if not exists wkp int not null default 0;
alter table public.profiles add column if not exists pw int;
alter table public.profiles add column if not exists pwp int;

-- 10) Pedir ayuda a amigos
alter table public.profiles add column if not exists req jsonb;
alter table public.gifts add column if not exists h boolean not null default false;

-- 11) Protección: límites anti-trampas y anti-spam (se puede ejecutar más de una vez)
-- 11a. La lista de jugadores solo la ven jugadores con cuenta
drop policy if exists "Todos ven los perfiles" on public.profiles;
drop policy if exists "Jugadores ven los perfiles" on public.profiles;
create policy "Jugadores ven los perfiles" on public.profiles for select to authenticated using (true);
revoke select on public.profiles from anon;
-- Para el registro: comprobar si un nombre está cogido sin poder leer la lista
create or replace function public.name_taken(nm text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.profiles p where lower(p.name) = lower($1));
$$;
revoke all on function public.name_taken(text) from public;
grant execute on function public.name_taken(text) to anon, authenticated;

-- 11b. Topes de tamaño y valores razonables (no se comprueban los datos que ya existen)
do $$ begin
  if not exists (select 1 from pg_constraint where conname='prof_tam') then
    alter table public.profiles add constraint prof_tam check (
      pg_column_size(b) < 100000 and pg_column_size(t) < 30000
      and (isls is null or pg_column_size(isls) < 400000) and (req is null or pg_column_size(req) < 2000)
      and (iname is null or char_length(iname) <= 40) and lvl between 1 and 300
      and app between 0 and 100000 and n between 1 and 20) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='save_tam') then
    alter table public.saves add constraint save_tam check (pg_column_size(data) < 1000000) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='clean_xy') then
    alter table public.cleanups add constraint clean_xy check (x between -5 and 40 and y between -5 and 40) not valid;
  end if;
end $$;

-- 11c. Ranking y nivel: no se pueden sumar puntos más rápido de lo que da el juego
alter table public.profiles add column if not exists srv_at timestamptz;
alter table public.profiles add column if not exists rkb real;
create or replace function public.prof_guard() returns trigger
language plpgsql set search_path = public as $$
declare
  mins real := 0; bud real; base int; today int := floor(extract(epoch from now()) / 86400);
begin
  if tg_op = 'INSERT' then
    if exists (select 1 from public.profiles where id = new.id) then return new; end if;  -- upsert: lo controla la parte de UPDATE
    new.wkp := least(coalesce(new.wkp, 0), 8000);
    new.pwp := least(new.pwp, 8000);
    new.lvl := least(new.lvl, 60);
    new.srv_at := now(); new.rkb := 0;
    return new;
  end if;
  if old.srv_at is not null then mins := greatest(0, extract(epoch from now() - old.srv_at) / 60); else mins := 1e6; end if;
  -- nivel: como mucho 2 de golpe y 1 más cada 5 minutos
  if new.lvl > old.lvl + 2 + floor(mins / 5) then new.lvl := old.lvl + 2 + floor(mins / 5)::int; end if;
  -- día del ranking fuera de rango: se ignora el cambio
  if new.wk is not null and (new.wk > today + 1 or new.wk < today - 1) then
    new.wk := old.wk; new.wkp := old.wkp; new.pw := old.pw; new.pwp := old.pwp;
  end if;
  -- bolsa de puntos: se rellena 60 por minuto hasta 8000
  bud := least(8000, coalesce(old.rkb, 8000) + 60 * mins);
  if new.wk is not distinct from old.wk then
    new.pw := old.pw; new.pwp := old.pwp;            -- el día anterior no se toca
    base := coalesce(old.wkp, 0);
  else
    if new.pw is distinct from old.pw then
      if new.pw is not distinct from old.wk then new.pwp := least(coalesce(new.pwp, 0), coalesce(old.wkp, 0));
      else new.pwp := least(coalesce(new.pwp, 0), 8000); end if;
    else new.pwp := old.pwp; end if;
    base := 0;
  end if;
  if coalesce(new.wkp, 0) > base + bud then new.wkp := base + floor(bud)::int; end if;
  new.rkb := bud - greatest(0, coalesce(new.wkp, 0) - base);
  new.srv_at := now();
  return new;
end $$;
drop trigger if exists prof_guard on public.profiles;
create trigger prof_guard before insert or update on public.profiles for each row execute function public.prof_guard();

-- 11d. Registro interno de regalos y limpiezas (los jugadores no pueden verlo ni tocarlo)
create table if not exists public.act_log (
  id bigint generated always as identity primary key,
  kind text not null, from_id uuid not null, to_id uuid not null,
  at timestamptz not null default now()
);
create index if not exists act_log_i on public.act_log (kind, from_id, to_id, at);
alter table public.act_log enable row level security;
revoke all on public.act_log from anon, authenticated;

-- 11e. Regalos: 1 cada 10 minutos por amigo; ayuda 1 cada 12 h y solo si hay petición abierta
create or replace function public.gift_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare k text := case when coalesce(new.h, false) then 'help' else 'gift' end;
begin
  delete from public.act_log where at < now() - interval '3 days';
  if (select count(*) from public.gifts where to_id = new.to_id) >= 100 then
    raise exception 'Demasiados regalos pendientes';
  end if;
  if (select count(*) from public.act_log where kind in ('gift','help') and from_id = new.from_id
      and at > now() - interval '1 hour') >= 40 then
    raise exception 'Demasiados regalos seguidos';
  end if;
  if k = 'help' then
    if not exists (select 1 from public.profiles where id = new.to_id and req is not null) then
      raise exception 'No hay petición de ayuda';
    end if;
    if exists (select 1 from public.act_log where kind = 'help' and from_id = new.from_id and to_id = new.to_id
               and at > now() - interval '12 hours') then
      raise exception 'Ya has ayudado a este amigo';
    end if;
  elsif exists (select 1 from public.act_log where kind = 'gift' and from_id = new.from_id and to_id = new.to_id
                and at > now() - interval '9 minutes') then
    raise exception 'Espera para enviar otro regalo';
  end if;
  insert into public.act_log (kind, from_id, to_id) values (k, new.from_id, new.to_id);
  new.created_at := now();
  return new;
end $$;
drop trigger if exists gift_guard on public.gifts;
create trigger gift_guard before insert on public.gifts for each row execute function public.gift_guard();

-- 11f. Basura en islas de amigos: 10 al día por isla y 200 pendientes como mucho
create or replace function public.clean_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.act_log where kind = 'clean' and from_id = new.from_id and to_id = new.to_id
      and at > now() - interval '24 hours') >= 10 then
    raise exception 'Ya has limpiado bastante esta isla hoy';
  end if;
  if (select count(*) from public.cleanups where to_id = new.to_id) >= 200 then
    raise exception 'Demasiadas limpiezas pendientes';
  end if;
  insert into public.act_log (kind, from_id, to_id) values ('clean', new.from_id, new.to_id);
  new.created_at := now();
  return new;
end $$;
drop trigger if exists clean_guard on public.cleanups;
create trigger clean_guard before insert on public.cleanups for each row execute function public.clean_guard();
