-- Черновик схемы MVP. Не миграция: проверочный прототип к 02-database.md.
-- Проверен на PostgreSQL 16; на этапе 1 разбивается на миграции supabase/migrations.

create extension if not exists pg_trgm;
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated, service_role;

create type public.article_type as enum
  ('news','review','analysis','guide','comparison','interview','explainer','case_study','research','opinion','special','sponsored');
create type public.workflow_status as enum
  ('idea','research','draft','fact_check','editing','approved');
create type public.publication_status as enum
  ('unpublished','published','archived');
create type public.verification_status as enum
  ('unverified','verified','disputed');

-- ── Доступ ───────────────────────────────────────────────────────────────
create table public.profiles (
  id          uuid primary key references auth.users on delete cascade,
  full_name   text not null,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create table public.roles (
  key text primary key, name text not null, description text
);
create table public.permissions (
  key text primary key, description text not null
);
create table public.role_permissions (
  role_key       text not null references public.roles on delete cascade,
  permission_key text not null references public.permissions on delete cascade,
  primary key (role_key, permission_key)
);
create table public.user_roles (
  user_id    uuid not null references public.profiles on delete cascade,
  role_key   text not null references public.roles on delete restrict,
  granted_by uuid references public.profiles on delete set null,
  granted_at timestamptz not null default now(),
  primary key (user_id, role_key)
);

-- ── Справочники ──────────────────────────────────────────────────────────
create table public.media (
  id            uuid primary key default gen_random_uuid(),
  provider      text not null default 'cloudinary',
  public_id     text not null,
  mime_type     text not null check (mime_type in ('image/jpeg','image/png','image/webp','image/avif','image/gif')),
  width         int  not null check (width > 0),
  height        int  not null check (height > 0),
  bytes         bigint not null check (bytes > 0),
  alt           text,
  caption       text,
  credit        text,
  source_url    text,
  license       text,
  is_public     boolean not null default false,
  uploaded_by   uuid references public.profiles on delete set null,
  created_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  unique (provider, public_id)
);
create table public.authors (
  id              uuid primary key default gen_random_uuid(),
  profile_id      uuid unique references public.profiles on delete set null,
  slug            text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  full_name       text not null,
  position        text,
  bio             text,
  expertise       text[] not null default '{}',
  photo_media_id  uuid references public.media on delete set null,
  socials         jsonb not null default '{}',
  seo_title       text,
  seo_description text,
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create table public.categories (
  id              uuid primary key default gen_random_uuid(),
  parent_id       uuid references public.categories on delete restrict,
  slug            text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name            text not null,
  description     text,
  intro           text,
  image_media_id  uuid references public.media on delete set null,
  seo_title       text,
  seo_description text,
  position        int not null default 0,
  is_published    boolean not null default false,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  check (parent_id is distinct from id)
);
create table public.tags (
  id              uuid primary key default gen_random_uuid(),
  slug            text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name            text not null unique,
  description     text,
  is_indexable    boolean not null default false,
  seo_title       text,
  seo_description text,
  created_at      timestamptz not null default now()
);

-- ── Редакционная часть (никогда не видна посетителю) ─────────────────────
create table public.articles (
  id                   uuid primary key default gen_random_uuid(),
  locale               text not null default 'uk' check (locale ~ '^[a-z]{2}$'),
  translation_group_id uuid not null default gen_random_uuid(),
  slug                 text not null check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(slug) <= 120),
  type                 public.article_type not null default 'news',
  workflow_status      public.workflow_status not null default 'draft',
  publication_status   public.publication_status not null default 'unpublished',
  working_revision_id   uuid,
  approved_revision_id  uuid,
  published_revision_id uuid,
  assignee_id          uuid references public.profiles on delete set null,
  created_by           uuid references public.profiles on delete set null,
  scheduled_at         timestamptz,
  first_published_at   timestamptz,
  needs_revalidation   boolean not null default false,
  deleted_at           timestamptz,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  unique (locale, slug),
  unique (translation_group_id, locale),
  check (scheduled_at is null or approved_revision_id is not null)
);
create table public.article_revisions (
  id              uuid primary key default gen_random_uuid(),
  article_id      uuid not null references public.articles on delete cascade,
  number          int  not null,
  title           text not null default '',
  subtitle        text,
  excerpt         text,
  body            jsonb not null default '{"type":"doc","content":[]}',
  body_version    int  not null default 1,
  body_text       text not null default '',
  category_id     uuid references public.categories on delete restrict,
  author_ids      uuid[] not null default '{}',
  tag_ids         uuid[] not null default '{}',
  related_ids     uuid[] not null default '{}',
  lead_media_id   uuid references public.media on delete restrict,
  og_media_id     uuid references public.media on delete set null,
  seo_title       text,
  seo_description text,
  canonical_url   text,
  is_indexable    boolean not null default true,
  is_ad           boolean not null default false,
  advertiser_name text,
  note            text,
  created_by      uuid references public.profiles on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  sealed_at       timestamptz,
  unique (article_id, number),
  unique (id, article_id)
);
alter table public.articles
  add foreign key (working_revision_id, id)   references public.article_revisions (id, article_id) deferrable initially deferred,
  add foreign key (approved_revision_id, id)  references public.article_revisions (id, article_id) deferrable initially deferred,
  add foreign key (published_revision_id, id) references public.article_revisions (id, article_id) deferrable initially deferred;

create table public.article_sources (
  id                  uuid primary key default gen_random_uuid(),
  article_id          uuid not null references public.articles on delete cascade,
  url                 text not null check (url ~ '^https?://'),
  title               text not null,
  publisher           text,
  source_date         date,
  is_primary          boolean not null default false,
  is_public           boolean not null default true,
  verification_status public.verification_status not null default 'unverified',
  verified_by         uuid references public.profiles on delete set null,
  verified_at         timestamptz,
  note                text,
  position            int not null default 0
);

-- ── Публичная проекция: единственное, что читает сайт ────────────────────
create table public.published_articles (
  article_id         uuid primary key references public.articles on delete cascade,
  locale             text not null,
  slug               text not null,
  type               public.article_type not null,
  category_id        uuid not null references public.categories on delete restrict,
  title              text not null,
  subtitle           text,
  excerpt            text not null,
  body               jsonb not null,
  body_version       int not null,
  lead_media_id      uuid references public.media on delete restrict,
  og_media_id        uuid references public.media on delete set null,
  sources            jsonb not null default '[]',
  seo_title          text,
  seo_description    text,
  canonical_url      text,
  is_indexable       boolean not null,
  is_ad              boolean not null,
  advertiser_name    text,
  reading_minutes    int not null,
  published_at       timestamptz not null,
  content_updated_at timestamptz not null,
  search_vector      tsvector not null,
  unique (locale, slug)
);
create table public.article_authors (
  article_id uuid not null references public.published_articles on delete cascade,
  author_id  uuid not null references public.authors on delete restrict,
  position   int not null default 0,
  primary key (article_id, author_id)
);
create table public.article_tags (
  article_id uuid not null references public.published_articles on delete cascade,
  tag_id     uuid not null references public.tags on delete cascade,
  primary key (article_id, tag_id)
);
create table public.article_related (
  article_id uuid not null references public.published_articles on delete cascade,
  related_id uuid not null references public.published_articles on delete cascade,
  position   int not null default 0,
  primary key (article_id, related_id),
  check (article_id <> related_id)
);

-- ── Сайт и служебное ─────────────────────────────────────────────────────
create table public.homepage_slots (
  id         uuid primary key default gen_random_uuid(),
  zone       text not null check (zone in ('hero','featured','editors_choice')),
  position   int  not null,
  article_id uuid not null references public.published_articles on delete cascade,
  expires_at timestamptz,
  created_by uuid references public.profiles on delete set null,
  unique (zone, position) deferrable initially deferred,
  unique (zone, article_id)
);
create table public.redirects (
  id         uuid primary key default gen_random_uuid(),
  from_path  text not null unique check (from_path ~ '^/' and from_path !~ '[?#]'),
  to_path    text not null check (to_path ~ '^(/|https://)'),
  origin     text not null default 'manual' check (origin in ('manual','path_change','import')),
  created_by uuid references public.profiles on delete set null,
  created_at timestamptz not null default now(),
  check (from_path <> to_path)
);
create table public.site_settings (
  key text primary key, value jsonb not null,
  is_public boolean not null default false,
  updated_by uuid references public.profiles on delete set null,
  updated_at timestamptz not null default now()
);
create table public.audit_log (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  actor_id    uuid,
  action      text not null,
  entity_type text not null,
  entity_id   text,
  details     jsonb not null default '{}'
);
create table public.article_metrics_daily (
  article_id uuid not null references public.articles on delete cascade,
  day        date not null,
  views      int  not null default 0,
  visitors   int  not null default 0,
  primary key (article_id, day)
);

-- ── Индексы ──────────────────────────────────────────────────────────────
create index on public.published_articles (locale, published_at desc);
create index on public.published_articles (category_id, published_at desc);
create index on public.published_articles (type, published_at desc);
create index on public.published_articles using gin (search_vector);
create index on public.published_articles using gin (title gin_trgm_ops);
create index on public.article_authors (author_id, article_id);
create index on public.article_tags (tag_id, article_id);
create index on public.article_related (related_id);
create index on public.categories (parent_id);
create index on public.articles (workflow_status, updated_at desc) where deleted_at is null;
create index on public.articles (assignee_id) where deleted_at is null;
create index on public.articles (created_by);
create index on public.articles (scheduled_at) where scheduled_at is not null;
create index on public.articles (id) where needs_revalidation;
create index on public.article_revisions (category_id);
create index on public.article_revisions (lead_media_id);
create index on public.article_sources (article_id);
create index on public.article_metrics_daily (day, views desc);
create index on public.audit_log (entity_type, entity_id, at desc);
create index on public.media (created_at desc) where deleted_at is null;

-- ── Проверка прав ────────────────────────────────────────────────────────
-- Роль читается из базы, а не из JWT: отзыв доступа действует со следующего запроса.
create function private.has_permission(p text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.user_roles ur
    join public.profiles pr on pr.id = ur.user_id and pr.is_active
    join public.role_permissions rp on rp.role_key = ur.role_key
    where ur.user_id = (select auth.uid()) and rp.permission_key = p)
$$;
create function private.require(p text) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.has_permission(p) then
    raise exception 'forbidden: %', p using errcode = '42501';
  end if;
end $$;
create function private.log(a text, et text, eid text, d jsonb default '{}') returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_log (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), a, et, eid, d)
$$;

