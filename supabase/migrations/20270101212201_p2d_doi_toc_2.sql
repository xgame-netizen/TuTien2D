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




