-- Endurece permissões de records/profiles.
-- Já aplicada no projeto qsromtevpljmulqsvleb pelo SQL Editor em 2026-12-20.
-- Teste: supabase/tests/permissoes.sql (rodar no SQL Editor; não grava nada).

begin;

-- 1) Tirar permissões desnecessárias (TRUNCATE apaga a tabela inteira e ignora o RLS)
revoke truncate, trigger, references on public.records, public.profiles from anon, authenticated;

-- 2) Nunca ficar sem administrador ativo: nem por UPDATE nem por DELETE
create or replace function public.profiles_keep_owner() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_perde_dono boolean := false;
begin
  if old.role = 'dono' and old.active is true then
    if tg_op = 'DELETE' then
      v_perde_dono := true;
    else
      v_perde_dono := new.role is distinct from 'dono' or new.active is not true;
    end if;

    if v_perde_dono and not exists (
         select 1 from public.profiles
         where role = 'dono' and active and id <> old.id) then
      raise exception 'Deve existir ao menos um administrador ativo' using errcode = '42501';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end $$;
revoke execute on function public.profiles_keep_owner() from public, anon, authenticated;

drop trigger if exists profiles_keep_owner on public.profiles;
create trigger profiles_keep_owner before update or delete on public.profiles
  for each row execute function public.profiles_keep_owner();

-- 3) Usuário novo nasce técnico e INATIVO: só acessa depois que o dono marcar "Ativo" no app
alter table public.profiles alter column active set default false;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, name, role, active)
  values (new.id, coalesce(new.raw_user_meta_data->>'name', new.email), 'tecnico', false);
  return new;
end $$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

commit;
