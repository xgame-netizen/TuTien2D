import { guardSave, checkGuard } from '../core/guard.js';
import { applyThu, thuQuiet } from './ky-thu.js';
import { watchBuild } from '../net/ban-moi.js';

const fin = v => typeof v === 'number' && Number.isFinite(v);

function tiemQuiet(sua) {
  if (!sua || !sua.tiem) return false;
  const keys = Object.keys(sua).filter(k => k !== 'tiem');
  return keys.length === 0;
}

export function pickSave(local, remote, pb) {
  if (!remote || !local) return remote || local;
  if ((+remote.mua || 1) > (+local.mua || 1)) return remote;
  if ((local.lastSeen || 0) <= (remote.lastSeen || 0)) return remote;
  const same = (local.ss && local.ss === remote.ss) || (fin(local.pb) && local.pb === pb);
  return same ? local : remote;
}

let lastTran = -1e9;
export function applyFix(game, sent, sua) {
  const s = game.save;
  if (!s || !sua) return;
  if (fin(sua.realm) && fin(sua.layer) && fin(sua.qi)) { s.realm = sua.realm; s.layer = sua.layer; s.qi = sua.qi; }
  if (fin(sua.lingshi) && fin(sent.lingshi) && sent.lingshi > sua.lingshi) s.lingshi = Math.max(0, (s.lingshi || 0) - (sent.lingshi - sua.lingshi));
  if (sua.mats && s.mats) {
    for (const [k, v] of Object.entries(sent.mats || {})) {
      const over = v - (sua.mats[k] ?? 0);
      if (over > 0) s.mats[k] = Math.max(0, (s.mats[k] || 0) - over);
    }
  }
  if (fin(sua.best) && s.tower && s.tower.best > sua.best) s.tower.best = sua.best;
  if (sua.gems && typeof sua.gems === 'object') {
    s.gems ??= {};
    const sg = sent.gems || {};
    for (const k of new Set([...Object.keys(sg), ...Object.keys(sua.gems)])) {
      const d = (fin(sua.gems[k]) ? sua.gems[k] : 0) - (fin(sg[k]) ? sg[k] : 0);
      if (!d) continue;
      s.gems[k] = Math.max(0, (s.gems[k] || 0) + d);
      if (!s.gems[k]) delete s.gems[k];
    }
  }
  for (const m of Array.isArray(sua.mon) ? sua.mon : []) {
    const it = m && s.bag?.find(x => x.uid === m.uid);
    if (it) { for (const k of Object.keys(it)) if (!(k in m)) delete it[k]; Object.assign(it, m); }
  }
  const roi = Array.isArray(sua.roi) ? new Set(sua.roi) : null;
  if (roi && s.bag) {
    const seen = new Set();
    for (let i = 0; i < s.bag.length; i++) {
      const u = s.bag[i]?.uid;
      if (roi.has(u) || seen.has(u)) s.bag.splice(i--, 1); else seen.add(u);
    }
    for (const [k, u] of Object.entries(s.equip || {})) if (roi.has(u)) delete s.equip[k];
  }
  if (sua.thu) applyThu(game, sua.thu);
  if (sua.tiem && typeof sua.tiem === 'object') s.tiem = sua.tiem;
  if ('the' in sua) { if (typeof sua.the === 'string' && sua.the) s.theChat = sua.the; else delete s.theChat; }
  if (sua.kn && typeof sua.kn === 'object') { for (const k of ['knSach', 'knTrong', 'knMoc']) { if (sua.kn[k] == null) delete s[k]; else s[k] = sua.kn[k]; } }
  game.refreshStats?.();
  if (game.player) game.player.hp = Math.min(game.player.hp, game.player.maxHp);
  const T = game.data.config.guard?.texts || {};
  if (thuQuiet(sua) || tiemQuiet(sua)) { /* đồng bộ yên lặng theo máy chủ */ }
  else if (roi?.size && T.roi) game.toast(T.roi.replace('{n}', roi.size), 3);
  else if (!sua.tran) game.toast(T.fix || '', 3);
  else if (performance.now() - lastTran > 60000) { lastTran = performance.now(); game.toast(T.tran || '', 3); }
}

export function cloudHooks(game) {
  const G = game.data.config.guard || {}, T = G.texts || {};
  let lastErr = -1e9;
  return {
    onConflict: () => game.toast(T.conflict, 4),
    onError: (e, bad) => {
      if (bad) stuck(game, true);
      const now = performance.now();
      if (now - lastErr < 60000) return;
      lastErr = now;
      game.toast(bad ? T.bad : T.net, 2);
    },
    onFix: (sent, sua) => applyFix(game, sent, sua),
    nhip: game.data.config.luu_hai_nhip,
    onOk: () => stuck(game, false),
    retry: { ms: G.retry_ms, max: G.retry_max_ms },
  };
}

let bar = null;
const warnLeave = ev => { ev.preventDefault(); ev.returnValue = ''; };
function stuck(game, on) {
  if (typeof document === 'undefined') return;
  const T = game.data.config.guard?.texts || {};
  if (on && !bar) {
    bar = document.createElement('div'); bar.className = 'luu-bao'; bar.textContent = T.stuck || T.bad || '';
    document.body.append(bar); addEventListener('beforeunload', warnLeave);
  } else if (!on && bar) { bar.remove(); bar = null; removeEventListener('beforeunload', warnLeave); game.toast(T.ok_again || '', 2); }
}

let timer = null;
export function startGuard(game) {
  const G = game.data.config.guard;
  if (!G) return;
  guardSave(game.save, G);
  timer ||= setInterval(() => { if (game.save) checkGuard(game.save, G); }, G.check_ms || 3000);
  watchBuild(G.ban_moi, { toast: (t, sec) => game.toast?.(t, sec), flush: () => game.cloud?.flush?.() });
}