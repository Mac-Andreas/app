-- The last session of each chip and kind of Mac, for the site's frame
-- rate tables: when it
-- was played (the day, GMT) and the build of MacAndreas that made the game
-- it ran. Additive: one new function, and the summary made again with one
-- more key, last_sessions. Nothing there is altered.
--
-- With them, the low and high figures from one set of sessions. The other
-- tables take each figure from whichever sessions sent it, so a chip could
-- show a highest second (61) under its median (70), from different sessions.
-- Here: only sessions of a minute or more that sent every one of them
-- (slowest tenth, 1% and 0.1% lows, lowest and highest second), and how many
-- those are.
--
-- Not by Mac: PRIVACY.md says a Mac's row never shows its single events, and
-- the day of its last session is one.
--
--   last_sessions.by_chip         [{chip, last_day, last_build, full_sessions,
--                                  full_median, full_p10, full_p1, full_p01, full_min, full_max}]
--   last_sessions.by_chip_memory  the same by chip and unified memory (memory_gb)
--   last_sessions.by_build        [{build, last_day}]

create or replace function public.app_analytics_last_sessions(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  s as (
    select coalesce(nullif(a.chip, ''), 'unknown') as chip,
           coalesce(nullif(a.memory_class, ''), 'unknown') as memory_gb,
           coalesce(nullif(a.props->>'game_build', ''), a.app_build::text) as build,
           least(coalesce(a.client_ts, a.received_at), a.received_at) as ts,  -- (a Mac's clock set ahead: when it arrived)
           public.app_analytics_num(a.props->'play_seconds') as play_seconds,
           public.app_analytics_num(a.props->'fps_median') as fps_median,
           public.app_analytics_num(a.props->'fps_p10') as fps_p10,
           public.app_analytics_num(a.props->'fps_p1') as fps_p1,
           public.app_analytics_num(a.props->'fps_p01') as fps_p01,
           public.app_analytics_num(a.props->'fps_min') as fps_min,
           public.app_analytics_num(a.props->'fps_max') as fps_max
    from public.app_analytics a, w
    where a.event_name = 'game_session'
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
  ),
  k as (
    select s.*, v.kind, v.chip_key, v.memory_key,
           play_seconds >= 60 and fps_median is not null and fps_p10 is not null and fps_p1 is not null
             and fps_p01 is not null and fps_min is not null and fps_max is not null as full_row
    from s cross join lateral (values
      ('by_chip', s.chip, null::text),
      ('by_chip_memory', s.chip, s.memory_gb)
    ) as v(kind, chip_key, memory_key)
  ),
  g as (
    select kind, chip_key, memory_key,
           max(ts) as last_ts,
           (array_agg(build order by ts desc))[1] as last_build,
           count(*) filter (where full_row) as full_sessions,
           percentile_cont(0.5) within group (order by fps_median) filter (where full_row) as full_median,
           percentile_cont(0.5) within group (order by fps_p10) filter (where full_row) as full_p10,
           percentile_cont(0.5) within group (order by fps_p1) filter (where full_row) as full_p1,
           percentile_cont(0.5) within group (order by fps_p01) filter (where full_row) as full_p01,
           min(fps_min) filter (where full_row) as full_min,
           max(fps_max) filter (where full_row) as full_max
    from k group by kind, chip_key, memory_key
  )
  select jsonb_build_object('days', (select days from w)) || coalesce((
    select jsonb_object_agg(kind, list)
    from (select kind, jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                   'chip', chip_key, 'memory_gb', memory_key,
                   'last_day', to_char(last_ts at time zone 'utc', 'YYYY-MM-DD'),
                   'last_build', last_build, 'full_sessions', full_sessions,
                   'full_median', round(full_median::numeric, 1), 'full_p10', round(full_p10::numeric, 1),
                   'full_p1', round(full_p1::numeric, 1), 'full_p01', round(full_p01::numeric, 1),
                   'full_min', full_min, 'full_max', full_max))
                 order by last_ts desc) as list
          from g group by kind) x), '{}'::jsonb)
  || jsonb_build_object('by_build', coalesce((
       select jsonb_agg(jsonb_build_object('build', build, 'last_day', day) order by day desc, build desc)
       from (select build, to_char(max(ts) at time zone 'utc', 'YYYY-MM-DD') as day from s where build is not null group by build) b),
     '[]'::jsonb))
$$;

-- The summary, with it.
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
    'lens', public.app_analytics_lens(p_days)
  )
$$;

-- Who may call it: anyone, as the other summaries.
revoke all on function public.app_analytics_last_sessions(integer) from public;
grant execute on function public.app_analytics_last_sessions(integer) to anon, authenticated;
