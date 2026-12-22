-- Every 15 minutes, empty the lobby of any room that has been quiet for 12 hours.
-- pg_cron is Supabase's built-in timer, so the local tests skip this file.
create extension if not exists pg_cron with schema pg_catalog;

select cron.schedule('clear-quiet-lobbies', '*/15 * * * *', 'select private.clear_quiet_rooms()');
