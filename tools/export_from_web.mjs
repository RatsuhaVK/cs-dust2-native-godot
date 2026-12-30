#!/usr/bin/env node
// Full 1:1 extractor from cs2-dust2-web-mobile -> Godot 4 native JSON manifests:
// - data/weapons.json (all 27+ weapons + exact FP/TP render profiles + grip anchors + sockets)
// - data/operators.json (all 7 CT/T operators)
// - data/dust2_map.json (ALL solids + ALL visual-only trims/mullions/neon strips + ramps +
//   single-sheet shatter glass + doors + cyber cars + graffiti murals + floor decals +
//   neon signs + streetlamps + 34-node Dijkstra bot waypoint graph + bot difficulties!)

import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const WEB_ROOT = '/home/antigravity/RatsuhaVK/cs2-dust2-web-mobile';
const OUT_DIR = '/home/antigravity/RatsuhaVK/cs-dust2-native-godot/data';
fs.mkdirSync(OUT_DIR, { recursive: true });

// 1. Export Weapons + exact WEAPON_RENDER_PROFILES from models.js
const physMod = await import(pathToFileURL(path.join(WEB_ROOT, 'public/js/physics-weapons.js')).href);
const arsenalManifest = JSON.parse(fs.readFileSync(path.join(WEB_ROOT, 'assets/arsenal/manifest.json'), 'utf8'));
const glbById = new Map((arsenalManifest.weapons || []).map((w) => [w.id, w]));

const modelsSrc = fs.readFileSync(path.join(WEB_ROOT, 'public/js/models.js'), 'utf8');
const profMatch = modelsSrc.match(/const WEAPON_RENDER_PROFILES = (\{[\s\S]*?\n\});/);
const renderProfiles = profMatch ? Function(`return (${profMatch[1]})`)() : {};

const weaponsOut = {
  version: '1.2.0',
  player_constants: physMod.PLAYER_CONSTANTS,
  categories: physMod.BUY_CATEGORIES,
  catalog: physMod.BUY_CATALOG,
  render_profiles: renderProfiles,
  weapons: {}
};

// Build exact weapon -> UI buy category lookup from BUY_CATALOG
const catByWeapon = new Map();
for (const entry of (physMod.BUY_CATALOG || [])) {
  if (entry?.id && entry?.category) {
    catByWeapon.set(entry.id, entry.category);
  }
}

for (const [id, wep] of Object.entries(physMod.WEAPONS)) {
  const m = glbById.get(id);
  let cat = catByWeapon.get(id) || wep.category || '';
  if (!cat) {
    if (wep.slot === 'secondary') cat = 'pistols';
    else if (wep.slot === 'melee') cat = 'melee';
    else if (['m3', 'xm1014'].includes(id)) cat = 'shotguns';
    else if (['mac10', 'tmp', 'mp5', 'ump45', 'p90', 'mp9'].includes(id)) cat = 'smgs';
    else if (['awp', 'ssg08', 'g3sg1', 'sg550'].includes(id)) cat = 'snipers';
    else if (id === 'm249' || id === 'shield') cat = 'heavy';
    else cat = 'rifles';
  }
  weaponsOut.weapons[id] = {
    ...wep,
    id,
    category: cat,
    team: wep.team || 'ANY',
    glb: `res://assets/arsenal/glb/${id}.glb`,
    sockets: m?.sockets || null,
    render: renderProfiles[id] || null
  };
}
fs.writeFileSync(path.join(OUT_DIR, 'weapons.json'), JSON.stringify(weaponsOut, null, 2));

