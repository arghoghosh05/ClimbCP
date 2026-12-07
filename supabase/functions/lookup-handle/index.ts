import { createClient } from 'npm:@supabase/supabase-js@2.57.4';
import { distinctSolvedCount, isCacheFresh, normalizeLookupInput, topTagDistribution } from './logic.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

async function acquireSlot(supabase: ReturnType<typeof createClient>, maxWaitMs = 8000): Promise<Date | null> {
  const { data, error } = await supabase.rpc('acquire_slot', {
    host: 'codeforces',
    max_wait_ms: maxWaitMs,
  });
  if (error) throw error;
  return data ? new Date(data) : null;
}

async function cfGet<T>(
  supabase: ReturnType<typeof createClient>,
  path: string,
): Promise<{ ok: true; result: T } | { ok: false; reason: 'busy' | 'not_found' }> {
  for (let retry = 0; retry < 4; retry++) {
    const slot = await acquireSlot(supabase);
    if (!slot) return { ok: false, reason: 'busy' };
    const delay = slot.getTime() - Date.now();
    if (delay > 0) await new Promise((resolve) => setTimeout(resolve, delay));
    const response = await fetch(`https://codeforces.com/api/${path}`);
    if (response.status === 503 || response.status === 429) {
      await new Promise((resolve) => setTimeout(resolve, [2000, 4000, 8000][retry]));
      continue;
    }
    if (!response.ok) continue;
    const body = await response.json() as { status: 'OK' | 'FAILED'; result?: T; comment?: string };
    if (body.status === 'OK' && body.result !== undefined) return { ok: true, result: body.result };
    if (body.comment === 'Call limit exceeded') {
      await new Promise((resolve) => setTimeout(resolve, [2000, 4000, 8000][retry]));
      continue;
    }
    if (body.comment?.toLowerCase().includes('not found')) return { ok: false, reason: 'not_found' };
  }
  return { ok: false, reason: 'busy' };
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (request.method !== 'POST') return json({ status: 'invalid_request' }, 405);

  const authorization = request.headers.get('Authorization');
  if (!authorization?.startsWith('Bearer ')) return json({ status: 'unauthorized' }, 401);

  const url = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !serviceRoleKey) return json({ status: 'unavailable' }, 500);

  const supabase = createClient(url, serviceRoleKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false },
  });
  const { data: userData, error: userError } = await supabase.auth.getUser(
    authorization.slice('Bearer '.length),
  );
  if (userError || !userData.user) return json({ status: 'unauthorized' }, 401);

  let input: unknown;
  try {
    input = await request.json();
  } catch {
    return json({ status: 'invalid_input' }, 400);
  }
  let parsed;
  try {
    parsed = normalizeLookupInput(input);
  } catch (error) {
    return json({ status: 'invalid_input', message: (error as Error).message }, 400);
  }

  const handleKey = parsed.handle.toLowerCase();
  const { data: cached } = await supabase
    .from('public_handle_stats')
    .select('*')
    .eq('platform', 'codeforces')
    .eq('handle_key', handleKey)
    .maybeSingle();

  if (cached && isCacheFresh(cached.fetched_at)) {
    const age = Math.floor((Date.now() - new Date(cached.fetched_at).getTime()) / 1000);
    return json({
      status: 'ok',
      cached: true,
      age,
      handle: cached.handle,
      rank: cached.rank,
      rating: cached.rating,
      maxRating: cached.max_rating,
      solvedCount: cached.solved_count,
      tagDistribution: cached.tag_distribution ?? [],
      problemCatalogMissing: !Array.isArray(cached.tag_distribution) || cached.tag_distribution.length === 0,
      ratingHistory: cached.rating_history ?? [],
    });
  }

  const encoded = encodeURIComponent(parsed.handle);
  const profile = await cfGet<Array<{
    handle: string;
    rating?: number;
    maxRating?: number;
    rank?: string;
  }>>(supabase, `user.info?handles=${encoded}`);
  if (!profile.ok) {
    return json(profile.reason === 'busy'
      ? { status: 'busy', retry_after_s: 10 }
      : { status: 'not_found' });
  }
  const rating = await cfGet<Array<{ ratingUpdateTimeSeconds: number; newRating: number }>>(
    supabase,
    `user.rating?handle=${encoded}`,
  );
  if (!rating.ok) {
    return json(rating.reason === 'busy'
      ? { status: 'busy', retry_after_s: 10 }
      : { status: 'not_found' });
  }
  const status = await cfGet<Array<{
    verdict?: string;
    problem?: { contestId?: number; index?: string };
  }>>(supabase, `user.status?handle=${encoded}&from=1&count=10000`);
  if (!status.ok) {
    return json(status.reason === 'busy'
      ? { status: 'busy', retry_after_s: 10 }
      : { status: 'not_found' });
  }

  const profileRow = profile.result[0];
  if (!profileRow) return json({ status: 'not_found' });
  const { data: catalog } = await supabase
    .from('problems')
    .select('problem_key,tags')
    .eq('platform', 'codeforces');
  const tagDistribution = topTagDistribution(status.result, catalog ?? []);
  const solvedCount = distinctSolvedCount(status.result);
  const ratingHistory = rating.result.slice(-60).map((item) => ({
    t: item.ratingUpdateTimeSeconds,
    rating: item.newRating,
  }));
  const fetchedAt = new Date().toISOString();

  const { error: upsertError } = await supabase
    .from('public_handle_stats')
    .upsert({
      platform: 'codeforces',
      handle_key: handleKey,
      handle: profileRow.handle,
      rating: profileRow.rating ?? null,
      max_rating: profileRow.maxRating ?? null,
      rank: profileRow.rank ?? null,
      solved_count: solvedCount,
      tag_distribution: tagDistribution,
      rating_history: ratingHistory,
      fetched_at: fetchedAt,
    }, { onConflict: 'platform,handle_key' });
  if (upsertError) return json({ status: 'unavailable' }, 500);

  return json({
    status: 'ok',
    cached: false,
    age: 0,
    handle: profileRow.handle,
    rank: profileRow.rank ?? null,
    rating: profileRow.rating ?? null,
    maxRating: profileRow.maxRating ?? null,
    solvedCount,
    tagDistribution,
    problemCatalogMissing: (catalog?.length ?? 0) === 0,
    ratingHistory,
  });
});
