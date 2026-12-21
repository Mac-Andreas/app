// Supabase Edge Function: app-analytics.
//
// MacAndreas (the macOS app, app/launcher.mm) posts its anonymous usage
// stats here, in batches, only for players who chose Share when it asked at
// its first launch (or turned on App Settings' Share Anonymous Usage Stats).
// This function holds the project's secret key (from the function's own
// environment: PROJECT_URL and SECRET_KEY, the same project-wide secrets the
// telemetry function uses; never in the app) and inserts the events into
// public.app_analytics, which nothing else can write or read (RLS on, no
// policies). The app knows only this function's public URL.
//
// Deploy (verify_jwt off: the app is anonymous and sends no token):
//   supabase functions deploy app-analytics --no-verify-jwt
//
// Body: {"events": [event, ...]}, at most 50 events and 32 KB, each
//   {install_id (uuid), event_name (the list below), app_build, app_version,
//    macos_version, chip, arch, memory_class, locale, client_ts (ISO 8601),
//    props {...}}
// Only those fields are kept (anything else is dropped), each checked and cut
// to size; props are flat values, lists of short strings and one level of
// name -> number counters, names like code identifiers. An event that
// doesn't pass is dropped, the rest are kept. The source is always
// "macandreas_app". The connection's IP address is not stored.
//
// Answers: 200 {ok, accepted, dropped} (the app forgets the batch); 400/413
// for a body that can't be read (the app forgets it too: sending it again
// would fail again); 500 when the insert fails (the app sends it later).
//
// Or {"forget": install_id}: the app's sharing turned off. Every event of
// that install id is deleted (the website then lists that Mac no more: one
// turned on again, under a new id, is never two Macs). Only the Mac knows its
// random id. Answers 200 {ok, deleted}; 400 for no id; 500 when the delete
// fails (the app asks again at its next launch).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("PROJECT_URL") ?? Deno.env.get("SUPABASE_URL")!;
const SECRET_KEY = Deno.env.get("SECRET_KEY") ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const MAX_BODY = 32 * 1024;
const MAX_EVENTS = 50;
const MAX_PROPS_BYTES = 6 * 1024;
const SOURCE = "macandreas_app";

// The app's events (public.app_analytics' check has the same list).
const EVENTS = new Set([
  "app_launched",
  "recompile_finished",
  "install_mods_finished",
  "game_session",
  "mods_on",
  "daily_summary",
  "milestone",
]);

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
// A name in props: like a code identifier or a catalogue id (VT-010).
const KEY = /^[A-Za-z][A-Za-z0-9_.-]{0,47}$/;
// Short printable text (no control characters).
const PRINTABLE = /^[^\u0000-\u001f\u007f]*$/;

function text(v: unknown, max: number): string | null {
  if (typeof v !== "string") return null;
  const s = v.trim();
  if (!s || s.length > max || !PRINTABLE.test(s)) return null;
  return s;
}

function scalar(v: unknown): number | boolean | string | null {
  if (typeof v === "number") return Number.isFinite(v) ? v : null;
  if (typeof v === "boolean") return v;
  return text(v, 64);
}

// props: up to 40 keys; values a number, a boolean, a short string, a list
// of up to 200 short strings or numbers, or an object of up to 200 name ->
// number/boolean/short string. Anything else is left out.
function cleanProps(p: unknown): Record<string, unknown> | null {
  if (p === undefined || p === null) return {};
  if (typeof p !== "object" || Array.isArray(p)) return null;
  const out: Record<string, unknown> = {};
  let n = 0;
  for (const [k, v] of Object.entries(p as Record<string, unknown>)) {
    if (!KEY.test(k) || ++n > 40) continue;
    if (Array.isArray(v)) {
      const list = v.slice(0, 200)
        .map((x) => (typeof x === "number" && Number.isFinite(x) ? x : text(x, 48)))
        .filter((x) => x !== null);
      out[k] = list;
    } else if (v && typeof v === "object") {
      const inner: Record<string, unknown> = {};
      let m = 0;
      for (const [ik, iv] of Object.entries(v as Record<string, unknown>)) {
        if (!KEY.test(ik) || ++m > 200) continue;
        const s = scalar(iv);
        if (s !== null) inner[ik] = s;
      }
      out[k] = inner;
    } else {
      const s = scalar(v);
      if (s !== null) out[k] = s;
    }
  }
  // (in UTF-8 bytes, well under the table's 8 KB check on its text)
  return new TextEncoder().encode(JSON.stringify(out)).length <= MAX_PROPS_BYTES ? out : null;
}

