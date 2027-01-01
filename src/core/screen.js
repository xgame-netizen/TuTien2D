// Khung vẽ: kích thước theo màn hình, máy quay bám người chơi, rung màn hình.
const snapZ = (cfg, want, d) => {
  const z = want * d, k = Math.max(1, Math.round(z));
  return cfg.pixel_snap && Math.abs(k - z) / z <= (cfg.snap_tol ?? 0.08) ? k / d : want;
};
import { onXoay } from './xoay.js';

export function createScreen(canvas, cfg, dpr = () => Math.min(window.devicePixelRatio || 1, 2)) {
  const s = {
    canvas, ctx: canvas.getContext('2d'),
    w: 0, h: 0, dpr: 1, zoom: 1, base: 1, mul: 1, mulT: 1,
    camX: 0, camY: 0, shakeT: 0, shakeA: 0, shake0: 0, shakeP: 0, sx: 0, sy: 0,
    kx: 0, ky: 0, kt: 0, k0: 0,
  };

  function calcBase(w, h) {
    const tilePx = cfg.tile || 16;
    const isPhoneLand = w > h && h < 520 && cfg.view_tiles_ngang;
    const isDesktop = w >= 1024 && w > h * 1.25;

    if (isPhoneLand) {
      return h / (tilePx * cfg.view_tiles_ngang);
    }
    if (isDesktop) {
      const tilesW = cfg.view_tiles_desktop || Math.max(cfg.view_tiles || 12, (cfg.view_tiles_ngang || 10) * 1.6);
      const tilesH = cfg.view_tiles || 12;
      return Math.min(w / (tilePx * tilesW), h / (tilePx * tilesH));
    }
    // Điện thoại dọc / máy tính bảng nhỏ
    const refH = h > w ? h * 0.78 : h * 0.85;
    return Math.min(w, refH) / (tilePx * (cfg.view_tiles || 12));
  }

  function resize() {
    const d = Math.max(1, Number(dpr()) || 1);
    const w = Math.max(1, window.innerWidth || canvas.clientWidth || 1);
    const h = Math.max(1, window.innerHeight || canvas.clientHeight || 1);
    if (d === s.dpr && w === s.w && h === s.h && canvas.width && canvas.height) return;

    s.dpr = d;
    s.w = w;
    s.h = h;
    canvas.width = Math.round(s.w * s.dpr);
    canvas.height = Math.round(s.h * s.dpr);
    canvas.style.width = s.w + 'px';
    canvas.style.height = s.h + 'px';

    const rawBase = calcBase(s.w, s.h);
    s.base = snapZ(cfg, rawBase, s.dpr);
    s.zoom = s.mul === 1 ? s.base : snapZ(cfg, s.base * s.mul, s.dpr);
  }

  onXoay(resize);
  resize();
  s.resize = resize;
  s.coVe = () => s.ctx || (s.ctx = canvas.getContext('2d'));

  s.kick = (dx, dy, time = 0.12) => {
    const m = cfg.comfort?.shake_mul ?? 1;
    s.kx = dx * m; s.ky = dy * m; s.kt = s.k0 = time;
  };

  s.shake = (amount, time = 0.18) => {
    const c = cfg.comfort || {}, a = Math.min(c.shake_max ?? 99, amount * (c.shake_mul ?? 1));
    if (a <= 0) return;
    if (s.shakeT <= 0) s.shakeP = Math.random() * 10;
    s.shakeA = Math.max(s.shakeA, a);
    s.shakeT = Math.max(s.shakeT, time);
    s.shake0 = Math.max(s.shakeT, s.shake0 || 0);
  };

  s.zoomTo = k => { s.mulT = k; };

  s.follow = (x, y, dt, map) => {
    const k = 1 - Math.exp(-dt * 8);
    if (s.mul !== s.mulT) {
      s.mul += (s.mulT - s.mul) * (1 - Math.exp(-dt * 1.2));
      if (Math.abs(s.mul - s.mulT) < 0.002) s.mul = s.mulT;
      s.zoom = s.mul === s.mulT ? snapZ(cfg, s.base * s.mul, s.dpr) : s.base * s.mul;
    }
    s.camX += (x - s.camX) * k;
    s.camY += (y - s.camY) * k;

    if (map) {
      const tilePx = cfg.tile || 16;
      const hw = s.w / s.zoom / 2, hh = s.h / s.zoom / 2;
      const W = map.w * tilePx, H = map.h * tilePx;
      s.camX = W > hw * 2 ? Math.min(Math.max(s.camX, hw), W - hw) : W / 2;

      const tall = s.h > s.w;
      const pt = tall ? (cfg.cam_pad?.top || 0) * s.h / s.zoom : 0;
      const pb = tall ? (cfg.cam_pad?.bottom || 0) * s.h / s.zoom : 0;
      s.camY = H + pt + pb > hh * 2 ? Math.min(Math.max(s.camY, hh - pt), H - hh + pb) : H / 2;
    }

    if (s.shakeT > 0) {
      s.shakeT -= dt; s.shakeP += dt;
      const sk = Math.max(0, s.shakeT / s.shake0);
      const wHz = (cfg.comfort?.shake_hz ?? 14) * Math.PI * 2;
      const a = s.shakeA * sk * sk;
      s.sx = Math.sin(s.shakeP * wHz) * a;
      s.sy = Math.sin(s.shakeP * wHz * 1.31 + 1.7) * a * 0.7;
      if (s.shakeT <= 0) { s.shakeA = 0; s.shake0 = 0; }
    } else { s.sx = 0; s.sy = 0; }

    if (s.kt > 0) {
      s.kt -= dt;
      const kk = Math.max(0, s.kt / s.k0);
      s.sx += s.kx * kk * kk;
      s.sy += s.ky * kk * kk;
    }
  };

  s.snap = (x, y) => { s.camX = x; s.camY = y; };

  s.worldTransform = () => {
    const z = s.zoom * s.dpr;
    s.ctx.setTransform(
      z, 0, 0, z,
      Math.round(s.w / 2 * s.dpr - (s.camX - s.sx) * z),
      Math.round(s.h / 2 * s.dpr - (s.camY - s.sy) * z)
    );
  };

  s.screenTransform = () => s.ctx.setTransform(s.dpr, 0, 0, s.dpr, 0, 0);

  s.lamSach = () => {
    const c = s.ctx;
    if (!c) return;
    for (let i = 0; i < 64; i++) c.restore();
    c.globalCompositeOperation = 'source-over';
    c.globalAlpha = 1; c.filter = 'none'; c.shadowBlur = 0; c.shadowColor = 'rgba(0,0,0,0)';
    c.setTransform(1, 0, 0, 1, 0, 0);
  };

  s.toWorld = (px, py) => ({ x: (px - s.w / 2) / s.zoom + s.camX, y: (py - s.h / 2) / s.zoom + s.camY });
  s.toScreen = (x, y) => ({ x: (x - s.camX) * s.zoom + s.w / 2, y: (y - s.camY) * s.zoom + s.h / 2 });

  s.viewRect = () => {
    const hw = s.w / s.zoom / 2 + 16, hh = s.h / s.zoom / 2 + 16;
    return { x0: s.camX - hw, y0: s.camY - hh, x1: s.camX + hw, y1: s.camY + hh };
  };

  return s;
}