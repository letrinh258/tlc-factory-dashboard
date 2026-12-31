-- GĐ97: bù giờ tạo ca và giờ báo xong cho các ca tạo trước khi web lưu hai mốc này (lấy từ lịch sử bhtn_log).
-- Chạy sau file 91. Chạy lại được.
update public.bhtn_docs d set ver = d.ver + 1, updated_at = clock_timestamp(), updated_by = null,
  data = d.data || jsonb_strip_nulls(jsonb_build_object(
    'tg0', coalesce(d.data->'tg0', (select to_jsonb(min(l.at)) from public.bhtn_log l where l.kind = 'ca' and l.doc_id = d.id)),
    'tgX', coalesce(d.data->'tgX', case when (d.data->>'st')::int >= 3 and coalesce(d.data->>'tho','') <> '' then
      (select to_jsonb(max(l.at)) from public.bhtn_log l where l.kind = 'ca' and l.doc_id = d.id and coalesce((l.old_data->>'st')::int, 0) < 3 and (l.new_data->>'st')::int >= 3) end)))
where d.kind = 'ca' and not d.deleted and (d.data->'tg0' is null or (d.data->'tgX' is null and (d.data->>'st')::int >= 3 and coalesce(d.data->>'tho','') <> ''));
select id, data->>'st' st, data->>'tg0' tao, data->>'tgX' xong from public.bhtn_docs where kind = 'ca' and not deleted order by id;
