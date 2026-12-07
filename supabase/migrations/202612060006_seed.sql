insert into rate_limiter (host, next_allowed_at)
values ('codeforces', now())
on conflict (host) do nothing;
