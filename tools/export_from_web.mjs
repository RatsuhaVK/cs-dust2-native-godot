#!/usr/bin/env node
// Extracts canonical weapons, operators, and Dust 2 world geometry from cs2-dust2-web-mobile
// into clean, hot-patchable JSON manifests for Godot 4 (data/weapons.json, data/operators.json, data/dust2_map.json).

import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const WEB_ROOT = '/home/antigravity/RatsuhaVK/cs2-dust2-web-mobile';
const OUT_DIR = '/home/antigravity/RatsuhaVK/cs-dust2-native-godot/data';
fs.mkdirSync(OUT_DIR, { recursive: true });

// 1. Export Weapons & Buy Catalog
const physMod = await import(pathToFileURL(path.join(WEB_ROOT, 'public/js/physics-weapons.js')).href);
const arsenalManifest = JSON.parse(fs.readFileSync(path.join(WEB_ROOT, 'assets/arsenal/manifest.json'), 'utf8'));
const glbById = new Map((arsenalManifest.weapons || []).map((w) => [w.id, w]));

const weaponsOut = {
  version: '1.0.0',
  player_constants: physMod.PLAYER_CONSTANTS,
  categories: physMod.BUY_CATEGORIES,
  catalog: physMod.BUY_CATALOG,
  weapons: {}
};

for (const [id, wep] of Object.entries(physMod.WEAPONS)) {
  const m = glbById.get(id);
  weaponsOut.weapons[id] = {
    ...wep,
    id,
    glb: `res://assets/arsenal/glb/${id}.glb`,
    sockets: m?.sockets || null
  };
}
fs.writeFileSync(path.join(OUT_DIR, 'weapons.json'), JSON.stringify(weaponsOut, null, 2));

// 2. Export Operators
const opsMod = await import(pathToFileURL(path.join(WEB_ROOT, 'public/js/operators.js')).href);
const operatorsOut = {
  version: '1.0.0',
  team_operators: opsMod.TEAM_OPERATORS,
  operators: {}
};
for (const [id, op] of Object.entries(opsMod.OPERATORS)) {
  operatorsOut.operators[id] = {
    ...op,
    glb: `res://assets/characters/${id}.glb`,
    portrait: `res://assets/operators/${id}.jpg`
  };
}
fs.writeFileSync(path.join(OUT_DIR, 'operators.json'), JSON.stringify(operatorsOut, null, 2));

// 3. Extract Canonical Dust 2 Geometry (boxes, ramps, glass panes, doors, spawns, bombsites, neon signs, streetlamps, skyline)
const mapSrc = fs.readFileSync(path.join(WEB_ROOT, 'public/js/map-dust2.js'), 'utf8');

// Parse neon signs & streetlamps & skyscrapers cleanly from map-dust2.js
const neonSigns = [];
for (const m of mapSrc.matchAll(/addNeonSign\(([^)]+)\);/g)) {
  const args = Function(`return [${m[1]}]`)();
  neonSigns.push({
    x: args[0], y: args[1], z: args[2],
    w: args[3], h: args[4], rot_y: args[5],
    title: args[6], subtitle: args[7] || '',
    main_color: args[8] || '#00f0ff',
    accent_color: args[9] || '#ff208c'
  });
}

const streetLamps = [];
for (const m of mapSrc.matchAll(/addStreetLamp\(([^;]+)\);/g)) {
  try {
    const args = Function(`return [${m[1]}]`)();
    const opts = args[5] || {};
    streetLamps.push({
      x: args[0], floor_y: args[1], z: args[2],
      arm_x: args[3], arm_z: args[4],
      height: opts.height ?? 6.4,
      arm_len: opts.armLen ?? 1.7,
      color: '#' + ((opts.color ?? 0xffab4a) >>> 0).toString(16).padStart(6, '0'),
      with_light: opts.withPointLight !== false,
      ceiling_mount: Boolean(opts.ceilingMount)
    });
  } catch {}
}

// Run buildDust2Map inside a minimal DOM/Canvas2D + WebGL shim to capture 100% of world.solids, ramps, glassElements, doors, spawns, bombsites!
function makeFakeCtx(w, h) {
  const data = new Uint8ClampedArray(w * h * 4);
  const grad = { addColorStop() {} };
  return {
    fillStyle: '#000', strokeStyle: '#000', lineWidth: 1, font: '', textAlign: 'left', textBaseline: 'top',
    shadowColor: '', shadowBlur: 0, globalAlpha: 1, imageSmoothingEnabled: true,
    fillRect() {}, strokeRect() {}, clearRect() {}, beginPath() {}, closePath() {},
    moveTo() {}, lineTo() {}, arc() {}, ellipse() {}, fill() {}, stroke() {},
    save() {}, restore() {}, translate() {}, rotate() {}, scale() {},
    fillText() {}, strokeText() {},
    createLinearGradient() { return grad; },
    createRadialGradient() { return grad; },
    getImageData() { return { data }; },
    createImageData(cw, ch) { return { data: new Uint8ClampedArray(cw * ch * 4) }; },
    putImageData() {}
  };
}

globalThis.document = {
  createElement(tag) {
    if (tag === 'canvas') {
      return {
        width: 256, height: 256,
        getContext() { return makeFakeCtx(this.width || 256, this.height || 256); }
      };
    }
    return {};
  }
};
globalThis.window = { innerWidth: 1280, innerHeight: 720, devicePixelRatio: 1 };

