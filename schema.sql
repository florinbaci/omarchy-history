-- History schema (database "history"). Idempotent: safe to run again.
-- Extensions: trusted since PG13, so the database owner can create them.
create extension if not exists pg_trgm;
create extension if not exists unaccent;

-- One row per thing you can reopen: a web page, a YouTube video, a Claude artifact.
create table if not exists page (
  key          text primary key,          -- yt:<id> | artifact:<id> | the url
  url          text not null,             -- what we open again
  kind         text not null,             -- youtube | artifact | web
  title        text,
  channel      text,                      -- youtube only
  description  text,                      -- youtube only (yt-dlp)
  first_seen   timestamptz,
  last_seen    timestamptz,
  visits       int not null default 0,
  enriched_at  timestamptz,               -- yt-dlp ran (even if it failed)
  enrich_error text,
  search_text  text                       -- lower(unaccent(title channel description)), set by trigger
);

-- Every visit, as the browser recorded it (final page of a redirect chain only).
create table if not exists visit (
  source       text not null,             -- brave | chromium
  src_id       bigint not null,           -- visits.id in that browser's History
  key          text not null references page(key),
  visited_at   timestamptz not null,
  duration_s   real,
  primary key (source, src_id)
);
create index if not exists visit_key_idx on visit(key);
create index if not exists visit_time_idx on visit(visited_at);

-- Heartbeat: one row per collector run.
create table if not exists run (
  id        bigserial primary key,
  host      text not null,
  at        timestamptz not null default now(),
  new_visits int not null,
  enriched  int not null,
  ok        boolean not null,
  note      text
);

create or replace function page_search_text() returns trigger language plpgsql as $$
begin
  new.search_text := lower(unaccent(coalesce(new.title,'') || ' ' ||
                                    coalesce(new.channel,'') || ' ' ||
                                    coalesce(left(new.description, 3000),'')));
  return new;
end $$;

drop trigger if exists page_search_text_trg on page;
create trigger page_search_text_trg before insert or update of title, channel, description
  on page for each row execute function page_search_text();

create index if not exists page_search_trgm on page using gin (search_text gin_trgm_ops);
