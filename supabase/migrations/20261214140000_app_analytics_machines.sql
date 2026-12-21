-- The benchmarks' Macs (mac-andreas.github.io, its Macs list) and frame
-- rates by chip, added to app_analytics_summary. Additive: two new
-- functions, and the summary made again with them in it.
--
-- Each Mac is listed under a code, never its install id: "MA-" and the first
-- six hex digits of SHA-256("macandreas-bench:" + the install id), one way
-- (MacAndreas shows a Mac its own code: App Settings, Privacy). A Mac's row
-- holds its chip, memory, macOS, newest build and its own totals: games
-- played and their frame rates, Recompiles, how its sessions ended. Not its
-- language, its mods or its Lens summary, and no single event.
--
-- Frame rates are of the seconds played (a second's count of frames
-- presented, not in the menu or loading), from sessions played a minute or
-- more: the average (weighted by time played), the median of the sessions'
-- medians, of their slowest tenth, their 1% and 0.1% lows (the slowest 1%
-- and 0.1% of seconds; games from Build 224 on), and the lowest and highest
-- second seen.

-- A Mac's code.
create or replace function public.app_analytics_code(p_install uuid)
returns text
language sql
immutable
set search_path = ''
as $$
  select 'MA-' || upper(substr(encode(sha256(convert_to('macandreas-bench:' || p_install::text, 'UTF8')), 'hex'), 1, 6))
$$;

-- The game sessions in the window, their numbers.
create or replace function public.app_analytics_sessions(p_days integer)
returns table (
  install_id uuid, chip text, memory_class text, play_seconds numeric, outcome text,
  fps_avg numeric, fps_median numeric, fps_p10 numeric, fps_p1 numeric, fps_p01 numeric, fps_min numeric,
  fps_max numeric
)
language sql
stable
security definer
set search_path = ''
as $$
  select a.install_id, a.chip, a.memory_class,
         public.app_analytics_num(a.props->'play_seconds'),
         coalesce(a.props->>'outcome', 'unknown'),
         public.app_analytics_num(a.props->'fps_avg'),
         public.app_analytics_num(a.props->'fps_median'),
         public.app_analytics_num(a.props->'fps_p10'),
         public.app_analytics_num(a.props->'fps_p1'),
         public.app_analytics_num(a.props->'fps_p01'),
         public.app_analytics_num(a.props->'fps_min'),
         public.app_analytics_num(a.props->'fps_max')
  from public.app_analytics a
  where a.event_name = 'game_session'
    and a.received_at >= now() - make_interval(days => least(greatest(coalesce(p_days, 90), 1), 180))
    and a.props->>'test' is distinct from 'true'
$$;

-- Frame rates by chip, and by chip and memory.
create or replace function public.app_analytics_chips(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with s as (select * from public.app_analytics_sessions(p_days)),
  keyed as (
    select s.*, k.kind, k.chip_key, k.memory_key
    from s cross join lateral (values
      ('chip', coalesce(nullif(s.chip, ''), 'unknown'), null::text),
      ('chip_memory', coalesce(nullif(s.chip, ''), 'unknown'), coalesce(nullif(s.memory_class, ''), 'unknown'))
    ) as k(kind, chip_key, memory_key)
  ),
  g as (
    select kind, chip_key, memory_key,
           count(*) as sessions,
           count(distinct install_id) as installs,
           count(*) filter (where outcome <> 'quit') as ended_badly,
           sum(play_seconds) as play_seconds,
           sum(fps_avg * play_seconds) filter (where play_seconds >= 60 and fps_avg is not null)
             / nullif(sum(play_seconds) filter (where play_seconds >= 60 and fps_avg is not null), 0) as fps_avg,
           percentile_cont(0.5) within group (order by fps_median) filter (where play_seconds >= 60) as fps_median,
           percentile_cont(0.5) within group (order by fps_p10) filter (where play_seconds >= 60) as fps_p10,
           percentile_cont(0.5) within group (order by fps_p1) filter (where play_seconds >= 60) as fps_p1,
           percentile_cont(0.5) within group (order by fps_p01) filter (where play_seconds >= 60) as fps_p01,
           min(fps_min) filter (where play_seconds >= 60) as fps_min,
           max(fps_max) filter (where play_seconds >= 60) as fps_max
    from keyed group by kind, chip_key, memory_key
  )
  select jsonb_build_object(
    'days', least(greatest(coalesce(p_days, 90), 1), 180),
    'sessions', (select count(*) from s)
  ) || coalesce((
    select jsonb_object_agg('by_' || kind, rows)
    from (select kind, jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                   'chip', chip_key, 'memory_gb', memory_key,
                   'sessions', sessions, 'installs', installs,
                   'play_hours', round(coalesce(play_seconds, 0) / 3600, 1),
                   'crash_rate', round(ended_badly::numeric / nullif(sessions, 0), 3),
                   'fps_avg', round(fps_avg, 1),
                   'fps_median', round(fps_median::numeric, 1), 'fps_p10', round(fps_p10::numeric, 1),
                   'fps_p1', round(fps_p1::numeric, 1), 'fps_p01', round(fps_p01::numeric, 1),
                   'fps_min', fps_min, 'fps_max', fps_max))
                 order by sessions desc, chip_key, memory_key) as rows
          from g group by kind) x), '{}'::jsonb)
