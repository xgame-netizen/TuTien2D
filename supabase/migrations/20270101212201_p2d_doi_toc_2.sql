create or replace function public.p2d_uong_giai_doc_dan()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_me          uuid := (select auth.uid());
  v_nv          public.p2d_nhan_vat%rowtype;
  v_doc         public.p2d_doc_toc%rowtype;
  v_co          numeric;
  v_co_doc_toc  boolean := false;
  v_co_qi_doc   boolean := false;
  v_co_trib_doc boolean := false;
  v_co_doc_the  boolean := false;
  v_pb          integer;
begin
  if v_me is null then raise exception 'chua_dang_nhap' using errcode = '28000'; end if;

  select * into v_nv from public.p2d_nhan_vat where user_id = v_me for update;
  if not found then raise exception 'chua_luu' using errcode = '22023'; end if;

  if jsonb_typeof(v_nv.data -> 'pills' -> 'giai-doc-dan') <> 'number' then
    raise exception 'chua_co_dan' using errcode = '22023';
  end if;
  v_co := (v_nv.data -> 'pills' ->> 'giai-doc-dan')::numeric;
  if v_co < 1 then raise exception 'chua_co_dan' using errcode = '22023'; end if;

  select * into v_doc from public.p2d_doc_toc where user_id = v_me for update;
  v_co_doc_toc := found and v_doc.het_luc > now();
  v_co_qi_doc := (v_nv.data ? 'qiPill');
  v_co_trib_doc := (v_nv.data ? 'tribDoc');

  v_nv.data := jsonb_set(v_nv.data, '{pills,giai-doc-dan}', to_jsonb(v_co - 1));
  v_nv.data := v_nv.data - 'qiPill' - 'tribDoc';

  perform set_config('p2d.bo_kiem_tiem', '1', true);
  update public.p2d_nhan_vat
     set data = v_nv.data,
         phien_ban = phien_ban + 1,
         updated_at = now()
   where user_id = v_me
  returning phien_ban into v_pb;

  if found then
    update public.p2d_doc_toc set het_luc = now(), giai_luc = now() where user_id = v_me;
  end if;

  if to_regclass('public.p2d_doc_the') is not null then
    update public.p2d_doc_the
       set the_het_luc = null,
           anh_het_luc = null
     where user_id = v_me
       and (the_het_luc > now() or anh_het_luc > now());
    v_co_doc_the := found;
  end if;

  return jsonb_build_object(
    'ok', true,
    'cleared', jsonb_build_object(
      'doi_toc', v_co_doc_toc,
      'qi_pill', v_co_qi_doc,
      'trib_doc', v_co_trib_doc,
      'doc_the', v_co_doc_the
    ),
    'phien_ban', v_pb
  );
end;
$$;

revoke all on function public.p2d_uong_giai_doc_dan() from public, anon;
grant execute on function public.p2d_uong_giai_doc_dan() to authenticated;
notify pgrst, 'reload schema';




-- 1. Cho phép quay lại / đổi huyết mạch trong RPC
create or replace function public.p2d_quay_toc()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_c jsonb := (select v from public.p2d_ky_cfg where k = 'tn');
  v_r jsonb;
begin
  if v_uid is null then raise exception 'chua_dang_nhap' using errcode = '28000'; end if;
  if v_c is null then raise exception 'chua_mo' using errcode = 'P0001'; end if;

  v_r := public.p2d_tn_quay(v_c);

  insert into public.p2d_tiem_nang (user_id, toc, goc, luc)
  values (v_uid, v_r ->> 'toc', v_r -> 'goc', now())
  on conflict (user_id) do update
    set toc = excluded.toc,
        goc = excluded.goc,
        luc = now();

  return jsonb_build_object('toc', v_r ->> 'toc', 'goc', v_r -> 'goc');
end;
$$;
revoke all on function public.p2d_quay_toc() from public, anon;
grant execute on function public.p2d_quay_toc() to authenticated;

