-- Classifica mondiale del mese di Yatzy con Tziu Gonario.
-- Una riga per telefono, categoria e mese. Nessun accesso diretto alla tabella:
-- si passa solo dalle funzioni submit_score e top_scores, che controllano i dati.

create table if not exists public.scores (
  dev        text not null check (char_length(dev) between 6 and 40),
  mode       text not null check (mode in ('classic', 'rainbow', 'iper', 'battle', 'drink', 'adventure')),
  month      text not null check (month ~ '^\d{4}-\d{2}$'),
  name       text not null check (char_length(name) between 1 and 14),
  char       text check (char is null or char_length(char) <= 20),
  score      int  not null check (score >= 0),
  updated_at timestamptz not null default now(),
  primary key (dev, mode, month)
);
create index if not exists scores_board on public.scores (mode, month, score desc, updated_at);

alter table public.scores enable row level security;   -- nessuna policy: niente accesso diretto
revoke all on public.scores from anon, authenticated;

-- mese corrente, ora italiana
create or replace function public.lb_month() returns text
language sql stable set search_path = '' as $$
  select to_char(now() at time zone 'Europe/Rome', 'YYYY-MM')
$$;

-- nomi non accettabili in una classifica pubblica: diventano "Pastore"
create or replace function public.lb_clean_name(n text) returns text
language sql immutable set search_path = '' as $$
  select case
    when lower(regexp_replace(n, '[^[:alnum:]]', '', 'g')) ~ '(negr|frocio|froci|ricchion|nazi|hitler|duce|puttan|troia|zoccol|vaffan|porcodio|porcamadonna|diocan|diobo|dioporc|madonnapu|stupr|pedofil)'
      then 'Pastore'
    else n end
$$;

-- Invia un punteggio. Categorie "migliore del mese": classic, rainbow, iper, adventure (stelle).
-- Categorie "vittorie del mese": battle, drink (p_score = 1 per ogni vittoria).
-- Restituisce posizione e numero di giocatori del mese in quella categoria.
create or replace function public.submit_score(p_dev text, p_name text, p_char text, p_mode text, p_score int)
returns table (pos int, total int)
language plpgsql security definer set search_path = '' as $$
declare
  m    text := public.lb_month();
  lim  int;
  wins boolean := p_mode in ('battle', 'drink');
  prev record;
  mine int;
begin
  lim := case p_mode when 'classic' then 1600 when 'rainbow' then 1800 when 'iper' then 5000
                     when 'adventure' then 27 when 'battle' then 1 when 'drink' then 1 else -1 end;
  if lim < 0 or p_score is null or p_score < 0 or p_score > lim then raise exception 'punteggio non valido'; end if;
  if p_dev is null or char_length(p_dev) not between 6 and 40 then raise exception 'telefono non valido'; end if;
  p_name := left(btrim(coalesce(p_name, '')), 14);
  if p_name = '' then p_name := 'Pastore'; end if;
  p_name := public.lb_clean_name(p_name);
  p_char := left(nullif(btrim(coalesce(p_char, '')), ''), 20);

  select s.score, s.updated_at into prev from public.scores s where s.dev = p_dev and s.mode = p_mode and s.month = m;

  if not found then
    insert into public.scores (dev, mode, month, name, char, score) values (p_dev, p_mode, m, p_name, p_char, p_score);
  elsif now() - prev.updated_at < interval '45 seconds' then
    null;                                                         -- troppi invii ravvicinati: ignoro
  else
    update public.scores s
       set score = case when wins then s.score + p_score else greatest(s.score, p_score) end,
           name = p_name, char = p_char, updated_at = now()
     where s.dev = p_dev and s.mode = p_mode and s.month = m;
  end if;

  select s.score into mine from public.scores s where s.dev = p_dev and s.mode = p_mode and s.month = m;
  return query
    select (select count(*)::int + 1 from public.scores s where s.mode = p_mode and s.month = m and s.score > mine),
           (select count(*)::int from public.scores s where s.mode = p_mode and s.month = m);
end
$$;

-- Primi del mese in una categoria (senza mostrare l'identificativo dei telefoni).
-- Se si passa il proprio p_dev, la propria riga è segnata e, se fuori dai primi, aggiunta in fondo.
create or replace function public.top_scores(p_mode text, p_dev text default null, p_month text default null, p_limit int default 50)
returns table (pos int, name text, char text, score int, me boolean)
language sql stable security definer set search_path = '' as $$
  with b as (
    select s.dev, s.name, s.char, s.score,
           (rank() over (order by s.score desc))::int as pos,
           row_number() over (order by s.score desc, s.updated_at) as rn
      from public.scores s
     where s.mode = p_mode and s.month = coalesce(p_month, public.lb_month())
  )
  select b.pos, b.name, b.char, b.score, (p_dev is not null and b.dev = p_dev)
    from b
   where b.rn <= least(greatest(p_limit, 1), 100) or (p_dev is not null and b.dev = p_dev)
   order by b.rn
$$;

revoke all on function public.submit_score(text, text, text, text, int) from public;
revoke all on function public.top_scores(text, text, text, int) from public;
grant execute on function public.submit_score(text, text, text, text, int) to anon;
grant execute on function public.top_scores(text, text, text, int) to anon;