$$;

-- Each Mac sharing (sent anything in the window), under its code: the
-- 200 that played the most.
create or replace function public.app_analytics_machines(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  ev as (
    select a.install_id, a.event_name, a.app_build, a.macos_version, a.chip, a.memory_class, a.props,
           coalesce(a.client_ts, a.received_at) as ts
    from public.app_analytics a, w
    where a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
  ),
  latest as (  -- (its newest launch: what the Mac is)
    select distinct on (install_id) install_id, app_build, macos_version, chip, memory_class
    from ev where event_name = 'app_launched'
    order by install_id, ts desc
  ),
  days as (
    select install_id, count(distinct (ts at time zone 'utc')::date) as days_active,
           count(*) filter (where event_name = 'app_launched') as launches
    from ev group by install_id
  ),
  s as (select * from public.app_analytics_sessions(p_days)),
  play as (
    select install_id,
           count(*) as sessions,
           count(*) filter (where outcome <> 'quit') as ended_badly,
           sum(play_seconds) as play_seconds,
           sum(fps_avg * play_seconds) filter (where play_seconds >= 60 and fps_avg is not null)
             / nullif(sum(play_seconds) filter (where play_seconds >= 60 and fps_avg is not null), 0) as fps_avg,
           percentile_cont(0.5) within group (order by fps_median) filter (where play_seconds >= 60) as fps_median,
           percentile_cont(0.5) within group (order by fps_p10) filter (where play_seconds >= 60) as fps_p10,
           percentile_cont(0.5) within group (order by fps_p1) filter (where play_seconds >= 60) as fps_p1,
           percentile_cont(0.5) within group (order by fps_p01) filter (where play_seconds >= 60) as fps_p01,
           min(fps_min) filter (where play_seconds >= 60) as fps_min,
           max(fps_max) filter (where play_seconds >= 60) as fps_max
    from s group by install_id
  ),
  rc as (
    select install_id,
           count(*) as recompiles,
           count(*) filter (where props->>'result' = 'ok') as recompiles_ok,
           percentile_cont(0.5) within group (order by public.app_analytics_num(props->'seconds'))
             filter (where props->>'result' = 'ok' and public.app_analytics_num(props->'seconds') > 0) as recompile_s
    from ev where event_name = 'recompile_finished' group by install_id
  ),
  macs as (
    select d.install_id, l.app_build, l.macos_version, l.chip, l.memory_class, d.days_active, d.launches,
           p.sessions, p.ended_badly, p.play_seconds, p.fps_avg, p.fps_median, p.fps_p10, p.fps_p1, p.fps_p01,
           p.fps_min, p.fps_max, r.recompiles, r.recompiles_ok, r.recompile_s
    from days d
    left join latest l using (install_id)
    left join play p using (install_id)
    left join rc r using (install_id)
    order by coalesce(p.play_seconds, 0) desc, d.launches desc
    limit 200
  )
  select jsonb_build_object(
    'days', (select days from w),
    'macs', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'code', public.app_analytics_code(install_id),
               'chip', chip, 'memory_gb', memory_class,
               'macos', macos_version, 'build', app_build,
               'days_active', days_active, 'launches', launches,
               'sessions', coalesce(sessions, 0),
               'play_hours', round(coalesce(play_seconds, 0) / 3600, 1),
               'crash_rate', round(ended_badly::numeric / nullif(sessions, 0), 3),
               'fps_avg', round(fps_avg, 1),
               'fps_median', round(fps_median::numeric, 1), 'fps_p10', round(fps_p10::numeric, 1),
               'fps_p1', round(fps_p1::numeric, 1), 'fps_p01', round(fps_p01::numeric, 1),
               'fps_min', fps_min, 'fps_max', fps_max,
               'recompiles', recompiles, 'recompiles_ok', recompiles_ok,
               'recompile_minutes', round(recompile_s::numeric / 60, 1)))
             order by coalesce(play_seconds, 0) desc, launches desc)
      from macs), '[]'::jsonb)
  )
$$;

-- The summary, with them.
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
    'mods', public.app_analytics_mods(p_days),
    'lens', public.app_analytics_lens(p_days)
  )
$$;

-- Who may call them: the new summaries, anyone (as the others); the helpers,
-- only the summaries.
revoke all on function public.app_analytics_code(uuid) from public, anon, authenticated;
revoke all on function public.app_analytics_sessions(integer) from public, anon, authenticated;
revoke all on function public.app_analytics_chips(integer) from public;
revoke all on function public.app_analytics_machines(integer) from public;
grant execute on function public.app_analytics_chips(integer) to anon, authenticated;
grant execute on function public.app_analytics_machines(integer) to anon, authenticated;