-- 2. Trigger không ép về tộc cũ nữa; chỉ kẹp cong & tay, đồng bộ lại bảng p2d_tiem_nang
create or replace function public.p2d_kiem_tiem_kn()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_c jsonb := (select v from public.p2d_ky_cfg where k = 'tn');
  v_t jsonb := new.data -> 'tiem';
  v_realm integer := case
    when jsonb_typeof(new.data -> 'realm') = 'number'
      then least(greatest(floor((new.data ->> 'realm')::numeric), 0), 8)::integer
    else coalesce(new.canh_gioi, 0)
  end;
  v_toc text;
  v_goc jsonb;
  v_dung jsonb;
  v_okn jsonb;
  v_k text;
  v_sua jsonb := '{}';
  v_ly text[] := '{}';
  v_ct jsonb := '{}';
  v_max integer;
begin
  v_max := greatest(
    case when tg_op = 'UPDATE' then coalesce(old.canh_max, old.canh_gioi, 0) else 0 end,
    v_realm
  );
  new.canh_max := v_max;
  if v_c is null then return new; end if;

  -- 1. Huyết mạch & điểm tiềm năng: nhận tộc/gốc mới nếu hợp lệ
  if v_t is not null and jsonb_typeof(v_t) = 'object' and coalesce(v_t ->> 'toc', '') <> ''
     and (tg_op = 'INSERT' or v_t is distinct from (old.data -> 'tiem')) then
    v_toc := v_t ->> 'toc';
    v_goc := case
      when jsonb_typeof(v_t -> 'goc') = 'object' then v_t -> 'goc'
      else null
    end;

    -- Nếu thiếu hoặc tộc không có trong cấu hình thì mới quay bù phía máy chủ
    if not ((v_c -> 'toc') ? coalesce(v_toc, '')) or v_goc is null then
      select n.toc, n.goc into v_toc, v_goc
      from public.p2d_tiem_nang n
      where n.user_id = new.user_id;

      if not found then
        v_dung := public.p2d_tn_quay(v_c);
        v_toc := v_dung ->> 'toc';
        v_goc := v_dung -> 'goc';
      end if;
    end if;

    insert into public.p2d_tiem_nang (user_id, toc, goc, luc)
    values (new.user_id, v_toc, v_goc, now())
    on conflict (user_id) do update
      set toc = excluded.toc,
          goc = excluded.goc,
          luc = now();

    v_dung := jsonb_build_object(
      'toc', v_toc,
      'goc', v_goc,
      'cong', public.p2d_tn_cong(v_t -> 'cong', v_c, v_max),
      'max', v_max,
      'tay', case
        when jsonb_typeof(v_t -> 'tay') = 'number'
          then least(greatest(floor((v_t ->> 'tay')::numeric), 0), 1000000)::integer
        else 0
      end
    );

    if v_dung is distinct from v_t then
      new.data := jsonb_set(new.data, '{tiem}', v_dung);
      v_sua := v_sua || jsonb_build_object('tiem', v_dung);
    end if;
  end if;

  -- 2. Sách kỹ năng (giữ nguyên luật kiểm tra)
  if tg_op = 'INSERT'
     or (new.data -> 'knSach') is distinct from (old.data -> 'knSach')
     or (new.data -> 'knTrong') is distinct from (old.data -> 'knTrong')
     or (new.data -> 'knMoc') is distinct from (old.data -> 'knMoc') then
    if not public.p2d_kn_hop_le(new.data, v_c) then
      v_okn := case when tg_op = 'UPDATE' and public.p2d_kn_hop_le(old.data, v_c) then old.data else '{}'::jsonb end;
      v_ct := v_ct || jsonb_build_object('kn_gui', jsonb_build_object('knSach', new.data -> 'knSach', 'knTrong', new.data -> 'knTrong', 'knMoc', new.data -> 'knMoc', 'step', new.data -> 'step'));
      foreach v_k in array array['knSach', 'knTrong', 'knMoc'] loop
        new.data := case when v_okn ? v_k then jsonb_set(new.data, array[v_k], v_okn -> v_k) else new.data - v_k end;
      end loop;
      v_sua := v_sua || jsonb_build_object('kn', jsonb_build_object('knSach', v_okn -> 'knSach', 'knTrong', v_okn -> 'knTrong', 'knMoc', v_okn -> 'knMoc'));
      v_ly := v_ly || 'kn_sach'::text;
    end if;
  end if;

  -- 3. Trả sua (nếu có kẹp cong/tay/kn) và ghi nghi vấn chỉ cho kn_sach
  if v_sua <> '{}'::jsonb then
    perform set_config(
      'p2d.sua',
      (coalesce(nullif(current_setting('p2d.sua', true), '')::jsonb, '{}'::jsonb) || v_sua)::text,
      true
    );
  end if;

  if cardinality(v_ly) > 0 and not exists (
    select 1 from public.p2d_nghi_van x
    where x.user_id = new.user_id
      and x.ly_do = array_to_string(v_ly, ',')
      and x.luc > now() - interval '10 minutes'
  ) then
    new.nghi_van := coalesce(new.nghi_van, 0) + 1;
    insert into public.p2d_nghi_van (user_id, ly_do, chi_tiet)
    values (new.user_id, array_to_string(v_ly, ','), v_ct);
  end if;

  return new;
