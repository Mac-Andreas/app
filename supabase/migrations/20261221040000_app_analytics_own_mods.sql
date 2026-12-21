-- The players' own mods (MacAndreas's Your Mods: what they put in their Mods
-- folder themselves), for the site's charts of the ones most used. Additive:
-- one new table, three new functions, and the summary made again with one
-- more key, own_mods. Nothing there is altered.
--
-- The app sends each one turned on with the catalogue's mods (the mods_on
-- event's props.own: [{name, kind}], the folder's or the archive's name as
-- the player has it, and the loader it needs: asi, cleo, modloader or all).
-- A rude word in a name is starred on the site ("f*ck"): its first letter
-- kept, its vowels starred. The words are in app_analytics_hidden_words,
-- which nobody but the database's owner can read (no policy, no grant), so
-- the list can't be looked up to get round it; they are put there apart
-- from this file, which is public. The names as sent are kept for the
-- maintainers (app_analytics_own_mods_raw, also owner only).
--
--   own_mods.installs  how many installs sent their mods
--   own_mods.mods      [{name, kind, installs, share}]  the 50 most used, names starred
--   own_mods.by_kind   [{kind, installs, mods}]

create table if not exists public.app_analytics_hidden_words (
  word text primary key check (word = lower(word) and length(word) between 2 and 40)
);
alter table public.app_analytics_hidden_words enable row level security;
revoke all on table public.app_analytics_hidden_words from public, anon, authenticated;

-- A name with every hidden word in it starred: a whole word only (letters
-- around it end it; "Assassin" keeps its "ass"), any case; the word's first
-- letter kept, its vowels after it starred ("f*ck", "sh*t"), or its middle
-- letters where it has no vowel to star.
create or replace function public.app_analytics_star(p_name text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  out text := coalesce(p_name, '');
  w record;
  m text;
  starred text;
begin
  for w in select word from public.app_analytics_hidden_words order by length(word) desc loop
    loop
      m := substring(out from '(?i)(?:^|[^[:alpha:]])(' || regexp_replace(w.word, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g') || ')(?:[^[:alpha:]]|$)');
      exit when m is null;
      starred := left(m, 1) || regexp_replace(substr(m, 2), '[aeiouAEIOU]', '*', 'g');
      if starred = m and length(m) > 2 then
        starred := left(m, 1) || repeat('*', length(m) - 2) || right(m, 1);
      end if;
      exit when starred = m;
      out := regexp_replace(out, '(?i)(^|[^[:alpha:]])' || regexp_replace(m, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g') || '([^[:alpha:]]|$)',
                            '\1' || replace(starred, '\', '\\') || '\2');
    end loop;
  end loop;
  return out;
end
$$;

-- Each install's last list (its newest mods_on), its own mods in it.
create or replace function public.app_analytics_own_mods_rows(p_days integer default 90)
returns table (install_id uuid, name text, kind text)
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  last as (
    select distinct on (a.install_id) a.install_id, a.props
    from public.app_analytics a, w
    where a.event_name = 'mods_on'
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
    order by a.install_id, coalesce(a.client_ts, a.received_at) desc
  )
  select l.install_id,
         left(btrim(x.item->>'name'), 80),
         case when x.item->>'kind' in ('asi', 'cleo', 'modloader', 'all') then x.item->>'kind' else 'all' end
  from last l
  cross join lateral jsonb_array_elements(
    case when jsonb_typeof(l.props->'own') = 'array' then l.props->'own' else '[]'::jsonb end) as x(item)
  where jsonb_typeof(x.item) = 'object' and length(btrim(coalesce(x.item->>'name', ''))) between 1 and 200
$$;

-- For the site: the most used, by their names starred (one name in any case
-- counted once), and how many of each kind.
create or replace function public.app_analytics_own_mods(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with r as (select * from public.app_analytics_own_mods_rows(p_days)),
  total as (select count(distinct install_id) as n from r),
  m as (
    select lower(name) as key, min(name) as name, mode() within group (order by kind) as kind,
           count(distinct install_id) as installs
    from r group by lower(name)
  )
  select jsonb_build_object(
    'installs', (select n from total),
    'mods', coalesce((
      select jsonb_agg(jsonb_build_object('name', public.app_analytics_star(t.name), 'kind', t.kind, 'installs', t.installs,
                                          'share', round(t.installs::numeric / nullif((select n from total), 0), 3))
                       order by t.installs desc, t.key)
      from (select * from m order by installs desc, key limit 50) t), '[]'::jsonb),
    'by_kind', coalesce((
      select jsonb_agg(jsonb_build_object('kind', k.kind, 'installs', k.installs, 'mods', k.mods) order by k.installs desc, k.kind)
      from (select kind, count(distinct install_id) as installs, count(distinct lower(name)) as mods from r group by kind) k), '[]'::jsonb)
  )
$$;

-- For the maintainers only (the database's owner, the service key): each
-- name as sent beside the site's, how many installs have it.
create or replace function public.app_analytics_own_mods_raw(p_days integer default 90)
returns table (name text, shown text, kind text, installs bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select r.name, public.app_analytics_star(r.name), min(r.kind), count(distinct r.install_id)
  from public.app_analytics_own_mods_rows(p_days) r
  group by r.name
  order by 4 desc, 1
$$;

-- The summary made again: as before, with own_mods.
create or replace function public.app_analytics_summary(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'generated_at', now(),
    'days', least(greatest(coalesce(p_days, 90), 1), 180),
    'usage', public.app_analytics_usage(p_days),
    'mix', public.app_analytics_mix(p_days),
    'recompile', public.app_analytics_recompile(p_days),
    'performance', public.app_analytics_performance(p_days),
    'chips', public.app_analytics_chips(p_days),
    'machines', public.app_analytics_machines(p_days),
    'mac_config', public.app_analytics_mac_config(p_days),
    'last_sessions', public.app_analytics_last_sessions(p_days),
    'mods', public.app_analytics_mods(p_days),
    'own_mods', public.app_analytics_own_mods(p_days),
    'lens', public.app_analytics_lens(p_days)
  )
$$;

-- Who may call them: the site's summary and own_mods, anyone, as the others;
-- the rows, the raw list and the starring, only the owner.
revoke all on function public.app_analytics_star(text) from public, anon, authenticated;
revoke all on function public.app_analytics_own_mods_rows(integer) from public, anon, authenticated;
revoke all on function public.app_analytics_own_mods_raw(integer) from public, anon, authenticated;
revoke all on function public.app_analytics_own_mods(integer) from public;
grant execute on function public.app_analytics_own_mods(integer) to anon, authenticated;
