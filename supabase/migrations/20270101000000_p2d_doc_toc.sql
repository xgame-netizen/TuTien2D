-- 1. Cập nhật p2d_lo_cfg (giữ nguyên các đan cũ, thêm hoan-toc-dan và giai-doc-dan)
create or replace function public.p2d_lo_cfg() returns jsonb language sql immutable set search_path = '' as $$
  select '{"base":0.8,"per_set":0.05,"phat_dan":0.04,"floor":0.1,"max":0.95,"pham":[0,0.05,0.1,0.15,0.2,0.25,0.3],"gia_mua":200000,"max_lo":20,"nang":[{"lt":500000,"tt":200},{"lt":1500000,"tt":500},{"lt":4000000,"tt":1200},{"lt":10000000,"tt":3000},{"lt":25000000,"tt":7000},{"lt":60000000,"tt":15000}],"so_kieu":4,"dan":{"hoi-xuan-dan":{"r":{"linh-thao":2},"m":2,"p":0},"hoi-linh-dan":{"r":{"linh-thao":3},"m":2,"p":0},"thang-linh-dan":{"r":{"linh-thao":6,"hoa-linh-chi":2,"yeu-huyet":2},"m":1,"p":3},"tu-khi-dan":{"r":{"linh-thao":3,"yeu-huyet":1},"m":1,"p":1},"boi-nguyen-dan":{"r":{"linh-thao":4,"yeu-huyet":2,"hoa-linh-chi":1},"m":1,"p":2},"thanh-tam-dan":{"r":{"linh-thao":3,"hoa-linh-chi":2},"m":1,"p":2},"linh-ngu-thang":{"r":{"linh-ngu":2,"linh-thao":1},"m":2,"p":0},"van-ngu-thang":{"r":{"van-ngu":2,"hoa-ly":1,"bang-ngu":1},"m":2,"p":1},"tay-tuy-dan":{"r":{"yeu-vuong-dan":1,"linh-thao":6,"hoa-linh-chi":3},"m":1,"p":5},"tu-van-dan":{"r":{"tu-van-sam":2,"linh-thao":2},"m":1,"p":3},"tinh-lien-dan":{"r":{"thai-hu-lien":2,"ngoc-lo-hoa":1},"m":1,"p":4},"toa-vong-dan":{"r":{"chu-qua":2,"that-diep-linh-chi":1},"m":1,"p":4},"nguyet-ngu-thang":{"r":{"nguyet-ngu":2,"linh-thao":2},"m":2,"p":2},"hoan-toc-dan":{"r":{"chu-qua":2,"ngoc-lo-hoa":2,"yeu-vuong-dan":1},"m":1,"p":4},"giai-doc-dan":{"r":{"thai-hu-lien":1,"ngoc-lo-hoa":2,"tu-van-sam":1},"m":1,"p":3}},"phuong":{"gia":20000,"them":0.15,"per_set":0.01}}'::jsonb;
$$;
revoke all on function public.p2d_lo_cfg() from public, anon, authenticated;

-- 2. Bảng lưu độc đan đổi tộc (khóa 7 ngày theo giờ máy chủ)
create table if not exists public.p2d_doc_toc (
  user_id  uuid primary key references auth.users (id) on delete cascade,
  het_luc  timestamptz not null,
  lan_doi  integer not null default 1,
  giai_luc timestamptz
);
alter table public.p2d_doc_toc enable row level security;
revoke all on table public.p2d_doc_toc from public, anon, authenticated;

-- 3. Xem trạng thái độc đan đổi tộc
create or replace function public.p2d_doc_toc_tt()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select jsonb_build_object(
      'het_luc', d.het_luc,
      'dang_cho', d.het_luc > now(),
      'con_giay', greatest(0, floor(extract(epoch from (d.het_luc - now())))::bigint)
    ) from public.p2d_doc_toc d where d.user_id = (select auth.uid())),
    jsonb_build_object('het_luc', null, 'dang_cho', false, 'con_giay', 0)
  );
