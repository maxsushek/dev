-- Проверки схемы: каждая строка сообщает PASS или FAIL.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create or replace function public.t_as(u uuid) returns void language sql as $$ select set_config('request.jwt.claim.sub', coalesce(u::text,''), false) $$;
create or replace function public.t_fails(name text, q text, want text default '') returns text language plpgsql as $$
declare n bigint; begin
  begin execute q; get diagnostics n = row_count;
  exception when others then
    return case when sqlerrm like '%'||want||'%' then 'PASS  ' else 'FAIL? ' end || name || '  [' || left(sqlerrm, 90) || ']'; end;
  return case when n = 0 and want = '' then 'PASS  '||name||'  [0 строк]' else 'FAIL  '||name||' (выполнено, строк: '||n||')' end;
end $$;
create or replace function public.t_ok(name text, v boolean) returns text language sql as $$ select case when v then 'PASS  ' else 'FAIL  ' end || name $$;
grant execute on function public.t_as(uuid), public.t_fails(text,text,text), public.t_ok(text,boolean) to anon, authenticated;

insert into auth.users (id) select ('00000000-0000-0000-0000-00000000000'||i)::uuid from generate_series(1,6) i;
insert into public.profiles (id, full_name) select id, 'user '||right(id::text,1) from auth.users;
insert into public.user_roles (user_id, role_key) values
 ('00000000-0000-0000-0000-000000000001','super_admin'),('00000000-0000-0000-0000-000000000002','editor'),
 ('00000000-0000-0000-0000-000000000003','author'),('00000000-0000-0000-0000-000000000004','author'),
 ('00000000-0000-0000-0000-000000000005','admin');
insert into public.categories (id, slug, name, is_published) values ('10000000-0000-0000-0000-000000000001','ai','Штучний інтелект',true);
insert into public.authors (id, slug, full_name) values ('20000000-0000-0000-0000-000000000001','olena','Олена');
insert into public.media (id, public_id, mime_type, width, height, bytes) values ('30000000-0000-0000-0000-000000000001','a','image/jpeg',1600,900,1000);

set role authenticated; select t_as('00000000-0000-0000-0000-000000000003') \g /dev/null
select public.create_article('Нейромережі в Україні','neiromerezhi-v-ukraini') as aid \gset
select working_revision_id as rid from articles where id = :'aid' \gset
select t_ok('автор создаёт статью и видит её в CMS', (select count(*) = 1 from articles));
update article_revisions set title='Нейромережі в Україні', excerpt='Короткий опис', body_text='Українські розробники представили нові нейромережі для бізнесу',
  category_id='10000000-0000-0000-0000-000000000001', author_ids='{20000000-0000-0000-0000-000000000001}', lead_media_id='30000000-0000-0000-0000-000000000001' where id = :'rid';
select t_fails('автор не может публиковать', format('select public.publish_article(%L)', :'aid'), 'forbidden');
select t_fails('автор не может утвердить', format('select public.approve_article(%L)', :'aid'), 'forbidden');
select t_fails('автор не может сменить статус прямым UPDATE', format('update articles set publication_status=''published'' where id=%L', :'aid'), 'permission denied');
select t_fails('автор не может выдать себе роль', 'insert into user_roles values (''00000000-0000-0000-0000-000000000003'',''admin'')', 'row-level security');
select t_fails('автор не может писать в публичную таблицу', 'delete from published_articles', 'permission denied');
select t_fails('автор не может читать журнал', 'select * from audit_log');
insert into article_sources (article_id, url, title) values (:'aid','https://example.com/pr','Пресреліз');
select t_fails('автор не может подтвердить свой источник', 'update article_sources set verification_status=''verified''');
select t_as('00000000-0000-0000-0000-000000000004') \g /dev/null
select t_fails('чужой автор не может править статью', format('update article_revisions set title=''x'' where id=%L', :'rid'));

select t_as('00000000-0000-0000-0000-000000000002') \g /dev/null
select t_fails('публикация без утверждения невозможна', format('select public.publish_article(%L)', :'aid'), 'not_approved');
select public.approve_article(:'aid') \g /dev/null
select t_fails('публикация без alt и проверки источника заблокирована', format('select public.publish_article(%L)', :'aid'), 'lead_image_alt_missing,source_unverified');
update article_sources set verification_status='verified', verified_by=auth.uid(), verified_at=now();
update media set alt='Опис';
select public.publish_article(:'aid') \g /dev/null
select t_ok('редактор публикует', (select count(*)=1 from published_articles));

