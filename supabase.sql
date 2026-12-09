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
