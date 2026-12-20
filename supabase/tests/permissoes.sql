-- Teste de permissões: simula logins de técnico, gestor e administrador.
-- Tudo roda dentro de um bloco que é DESFEITO no final: nada fica gravado.
create or replace function pg_temp.vp_teste()
returns table(ord int, perfil text, teste text, esperado text, obtido text, ok text)
language plpgsql as $f$
declare
  r      jsonb := '[]';
  restr  text[] := array['plans','billing','docs','expenses','settings','quotes'];
  v_dono uuid; v_tec uuid; v_ges uuid;
  v_set  text; v_appt text;
  n_restr bigint; n bigint; t text; j jsonb;
begin
  begin  -- ===== bloco desfeito no final =====
    select id into v_dono from public.profiles where role='dono'   and active limit 1;
    select id into v_tec  from public.profiles where role='gestor' and active order by id limit 1;
    select id into v_ges  from public.profiles where role='gestor' and active and id <> v_tec order by id limit 1;
    if v_dono is null or v_tec is null then
      raise exception 'preciso de 1 dono e 1 gestor ativos para o teste';
    end if;
    select id into v_set  from public.records where collection='settings' limit 1;
    select id into v_appt from public.records where collection='appts'    limit 1;
    select count(*) into n_restr from public.records where collection = any(restr);

    -- Estrutura (como postgres)
    r := r || jsonb_build_object('o',1,'p','Banco','t','anon pode TRUNCATE em records/profiles','e','false','g',
          (has_table_privilege('anon','public.records','TRUNCATE') or has_table_privilege('anon','public.profiles','TRUNCATE'))::text);
    r := r || jsonb_build_object('o',2,'p','Banco','t','authenticated pode TRUNCATE em records/profiles','e','false','g',
          (has_table_privilege('authenticated','public.records','TRUNCATE') or has_table_privilege('authenticated','public.profiles','TRUNCATE'))::text);
    r := r || jsonb_build_object('o',3,'p','Banco','t','perfil novo nasce inativo (default de active)','e','false','g',
          coalesce((select column_default from information_schema.columns
                     where table_schema='public' and table_name='profiles' and column_name='active'),'nulo'));
    r := r || jsonb_build_object('o',4,'p','Banco','t','handle_new_user cria técnico inativo','e','sim','g',
          case when pg_get_functiondef('public.handle_new_user()'::regprocedure) like '%''tecnico'', false%' then 'sim' else 'não' end);

    -- Transforma um gestor em técnico (temporário, desfeito no final)
    update public.profiles set role='tecnico' where id=v_tec;

    -- ===== TÉCNICO =====
    perform set_config('request.jwt.claims', jsonb_build_object('sub',v_tec,'role','authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', v_tec::text, true);
    set local role authenticated;

    r := r || jsonb_build_object('o',10,'p','Técnico','t','my_role()','e','tecnico','g',coalesce(public.my_role(),'nulo'));
    select count(*) into n from public.records where collection = any(restr);
    r := r || jsonb_build_object('o',11,'p','Técnico','t','lê coleções restritas (existem '||n_restr||')','e','0','g',n::text);
    select count(*) into n from public.records where collection = any(array['clients','vehicles','services','team','appts']);
    r := r || jsonb_build_object('o',12,'p','Técnico','t','lê coleções permitidas (deve ser > 0)','e','sim','g',case when n>0 then 'sim' else 'não ('||n||')' end);

    begin insert into public.records(collection,id,data) values ('billing','vp_teste','{}'); t := 'gravou';
    exception when others then t := 'erro: '||sqlerrm; end;
    r := r || jsonb_build_object('o',13,'p','Técnico','t','INSERT em billing','e','erro','g',t);

    begin select public.records_merge('settings', coalesce(v_set,'main'), '{"vp_teste":1}'::jsonb) into j;
          t := case when j is null then 'nulo' else 'gravou' end;
    exception when others then t := 'erro: '||sqlerrm; end;
    r := r || jsonb_build_object('o',14,'p','Técnico','t','records_merge em settings','e','nulo','g',t);

    update public.records set data = data where collection = any(restr);
    get diagnostics n = row_count;
    r := r || jsonb_build_object('o',15,'p','Técnico','t','UPDATE em coleções restritas (linhas)','e','0','g',n::text);

    delete from public.records where collection = any(restr);
    get diagnostics n = row_count;
    r := r || jsonb_build_object('o',16,'p','Técnico','t','DELETE em coleções restritas (linhas)','e','0','g',n::text);

    if v_appt is not null then
      begin select public.records_merge('appts', v_appt, '{"vp_teste":1}'::jsonb) into j; t := 'gravou';
      exception when others then t := 'erro: '||sqlerrm; end;
      r := r || jsonb_build_object('o',17,'p','Técnico','t','records_merge em appts mudando outro campo','e','erro','g',t);
    end if;

    update public.profiles set role='dono' where id=v_tec;
    get diagnostics n = row_count;
    r := r || jsonb_build_object('o',18,'p','Técnico','t','promover a si mesmo a dono (linhas)','e','0','g',n::text);

    reset role;

    -- ===== TÉCNICO DESATIVADO =====
    update public.profiles set active=false where id=v_tec;
    set local role authenticated;
    r := r || jsonb_build_object('o',20,'p','Técnico inativo','t','my_role()','e','nulo','g',coalesce(public.my_role(),'nulo'));
    select count(*) into n from public.records;
    r := r || jsonb_build_object('o',21,'p','Técnico inativo','t','lê qualquer registro','e','0','g',n::text);
    reset role;

    -- ===== GESTOR =====
    if v_ges is not null then
      perform set_config('request.jwt.claims', jsonb_build_object('sub',v_ges,'role','authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', v_ges::text, true);
      set local role authenticated;
      r := r || jsonb_build_object('o',30,'p','Gestor','t','my_role()','e','gestor','g',coalesce(public.my_role(),'nulo'));
      select count(*) into n from public.records where collection = any(restr);
      r := r || jsonb_build_object('o',31,'p','Gestor','t','lê coleções restritas','e',n_restr::text,'g',n::text);
      update public.profiles set role='dono' where id=v_ges;
      get diagnostics n = row_count;
      r := r || jsonb_build_object('o',32,'p','Gestor','t','promover a si mesmo a dono (linhas)','e','0','g',n::text);
      update public.profiles set active=true where id=v_tec;
      get diagnostics n = row_count;
      r := r || jsonb_build_object('o',33,'p','Gestor','t','alterar perfil de outra pessoa (linhas)','e','0','g',n::text);
      reset role;
    end if;

    -- ===== ADMINISTRADOR (dono) =====
    perform set_config('request.jwt.claims', jsonb_build_object('sub',v_dono,'role','authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', v_dono::text, true);
    set local role authenticated;
    r := r || jsonb_build_object('o',40,'p','Administrador','t','my_role()','e','dono','g',coalesce(public.my_role(),'nulo'));
    select count(*) into n from public.records where collection = any(restr);
    r := r || jsonb_build_object('o',41,'p','Administrador','t','lê coleções restritas','e',n_restr::text,'g',n::text);

    begin insert into public.records(collection,id,data) values ('billing','vp_teste','{}'); t := 'gravou';
    exception when others then t := 'erro: '||sqlerrm; end;
    r := r || jsonb_build_object('o',42,'p','Administrador','t','INSERT em billing','e','gravou','g',t);

    if v_set is not null then
      begin select public.records_merge('settings', v_set, '{"vp_teste":1}'::jsonb) into j;
            t := case when j is null then 'nulo' else 'gravou' end;
      exception when others then t := 'erro: '||sqlerrm; end;
      r := r || jsonb_build_object('o',43,'p','Administrador','t','records_merge em settings','e','gravou','g',t);
    end if;

    update public.profiles set role='gestor', active=true where id=v_tec;
    get diagnostics n = row_count;
    r := r || jsonb_build_object('o',44,'p','Administrador','t','alterar papel/ativo de outra pessoa (linhas)','e','1','g',n::text);

    begin update public.profiles set role='gestor' where id=v_dono; t := 'alterou';
    exception when others then t := 'erro: '||sqlerrm; end;
    r := r || jsonb_build_object('o',45,'p','Administrador','t','único dono se rebaixar','e','erro','g',t);

    begin update public.profiles set active=false where id=v_dono; t := 'alterou';
    exception when others then t := 'erro: '||sqlerrm; end;
    r := r || jsonb_build_object('o',46,'p','Administrador','t','único dono se desativar','e','erro','g',t);
    reset role;

    -- DELETE do único dono (como postgres, igual ao painel)
    begin delete from public.profiles where id=v_dono; t := 'apagou';
    exception when others then t := 'erro: '||sqlerrm; end;
    r := r || jsonb_build_object('o',50,'p','Painel (postgres)','t','apagar o único dono','e','erro','g',t);

    raise exception 'vp_rollback';  -- desfaz tudo que foi feito acima
  exception when others then
    if sqlerrm <> 'vp_rollback' then
      r := r || jsonb_build_object('o',99,'p','ERRO','t','o teste parou antes do fim','e','-','g',sqlerrm);
    end if;
  end;

  return query
    select (x->>'o')::int, x->>'p', x->>'t', x->>'e', x->>'g',
           case when x->>'g' = x->>'e' or (x->>'e' = 'erro' and x->>'g' like 'erro:%') then '✅' else '❌' end
    from jsonb_array_elements(r) x
    order by 1;
end $f$;

select * from pg_temp.vp_teste();