select public.start_revision(:'aid') as rid2 \gset
update article_revisions set title='ЧЕРНОВИК ПРАВКИ' where id = :'rid2';
select t_ok('правка опубликованной статьи не видна на сайте', (select title='Нейромережі в Україні' from published_articles));
select t_fails('утверждённая ревизия неизменяема', format('update article_revisions set title=''x'' where id=%L', :'rid'));
reset role; set role anon; select t_as(null) \g /dev/null
select t_ok('посетитель видит опубликованное', (select count(*)=1 from published_articles));
select t_fails('посетитель не видит черновики', 'select * from article_revisions', 'permission denied');
select t_fails('посетитель не видит служебные статьи', 'select * from articles', 'permission denied');
select t_fails('посетитель не видит связь автора с учёткой', 'select profile_id from authors', 'permission denied');
select t_fails('посетитель не может запустить публикацию по расписанию', 'select * from publish_due_articles()', 'permission denied');
select t_ok('поиск: "нейромережа" находит "нейромережі"', (select count(*)=1 from search_articles('нейромережа')));
select t_ok('поиск: "україна" находит "українські/Україні"', (select count(*)=1 from search_articles('україна')));
select t_ok('поиск: спецсимволы не ломают запрос', (select count(*)=0 from search_articles(''' & | ! :* <-> ')));
reset role;

-- Планирование публикует утверждённую версию, а не последнюю правку.
set role authenticated; select t_as('00000000-0000-0000-0000-000000000002') \g /dev/null
select public.approve_article(:'aid') \g /dev/null
select public.schedule_article(:'aid', now() + interval '1 hour') \g /dev/null
select public.start_revision(:'aid') as rid3 \gset
update article_revisions set title='НЕУТВЕРЖДЁННОЕ' where id = :'rid3';
select t_fails('нельзя запланировать в прошлое', format('select public.schedule_article(%L, now() - interval ''1 day'')', :'aid'), 'schedule_in_past');
reset role;
update articles set scheduled_at = now() - interval '1 minute' where id = :'aid';
set role service_role; select count(*) from publish_due_articles() \g /dev/null
reset role;
select t_ok('по расписанию вышла утверждённая версия', (select title='ЧЕРНОВИК ПРАВКИ' from published_articles));
select t_ok('дата первой публикации сохранена, дата обновления новее', (select published_at < content_updated_at from published_articles));
select t_ok('повторный запуск ничего не публикует', (select count(*)=0 from publish_due_articles()));

-- slug → редирект без цепочек
set role authenticated; select t_as('00000000-0000-0000-0000-000000000002') \g /dev/null
update articles set slug='ai-v-ukraini' where id=:'aid'; select public.publish_article(:'aid') \g /dev/null
update articles set slug='ai-ukraina' where id=:'aid'; select public.publish_article(:'aid') \g /dev/null
select t_ok('смена slug дважды: два редиректа, оба ведут на актуальный URL', (select count(*)=2 and bool_and(to_path='/ai/ai-ukraina') from redirects));

reset role;
insert into categories (id, slug, name, is_published) values ('10000000-0000-0000-0000-000000000002','startups','Стартапи',true);
update published_articles set slug='ai-startup', category_id='10000000-0000-0000-0000-000000000002' where article_id=:'aid';
select t_ok('смена slug и рубрики вместе: все старые URL ведут на новый без цепочек', (select count(*)=3 and bool_and(to_path='/startups/ai-startup') from redirects));
update published_articles set slug='ai-ukraina', category_id='10000000-0000-0000-0000-000000000001' where article_id=:'aid';
select t_ok('возврат к старому URL не создаёт петлю', (select not exists (select 1 from redirects a join redirects b on a.to_path = b.from_path)));

-- реклама
set role authenticated;
select t_as('00000000-0000-0000-0000-000000000003') \g /dev/null
select public.create_article('Реклама','reklama','sponsored') as sid \gset
update article_revisions set excerpt='e', body_text='t', category_id='10000000-0000-0000-0000-000000000001', author_ids='{20000000-0000-0000-0000-000000000001}', lead_media_id='30000000-0000-0000-0000-000000000001' where article_id=:'sid';
select t_as('00000000-0000-0000-0000-000000000002') \g /dev/null
select public.approve_article(:'sid') \g /dev/null
select t_fails('рекламный материал без маркировки не публикуется', format('select public.publish_article(%L)', :'sid'), 'ad_label_missing');

-- администрирование
select t_as('00000000-0000-0000-0000-000000000005') \g /dev/null
select t_fails('admin не может назначить super_admin', 'insert into user_roles values (''00000000-0000-0000-0000-000000000005'',''super_admin'')', 'row-level security');
select t_fails('последнего super_admin нельзя удалить', 'delete from user_roles where role_key=''super_admin''', 'last_super_admin');
reset role; update profiles set is_active=false where id='00000000-0000-0000-0000-000000000002';
set role authenticated; select t_as('00000000-0000-0000-0000-000000000002') \g /dev/null
select t_fails('отключённый сотрудник сразу теряет доступ', format('select public.publish_article(%L)', :'aid'), 'forbidden');
select t_ok('отключённый сотрудник не видит CMS', (select count(*)=0 from articles));
reset role;
select t_ok('RLS включён на всех таблицах public', (select bool_and(relrowsecurity) from pg_class where relnamespace='public'::regnamespace and relkind='r'));