// The time the app says the event happened: kept if it's within the last
// 60 days (a queue kept while offline) and not in the future (a little
// slack for clocks); else none (received_at stands).
function clientTime(v: unknown): string | null {
  if (typeof v !== "string" || v.length > 40) return null;
  const t = Date.parse(v);
  if (!Number.isFinite(t)) return null;
  const now = Date.now();
  if (t > now + 10 * 60 * 1000 || t < now - 60 * 24 * 3600 * 1000) return null;
  return new Date(t).toISOString();
}

function cleanEvent(e: unknown, received: string): Record<string, unknown> | null {
  if (!e || typeof e !== "object" || Array.isArray(e)) return null;
  const b = e as Record<string, unknown>;
  if (typeof b.install_id !== "string" || !UUID.test(b.install_id)) return null;
  if (typeof b.event_name !== "string" || !EVENTS.has(b.event_name)) return null;
  const build = typeof b.app_build === "number" && Number.isInteger(b.app_build) ? b.app_build : null;
  if (build === null || build < 1 || build > 1000000) return null;  // (test and dev builds never send)
  const props = cleanProps(b.props);
  if (props === null) return null;
  return {
    install_id: b.install_id.toLowerCase(),
    event_name: b.event_name,
    app_build: build,
    app_version: text(b.app_version, 16),
    macos_version: text(b.macos_version, 16),
    chip: text(b.chip, 48),
    arch: text(b.arch, 16),
    memory_class: text(b.memory_class, 8),
    locale: text(b.locale, 16),
    client_ts: clientTime(b.client_ts),
    props,
    source: SOURCE,
    received_at: received,
  };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const raw = await req.text();
  if (raw.length > MAX_BODY) return json({ error: "payload too large" }, 413);

  let body: unknown;
  try {
    body = JSON.parse(raw);
  } catch {
    return json({ error: "invalid json" }, 400);
  }
  const forget = body && typeof body === "object" && !Array.isArray(body)
    ? (body as Record<string, unknown>).forget
    : undefined;
  if (forget !== undefined) {
    if (typeof forget !== "string" || !UUID.test(forget)) return json({ error: "install id required" }, 400);
    const sb = createClient(SUPABASE_URL, SECRET_KEY, { auth: { persistSession: false } });
    const { error, count } = await sb.from("app_analytics").delete({ count: "exact" })
      .eq("install_id", forget.toLowerCase());
    if (error) {
      console.error("forget failed:", error.message);
      return json({ error: "forget failed" }, 500);
    }
    return json({ ok: true, deleted: count ?? 0 }, 200);
  }
  const list = body && typeof body === "object" && !Array.isArray(body)
    ? (body as Record<string, unknown>).events
    : null;
  if (!Array.isArray(list) || list.length === 0) return json({ error: "events required" }, 400);
  if (list.length > MAX_EVENTS) return json({ error: "too many events" }, 413);

  const received = new Date().toISOString();
  const rows = list.map((e) => cleanEvent(e, received)).filter((r) => r !== null);
  const dropped = list.length - rows.length;
  if (rows.length === 0) return json({ ok: true, accepted: 0, dropped }, 200);

  const sb = createClient(SUPABASE_URL, SECRET_KEY, { auth: { persistSession: false } });
  const { error } = await sb.from("app_analytics").insert(rows);
  if (error) {
    console.error("insert failed:", error.message);
    return json({ error: "insert failed" }, 500);
  }
  return json({ ok: true, accepted: rows.length, dropped }, 200);
});

function json(obj: unknown, status: number): Response {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "content-type": "application/json" },
  });
}
