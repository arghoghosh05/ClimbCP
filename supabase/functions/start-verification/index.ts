import { createClient } from 'npm:@supabase/supabase-js@2.57.4';
import { generateCode, pickCompileProblem } from './logic.ts';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...cors, 'Content-Type': 'application/json' },
});

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (request.method !== 'POST') return json({ status: 'invalid_request' }, 405);
  const bearer = request.headers.get('Authorization');
  if (!bearer?.startsWith('Bearer ')) return json({ status: 'unauthorized' }, 401);
  const url = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !serviceRoleKey) return json({ status: 'unavailable' }, 500);

  const supabase = createClient(url, serviceRoleKey, {
    global: { headers: { Authorization: bearer } },
    auth: { persistSession: false },
  });
  const { data: auth, error: authError } = await supabase.auth.getUser(bearer.slice(7));
  if (authError || !auth.user) return json({ status: 'unauthorized' }, 401);

  let body: { handle_id?: string; method?: string };
  try { body = await request.json(); } catch { return json({ status: 'invalid_input' }, 400); }
  if (!body.handle_id || !['profile_field', 'compile_error'].includes(body.method ?? '')) {
    return json({ status: 'invalid_input' }, 400);
  }

  const { data: handle, error: handleError } = await supabase
    .from('handles')
    .select('id,user_id,status,handle,platform')
    .eq('id', body.handle_id)
    .maybeSingle();
  if (handleError) return json({ status: 'unavailable' }, 500);
  if (!handle || handle.user_id !== auth.user.id) return json({ status: 'forbidden' }, 403);
  if (handle.status === 'verified') return json({ status: 'already_verified' }, 409);

  const hourAgo = new Date(Date.now() - 60 * 60 * 1000).toISOString();
  const dayAgo = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  const [{ count: handleCount }, { count: userCount }] = await Promise.all([
    supabase.from('verification_challenges')
      .select('id', { count: 'exact', head: true })
      .eq('handle_id', handle.id)
      .gte('created_at', hourAgo),
    supabase.from('verification_challenges')
      .select('id', { count: 'exact', head: true })
      .in('handle_id',
        (await supabase.from('handles').select('id').eq('user_id', auth.user.id)).data?.map((row) => row.id) ?? [])
      .gte('created_at', dayAgo),
  ]);
  if ((handleCount ?? 0) >= 3) return json({ status: 'rate_limited', retry_after_s: 3600 });
  if ((userCount ?? 0) >= 10) return json({ status: 'rate_limited', retry_after_s: 86400 });

  const code = generateCode((length) => crypto.getRandomValues(new Uint8Array(length)));
  const now = Date.now();
  const expiresAt = new Date(now + 5 * 60 * 1000).toISOString();
  const problemKey = body.method === 'compile_error'
    ? pickCompileProblem(crypto.getRandomValues(new Uint32Array(1))[0]! )
    : null;

  const { data: challenge, error: insertError } = await supabase
    .from('verification_challenges')
    .insert({
      handle_id: handle.id,
      code,
      method: body.method,
      problem_key: problemKey,
      expires_at: expiresAt,
      attempts: 0,
      consumed: false,
      created_at: new Date(now).toISOString(),
    })
    .select('id')
    .single();
  if (insertError) return json({ status: 'unavailable' }, 500);

  await supabase.from('handles').update({ status: 'pending' }).eq('id', handle.id);
  return json({
    status: 'pending',
    challenge_id: challenge.id,
    code,
    method: body.method,
    problem_key: problemKey,
    expires_at: expiresAt,
  });
});