end;
$$;
revoke all on function public.p2d_kiem_tiem_kn() from public, anon, authenticated;

create or replace function public.p2d_uong_hoan_toc_dan()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_me       uuid := (select auth.uid());
  v_nv       public.p2d_nhan_vat%rowtype;
  v_doc      public.p2d_doc_toc%rowtype;
  v_cfg      jsonb := public.p2d_toc_cfg();
  v_co       numeric;
  v_cu       text;
  v_moi      text;
  v_tong_w   numeric := 0;
  v_r        numeric;
  v_k        text;
  v_v        jsonb;
  v_tong_diem numeric;
  v_lech     numeric := (v_cfg ->> 'lech')::numeric;
  v_raw      jsonb := '{}'::jsonb;
  v_sum_raw  numeric := 0;
  v_goc      jsonb := '{}'::jsonb;
  v_het      timestamptz := now() + interval '7 days';
  v_pb       integer;
begin
  if v_me is null then raise exception 'chua_dang_nhap' using errcode = '28000'; end if;

  select * into v_nv from public.p2d_nhan_vat where user_id = v_me for update;
  if not found then raise exception 'chua_luu' using errcode = '22023'; end if;

  v_cu := v_nv.data -> 'tiem' ->> 'toc';
  if v_cu is null or v_cu = '' then raise exception 'chua_co_toc' using errcode = '22023'; end if;

  if jsonb_typeof(v_nv.data -> 'pills' -> 'hoan-toc-dan') <> 'number' then
    raise exception 'chua_co_dan' using errcode = '22023';
  end if;
  v_co := (v_nv.data -> 'pills' ->> 'hoan-toc-dan')::numeric;
  if v_co < 1 then raise exception 'chua_co_dan' using errcode = '22023'; end if;

  select * into v_doc from public.p2d_doc_toc where user_id = v_me for update;
  if found and v_doc.het_luc > now() then
    raise exception 'dang_doc_dan' using errcode = '22023';
  end if;

  for v_k, v_v in select key, value from jsonb_each(v_cfg -> 'toc') where key <> v_cu loop
    v_tong_w := v_tong_w + (v_v ->> 'w')::numeric;
  end loop;
  v_r := random() * v_tong_w;
  for v_k, v_v in select key, value from jsonb_each(v_cfg -> 'toc') where key <> v_cu loop
    v_r := v_r - (v_v ->> 'w')::numeric;
    if v_r <= 0 then v_moi := v_k; exit; end if;
  end loop;
  v_moi := coalesce(v_moi, (select key from jsonb_each(v_cfg -> 'toc') where key <> v_cu limit 1));

  v_tong_diem := (v_cfg -> 'tong' ->> 0)::numeric
    + random() * ((v_cfg -> 'tong' ->> 1)::numeric - (v_cfg -> 'tong' ->> 0)::numeric);
  for v_k, v_v in select key, value from jsonb_each(v_cfg -> 'toc' -> v_moi -> 'huong') loop
    v_r := (v_v #>> '{}')::numeric * (1 + (random() * 2 - 1) * v_lech);
    v_raw := jsonb_set(v_raw, array[v_k], to_jsonb(v_r));
    v_sum_raw := v_sum_raw + v_r;
  end loop;
  for v_k, v_v in select key, value from jsonb_each(v_raw) loop
    v_goc := jsonb_set(v_goc, array[v_k], to_jsonb(round(v_tong_diem * (v_v #>> '{}')::numeric / v_sum_raw, 1)));
  end loop;

  v_nv.data := jsonb_set(v_nv.data, '{pills,hoan-toc-dan}', to_jsonb(v_co - 1));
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


