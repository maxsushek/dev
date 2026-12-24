# База данных

21 таблица в MVP, ещё 10 в V2 и V3. Схема MVP развёрнута и проверена: [`prototype/schema-draft.sql`](prototype/schema-draft.sql), проверки — [`prototype/checks.sql`](prototype/checks.sql).

## Главная идея: черновики отдельно от опубликованного

```mermaid
flowchart LR
  A[articles<br/>карточка: статус, ответственный, дата] --> R1[ревизия 1<br/>опубликована]
  A --> R2[ревизия 2<br/>утверждена, выйдет в 9:00]
  A --> R3[ревизия 3<br/>в работе]
  R1 -->|publish_article копирует| P[published_articles<br/>то, что видит читатель]
```

- Сайт читает **только** `published_articles` и связанные с ней таблицы. К `articles` и `article_revisions` у посетителя нет доступа вообще, поэтому черновик не может утечь из-за ошибки в фильтре.
- Утверждённая ревизия закрывается от изменений. Следующая правка открывает новую. Так появляется история версий, а по расписанию выходит именно то, что утвердили.
- Публикация копирует ревизию в `published_articles` одной транзакцией.

Цена решения — вторая копия опубликованного текста. На 100 000 статей с индексами это 1,7 ГБ, в тариф Supabase Pro (8 ГБ) укладывается. История версий займёт ещё примерно столько же на каждую сохранённую ревизию, поэтому старые ревизии со временем нужно прореживать.

## ER-диаграмма

Показаны ключевые поля, полный список ниже.

```mermaid
erDiagram
  profiles ||--o{ user_roles : "имеет"
  roles ||--o{ user_roles : ""
  roles ||--o{ role_permissions : ""
  permissions ||--o{ role_permissions : ""
  profiles |o--o| authors : "может быть автором"
  profiles |o--o{ articles : "создал, отвечает"

  articles ||--|{ article_revisions : "версии"
  articles ||--o{ article_sources : "источники"
  articles ||--o| published_articles : "публикация"
  articles ||--o{ article_metrics_daily : "просмотры"
  categories |o--o{ article_revisions : ""
  media |o--o{ article_revisions : "главное фото"

  categories ||--o{ published_articles : ""
  categories |o--o{ categories : "раздел и рубрика"
  media |o--o{ published_articles : ""
  published_articles ||--|{ article_authors : ""
  authors ||--o{ article_authors : ""
  published_articles ||--o{ article_tags : ""
  tags ||--o{ article_tags : ""
  published_articles ||--o{ article_related : "связанные"
  published_articles ||--o{ homepage_slots : "место на главной"

  articles {
    uuid id PK
    text locale
    uuid translation_group_id
    text slug UK
    enum workflow_status
    enum publication_status
    uuid working_revision_id FK
    uuid approved_revision_id FK
    uuid published_revision_id FK
    timestamptz scheduled_at
  }
  article_revisions {
    uuid id PK
    uuid article_id FK
    int number
    jsonb body
    uuid category_id FK
    bool is_ad
    timestamptz sealed_at
  }
  published_articles {
    uuid article_id PK
    text slug UK
    uuid category_id FK
    jsonb body
    bool is_ad
    timestamptz published_at
    tsvector search_vector
  }
  redirects {
    text from_path UK
    text to_path
  }
```

Отдельно стоят `redirects`, `site_settings`, `audit_log`: с контентом они не связаны внешними ключами.

## Таблицы MVP

`?` — поле может быть пустым.

### Доступ

| Таблица | Поля |
|---|---|
| `profiles` | id (из `auth.users`), full_name, is_active, created_at, updated_at |
| `roles` | key, name, description? |
| `permissions` | key, description |
| `role_permissions` | role_key, permission_key |
| `user_roles` | user_id, role_key, granted_by?, granted_at |

### Редакция (посетителю недоступно)

| Таблица | Поля |
|---|---|
| `articles` | id, locale, translation_group_id, slug, type, workflow_status, publication_status, working_revision_id?, approved_revision_id?, published_revision_id?, assignee_id?, created_by?, scheduled_at?, first_published_at?, needs_revalidation, deleted_at?, created_at, updated_at |
| `article_revisions` | id, article_id, number, title, subtitle?, excerpt?, body, body_version, body_text, category_id?, author_ids, tag_ids, related_ids, lead_media_id?, og_media_id?, seo_title?, seo_description?, canonical_url?, is_indexable, is_ad, advertiser_name?, note?, created_by?, created_at, updated_at, sealed_at? |
| `article_sources` | id, article_id, url, title, publisher?, source_date?, is_primary, is_public, verification_status, verified_by?, verified_at?, note?, position |
| `article_metrics_daily` | article_id, day, views, visitors |
| `audit_log` | id, at, actor_id?, action, entity_type, entity_id?, details |

### Сайт