// 2. Export Operators
const opsMod = await import(pathToFileURL(path.join(WEB_ROOT, 'public/js/operators.js')).href);
const operatorsOut = {
  version: '1.1.0',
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

// 3. Export 34-node Tactical Dust 2 Waypoint Graph & Bot Difficulties from bots.js
const botsSrc = fs.readFileSync(path.join(WEB_ROOT, 'public/js/bots.js'), 'utf8');
const wpMatch = botsSrc.match(/export const DUST2_WAYPOINTS = (\[[\s\S]*?\n\]);/);
const diffMatch = botsSrc.match(/export const BOT_DIFFICULTIES = (\[[\s\S]*?\n\]);/);
const waypoints = wpMatch ? Function(`return (${wpMatch[1]})`)() : [];
const botDifficulties = diffMatch ? Function(`return (${diffMatch[1]})`)() : [];

// 4. Extract FULL Canonical Dust 2 Geometry (including visualOnly trims, mullions, neon strips, cars, murals, decals!)
const mapSrc = fs.readFileSync(path.join(WEB_ROOT, 'public/js/map-dust2.js'), 'utf8');

const neonSigns = [];
for (const m of mapSrc.matchAll(/addNeonSign\(([^)]+)\);/g)) {
  const args = Function(`return [${m[1]}]`)();
  const idx = neonSigns.length;
  neonSigns.push({
    x: args[0], y: args[1], z: args[2],
    w: args[3], h: args[4], rot_y: args[5],
    title: args[6], subtitle: args[7] || '',
    main_color: args[8] || '#00f0ff',
    accent_color: args[9] || '#ff208c',
    tex: `neon_sign_${idx}.png`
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
      cone_radius: opts.coneRadius ?? 3.4,
      cone_opacity: opts.coneOpacity ?? 0.21,
      color: '#' + ((opts.color ?? 0xffab4a) >>> 0).toString(16).padStart(6, '0'),
      with_light: opts.withPointLight !== false,
      ceiling_mount: Boolean(opts.ceilingMount)
    });
  } catch {}
}

const murals = [];
for (const m of mapSrc.matchAll(/addWallMural\(([^,]+),([^,]+),([^,]+),([^,]+),([^,]+),([^,]+),\s*graf\.(\w+)\);/g)) {
  murals.push({
    x: Number(Function(`return (${m[1]})`)()),
    y: Number(Function(`return (${m[2]})`)()),
    z: Number(Function(`return (${m[3]})`)()),
    w: Number(Function(`return (${m[4]})`)()),
    h: Number(Function(`return (${m[5]})`)()),
    rot_y: Number(Function(`return (${m[6]})`)()),
    mural: m[7]
  });
}

const cyberCars = [];
for (const m of mapSrc.matchAll(/addCyberCar\(([^)]+)\);/g)) {
  const args = Function(`return [${m[1]}]`)();
  cyberCars.push({
    min_x: args[0], max_x: args[1], floor_y: args[2],
    min_z: args[3], max_z: args[4], dir_z: args[5] ?? 1
  });
}

const floorDecals = [
  { x: 30.5, y: 2.63, z: -35.5, w: 14, h: 12, site: 'A' },
  { x: -34.0, y: 0.03, z: -35.0, w: 14, h: 12, site: 'B' }
];

// Minimal Canvas2D + WebGL shim to execute buildDust2Map and record EVERY box (solid + visualOnly) with its exact material key!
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
      return { width: 256, height: 256, getContext() { return makeFakeCtx(this.width || 256, this.height || 256); } };
    }
    return {};
  }
};
globalThis.window = { innerWidth: 1280, innerHeight: 720, devicePixelRatio: 1 };

const threeUrl = pathToFileURL(path.join(WEB_ROOT, 'node_modules/three/build/three.module.js')).href;
const bguUrl = pathToFileURL(path.join(WEB_ROOT, 'node_modules/three/examples/jsm/utils/BufferGeometryUtils.js')).href;
const tmpDir = '/tmp/dust2_extract_shim_v2';
fs.mkdirSync(tmpDir, { recursive: true });

const fxSrc = fs.readFileSync(path.join(WEB_ROOT, 'public/js/map-fx.js'), 'utf8')
  .replaceAll("'/vendor/three.module.js'", JSON.stringify(threeUrl));
fs.writeFileSync(path.join(tmpDir, 'map-fx.js'), fxSrc);

// Instrument map-dust2.js to tag every material name & record every non-glass addBox call (both colliding & visualOnly!)
let dust2ShimSrc = mapSrc
  .replaceAll("'/vendor/three.module.js'", JSON.stringify(threeUrl))
  .replaceAll("'/vendor/addons/utils/BufferGeometryUtils.js'", JSON.stringify(bguUrl))
  .replaceAll("'three/addons/utils/BufferGeometryUtils.js'", JSON.stringify(bguUrl));