-- ── Поиск: в PostgreSQL нет украинской морфологии ────────────────────────
-- Слово укорачивается до основы и ищется по префиксу.
create function private.normalize_uk(t text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select translate(lower(t), '''’ʼ`´', '')
$$;
create function private.search_query(q text) returns tsquery
language sql immutable parallel safe set search_path = '' as $$
  select to_tsquery('simple', string_agg(
           case when length(w) >= 6 then left(w, length(w) - 2)
                when length(w) >= 4 then left(w, length(w) - 1)
                else w end || ':*', ' & '))
  from regexp_split_to_table(private.normalize_uk(q), '[^[:alnum:]]+') w
  where w <> ''
$$;

-- ── Публикация ───────────────────────────────────────────────────────────
create function private.publication_errors(a public.articles, r public.article_revisions) returns text[]
language sql stable security definer set search_path = '' as $$
  select array_remove(array[
    case when btrim(r.title) = ''                          then 'title_missing' end,
    case when coalesce(btrim(r.excerpt), '') = ''          then 'excerpt_missing' end,
    case when r.body_text = ''                             then 'body_empty' end,
    case when r.category_id is null                        then 'category_missing' end,
    case when cardinality(r.author_ids) = 0                then 'author_missing' end,
    case when r.lead_media_id is null                      then 'lead_image_missing' end,
    case when exists (select 1 from public.media m where m.id = r.lead_media_id and coalesce(btrim(m.alt), '') = '')
                                                           then 'lead_image_alt_missing' end,
    case when a.type = 'sponsored' and not r.is_ad         then 'ad_label_missing' end,
    case when r.is_ad and coalesce(btrim(r.advertiser_name), '') = '' then 'advertiser_missing' end,
    case when a.type in ('news','analysis','research') and not exists
              (select 1 from public.article_sources s where s.article_id = a.id)
                                                           then 'source_missing' end,
    case when exists (select 1 from public.article_sources s
                      where s.article_id = a.id and s.verification_status <> 'verified')
                                                           then 'source_unverified' end
  ], null)
$$;

create function private.apply_publication(p_article uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare a public.articles; r public.article_revisions; errs text[];
begin
  select * into strict a from public.articles where id = p_article and deleted_at is null for update;
  select * into r from public.article_revisions where id = a.approved_revision_id;
  if r.id is null then raise exception 'not_approved' using errcode = 'P0001'; end if;
  errs := private.publication_errors(a, r);
  if cardinality(errs) > 0 then
    raise exception 'publication_blocked: %', array_to_string(errs, ',') using errcode = 'P0001';
  end if;

  insert into public.published_articles as p (article_id, locale, slug, type, category_id, title, subtitle, excerpt,
      body, body_version, lead_media_id, og_media_id, sources, seo_title, seo_description, canonical_url,
      is_indexable, is_ad, advertiser_name, reading_minutes, published_at, content_updated_at, search_vector)
  values (a.id, a.locale, a.slug, a.type, r.category_id, r.title, r.subtitle, r.excerpt,
      r.body, r.body_version, r.lead_media_id, r.og_media_id,
      coalesce((select jsonb_agg(jsonb_build_object('url', s.url, 'title', s.title, 'publisher', s.publisher) order by s.position)
                from public.article_sources s where s.article_id = a.id and s.is_public), '[]'),
      r.seo_title, r.seo_description, r.canonical_url, r.is_indexable, r.is_ad, r.advertiser_name,
      greatest(1, ceil(cardinality(regexp_split_to_array(r.body_text, '\s+')) / 200.0))::int,
      coalesce(a.first_published_at, now()), now(),
      setweight(to_tsvector('simple', private.normalize_uk(r.title)), 'A') ||
      setweight(to_tsvector('simple', private.normalize_uk(r.excerpt)), 'B') ||
      setweight(to_tsvector('simple', private.normalize_uk(r.body_text)), 'D'))
  on conflict (article_id) do update set
      slug = excluded.slug, type = excluded.type, category_id = excluded.category_id, title = excluded.title,
      subtitle = excluded.subtitle, excerpt = excluded.excerpt, body = excluded.body, body_version = excluded.body_version,
      lead_media_id = excluded.lead_media_id, og_media_id = excluded.og_media_id, sources = excluded.sources,
      seo_title = excluded.seo_title, seo_description = excluded.seo_description, canonical_url = excluded.canonical_url,
      is_indexable = excluded.is_indexable, is_ad = excluded.is_ad, advertiser_name = excluded.advertiser_name,
      reading_minutes = excluded.reading_minutes, content_updated_at = excluded.content_updated_at,
      search_vector = excluded.search_vector;

  delete from public.article_authors where article_id = a.id;
  insert into public.article_authors select a.id, x, ord from unnest(r.author_ids) with ordinality u(x, ord);
  delete from public.article_tags where article_id = a.id;
  insert into public.article_tags select a.id, x from unnest(r.tag_ids) x;
  delete from public.article_related where article_id = a.id;
  insert into public.article_related
    select a.id, x, ord from unnest(r.related_ids) with ordinality u(x, ord)
    where exists (select 1 from public.published_articles where article_id = x);
  update public.media set is_public = true where id in (r.lead_media_id, r.og_media_id);

  update public.articles set publication_status = 'published', published_revision_id = r.id,
      first_published_at = coalesce(first_published_at, now()), scheduled_at = null,
      needs_revalidation = true, updated_at = now()
  where id = a.id;
  perform private.log('article.published', 'article', a.id::text, jsonb_build_object('revision', r.number));
end $$;

create function public.approve_article(p_article uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare rid uuid;
begin
  perform private.require('article.approve');
  select working_revision_id into strict rid from public.articles where id = p_article and deleted_at is null for update;
  update public.article_revisions set sealed_at = coalesce(sealed_at, now()) where id = rid;
  update public.articles set workflow_status = 'approved', approved_revision_id = rid, updated_at = now() where id = p_article;
  perform private.log('article.approved', 'article', p_article::text);
end $$;
create function public.publish_article(p_article uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.require('article.publish');
  perform private.apply_publication(p_article);
end $$;
create function public.schedule_article(p_article uuid, p_at timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.require('article.publish');
  if p_at <= now() then raise exception 'schedule_in_past' using errcode = 'P0001'; end if;
  update public.articles set scheduled_at = p_at, updated_at = now() where id = p_article and deleted_at is null;
  perform private.log('article.scheduled', 'article', p_article::text, jsonb_build_object('at', p_at));
end $$;
-- Вызывается раз в минуту. Ошибка одной статьи не останавливает остальные.
create function public.publish_due_articles() returns table (article_id uuid, error text)
language plpgsql security definer set search_path = '' as $$
declare x uuid;
begin
  for x in select id from public.articles where scheduled_at <= now() and deleted_at is null
           order by scheduled_at for update skip locked loop
    begin
      perform private.apply_publication(x);
      article_id := x; error := null; return next;
    exception when others then
      article_id := x; error := sqlerrm;
      update public.articles set scheduled_at = null where id = x;
      perform private.log('article.schedule_failed', 'article', x::text, jsonb_build_object('error', sqlerrm));
      return next;
    end;
  end loop;
end $$;
create function public.unpublish_article(p_article uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.require('article.publish');
  delete from public.published_articles where article_id = p_article;
  update public.articles set publication_status = 'archived', published_revision_id = null, scheduled_at = null,
    needs_revalidation = true where id = p_article;
  perform private.log('article.unpublished', 'article', p_article::text);
end $$;

-- Правка после утверждения открывает новую ревизию; утверждённая и опубликованная не меняются.
create function public.start_revision(p_article uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare a public.articles; rid uuid := gen_random_uuid();
begin
  select * into strict a from public.articles where id = p_article and deleted_at is null for update;
  if not (private.has_permission('article.edit_any')
          or (private.has_permission('article.edit_own') and auth.uid() in (a.created_by, a.assignee_id))) then
    raise exception 'forbidden: article.edit' using errcode = '42501';
  end if;
  if exists (select 1 from public.article_revisions where id = a.working_revision_id and sealed_at is null) then
    return a.working_revision_id;
  end if;
  insert into public.article_revisions (id, article_id, number, title, subtitle, excerpt, body, body_version, body_text,
      category_id, author_ids, tag_ids, related_ids, lead_media_id, og_media_id, seo_title, seo_description,
      canonical_url, is_indexable, is_ad, advertiser_name, created_by)
  select rid, article_id, (select max(number) + 1 from public.article_revisions where article_id = a.id),
      title, subtitle, excerpt, body, body_version, body_text, category_id, author_ids, tag_ids, related_ids,
      lead_media_id, og_media_id, seo_title, seo_description, canonical_url, is_indexable, is_ad, advertiser_name, auth.uid()
  from public.article_revisions where id = a.working_revision_id;
  update public.articles set working_revision_id = rid, workflow_status = 'draft', updated_at = now() where id = a.id;
  return rid;
end $$;
create function public.create_article(p_title text, p_slug text, p_type public.article_type default 'news') returns uuid
language plpgsql security definer set search_path = '' as $$
declare aid uuid := gen_random_uuid(); rid uuid := gen_random_uuid();
begin
  perform private.require('article.create');
  insert into public.articles (id, slug, type, working_revision_id, created_by, assignee_id)
    values (aid, p_slug, p_type, rid, auth.uid(), auth.uid());
  insert into public.article_revisions (id, article_id, number, title, created_by) values (rid, aid, 1, p_title, auth.uid());
  perform private.log('article.created', 'article', aid::text);
  return aid;
end $$;

-- Смена slug или рубрики опубликованной статьи создаёт редирект и схлопывает цепочки.
create function private.redirect_on_path_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare old_path text; new_path text;
begin
  select '/' || slug || '/' || old.slug into old_path from public.categories where id = old.category_id;
  select '/' || slug || '/' || new.slug into new_path from public.categories where id = new.category_id;
  delete from public.redirects where from_path = new_path;
  update public.redirects set to_path = new_path where to_path = old_path;
  insert into public.redirects (from_path, to_path, origin) values (old_path, new_path, 'path_change')
    on conflict (from_path) do update set to_path = excluded.to_path;
  return new;
end $$;
create trigger published_path_change after update of slug, category_id on public.published_articles
  for each row when (old.slug <> new.slug or old.category_id <> new.category_id) execute function private.redirect_on_path_change();

create function private.keep_last_super_admin() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.role_key = 'super_admin' and not exists
     (select 1 from public.user_roles where role_key = 'super_admin' and user_id <> old.user_id) then
    raise exception 'last_super_admin' using errcode = 'P0001';
  end if;
  return coalesce(new, old);
end $$;
create trigger keep_last_super_admin before delete or update of role_key on public.user_roles
  for each row execute function private.keep_last_super_admin();

create function public.search_tsq(q text) returns tsquery
language sql immutable security definer set search_path = '' as $$ select private.search_query(left(q, 200)) $$;
-- Ранжируются 500 самых свежих совпадений: полный перебор частого слова на 100 000 статей занимал 1,1 с.
create function public.search_articles(q text, p_limit int default 20, p_offset int default 0)
returns table (article_id uuid, rank real) language sql stable set search_path = '' as $$
  with hits as (
    select p.article_id, p.published_at, p.search_vector from public.published_articles p
    where p.search_vector @@ public.search_tsq(q) order by p.published_at desc limit 500)
  select h.article_id, ts_rank(h.search_vector, public.search_tsq(q)) from hits h
  order by 2 desc, h.published_at desc limit least(p_limit, 50) offset p_offset
$$;

-- ── RLS ──────────────────────────────────────────────────────────────────
do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

grant usage on schema public to anon, authenticated, service_role;
grant all on all tables in schema public to service_role;
-- Посетитель: только опубликованное.
grant select on public.published_articles, public.article_authors, public.article_tags, public.article_related,
  public.categories, public.tags, public.media, public.homepage_slots, public.redirects, public.site_settings to anon, authenticated;
grant select (id, slug, full_name, position, bio, expertise, photo_media_id, socials, seo_title, seo_description, is_active)
  on public.authors to anon;

create policy read_public on public.published_articles for select using (true);
create policy read_public on public.article_authors for select using (true);
create policy read_public on public.article_tags    for select using (true);
create policy read_public on public.article_related for select using (true);
create policy read_public on public.homepage_slots  for select using (true);
create policy read_public on public.redirects       for select using (true);
create policy read_public on public.tags            for select using (true);
create policy read_public on public.categories      for select to anon using (is_published);
create policy read_public on public.authors         for select to anon using (is_active);
create policy read_public on public.media           for select to anon using (is_public and deleted_at is null);
create policy read_public on public.site_settings   for select to anon using (is_public);

-- Сотрудник: чтение CMS и запись по разрешениям.
grant select on public.profiles, public.roles, public.permissions, public.role_permissions, public.user_roles,
  public.authors, public.articles, public.article_revisions, public.article_sources, public.audit_log,
  public.article_metrics_daily to authenticated;
do $$ declare t text; begin
  foreach t in array array['profiles','roles','permissions','role_permissions','user_roles','authors','articles',
    'article_revisions','article_sources','article_metrics_daily','categories','media','site_settings'] loop
    execute format('create policy cms_read on public.%I for select to authenticated using ((select private.has_permission(''cms.access'')))', t);
  end loop;
end $$;
create policy cms_read on public.audit_log for select to authenticated using ((select private.has_permission('audit.read')));

-- Таблицы, где одно разрешение управляет всеми операциями.
do $$ declare x record; begin
  for x in select * from (values ('categories','taxonomy.manage'),('tags','taxonomy.manage'),('authors','author.manage'),
      ('homepage_slots','homepage.manage'),('redirects','redirect.manage'),('site_settings','settings.manage'),
      ('user_roles','user.manage')) v(t, p) loop
    execute format('grant insert, update, delete on public.%I to authenticated', x.t);
    execute format('create policy manage_ins on public.%I for insert to authenticated with check ((select private.has_permission(%L)))', x.t, x.p);
    execute format('create policy manage_upd on public.%I for update to authenticated using ((select private.has_permission(%L))) with check ((select private.has_permission(%L)))', x.t, x.p, x.p);
    execute format('create policy manage_del on public.%I for delete to authenticated using ((select private.has_permission(%L)))', x.t, x.p);
  end loop;
end $$;
-- super_admin выдаёт только super_admin.
create policy guard_super_admin on public.user_roles as restrictive for all to authenticated
  using (true) with check (role_key <> 'super_admin' or (select private.has_permission('user.manage_super')));

grant insert, update (alt, caption, credit, source_url, license, deleted_at) on public.media to authenticated;
create policy media_ins on public.media for insert to authenticated
  with check ((select private.has_permission('media.upload')) and uploaded_by = (select auth.uid()) and not is_public);
create policy media_upd on public.media for update to authenticated
  using ((select private.has_permission('media.manage')) or uploaded_by = (select auth.uid()));

-- Статусы, указатели на ревизии и даты меняются только функциями: прямого UPDATE на них нет.
grant update (slug, type, assignee_id) on public.articles to authenticated;
create policy articles_upd on public.articles for update to authenticated
  using ((select private.has_permission('article.edit_any'))
      or ((select private.has_permission('article.edit_own')) and (select auth.uid()) in (created_by, assignee_id)));
grant update (title, subtitle, excerpt, body, body_text, category_id, author_ids, tag_ids, related_ids, lead_media_id,
  og_media_id, seo_title, seo_description, canonical_url, is_indexable, is_ad, advertiser_name, note, updated_at)
  on public.article_revisions to authenticated;
create policy revisions_upd on public.article_revisions for update to authenticated
  using (sealed_at is null and ((select private.has_permission('article.edit_any'))
      or ((select private.has_permission('article.edit_own')) and exists
          (select 1 from public.articles a where a.id = article_id and (select auth.uid()) in (a.created_by, a.assignee_id)))));
grant insert, update, delete on public.article_sources to authenticated;
create policy sources_ins on public.article_sources for insert to authenticated
  with check (verification_status = 'unverified' and exists (select 1 from public.articles a where a.id = article_id
    and ((select private.has_permission('article.edit_any')) or (select auth.uid()) in (a.created_by, a.assignee_id))));
create policy sources_upd on public.article_sources for update to authenticated
  using ((select private.has_permission('article.fact_check')));
create policy sources_del on public.article_sources for delete to authenticated
  using ((select private.has_permission('article.edit_any')));

-- Функции: по умолчанию закрыты, открываются поимённо.
revoke execute on all functions in schema public, private from public, anon, authenticated;
grant execute on function private.has_permission(text) to authenticated;
grant execute on function public.search_tsq(text), public.search_articles(text, int, int) to anon, authenticated;
grant execute on function public.create_article(text, text, public.article_type), public.start_revision(uuid),
  public.approve_article(uuid), public.publish_article(uuid), public.schedule_article(uuid, timestamptz),
  public.unpublish_article(uuid) to authenticated;
grant execute on function public.publish_due_articles() to service_role;

-- ── Роли и разрешения ────────────────────────────────────────────────────
insert into public.roles (key, name) values ('super_admin','Super Admin'),('admin','Administrator'),
  ('chief_editor','Editor-in-Chief'),('editor','Editor'),('author','Journalist / Author'),
  ('seo','SEO Manager'),('ads','Advertising Manager'),('fact_checker','Fact-checker');
insert into public.permissions (key, description) values
  ('cms.access','Вход в CMS'),('article.create','Создавать статьи'),('article.edit_own','Править свои'),
  ('article.edit_any','Править любые'),('article.fact_check','Подтверждать источники'),('article.approve','Утверждать'),
  ('article.publish','Публиковать, планировать, снимать'),('article.delete','Удалять'),('article.edit_seo','Править SEO-поля'),
  ('taxonomy.manage','Рубрики и теги'),('author.manage','Авторы'),('media.upload','Загружать медиа'),
  ('media.manage','Управлять медиа'),('homepage.manage','Главная страница'),('redirect.manage','Редиректы'),
  ('ad.manage','Реклама'),('analytics.read','Аналитика'),('settings.manage','Настройки сайта'),
  ('user.manage','Пользователи'),('user.manage_super','Назначать Super Admin'),('audit.read','Журнал действий');
insert into public.role_permissions
  select 'super_admin', key from public.permissions
  union all select 'admin', key from public.permissions where key <> 'user.manage_super'
  union all select 'chief_editor', unnest(array['cms.access','article.create','article.edit_own','article.edit_any','article.fact_check',
    'article.approve','article.publish','article.delete','article.edit_seo','taxonomy.manage','author.manage','media.upload','media.manage',
    'homepage.manage','analytics.read','audit.read'])
  union all select 'editor', unnest(array['cms.access','article.create','article.edit_own','article.edit_any','article.fact_check',
    'article.approve','article.publish','article.edit_seo','media.upload','media.manage','homepage.manage','analytics.read'])
  union all select 'author', unnest(array['cms.access','article.create','article.edit_own','media.upload'])
  union all select 'seo', unnest(array['cms.access','article.edit_seo','taxonomy.manage','redirect.manage','analytics.read'])
  union all select 'ads', unnest(array['cms.access','ad.manage','media.upload','analytics.read'])
  union all select 'fact_checker', unnest(array['cms.access','article.fact_check']);
