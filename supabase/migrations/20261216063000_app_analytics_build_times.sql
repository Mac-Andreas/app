-- How long builds take, by chip (the website's Analytics, Builds): the
-- average beside the median, the fastest and the slowest, and how many runs
-- they come from ("timed").
--
-- A run's time is the time the Mac worked from Build 231 on (props' seconds;
-- what it slept in it is asleep_seconds). Before that it was the clock's: a
-- Recompile left overnight counted the night (965 minutes for one of 167).
-- So a run from an earlier build longer than 6 hours isn't timed; it still
-- counts as a run.
create or replace function public.app_analytics_runs(p_event text, p_days integer)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  r0 as (
    select a.install_id, a.chip, a.memory_class, a.app_build,
           coalesce(a.props->>'result', 'unknown') as result,
           coalesce(a.props->>'mode', 'normal') as mode,
           a.props->>'failed_step' as failed_step,
           public.app_analytics_num(a.props->'seconds') as seconds
    from public.app_analytics a, w
    where a.event_name = p_event
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
  ),
  r as (
    select r0.*,
           case when result = 'ok' and seconds > 0
                 and (seconds <= 21600 or app_build >= 231)
                then seconds end as timed
    from r0
  ),
  dims as (
    select r.*, d.dim, coalesce(nullif(d.key, ''), 'unknown') as key
    from r cross join lateral (values ('chip', r.chip), ('memory_gb', r.memory_class), ('mode', r.mode)) as d(dim, key)
  ),
  g as (
    select dim, key,
           count(*) as runs,
           count(distinct install_id) as installs,
           count(*) filter (where result = 'ok') as ok,
           count(*) filter (where result = 'failed') as failed,
           count(*) filter (where result = 'stopped') as stopped,
           count(timed) as timed,
           avg(timed) as avg_s, min(timed) as min_s, max(timed) as max_s,
           percentile_cont(0.5) within group (order by timed) as median_s,
           percentile_cont(0.9) within group (order by timed) as p90_s
    from dims group by dim, key
  )
  select jsonb_build_object(
    'runs', (select count(*) from r),
    'installs', (select count(distinct install_id) from r),
    'ok', (select count(*) from r where result = 'ok'),
    'failed', (select count(*) from r where result = 'failed'),
    'stopped', (select count(*) from r where result = 'stopped'),
    'success_rate', (select round(count(*) filter (where result = 'ok')::numeric
                                  / nullif(count(*) filter (where result in ('ok', 'failed')), 0), 3) from r),
    'timed', (select count(timed) from r),
    'avg_minutes', (select round(avg(timed)::numeric / 60, 1) from r),
    'median_minutes', (select round((percentile_cont(0.5) within group (order by timed))::numeric / 60, 1) from r),
    'failed_steps', coalesce((
      select jsonb_agg(jsonb_build_object('step', step, 'runs', n) order by n desc, step)
      from (select coalesce(failed_step, 'unknown') as step, count(*) as n
            from r where result = 'failed' group by 1) f), '[]'::jsonb)
  ) || coalesce((
    select jsonb_object_agg('by_' || dim, rows)
    from (select dim, jsonb_agg(jsonb_build_object(
                   'name', key, 'runs', runs, 'installs', installs, 'ok', ok, 'failed', failed, 'stopped', stopped,
                   'success_rate', round(ok::numeric / nullif(ok + failed, 0), 3),
                   'timed', timed,
                   'avg_minutes', round(avg_s::numeric / 60, 1),
                   'median_minutes', round(median_s::numeric / 60, 1),
                   'fastest_minutes', round(min_s::numeric / 60, 1),
                   'slowest_minutes', round(max_s::numeric / 60, 1),
                   'p90_minutes', round(p90_s::numeric / 60, 1)) order by runs desc, key) as rows
          from g group by dim) x), '{}'::jsonb)
$$;

-- The latest Recompiles that finished, newest first (the website's Latest
-- Runs): the chip, the memory, how long, which kind, MacAndreas's build and
-- the day (not the hour). Not whose: neither the install id nor the Mac's
-- code. Only runs of Build 231 and later, whose PRIVACY.md says that a
-- build's time is public by itself; before it, only totals were.
create or replace function public.app_analytics_latest_runs(p_days integer default 90, p_limit integer default 100)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'chip', chip, 'memory_gb', memory_class, 'build', app_build,
           'mode', mode, 'minutes', round(seconds / 60, 1), 'day', day) order by received_at desc, id desc), '[]'::jsonb)
  from (
    select a.id, a.received_at,
           coalesce(nullif(a.chip, ''), 'unknown') as chip, a.memory_class, a.app_build,
           coalesce(a.props->>'mode', 'normal') as mode,
           public.app_analytics_num(a.props->'seconds') as seconds,
           to_char(a.received_at at time zone 'utc', 'YYYY-MM-DD') as day
    from public.app_analytics a
    where a.event_name = 'recompile_finished'
      and a.received_at >= now() - make_interval(days => least(greatest(coalesce(p_days, 90), 1), 180))
      and a.props->>'test' is distinct from 'true'
      and a.props->>'result' = 'ok'
      and public.app_analytics_num(a.props->'seconds') > 0
      and a.app_build >= 231
    order by a.received_at desc, a.id desc
    limit least(greatest(coalesce(p_limit, 100), 1), 200)
  ) x
$$;
revoke all on function public.app_analytics_latest_runs(integer, integer) from public, anon, authenticated;

create or replace function public.app_analytics_recompile(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'days', least(greatest(coalesce(p_days, 90), 1), 180),
    'recompile', public.app_analytics_runs('recompile_finished', p_days),
    'install_mods', public.app_analytics_runs('install_mods_finished', p_days),
    'latest', public.app_analytics_latest_runs(p_days, 100)
  )
$$;
