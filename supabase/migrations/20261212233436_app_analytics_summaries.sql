-- The MacAndreas benchmark pages' numbers (mac-andreas.github.io): totals
-- from public.app_analytics, read-only, as JSON. Each is SECURITY DEFINER
-- (the table itself is closed to anon) with a fixed search_path, returns
-- aggregates only (no install ids, no single events) and leaves out the
-- events marked {"test": true}. p_days: the window, 1 to 180 days (the
-- table keeps 180). The site's data job calls app_analytics_summary (all of
-- them in one) with the project's publishable key.

-- A JSON value as a number, or null.
create or replace function public.app_analytics_num(v jsonb)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(v) = 'number' then v::text::numeric end
$$;

-- Daily installs active (by build) and launches.
create or replace function public.app_analytics_usage(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  ev as (
    select a.install_id, a.event_name, a.app_build,
           coalesce(a.client_ts, a.received_at) as at,
           (coalesce(a.client_ts, a.received_at) at time zone 'utc')::date as day
    from public.app_analytics a, w
    where a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
  ),
  latest as (
    select distinct on (install_id) install_id, app_build
    from ev where app_build is not null
    order by install_id, at desc
  )
  select jsonb_build_object(
    'days', (select days from w),
    'installs', (select count(distinct install_id) from ev),
    'installs_7d', (select count(distinct install_id) from ev where at >= now() - interval '7 days'),
    'installs_30d', (select count(distinct install_id) from ev where at >= now() - interval '30 days'),
    'launches', (select count(*) from ev where event_name = 'app_launched'),
    'daily', coalesce((
      select jsonb_agg(jsonb_build_object('day', day, 'installs', installs, 'launches', launches) order by day)
      from (select day, count(distinct install_id) as installs,
                   count(*) filter (where event_name = 'app_launched') as launches
            from ev group by day) d), '[]'::jsonb),
    'daily_by_build', coalesce((
      select jsonb_agg(jsonb_build_object('day', day, 'build', app_build, 'installs', installs) order by day, app_build)
      from (select day, app_build, count(distinct install_id) as installs
            from ev where app_build is not null group by day, app_build) d), '[]'::jsonb),
    'builds', coalesce((
      select jsonb_agg(jsonb_build_object('build', app_build, 'installs', n) order by app_build desc)
      from (select app_build, count(*) as n from latest group by app_build) b), '[]'::jsonb)
  )
$$;

-- What the Macs are: macOS, chip, memory, language (each install's newest
-- launch in the window).
create or replace function public.app_analytics_mix(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  last as (
    select distinct on (a.install_id) a.install_id, a.macos_version, a.chip, a.memory_class, a.locale, a.arch
    from public.app_analytics a, w
    where a.event_name = 'app_launched'
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
    order by a.install_id, coalesce(a.client_ts, a.received_at) desc
  ),
  dims as (
    select l.install_id, d.dim, coalesce(nullif(d.key, ''), 'unknown') as key
    from last l
    cross join lateral (values
      ('macos', l.macos_version),
      ('macos_major', split_part(l.macos_version, '.', 1)),
      ('chip', l.chip),
      ('memory_gb', l.memory_class),
      ('language', l.locale),
      ('arch', l.arch)
    ) as d(dim, key)
  ),
  g as (
    select dim, key, count(*) as installs from dims group by dim, key
  )
  select jsonb_build_object(
    'days', (select days from w),
    'installs', (select count(*) from last)
  ) || coalesce((
    select jsonb_object_agg(dim, rows)
    from (select dim, jsonb_agg(jsonb_build_object('name', key, 'installs', installs) order by installs desc, key) as rows
          from g group by dim) x), '{}'::jsonb)
$$;

-- Recompile and Install Mods: how often they finish, how long they take
-- (minutes, the ones that finished), by chip, memory and kind, and the
-- steps that failed.
create or replace function public.app_analytics_runs(p_event text, p_days integer)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  r as (
    select a.install_id, a.chip, a.memory_class,
           coalesce(a.props->>'result', 'unknown') as result,
           coalesce(a.props->>'mode', 'normal') as mode,
           a.props->>'failed_step' as failed_step,
           public.app_analytics_num(a.props->'seconds') as seconds
    from public.app_analytics a, w
    where a.event_name = p_event
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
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
           percentile_cont(0.5) within group (order by seconds) filter (where result = 'ok' and seconds > 0) as median_s,
           percentile_cont(0.9) within group (order by seconds) filter (where result = 'ok' and seconds > 0) as p90_s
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
    'median_minutes', (select round((percentile_cont(0.5) within group (order by seconds)
                                     filter (where result = 'ok' and seconds > 0))::numeric / 60, 1) from r),
    'failed_steps', coalesce((
      select jsonb_agg(jsonb_build_object('step', step, 'runs', n) order by n desc, step)
      from (select coalesce(failed_step, 'unknown') as step, count(*) as n
            from r where result = 'failed' group by 1) f), '[]'::jsonb)
  ) || coalesce((
    select jsonb_object_agg('by_' || dim, rows)
    from (select dim, jsonb_agg(jsonb_build_object(
                   'name', key, 'runs', runs, 'installs', installs, 'ok', ok, 'failed', failed, 'stopped', stopped,
                   'success_rate', round(ok::numeric / nullif(ok + failed, 0), 3),
                   'median_minutes', round(median_s::numeric / 60, 1),
                   'p90_minutes', round(p90_s::numeric / 60, 1)) order by runs desc, key) as rows
          from g group by dim) x), '{}'::jsonb)
$$;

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
    'install_mods', public.app_analytics_runs('install_mods_finished', p_days)
  )
$$;

-- The game as it ran: frames a second (the median of each session's
-- per-second median, and of its slowest tenth), only sessions played a
-- minute or more; how sessions ended (quit, crash: a crash report, lost: no
-- end and no report); by chip, build, render scale, MSAA, resolution,
-- SkyGfx, VSYNC, display mode.
create or replace function public.app_analytics_performance(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  s as (
    select a.install_id, a.chip, a.memory_class,
           coalesce(a.props->>'game_build', a.app_build::text) as build,
           public.app_analytics_num(a.props->'fps_median') as fps_median,
           public.app_analytics_num(a.props->'fps_p10') as fps_p10,
           public.app_analytics_num(a.props->'play_seconds') as play_seconds,
           public.app_analytics_num(a.props->'seconds') as seconds,
           coalesce(a.props->>'outcome', 'unknown') as outcome,
           a.props->>'render_scale' as render_scale,
           a.props->>'msaa' as msaa,
           a.props->>'vsync' as vsync,
           a.props->>'fullscreen' as fullscreen,
           a.props->'settings'->>'skygfx' as skygfx,
           case
             when a.props->>'resolution' ~ '^[0-9]{2,5}x[0-9]{2,5}$' then
               case
                 when split_part(a.props->>'resolution', 'x', 2)::int >= 2000 then '2160p+'
                 when split_part(a.props->>'resolution', 'x', 2)::int >= 1350 then '1440p'
                 when split_part(a.props->>'resolution', 'x', 2)::int >= 1000 then '1080p'
                 when split_part(a.props->>'resolution', 'x', 2)::int >= 700 then '720p'
                 else 'under 720p'
               end
           end as resolution
    from public.app_analytics a, w
    where a.event_name = 'game_session'
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
  ),
  dims as (
    select s.*, d.dim, coalesce(nullif(d.key, ''), 'unknown') as key
    from s cross join lateral (values
      ('chip', s.chip), ('memory_gb', s.memory_class), ('build', s.build), ('render_scale', s.render_scale),
      ('msaa', s.msaa), ('resolution', s.resolution), ('skygfx', s.skygfx), ('vsync', s.vsync),
      ('display', s.fullscreen)
    ) as d(dim, key)
  ),
  g as (
    select dim, key,
           count(*) as sessions,
           count(distinct install_id) as installs,
           count(*) filter (where outcome <> 'quit') as ended_badly,
           percentile_cont(0.5) within group (order by fps_median) filter (where play_seconds >= 60) as fps_median,
           percentile_cont(0.5) within group (order by fps_p10) filter (where play_seconds >= 60) as fps_p10,
           sum(play_seconds) as play_seconds
    from dims group by dim, key
  )
  select jsonb_build_object(
    'days', (select days from w),
    'sessions', (select count(*) from s),
    'installs', (select count(distinct install_id) from s),
    'play_hours', (select round(coalesce(sum(play_seconds), 0) / 3600, 1) from s),
    'fps_median', (select round((percentile_cont(0.5) within group (order by fps_median)
                                 filter (where play_seconds >= 60))::numeric, 1) from s),
    'fps_p10', (select round((percentile_cont(0.5) within group (order by fps_p10)
                              filter (where play_seconds >= 60))::numeric, 1) from s),
    'crash_rate', (select round(count(*) filter (where outcome <> 'quit')::numeric / nullif(count(*), 0), 3) from s),
    'outcomes', coalesce((select jsonb_object_agg(outcome, n) from (select outcome, count(*) as n from s group by outcome) o),
                         '{}'::jsonb)
  ) || coalesce((
    select jsonb_object_agg('by_' || dim, rows)
    from (select dim, jsonb_agg(jsonb_build_object(
                   'name', key, 'sessions', sessions, 'installs', installs,
                   'fps_median', round(fps_median::numeric, 1), 'fps_p10', round(fps_p10::numeric, 1),
                   'crash_rate', round(ended_badly::numeric / nullif(sessions, 0), 3),
                   'play_hours', round(coalesce(play_seconds, 0) / 3600, 1)) order by sessions desc, key) as rows
          from g group by dim) x), '{}'::jsonb)
$$;

-- The catalogue's mods switched on (each install's newest list in the
-- window): how many installs have each, and their share.
create or replace function public.app_analytics_mods(p_days integer default 90)
returns jsonb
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
  ),
  ids as (
    select l.install_id, x.id
    from last l
    cross join lateral jsonb_array_elements_text(
      case when jsonb_typeof(l.props->'ids') = 'array' then l.props->'ids' else '[]'::jsonb end) as x(id)
    where x.id ~ '^[A-Z]{2}-[0-9]{3}$'
  ),
  packs as (
    select l.install_id, x.pack
    from last l
    cross join lateral jsonb_array_elements_text(
      case when jsonb_typeof(l.props->'packs') = 'array' then l.props->'packs' else '[]'::jsonb end) as x(pack)
    where x.pack ~ '^[a-z0-9]{2,32}$'
  ),
  total as (select count(*) as all_n from last)
  select jsonb_build_object(
    'days', (select days from w),
    'installs', (select all_n from total),
    'avg_mods_on', (select round(avg(c), 1) from (
                      select count(i.id) as c from last l left join ids i using (install_id) group by l.install_id) z),
    'mods', coalesce((
      select jsonb_agg(jsonb_build_object('id', m.id, 'installs', m.n, 'share', round(m.n::numeric / nullif(t.all_n, 0), 3))
                       order by m.n desc, m.id)
      from (select id, count(distinct install_id) as n from ids group by id) m, total t), '[]'::jsonb),
    'macandreas_mods', coalesce((
      select jsonb_agg(jsonb_build_object('pack', m.pack, 'installs', m.n, 'share', round(m.n::numeric / nullif(t.all_n, 0), 3))
                       order by m.n desc, m.pack)
      from (select pack, count(distinct install_id) as n from packs group by pack) m, total t), '[]'::jsonb)
  )
