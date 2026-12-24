# Прототип схемы

Проверяет решения из [02-database.md](../02-database.md) и [03-roles-workflow.md](../03-roles-workflow.md). К приложению не подключён. На этапе 1 станет миграциями и тестами pgTAP.

Запуск на пустой локальной базе PostgreSQL 16 или новее, под суперпользователем:

```bash
createdb media_check
psql -d media_check -v ON_ERROR_STOP=1 -f supabase-stub.sql   # имитация ролей и auth из Supabase
psql -d media_check -v ON_ERROR_STOP=1 -1 -f schema-draft.sql
psql -d media_check -f checks.sql                             # 35 строк PASS
```

`supabase-stub.sql` создаёт роли `anon`, `authenticated`, `service_role`. Не запускайте его на Supabase: там они уже есть.

**Чего в прототипе нет:** переходы между этапами работы, правка SEO-полей ролью SEO, мягкое удаление, задание `pg_cron`, таблицы V2 и V3.
