-- Each Mac's configuration for the site's Macs list:
-- its CPU cores (performance and efficiency) and GPU
-- cores, which MacAndreas sends with a launch from its next version on
-- (app_launched's props: cpu_cores, cpu_perf_cores, cpu_eff_cores,
-- gpu_cores). Additive: one new function, and the summary made again with
-- one more key, mac_config. Nothing there is altered; a Mac whose MacAndreas
-- is older has no row here.
--
--   mac_config.macs        [{code, cpu_cores, cpu_perf_cores, cpu_eff_cores, gpu_cores,
--                          fastest_recompile_minutes (its shortest finished build: what the
--                          Mac can do)}]: by a
--                          Mac's code (machines.macs' code: never its install id)
--   mac_config.by_chip     [{chip, cpu_cores, ..., gpu_cores, installs}]: the commonest of a chip
--   mac_config.by_chip_memory  the same by chip and unified memory (memory_gb)
--   mac_config.cpu_cores   [{name, installs}], mac_config.gpu_cores [{name, installs}]

create or replace function public.app_analytics_mac_config(p_days integer default 90)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with w as (select least(greatest(coalesce(p_days, 90), 1), 180) as days),
  latest as (  -- (its newest launch that says its cores: what the Mac is)
    select distinct on (a.install_id) a.install_id, a.chip, a.memory_class,
           public.app_analytics_num(a.props->'cpu_cores') as cpu_cores,
           public.app_analytics_num(a.props->'cpu_perf_cores') as cpu_perf_cores,
           public.app_analytics_num(a.props->'cpu_eff_cores') as cpu_eff_cores,
           public.app_analytics_num(a.props->'gpu_cores') as gpu_cores
    from public.app_analytics a, w
    where a.event_name = 'app_launched'
      and a.received_at >= now() - make_interval(days => w.days)
      and a.props->>'test' is distinct from 'true'
      and (public.app_analytics_num(a.props->'cpu_cores') between 1 and 256
           or public.app_analytics_num(a.props->'gpu_cores') between 1 and 1024)
    order by a.install_id, coalesce(a.client_ts, a.received_at) desc
  ),
  chip_counts as (
    select chip, cpu_cores, cpu_perf_cores, cpu_eff_cores, gpu_cores, count(*) as installs,
           row_number() over (partition by chip order by count(*) desc, cpu_cores desc nulls last) as place
    from latest where chip is not null
    group by chip, cpu_cores, cpu_perf_cores, cpu_eff_cores, gpu_cores
  ),
  chip_memory_counts as (
    select chip, memory_class, cpu_cores, cpu_perf_cores, cpu_eff_cores, gpu_cores, count(*) as installs,
           row_number() over (partition by chip, memory_class order by count(*) desc, cpu_cores desc nulls last) as place
    from latest where chip is not null
    group by chip, memory_class, cpu_cores, cpu_perf_cores, cpu_eff_cores, gpu_cores
  )
  select jsonb_build_object(
    'days', (select days from w),
    'installs', (select count(*) from latest),
    'macs', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'code', public.app_analytics_code(install_id),
               'cpu_cores', cpu_cores, 'cpu_perf_cores', cpu_perf_cores, 'cpu_eff_cores', cpu_eff_cores,
               'gpu_cores', gpu_cores,
               'fastest_recompile_minutes', (
                 select round(min(public.app_analytics_num(b.props->'seconds')) / 60, 1)
                 from public.app_analytics b, w
                 where b.install_id = latest.install_id and b.event_name = 'recompile_finished'
                   and b.props->>'result' = 'ok' and public.app_analytics_num(b.props->'seconds') > 0
                   and b.received_at >= now() - make_interval(days => w.days)
                   and b.props->>'test' is distinct from 'true'))))
      from latest), '[]'::jsonb),
    'by_chip', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'chip', chip, 'cpu_cores', cpu_cores, 'cpu_perf_cores', cpu_perf_cores,
               'cpu_eff_cores', cpu_eff_cores, 'gpu_cores', gpu_cores, 'installs', installs)) order by chip)
      from chip_counts where place = 1), '[]'::jsonb),
    'by_chip_memory', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
               'chip', chip, 'memory_gb', memory_class, 'cpu_cores', cpu_cores, 'cpu_perf_cores', cpu_perf_cores,
               'cpu_eff_cores', cpu_eff_cores, 'gpu_cores', gpu_cores, 'installs', installs)) order by chip, memory_class)
      from chip_memory_counts where place = 1), '[]'::jsonb),
    'cpu_cores', coalesce((
      select jsonb_agg(jsonb_build_object('name', name, 'installs', installs) order by installs desc, name)
      from (select cpu_cores::text as name, count(*) as installs from latest where cpu_cores is not null group by 1) c),
      '[]'::jsonb),
    'gpu_cores', coalesce((
      select jsonb_agg(jsonb_build_object('name', name, 'installs', installs) order by installs desc, name)
      from (select gpu_cores::text as name, count(*) as installs from latest where gpu_cores is not null group by 1) g),
      '[]'::jsonb)
  )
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
    'mods', public.app_analytics_mods(p_days),
    'lens', public.app_analytics_lens(p_days)
  )
$$;

-- Who may call it: anyone, as the other summaries.
revoke all on function public.app_analytics_mac_config(integer) from public;
grant execute on function public.app_analytics_mac_config(integer) to anon, authenticated;
