grant usage on schema public to service_role, authenticated, anon;
grant execute on all functions in schema public to service_role;
alter default privileges in schema public grant execute on functions to service_role;