$$;

-- Lens: the day summaries (time on each tab, buttons pressed and settings
-- changed, by their names in the app's code) and the funnel: installs that
-- launched, chose their game, recompiled, played (all the table keeps).
create or replace function public.app_analytics_lens(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  d as (
    select a.install_id, a.props
    from public.app_analytics a, w
    where a.event_name = 'daily_summary'
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
  ),
  kv as (
    select d.install_id, k.kind, e.key, public.app_analytics_num(e.value) as n
    from d
    cross join lateral (values ('tabs'), ('tab_views'), ('features'), ('settings')) as k(kind)
    cross join lateral jsonb_each(
      case when jsonb_typeof(d.props->k.kind) = 'object' then d.props->k.kind else '{}'::jsonb end) as e(key, value)
    where e.key ~ '^[A-Za-z][A-Za-z0-9_.]{0,47}$'
  ),
  g as (
    select kind, key, sum(n) as total, count(distinct install_id) as installs
    from kv where n > 0 group by kind, key
  ),
  m as (
    select a.install_id, a.props->>'step' as step
    from public.app_analytics a
    where a.event_name = 'milestone' and a.props->>'test' is distinct from 'true'
  )
  select jsonb_build_object(
    'days', (select days from w),
    'install_days', (select count(*) from d),
    'installs', (select count(distinct install_id) from d),
    'avg_minutes_a_day', (select round(avg(public.app_analytics_num(props->'foreground_seconds')) / 60, 1) from d),
    'avg_launches_a_day', (select round(avg(public.app_analytics_num(props->'launches')), 1) from d),
    'tabs', coalesce((
      select jsonb_agg(jsonb_build_object('name', key, 'minutes', round(total / 60, 1),
                                          'share', share, 'installs', installs) order by total desc, key)
      from (select key, total, installs, round(total / nullif(sum(total) over (), 0), 3) as share
            from g where kind = 'tabs') t), '[]'::jsonb),
    'tab_views', coalesce((
      select jsonb_agg(jsonb_build_object('name', key, 'views', total, 'installs', installs) order by total desc, key)
      from g where kind = 'tab_views'), '[]'::jsonb),
    'features', coalesce((
      select jsonb_agg(jsonb_build_object('name', key, 'count', total, 'installs', installs) order by installs desc, total desc, key)
      from (select * from g where kind = 'features' order by installs desc, total desc, key limit 60) f), '[]'::jsonb),
    'settings', coalesce((
      select jsonb_agg(jsonb_build_object('name', key, 'count', total, 'installs', installs) order by installs desc, total desc, key)
      from (select * from g where kind = 'settings' order by installs desc, total desc, key limit 60) f), '[]'::jsonb),
    'funnel', (
      select jsonb_agg(jsonb_build_object('step', s.step, 'installs',
                                          (select count(distinct install_id) from m where m.step = s.step)) order by s.ord)
      from (values (1, 'first_launch'), (2, 'game_chosen'), (3, 'recompiled'), (4, 'played')) as s(ord, step))
  )
$$;

-- All of them, for the site's data job (one call).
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
    'mods', public.app_analytics_mods(p_days),
    'lens', public.app_analytics_lens(p_days)
  )
$$;

-- Who may call them: the summaries, anyone (the site's job uses the
-- publishable key, the anon role); the helpers, only the summaries (they
-- run as their owner).
revoke all on function public.app_analytics_num(jsonb) from public, anon, authenticated;
revoke all on function public.app_analytics_runs(text, integer) from public, anon, authenticated;
revoke all on function public.app_analytics_usage(integer) from public;
revoke all on function public.app_analytics_mix(integer) from public;
revoke all on function public.app_analytics_recompile(integer) from public;
revoke all on function public.app_analytics_performance(integer) from public;
revoke all on function public.app_analytics_mods(integer) from public;
revoke all on function public.app_analytics_lens(integer) from public;
revoke all on function public.app_analytics_summary(integer) from public;
grant execute on function public.app_analytics_usage(integer) to anon, authenticated;
grant execute on function public.app_analytics_mix(integer) to anon, authenticated;
grant execute on function public.app_analytics_recompile(integer) to anon, authenticated;
grant execute on function public.app_analytics_performance(integer) to anon, authenticated;
grant execute on function public.app_analytics_mods(integer) to anon, authenticated;
grant execute on function public.app_analytics_lens(integer) to anon, authenticated;
grant execute on function public.app_analytics_summary(integer) to anon, authenticated;