$$;
revoke all on function public.p2d_doc_toc_tt() from public, anon;
grant execute on function public.p2d_doc_toc_tt() to authenticated;

-- 4. Cấu hình tộc (đồng bộ data/tiem-nang.json)
create or replace function public.p2d_toc_cfg() returns jsonb language sql immutable set search_path = '' as $$
  select '{
    "tong": [6, 10],
    "lech": 0.25,
    "toc": {
      "nhan": {"w": 34, "huong": {"atk_pct": 0.34, "hp_pct": 0.33, "def_pct": 0.33}},
      "linh": {"w": 22, "huong": {"cdr": 0.5, "atk_pct": 0.3, "crit": 0.2}},
      "yeu":  {"w": 20, "huong": {"lifesteal": 0.4, "crit": 0.3, "atk_pct": 0.3}},
      "co":   {"w": 12, "huong": {"hp_pct": 0.45, "def_pct": 0.35, "thorns": 0.2}},
      "hu":   {"w": 8,  "huong": {"crit_dmg": 0.45, "crit": 0.35, "cdr": 0.2}},
      "than": {"w": 3,  "huong": {"atk_pct": 0.5, "crit_dmg": 0.25, "hp_pct": 0.25}},
      "tien": {"w": 1,  "huong": {"cdr": 0.4, "hp_pct": 0.3, "atk_pct": 0.3}}
    }
  }'::jsonb;
$$;
revoke all on function public.p2d_toc_cfg() from public, anon, authenticated;

-- 5. Dùng Hoán Tộc Đan (đổi tộc khác tộc cũ, khóa 7 ngày, không chạm lt_xo/nl_xo/luu_luc)
create or replace function public.p2d_uong_hoan_toc_dan()
returns jsonb language plpgsql security definer set search_path = '' as $$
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
$$;
revoke all on function public.p2d_uong_hoan_toc_dan() from public, anon;
grant execute on function public.p2d_uong_hoan_toc_dan() to authenticated;

-- 6. Dùng Giải Độc Đan (xóa độc đổi tộc 7 ngày + xóa độc linh khí/chống kiếp trong ngày)
create or replace function public.p2d_uong_giai_doc_dan()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_me        uuid := (select auth.uid());
  v_nv        public.p2d_nhan_vat%rowtype;
  v_doc       public.p2d_doc_toc%rowtype;
  v_co        numeric;
  v_co_doc_toc boolean := false;
  v_co_qi_doc  boolean := false;
  v_co_trib_doc boolean := false;
  v_pb        integer;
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
  v_co_qi_doc := (v_nv.data ? 'qiPill') and (v_nv.data -> 'qiPill' ->> 'day') = to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'Dy Mon DD YYYY');
  v_co_trib_doc := (v_nv.data ? 'tribDoc');

  if not v_co_doc_toc and not v_co_qi_doc and not v_co_trib_doc then
    raise exception 'khong_co_doc' using errcode = '22023';
  end if;

  v_nv.data := jsonb_set(v_nv.data, '{pills,giai-doc-dan}', to_jsonb(v_co - 1));
  v_nv.data := v_nv.data - 'qiPill' - 'tribDoc';

  perform set_config('p2d.bo_kiem_tiem', '1', true);
  update public.p2d_nhan_vat
     set data = v_nv.data,
         phien_ban = phien_ban + 1,
         updated_at = now()
   where user_id = v_me
  returning phien_ban into v_pb;

  if v_co_doc_toc then
    update public.p2d_doc_toc set het_luc = now(), giai_luc = now() where user_id = v_me;
  end if;

  return jsonb_build_object(
    'ok', true,
    'cleared', jsonb_build_object(
      'doi_toc', v_co_doc_toc,
      'qi_pill', v_co_qi_doc,
      'trib_doc', v_co_trib_doc
    ),
    'phien_ban', v_pb
  );
end;
$$;
revoke all on function public.p2d_uong_giai_doc_dan() from public, anon;
grant execute on function public.p2d_uong_giai_doc_dan() to authenticated;