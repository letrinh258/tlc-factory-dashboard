-- GĐ100 (31/12/2026): giao ca cho thợ, nhập ca mới, thợ báo xong thì gửi thông báo ngay, không chờ lượt 15 phút. Chạy sau file 98. Chạy lại được.
-- Dùng lại đúng lệnh của lịch send-push-15min nên không phải ghi khóa bí mật ở đây. Gọi lỗi thì bỏ qua, không ảnh hưởng việc lưu ca;
-- lượt 15 phút kế tiếp vẫn gửi bù.
create or replace function public.bhtn_goi_day() returns trigger
language plpgsql security definer set search_path = public as $$
declare l text;
begin
  begin
    select command into l from cron.job where jobname = 'send-push-15min' and active limit 1;
    if l is not null then execute l; end if;
  exception when others then raise warning 'bhtn_goi_day: %', sqlerrm;
  end;
  return null;
end $$;
revoke execute on function public.bhtn_goi_day() from public, anon, authenticated;

create or replace trigger bhtn_giao_tho_moi after insert on public.bhtn_docs
  for each row when (new.kind = 'bao' or new.kind = 'ca' and new.data->>'st' in ('0','1','2'))
  execute function public.bhtn_goi_day();
create or replace trigger bhtn_giao_tho after update on public.bhtn_docs
  for each row when (new.kind = 'ca' and not new.deleted and (new.data->>'st' = '3' and old.data->>'st' = '2' and new.data->>'thoBao' = '1' or new.data->>'st' = '2' and coalesce(new.data->>'tho','') <> ''
    and (old.data->>'tho' is distinct from new.data->>'tho' or old.data->>'st' in ('0','1') or old.data->>'tgG' is distinct from new.data->>'tgG')))
  execute function public.bhtn_goi_day();

select tgname from pg_trigger where tgrelid = 'public.bhtn_docs'::regclass and tgname like 'bhtn_giao%' order by 1;
