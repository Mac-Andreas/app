-- The website's open.mp tools benchmarks (mac-andreas.github.io): totals
-- from the existing public.telemetry_events (read only, not changed), for
-- the three tools that write there: the open.mp server launcher
-- (openmp_server_launcher), Qawno (qawno) and the earlier open.mp launcher
-- app called MacAndreas (macandreas). Aggregates only: no device ids, no
-- single events, and nothing of what the events name (servers, addresses,
-- names). SECURITY DEFINER (the table is closed to anon), fixed
-- search_path. p_days: 1 to 730.

create or replace function public.omp_analytics_summary(p_days integer default 365)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 365), 1), 730) as days),
  ev as (
    select t.source, t.anonymous_id as device, t.event_name, t.app_version,
           nullif(regexp_replace(coalesce(t.os_version, ''), '^([0-9]+\.[0-9]+).*$', '\1'), '') as os,
           case lower(coalesce(t.architecture, ''))
             when 'aarch64' then 'arm64' when 'arm64' then 'arm64'
             when 'x86_64' then 'x86_64' when 'amd64' then 'x86_64' else nullif(t.architecture, '') end as arch,
           t.event_properties as props,
           coalesce(t.timestamp_utc, t.received_at) as at,
           (coalesce(t.timestamp_utc, t.received_at) at time zone 'utc')::date as day
    from public.telemetry_events t, w
    where t.source in ('openmp_server_launcher', 'qawno', 'macandreas')
      and t.received_at >= now() - make_interval(days => w.days)
      and t.anonymous_id is not null
  ),
  launches as (
    select * from ev where event_name in ('app_launched', 'session_start')
  ),
  latest as (  -- each device's newest event: its version, macOS, chip type
    select distinct on (source, device) source, device, app_version, os, arch
    from ev order by source, device, at desc
  ),
  counters as (  -- the day summaries' counters (the launcher's features, the server launcher's actions)
    select e.source, e.device, x.key, public.app_analytics_num(x.value) as n
    from ev e
    cross join lateral jsonb_each(case
      when e.event_name = 'daily_summary' and jsonb_typeof(e.props->'features') = 'object' then e.props->'features'
      when e.event_name = 'daily_aggregate' and jsonb_typeof(e.props->'actions') = 'object' then e.props->'actions'
      else '{}'::jsonb end) as x(key, value)
    where x.key ~ '^[A-Za-z][A-Za-z0-9_.:-]{0,47}$'
  ),
  windows as (  -- seconds on each window or tab
    select e.source, e.device, x.key, public.app_analytics_num(x.value) as n
    from ev e
    cross join lateral jsonb_each(case
      when e.event_name = 'daily_summary' and jsonb_typeof(e.props->'window_seconds') = 'object' then e.props->'window_seconds'
      when e.event_name = 'daily_aggregate' and jsonb_typeof(e.props->'tab_views') = 'object' then e.props->'tab_views'
      else '{}'::jsonb end) as x(key, value)
    where x.key ~ '^[A-Za-z][A-Za-z0-9_.:-]{0,47}$'
  ),
  sources as (select unnest(array['openmp_server_launcher', 'qawno', 'macandreas']) as source)
  select jsonb_build_object(
    'generated_at', now(),
    'days', (select days from w),
    'sources', coalesce((select jsonb_object_agg(s.source, jsonb_build_object(
      'devices', (select count(distinct device) from ev where ev.source = s.source),
      'events', (select count(*) from ev where ev.source = s.source),
      'launches', (select count(*) from launches l where l.source = s.source),
      'first_day', (select min(day) from ev where ev.source = s.source),
      'last_day', (select max(day) from ev where ev.source = s.source),
      'daily', coalesce((
        select jsonb_agg(jsonb_build_object('day', day, 'devices', devices, 'launches', n) order by day)
        from (select ev.day, count(distinct ev.device) as devices,
                     count(*) filter (where ev.event_name in ('app_launched', 'session_start')) as n
              from ev where ev.source = s.source group by ev.day) d), '[]'::jsonb),
      'versions', coalesce((
        select jsonb_agg(jsonb_build_object('name', k, 'devices', n) order by n desc, k)
        from (select coalesce(app_version, 'unknown') as k, count(*) as n from latest l
              where l.source = s.source group by 1) v), '[]'::jsonb),
      'os', coalesce((
        select jsonb_agg(jsonb_build_object('name', k, 'devices', n) order by n desc, k)
        from (select coalesce(os, 'unknown') as k, count(*) as n from latest l
              where l.source = s.source group by 1) v), '[]'::jsonb),
      'arch', coalesce((
        select jsonb_agg(jsonb_build_object('name', k, 'devices', n) order by n desc, k)
        from (select coalesce(arch, 'unknown') as k, count(*) as n from latest l
              where l.source = s.source group by 1) v), '[]'::jsonb),
      'events_by_name', coalesce((
        select jsonb_agg(jsonb_build_object('name', event_name, 'count', n, 'devices', d) order by n desc, event_name)
        from (select event_name, count(*) as n, count(distinct device) as d from ev
              where ev.source = s.source group by event_name) v), '[]'::jsonb),
      'features', coalesce((
        select jsonb_agg(jsonb_build_object('name', key, 'count', total, 'devices', d) order by total desc, key)
        from (select key, sum(n) as total, count(distinct device) as d from counters c
              where c.source = s.source and n > 0 group by key order by sum(n) desc, key limit 40) v), '[]'::jsonb),
      'windows', coalesce((
        select jsonb_agg(jsonb_build_object('name', key, 'minutes', round(total / 60, 1), 'devices', d) order by total desc, key)
        from (select key, sum(n) as total, count(distinct device) as d from windows x
              where x.source = s.source and n > 0 group by key order by sum(n) desc, key limit 40) v), '[]'::jsonb)
    )) from sources s), '{}'::jsonb),
    -- The earlier launcher's games: how many joined, how long they stayed,
    -- how many through open.mp (no servers named).
    'games', (select jsonb_build_object(
      'joins', count(*) filter (where event_name = 'game_join'),
      'leaves', count(*) filter (where event_name = 'game_leave'),
      'devices', count(distinct device) filter (where event_name = 'game_join'),
      'omp_share', round(count(*) filter (where event_name = 'game_join' and props->>'using_omp' = 'true')::numeric
                         / nullif(count(*) filter (where event_name = 'game_join'), 0), 3),
      'median_minutes_on_server', round((percentile_cont(0.5) within group (
                                    order by public.app_analytics_num(props->'time_on_server_seconds'))
                                    filter (where event_name = 'game_leave'))::numeric / 60, 1)
    ) from ev where source = 'macandreas'),
    -- The server launcher's servers: started, stopped, restarted, and the
    -- servers each device runs by platform (its newest day summary).
    'servers', (select jsonb_build_object(
      'starts', count(*) filter (where event_name = 'server_start'),
      'stops', count(*) filter (where event_name = 'server_stop'),
      'restarts', count(*) filter (where event_name = 'server_restart'),
      'devices', count(distinct device) filter (where event_name = 'server_start'),
      'by_platform', coalesce((
        select jsonb_object_agg(k, n) from (
          select x.key as k, sum(public.app_analytics_num(x.value)) as n
          from (select distinct on (device) device, props from ev
                where source = 'openmp_server_launcher' and event_name = 'daily_aggregate'
                order by device, at desc) l
          cross join lateral jsonb_each(case when jsonb_typeof(l.props->'server_counts') = 'object'
                                             then l.props->'server_counts' else '{}'::jsonb end) as x(key, value)
          where x.key ~ '^[a-z0-9_]{1,24}$'
          group by x.key) p), '{}'::jsonb)
    ) from ev where source = 'openmp_server_launcher')
  )
$$;

revoke all on function public.omp_analytics_summary(integer) from public;
grant execute on function public.omp_analytics_summary(integer) to anon, authenticated;
