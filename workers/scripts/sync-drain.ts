import { createClient } from '@supabase/supabase-js';
import { claimAndDrain } from '../src/sync/drain.js';
import { runFullSync, runIncrementalSync, runEngine, runLadder, runStreak } from '../src/sync/jobs.js';

const url = process.env.SUPABASE_URL;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !serviceRoleKey) throw new Error('Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY');
const supabase = createClient(url, serviceRoleKey, { auth: { persistSession: false } });

const acquireSlot = async (_host: 'codeforces', maxWaitMs: number) => {
  const { data, error } = await supabase.rpc('acquire_slot', { host: 'codeforces', max_wait_ms: maxWaitMs });
  if (error) throw error;
  return data ? new Date(data) : null;
};
const httpGet = async (path: string) => {
  const response = await fetch(`https://codeforces.com/api/${path}`);
  const body = await response.json() as Record<string, unknown>;
  return {
    status: response.status === 200 ? 'OK' : 'FAILED',
    result: body.result,
    comment: body.comment ?? `HTTP_${response.status}`,
  };
};
const context = { supabase, acquireSlot, httpGet };

const result = await claimAndDrain(supabase, async (job) => {
  const handleId = String(job.payload.handle_id ?? '');
  if (!handleId) throw new Error('missing handle_id');
  try {
    if (job.type === 'full_sync') await runFullSync(context, handleId);
    else if (job.type === 'incremental_sync') await runIncrementalSync(context, handleId);
    else if (job.type === 'engine') {
      const updated = await runEngine(context, handleId);
      if (updated) {
        const { error } = await supabase.rpc('enqueue_job', {
          type: 'streak',
          payload: { handle_id: handleId },
          priority: 5,
          run_after: new Date().toISOString(),
        });
        if (error) throw error;
      }
    } else if (job.type === 'ladder') await runLadder(context, handleId);
    else if (job.type === 'streak') await runStreak(context, handleId);
    else throw new Error(`unsupported job type: ${job.type}`);
  } catch (error) {
    if (error instanceof Error && error.message === 'handle_not_found') {
      await supabase.rpc('purge_private_data', { handle_id: handleId });
      await supabase.from('handles').update({ status: 'unverified', verified_at: null }).eq('id', handleId);
      await supabase.from('sync_state').upsert({
        handle_id: handleId,
        last_error: 'handle_not_found',
      }, { onConflict: 'handle_id' });
      return;
    }
    throw error;
  }
});

console.log(JSON.stringify(result));
