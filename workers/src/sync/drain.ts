import type { SupabaseClient } from '@supabase/supabase-js';

export interface ClaimedJob {
  id: number;
  type: string;
  payload: Record<string, unknown>;
  attempts: number;
}

export async function claimAndDrain(
  supabase: SupabaseClient,
  handler: (job: ClaimedJob) => Promise<void>,
  wallClockMs = 4.5 * 60 * 1000,
): Promise<{ completed: number; failed: number }> {
  const deadline = Date.now() + wallClockMs;
  let completed = 0;
  let failed = 0;

  while (Date.now() < deadline) {
    const { data, error } = await supabase.rpc('claim_jobs', { n: 20 });
    if (error) throw error;
    const jobs = (data ?? []) as ClaimedJob[];
    if (jobs.length === 0) break;

    for (const job of jobs) {
      if (Date.now() >= deadline) break;
      try {
        await handler(job);
        await supabase.from('jobs').update({
          status: 'completed',
          locked_at: null,
        }).eq('id', job.id);
        completed++;
      } catch (error) {
        await supabase.rpc('fail_job', {
          id: job.id,
          error: error instanceof Error ? error.message : String(error),
        });
        failed++;
      }
    }
  }
  return { completed, failed };
}
