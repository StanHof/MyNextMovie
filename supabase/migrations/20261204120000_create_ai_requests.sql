-- One row for every question a user asked the `movie-filters` function.
-- The function counts the rows of the last 24 hours to enforce the daily limit.

create table public.ai_requests (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    wish text not null, -- the sentence the user typed
    created_at timestamptz not null default now()
);

comment on table public.ai_requests is 'Questions asked to the movie-filters function, for the daily limit.';

create index ai_requests_user_created_at_idx
    on public.ai_requests (user_id, created_at desc);

-- Every user sees and adds only their own rows. Nobody changes or removes them.
alter table public.ai_requests enable row level security;

create policy "Users read their AI requests"
    on public.ai_requests for select
    to authenticated
    using ((select auth.uid()) = user_id);

create policy "Users add their AI requests"
    on public.ai_requests for insert
    to authenticated
    with check ((select auth.uid()) = user_id);
