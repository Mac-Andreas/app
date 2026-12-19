-- MacAndreas's anonymous usage stats (the app's "Share Anonymous Usage
-- Stats", asked once at its first launch; PRIVACY.md). One row an event,
-- written only by the app-analytics edge function (with the project's
-- secret key): RLS on and no policies, so the public (anon) and signed-in
-- roles can neither read nor write it. The website reads totals only,
-- through the app_analytics_* summary functions.
--
-- Additive: new objects only (this table, its indexes, pg_cron and one
-- job). Nothing that existed before is changed.

create table if not exists public.app_analytics (
  id bigint generated always as identity primary key,
  -- A random UUID the app makes when sharing is turned on (and forgets when
  -- it is turned off): ties one Mac's events together, nothing more.
  install_id uuid not null,
  event_name text not null check (event_name in (
    'app_launched',           -- MacAndreas opened
    'recompile_finished',     -- Recompile (or Full/Fresh Recompile) ended: result, failed step, duration
    'install_mods_finished',  -- Install Mods ended: result, failed step, duration
    'game_session',           -- a game session (the game's own file): fps median and slowest tenth, settings, how it ended
    'mods_on',                -- the catalogue's mods switched on, after a build or Install Mods
    'daily_summary',          -- Lens: a day's tabs (seconds), buttons pressed and settings changed (by name)
    'milestone'               -- once each: first_launch, game_chosen, recompiled, played
  )),
  app_build integer check (app_build between 1 and 1000000),
  app_version text check (char_length(app_version) <= 16),
  macos_version text check (char_length(macos_version) <= 16),
  chip text check (char_length(chip) <= 48),
  arch text check (char_length(arch) <= 16),
  memory_class text check (char_length(memory_class) <= 8),
  locale text check (char_length(locale) <= 16),
  props jsonb not null default '{}'::jsonb
    check (jsonb_typeof(props) = 'object' and octet_length(props::text) <= 8192),
  client_ts timestamptz,
  received_at timestamptz not null default now(),
  source text not null default 'macandreas_app' check (source = 'macandreas_app')
);

comment on table public.app_analytics is
  'MacAndreas app: anonymous, opt-in usage events (written by the app-analytics edge function only; kept 180 days).';

create index if not exists app_analytics_received_at_idx on public.app_analytics (received_at);
create index if not exists app_analytics_event_received_idx on public.app_analytics (event_name, received_at);
create index if not exists app_analytics_install_idx on public.app_analytics (install_id, received_at);

alter table public.app_analytics enable row level security;
-- (no policies: anon and authenticated get nothing; the function's secret
-- key bypasses RLS)
revoke all on table public.app_analytics from anon, authenticated;

-- Kept 180 days: a daily pg_cron job deletes older rows.
create extension if not exists pg_cron with schema pg_catalog;

select cron.schedule(
  'app_analytics_retention',
  '23 3 * * *',
  $$delete from public.app_analytics where received_at < now() - interval '180 days'$$
);
