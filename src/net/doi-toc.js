import { supabase } from './client.js';

const code = e => (e?.message || '').match(/[a-z_]+/)?.[0] || 'net';

export async function getDocTocStatus() {
  const { data, error } = await supabase.rpc('p2d_doc_toc_tt');
  if (error) throw new Error(code(error));
  return data; // { het_luc, dang_cho, con_giay }
}

export async function drinkHoanTocDan() {
  const { data, error } = await supabase.rpc('p2d_uong_hoan_toc_dan');
  if (error) throw new Error(code(error));
  return data; // { toc_cu, toc_moi, goc, het_luc, phien_ban }
}

export async function drinkGiaiDocDan() {
  const { data, error } = await supabase.rpc('p2d_uong_giai_doc_dan');
  if (error) throw new Error(code(error));
  return data; // { ok, cleared, phien_ban }
}
export async function drinkBatTuDan() {
  const { data, error } = await supabase.rpc('p2d_uong_bat_tu_dan');
  if (error) throw new Error(code(error));
  return data; // { toc_cu, toc_moi, goc, het_luc, phien_ban }
}
