create unique index one_verified_owner
  on handles (platform, handle_key)
  where status = 'verified';
create index on problems using gin (tags);
create index on problems (platform, rating);
create index on submissions (handle_id, submitted_at desc);
create index on submissions (handle_id, problem_key);
create index on jobs (status, priority, run_after);
