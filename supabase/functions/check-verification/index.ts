import { createClient } from 'npm:@supabase/supabase-js@2.57.4';
import { constantTimeContains } from './logic.ts';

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
    auth: { persistSession: false },
  });
  const { data: auth, error: authError } = await supabase.auth.getUser(bearer.slice(7));
  if (authError || !auth.user) return json({ status: 'unauthorized' }, 401);

  let body: { handle_id?: string };
  try { body = await request.json(); } catch { return json({ status: 'invalid_input' }, 400); }
  if (!body.handle_id) return json({ status: 'invalid_input' }, 400);

  const { data: handle } = await supabase
    .from('handles')
    .select('id,user_id,status,handle,platform')
    .eq('id', body.handle_id)
    .maybeSingle();
  if (!handle || handle.user_id !== auth.user.id) return json({ status: 'forbidden' }, 403);

  const { data: challenge } = await supabase
    .from('verification_challenges')
    .select('*')
    .eq('handle_id', handle.id)
    .eq('consumed', false)
    .gt('expires_at', new Date().toISOString())
    .order('created_at', { ascending: false })
    .limit(1)
    .maybeSingle();
  if (!challenge) {
    await supabase.from('handles').update({ status: 'expired' }).eq('id', handle.id);
    return json({ status: 'expired' });
  }

  const slotResult = await supabase.rpc('acquire_slot', { host: 'codeforces', max_wait_ms: 8000 });
  if (slotResult.error) return json({ status: 'unavailable' }, 500);
  if (!slotResult.data) return json({ status: 'busy', retry_after_s: 10 });
  const slot = new Date(slotResult.data).getTime() - Date.now();
  if (slot > 0) await new Promise((resolve) => setTimeout(resolve, slot));

  const encoded = encodeURIComponent(handle.handle);
  const cfPath = challenge.method === 'profile_field'
    ? `user.info?handles=${encoded}`
    : `user.status?handle=${encoded}&from=1&count=10`;
  let response: Response;
  try {
    response = await fetch(`https://codeforces.com/api/${cfPath}`);
  } catch {
    return json({ status: 'error' });
  }
  if (response.status === 503 || response.status === 429) return json({ status: 'error' });
  if (!response.ok) return json({ status: 'error' });
  const cfBody = await response.json() as {
    status: 'OK' | 'FAILED';
    result?: any[];
    comment?: string;
  };
  if (cfBody.status === 'FAILED') {
    if (cfBody.comment?.toLowerCase().includes('not found')) return json({ status: 'not_found' });
    if (cfBody.comment === 'Call limit exceeded') return json({ status: 'error' });
    return json({ status: 'error' });
  }

  let passed = false;
  if (challenge.method === 'profile_field') {
    const profile = cfBody.result?.[0];
    const haystacks = [profile?.firstName, profile?.lastName, profile?.organization]
      .filter((value): value is string => typeof value === 'string');
    const code = challenge.code.toLowerCase();
    passed = haystacks.some((value) => constantTimeContains(value, code));
  } else {
    const createdAt = new Date(challenge.created_at).getTime();
    const expiresAt = new Date(challenge.expires_at).getTime();
    passed = (cfBody.result ?? []).some((submission) =>
      submission.verdict === 'COMPILATION_ERROR'
      && `${submission.problem?.contestId}${submission.problem?.index}` === challenge.problem_key
      && submission.creationTimeSeconds * 1000 >= createdAt
      && submission.creationTimeSeconds * 1000 <= expiresAt
    );
  }

  if (passed) {
    const { data, error } = await supabase.rpc('claim_verified_handle', {
      handle_id: handle.id,
      challenge_id: challenge.id,
    });
    if (error) {
      console.error('claim_verified_handle failed', {
        code: error.code,
        message: error.message,
        details: error.details,
        hint: error.hint,
      });
      return json({ status: 'unavailable' }, 500);
    }
    return json({ status: 'verified', data });
  }

  const attempts = challenge.attempts + 1;
  const expired = attempts >= 5 || Date.now() >= new Date(challenge.expires_at).getTime();
  await supabase
    .from('verification_challenges')
    .update({ attempts, consumed: expired })
    .eq('id', challenge.id);
  if (expired) {
    await supabase.from('handles').update({ status: 'expired' }).eq('id', handle.id);
    return json({ status: 'expired', attempts });
  }
  return json({ status: 'mismatch', attempts, attempts_left: 5 - attempts });
});