| Таблица | Поля |
|---|---|
| `published_articles` | article_id, locale, slug, type, category_id, title, subtitle?, excerpt, body, body_version, lead_media_id?, og_media_id?, sources, seo_title?, seo_description?, canonical_url?, is_indexable, is_ad, advertiser_name?, reading_minutes, published_at, content_updated_at, search_vector |
| `article_authors` | article_id, author_id, position |
| `article_tags` | article_id, tag_id |
| `article_related` | article_id, related_id, position |
| `authors` | id, profile_id?, slug, full_name, position?, bio?, expertise, photo_media_id?, socials, seo_title?, seo_description?, is_active, created_at, updated_at |
| `categories` | id, parent_id?, slug, name, description?, intro?, image_media_id?, seo_title?, seo_description?, position, is_published, created_at, updated_at |
| `tags` | id, slug, name, description?, is_indexable, seo_title?, seo_description?, created_at |
| `media` | id, provider, public_id, mime_type, width, height, bytes, alt?, caption?, credit?, source_url?, license?, is_public, uploaded_by?, created_at, deleted_at? |
| `homepage_slots` | id, zone, position, article_id, expires_at?, created_by? |
| `redirects` | id, from_path, to_path, origin, created_by?, created_at |
| `site_settings` | key, value, is_public, updated_by?, updated_at |

## Что изменилось против списка в ТЗ

| В ТЗ | В проекте |
|---|---|
| `users` | Это `auth.users` в Supabase, отдельная не нужна |
| `articles.content` вместе с `content_blocks` | Только блоки (`body`). Две копии текста неизбежно разойдутся. `body_text` — производная для поиска |
| `articles.author_id` вместе с `article_authors` | Только `article_authors` |
| `articles.is_featured` | `homepage_slots`: место, порядок и срок. Флаг порядка не задаёт |
| `articles.featured_image`, `og_image` | Ссылки на `media`, чтобы alt и авторство были в одном месте |

## Таблицы V2 и V3

Создаются на своём этапе. Существующие таблицы для этого менять не нужно.

| Таблица | Версия | Поля |
|---|---|---|
| `advertisers` | V2 | id, name, contact, website, notes |
| `sponsored_orders` | V2 | id, advertiser_id, article_id?, campaign_name, brief, source (прямой, Collaborator), price, currency, payment_status, status, manager_id, ordered_at, placement_until? |
| `sponsored_links` | V2 | id, order_id, article_id, url, anchor, rel, checked_at |
| `ad_placements` | V2 | id, key, name, sizes, page_types |
| `ad_campaigns` | V2 | id, order_id?, placement_id, creative_media_id, target_url, starts_at, ends_at |
| `newsletter_subscribers` | V2 | id, email, status, confirm_token_hash, consent_at, consent_source, unsubscribed_at? |
| `editorial_tasks` | V2 | id, article_id?, title, assignee_id, due_at, status |
| `category_translations` | V3 | category_id, locale, name, slug, description, SEO-поля |
| `editorial_sources` | V3 | id, name, url, feed_url, kind, trust_level, is_active |
| `editorial_items` | V3 | id, source_id, url, title, published_at, cluster_id?, status, article_id? |

## Правила целостности

- **Slug** уникален в пределах языка. Транслитерация украинская, по [постановлению КМУ № 55](https://zakon.rada.gov.ua/laws/show/55-2010-%D0%BF).
- **Смена slug или рубрики** автоматически создаёт редирект. Цепочки схлопываются, петли исключены. Проверено.
- **Удаление статьи и медиа** мягкое (`deleted_at`). Рубрику со статьями удалить нельзя.
- **`audit_log`** пополняется только функциями базы. Изменить или удалить запись из CMS нельзя.
- **Миграции** — только файлами в `supabase/migrations`. Откат делается новой миграцией.

## Производительность на 100 000 статей

Лучшее из 5 запусков, время внутри базы.

| Запрос | Время |
|---|---|
| Главная, рубрика (страница 1), статья по slug | 0,01–0,04 мс |
| Страница тега | 1,8 мс |
| Похожие по тегам | 3,9 мс |
| Рубрика, страница 400 | 5,1 мс |
| Страница автора (3 300 статей) | 28 мс |
| Поиск, слово есть во всех статьях | 86 мс (было 1094 мс до ограничения) |
| Поиск, два частых слова | 125 мс |
| Sitemap на 10 000 адресов | 93 мс |

**Правило для RLS:** проверка права всегда пишется как `(select private.has_permission('…'))`. Без `select` база вызывает функцию для каждой строки: 1203 мс вместо 6 на той же таблице.

## Поиск на украинском

В PostgreSQL есть 28 языковых словарей, украинского среди них нет. Обход: слово укорачивается до основы и ищется по началу, апострофы приводятся к одному виду. «Нейромережа» находит «нейромережі», «україна» — «українські».

Ограничения: чередование букв («Київ» и «Києва») и опечатки так не ловятся. Для MVP этого достаточно, дальше — Meilisearch по порогам из [01-architecture.md](01-architecture.md#пороги-роста).