// Rewrite '/vendor/three.module.js' and 'three/addons/...' imports in a temp copy so Node resolves directly from cs2-dust2-web-mobile/node_modules
const threeUrl = pathToFileURL(path.join(WEB_ROOT, 'node_modules/three/build/three.module.js')).href;
const bguUrl = pathToFileURL(path.join(WEB_ROOT, 'node_modules/three/examples/jsm/utils/BufferGeometryUtils.js')).href;
const tmpDir = '/tmp/dust2_extract_shim';
fs.mkdirSync(tmpDir, { recursive: true });

const fxSrc = fs.readFileSync(path.join(WEB_ROOT, 'public/js/map-fx.js'), 'utf8')
  .replaceAll("'/vendor/three.module.js'", JSON.stringify(threeUrl));
fs.writeFileSync(path.join(tmpDir, 'map-fx.js'), fxSrc);

const dust2ShimSrc = mapSrc
  .replaceAll("'/vendor/three.module.js'", JSON.stringify(threeUrl))
  .replaceAll("'/vendor/addons/utils/BufferGeometryUtils.js'", JSON.stringify(bguUrl))
  .replaceAll("'three/addons/utils/BufferGeometryUtils.js'", JSON.stringify(bguUrl));
fs.writeFileSync(path.join(tmpDir, 'map-dust2.js'), dust2ShimSrc);

const THREE = await import(threeUrl);
const { buildDust2Map } = await import(pathToFileURL(path.join(tmpDir, 'map-dust2.js')).href);

const scene = new THREE.Scene();
const fakeRenderer = {
  capabilities: { getMaxAnisotropy: () => 4 },
  getRenderTarget: () => null,
  setRenderTarget() {},
  render() {},
  compile() {},
  xr: { enabled: false },
  shadowMap: { enabled: false, autoUpdate: false, needsUpdate: false },
  state: { buffers: { depth: { setMask() {} } } }
};

// Stub PMREMGenerator so headless extraction doesn't need a WebGL context
THREE.PMREMGenerator.prototype.fromScene = () => ({ texture: new THREE.Texture() });
THREE.PMREMGenerator.prototype.fromEquirectangular = () => ({ texture: new THREE.Texture() });
THREE.PMREMGenerator.prototype.dispose = () => {};

const world = buildDust2Map(scene, fakeRenderer);

// Cleanly serialize solids (excluding glass solids which are stored in glass_panes, and door leaf dynamic solids which are stored in doors)
const glassSolidIds = new Set((world.glassElements || []).map((g) => g.id));
const doorLeafSet = new Set();
for (const d of (world.doors || [])) {
  if (d.leftSolid) doorLeafSet.add(d.leftSolid);
  if (d.rightSolid) doorLeafSet.add(d.rightSolid);
}

const solids = [];
for (const s of (world.solids || [])) {
  if (s.glassId && glassSolidIds.has(s.glassId)) continue;
  if (doorLeafSet.has(s)) continue;
  solids.push({
    min_x: Number(s.minX.toFixed(3)), max_x: Number(s.maxX.toFixed(3)),
    min_y: Number(s.minY.toFixed(3)), max_y: Number(s.maxY.toFixed(3)),
    min_z: Number(s.minZ.toFixed(3)), max_z: Number(s.maxZ.toFixed(3)),
    tag: s.tag || 'wall',
    no_collide: Boolean(s.noCollide)
  });
}

const ramps = (world.ramps || []).map((r) => ({
  min_x: Number(r.minX.toFixed(3)), max_x: Number(r.maxX.toFixed(3)),
  min_z: Number(r.minZ.toFixed(3)), max_z: Number(r.maxZ.toFixed(3)),
  y_at_min: Number(r.yAtMin.toFixed(3)), y_at_max: Number(r.yAtMax.toFixed(3)),
  axis: r.axis
}));

const glassPanes = (world.glassElements || []).map((g) => ({
  id: g.id,
  tag: g.tag,
  axis: g.axis,
  plane_coord: Number(g.planeCoord.toFixed(3)),
  u_min: Number(g.uMin.toFixed(3)), u_max: Number(g.uMax.toFixed(3)),
  v_min: Number(g.vMin.toFixed(3)), v_max: Number(g.vMax.toFixed(3)),
  max_hp: g.maxHp
}));

const doors = (world.doors || []).map((d) => ({
  cx: Number((d.cx ?? 0).toFixed(3)),
  cz: Number((d.cz ?? 0).toFixed(3)),
  floor_y: Number((d.floorY ?? 0).toFixed(3)),
  axis: d.axis || 'z',
  span: Number((d.span ?? d.openSpan ?? 3.6).toFixed(3)),
  height: Number((d.clearHeight ?? 3.4).toFixed(3))
}));

const dust2Out = {
  version: '1.0.0',
  name: 'de_dust2',
  spawns: world.spawns,
  bombsites: world.bombsites,
  solids,
  ramps,
  glass_panes: glassPanes,
  doors,
  neon_signs: neonSigns,
  street_lamps: streetLamps,
  radar_walls: (world.radarWalls || []).map((w) => ({
    min_x: Number(w.minX.toFixed(2)), max_x: Number(w.maxX.toFixed(2)),
    min_z: Number(w.minZ.toFixed(2)), max_z: Number(w.maxZ.toFixed(2))
  }))
};

fs.writeFileSync(path.join(OUT_DIR, 'dust2_map.json'), JSON.stringify(dust2Out));
fs.rmSync(tmpDir, { recursive: true, force: true });

console.log(JSON.stringify({
  weapons: Object.keys(weaponsOut.weapons).length,
  operators: Object.keys(operatorsOut.operators).length,
  solids: solids.length,
  ramps: ramps.length,
  glass_panes: glassPanes.length,
  doors: doors.length,
  neon_signs: neonSigns.length,
  street_lamps: streetLamps.length
}, null, 2));
