update public.p2d_ky_cfg
   set v = jsonb_set(
     v,
     '{toc,bat_tu}',
     '{"w":1,"huong":{"hp_pct":0.45,"def_pct":0.8,"lifesteal":0.25}}'::jsonb,
     true
   )
 where k = 'tn'
   and v ? 'toc';

do $$
declare
  v_c jsonb := (select v from public.p2d_ky_cfg where k = 'tn');
  v_r jsonb;
  v_ok boolean := false;
begin
  if v_c is null or not ((v_c -> 'toc') ? 'bat_tu') then
    raise exception 'Thieu toc bat_tu trong p2d_ky_cfg(tn)';
  end if;

  for i in 1..4000 loop
    v_r := public.p2d_tn_quay(v_c);
    if (v_r ->> 'toc') = 'bat_tu' then
      v_ok := true;
      exit;
    end if;
  end loop;

  if not v_ok then
    raise exception 'Quay thu khong ra toc bat_tu';
  end if;
end $$;