dust2ShimSrc = dust2ShimSrc.replace(
  '  function addBox(minX, maxX, minY, maxY, minZ, maxZ, mat, tag = \'wall\', opts = {}) {',
  `  for (const [mk, mv] of Object.entries(mats)) { if (mv && typeof mv === 'object') mv._matKey = mk; }
  world._exportedBoxes = [];
  function addBox(minX, maxX, minY, maxY, minZ, maxZ, mat, tag = 'wall', opts = {}) {
    if (mat !== mats.glass && maxX > minX && maxY > minY && maxZ > minZ) {
      world._exportedBoxes.push({
        min_x: Number(minX.toFixed(3)), max_x: Number(maxX.toFixed(3)),
        min_y: Number(minY.toFixed(3)), max_y: Number(maxY.toFixed(3)),
        min_z: Number(minZ.toFixed(3)), max_z: Number(maxZ.toFixed(3)),
        tag: tag || 'wall',
        mat: mat?._matKey || 'wall',
        visual_only: Boolean(opts.visualOnly),
        no_collide: Boolean(opts.noCollide || opts.visualOnly),
        no_raycast: Boolean(opts.noRaycast || opts.visualOnly)
      });
    }`
);
dust2ShimSrc = dust2ShimSrc.replace(
  'world.ramps.push({ minX, maxX, minZ, maxZ, yAtMin, yAtMax, axis });',
  'world.ramps.push({ minX, maxX, minZ, maxZ, yAtMin, yAtMax, axis, mat: mat?._matKey || \'tile\' });'
);
dust2ShimSrc = dust2ShimSrc.replace(
  '      openingHeight,\n      clearWidth,',
  '      openingHeight,\n      wallDepth,\n      clearWidth,'
);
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
THREE.PMREMGenerator.prototype.fromScene = () => ({ texture: new THREE.Texture() });
THREE.PMREMGenerator.prototype.fromEquirectangular = () => ({ texture: new THREE.Texture() });
THREE.PMREMGenerator.prototype.dispose = () => {};

const world = buildDust2Map(scene, fakeRenderer);

const ramps = (world.ramps || []).map((r) => ({
  min_x: Number(r.minX.toFixed(3)), max_x: Number(r.maxX.toFixed(3)),
  min_z: Number(r.minZ.toFixed(3)), max_z: Number(r.maxZ.toFixed(3)),
  y_at_min: Number(r.yAtMin.toFixed(3)), y_at_max: Number(r.yAtMax.toFixed(3)),
  axis: r.axis,
  mat: r.mat || 'tile'
}));

const glassPanes = (world.glassElements || []).map((g) => ({
  id: g.id,
  tag: g.tag,
  axis: g.axis,
  facing: g.facing ?? 1,
  plane_coord: Number(g.planeCoord.toFixed(3)),
  u_min: Number(g.uMin.toFixed(3)), u_max: Number(g.uMax.toFixed(3)),
  v_min: Number(g.vMin.toFixed(3)), v_max: Number(g.vMax.toFixed(3)),
  max_hp: g.maxHp
}));

const doors = (world.doors || []).map((d) => ({
  id: d.id || 'door',
  cx: Number((d.cx ?? 0).toFixed(3)),
  cz: Number((d.cz ?? 0).toFixed(3)),
  floor_y: Number((d.floorY ?? 0).toFixed(3)),
  rot_y: Number((d.rotY ?? 0).toFixed(5)),
  opening_width: Number((d.openingWidth ?? 6.0).toFixed(3)),
  opening_height: Number((d.openingHeight ?? 3.45).toFixed(3)),
  wall_depth: Number((d.wallDepth ?? 1.4).toFixed(3))
}));

const dust2Out = {
  version: '1.1.0',
  name: 'de_dust2',
  spawns: world.spawns,
  bombsites: world.bombsites,
  solids: world._exportedBoxes || [],
  ramps,
  glass_panes: glassPanes,
  doors,
  neon_signs: neonSigns,
  street_lamps: streetLamps,
  murals,
  cyber_cars: cyberCars,
  floor_decals: floorDecals,
  waypoints,
  bot_difficulties: botDifficulties,
  radar_walls: (world.radarWalls || []).map((w) => ({
    min_x: Number(w.minX.toFixed(2)), max_x: Number(w.maxX.toFixed(2)),
    min_z: Number(w.minZ.toFixed(2)), max_z: Number(w.maxZ.toFixed(2))
  }))
};

fs.writeFileSync(path.join(OUT_DIR, 'dust2_map.json'), JSON.stringify(dust2Out));
fs.rmSync(tmpDir, { recursive: true, force: true });

console.log(JSON.stringify({
  weapons: Object.keys(weaponsOut.weapons).length,
  render_profiles: Object.keys(renderProfiles).length,
  operators: Object.keys(operatorsOut.operators).length,
  boxes_total: dust2Out.solids.length,
  visual_boxes: dust2Out.solids.filter((b) => b.visual_only).length,
  ramps: ramps.length,
  glass_panes: glassPanes.length,
  doors: doors.length,
  neon_signs: neonSigns.length,
  street_lamps: streetLamps.length,
  murals: murals.length,
  cyber_cars: cyberCars.length,
  waypoints: waypoints.length
}, null, 2));
