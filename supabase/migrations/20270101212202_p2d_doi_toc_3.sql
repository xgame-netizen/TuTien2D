create or replace function public.p2d_uong_bat_tu_dan()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_me        uuid := (select auth.uid());
  v_nv        public.p2d_nhan_vat%rowtype;
  v_doc       public.p2d_doc_toc%rowtype;
  v_cfg       jsonb := public.p2d_toc_cfg();
  v_co        numeric;
  v_cu        text;
  v_moi       text := 'bat_tu';
  v_r         numeric;
  v_k         text;
  v_v         jsonb;
  v_tong_diem numeric;
  v_lech      numeric := coalesce((v_cfg ->> 'lech')::numeric, 0);
  v_raw       jsonb := '{}'::jsonb;
  v_sum_raw   numeric := 0;
  v_goc       jsonb := '{}'::jsonb;
  v_het       timestamptz := now() + interval '7 days';
  v_pb        integer;
begin
  if v_me is null then raise exception 'chua_dang_nhap' using errcode = '28000'; end if;

  select * into v_nv from public.p2d_nhan_vat where user_id = v_me for update;
  if not found then raise exception 'chua_luu' using errcode = '22023'; end if;

  v_cu := v_nv.data -> 'tiem' ->> 'toc';
  if v_cu is null or v_cu = '' then raise exception 'chua_co_toc' using errcode = '22023'; end if;

  if jsonb_typeof(v_nv.data -> 'pills' -> 'bat-tu-dan') <> 'number' then
    raise exception 'chua_co_dan' using errcode = '22023';
  end if;
  v_co := (v_nv.data -> 'pills' ->> 'bat-tu-dan')::numeric;
  if v_co < 1 then raise exception 'chua_co_dan' using errcode = '22023'; end if;

  select * into v_doc from public.p2d_doc_toc where user_id = v_me for update;
  if found and v_doc.het_luc > now() then
    raise exception 'dang_doc_dan' using errcode = '22023';
  end if;

  if not ((v_cfg -> 'toc') ? v_moi) then
    raise exception 'thieu_toc_bat_tu' using errcode = '22023';
  end if;

  v_tong_diem := (v_cfg -> 'tong' ->> 0)::numeric
    + random() * ((v_cfg -> 'tong' ->> 1)::numeric - (v_cfg -> 'tong' ->> 0)::numeric);

  for v_k, v_v in select key, value from jsonb_each(v_cfg -> 'toc' -> v_moi -> 'huong') loop
    v_r := (v_v #>> '{}')::numeric * (1 + (random() * 2 - 1) * v_lech);
    v_raw := jsonb_set(v_raw, array[v_k], to_jsonb(v_r));
    v_sum_raw := v_sum_raw + v_r;
  end loop;

  for v_k, v_v in select key, value from jsonb_each(v_raw) loop
    v_goc := jsonb_set(
      v_goc,
      array[v_k],
      to_jsonb(round(v_tong_diem * (v_v #>> '{}')::numeric / nullif(v_sum_raw, 0), 1))
    );
  end loop;

  v_nv.data := jsonb_set(v_nv.data, '{pills,bat-tu-dan}', to_jsonb(v_co - 1));
  v_nv.data := jsonb_set(v_nv.data, '{tiem,toc}', to_jsonb(v_moi));
  v_nv.data := jsonb_set(v_nv.data, '{tiem,goc}', v_goc);

  insert into public.p2d_tiem_nang (user_id, toc, goc, luc)
  values (v_me, v_moi, v_goc, now())
  on conflict (user_id) do update
    set toc = excluded.toc,
        goc = excluded.goc,
        luc = now();

  perform set_config('p2d.bo_kiem_tiem', '1', true);
  update public.p2d_nhan_vat
     set data = v_nv.data,
         phien_ban = phien_ban + 1,
         updated_at = now()
   where user_id = v_me
  returning phien_ban into v_pb;

  insert into public.p2d_doc_toc (user_id, het_luc, lan_doi, giai_luc)
  values (v_me, v_het, 1, null)
  on conflict (user_id) do update
    set het_luc = excluded.het_luc,
        lan_doi = public.p2d_doc_toc.lan_doi + 1,
        giai_luc = null;

  return jsonb_build_object(
    'toc_cu', v_cu,
    'toc_moi', v_moi,
    'goc', v_goc,
    'het_luc', v_het,
    'phien_ban', v_pb
  );
end;
$function$;

revoke all on function public.p2d_uong_bat_tu_dan() from public, anon;
grant execute on function public.p2d_uong_bat_tu_dan() to authenticated;