-- Astra Olympus leaderboard. Paste all of this into Supabase > SQL Editor and press Run.
-- Safe to run more than once.

create table if not exists public.players (
  pid        uuid primary key,
  secret     uuid not null,
  name       text not null check (char_length(name) between 2 and 16),
  country    text not null check (country ~ '^[A-Z]{2}$'),
  best       integer not null default 0 check (best >= 0),
  best_level integer not null default 1,
  updated_at timestamptz not null default now()
);
create index if not exists players_best_idx on public.players (best desc);
create index if not exists players_country_best_idx on public.players (country, best desc);

-- Lock the table: nobody reads or writes it directly. The game only uses the two functions below.
alter table public.players enable row level security;
revoke all on public.players from anon, authenticated;

create or replace function public.submit_score(p_pid uuid, p_secret uuid, p_name text, p_country text, p_score integer, p_level integer)
returns void language plpgsql security definer set search_path = public as $$
declare cur public.players%rowtype;
begin
  p_name := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  p_country := upper(coalesce(p_country, ''));
  if p_score is null or p_score < 0 or p_score > 10000000 then raise exception 'bad score'; end if;
  if p_level is null or p_level < 1 or p_level > 2000 then raise exception 'bad level'; end if;
  select * into cur from public.players where pid = p_pid;
  if not found then
    insert into public.players (pid, secret, name, country, best, best_level)
    values (p_pid, p_secret, p_name, p_country, p_score, p_level);
  elsif cur.secret <> p_secret then
    raise exception 'not your player id';
  else
    update public.players set
      name = p_name, country = p_country,
      best_level = case when p_score > cur.best then p_level else cur.best_level end,
      best = greatest(cur.best, p_score),
      updated_at = case when p_score > cur.best then now() else cur.updated_at end
    where pid = p_pid;
  end if;
end $$;

create or replace function public.get_board(p_country text default null, p_pid uuid default null)
returns json language sql stable security definer set search_path = public as $$
  select json_build_object(
    'top', coalesce((
      select json_agg(t) from (
        select pid, name, country, best as score, best_level as level
        from public.players
        where best > 0 and (p_country is null or country = upper(p_country))
        order by best desc, updated_at asc
        limit 20) t), '[]'::json),
    'me', (
      select json_build_object('score', m.best, 'rank',
        (select count(*) + 1 from public.players o
         where o.best > m.best and (p_country is null or o.country = upper(p_country))))
      from public.players m
      where m.pid = p_pid and m.best > 0 and (p_country is null or m.country = upper(p_country)))
  );
$$;

revoke all on function public.submit_score(uuid, uuid, text, text, integer, integer) from public;
revoke all on function public.get_board(text, uuid) from public;
grant execute on function public.submit_score(uuid, uuid, text, text, integer, integer) to anon, authenticated;
grant execute on function public.get_board(text, uuid) to anon, authenticated;
