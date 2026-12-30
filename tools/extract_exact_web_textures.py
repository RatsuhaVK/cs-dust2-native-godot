#!/usr/bin/env python3
"""
Exact 1:1 Web PBR Texture Extractor for CS Dust 2 Native (Godot 4.8).
Runs the ACTUAL web `public/js/map-dust2.js`, `map-fx.js`, and `models.js` inside headless
Chromium via Playwright and dumps EVERY SINGLE CanvasTexture (Albedo, Normal, Roughness,
Puddle Mask, 6 Graffiti Murals, 9 HDR Neon Signs, 2 Bombsite Decals, Skyscraper Facade,
Rain-Streaked Glass, Titanium Blast Doors, Muzzle Corona) directly to lossless PNG files!
"""
import base64
import http.server
import json
import socketserver
import threading
from pathlib import Path
from playwright.sync_api import sync_playwright

WEB_ROOT = Path("/home/antigravity/RatsuhaVK/cs2-dust2-web-mobile")
OUT_DIR = Path("/home/antigravity/RatsuhaVK/cs-dust2-native-godot/assets/textures")
OUT_DIR.mkdir(parents=True, exist_ok=True)


class WebAssetHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def translate_path(self, path):
        clean = path.split("?", 1)[0]
        if clean == "/vendor/three.module.js":
            return str(WEB_ROOT / "node_modules/three/build/three.module.js")
        if clean.startswith("/vendor/addons/"):
            rel = clean[len("/vendor/addons/"):]
            return str(WEB_ROOT / "node_modules/three/examples/jsm" / rel)
        return str(WEB_ROOT / "public" / clean.lstrip("/"))

    def do_GET(self):
        clean = self.path.split("?", 1)[0]
        if clean == "/extract.html":
            html = """<!doctype html><html><head><meta charset="utf-8">
<script type="importmap">
{
  "imports": {
    "three": "/vendor/three.module.js",
    "three/addons/": "/vendor/addons/"
  }
}
</script>
</head><body>
<script>
window.__canvases = [];
const _origCreate = document.createElement.bind(document);
document.createElement = function(tag, ...rest) {
  const el = _origCreate(tag, ...rest);
  if (String(tag).toLowerCase() === 'canvas') {
    window.__canvases.push(el);
  }
  return el;
};
</script>
<script type="module">
import * as THREE from '/vendor/three.module.js';
import { createDust2Materials, buildDust2Map } from '/js/map-dust2.js';
import { buildWeaponMesh } from '/js/models.js';

function canvasToB64(texOrCanvas) {
  if (!texOrCanvas) return null;
  const img = texOrCanvas.image ? texOrCanvas.image : texOrCanvas;
  if (!img) return null;
  if (typeof img.toDataURL === 'function') {
    return img.toDataURL('image/png').split(',')[1];
  }
  const c = _origCreate('canvas');
  c.width = img.width || 256;
  c.height = img.height || 256;
  c.getContext('2d').drawImage(img, 0, 0);
  return c.toDataURL('image/png').split(',')[1];
}

window.__extractAll = () => {
  const out = {};

  // 1. Direct PBR Material Set from createDust2Materials()
  const mats = createDust2Materials();
  const a = mats.asphaltPbr;
  out['asphalt_albedo.png'] = canvasToB64(a.colorMap);
  out['asphalt_normal.png'] = canvasToB64(a.normalMap);
  out['asphalt_roughness.png'] = canvasToB64(a.roughnessMap);
  out['asphalt_mask.png'] = canvasToB64(a.puddleMaskMap || a.puddleMask || a.maskMap);

  out['wall_albedo.png'] = canvasToB64(mats.wall.map);
  out['wall_normal.png'] = canvasToB64(mats.wall.normalMap);
  out['wall_roughness.png'] = canvasToB64(mats.wall.roughnessMap);
  out['wall_graphic_albedo.png'] = canvasToB64(mats.wallGraphic.map);

  out['deck_albedo.png'] = canvasToB64(mats.tile.map);
  out['deck_normal.png'] = canvasToB64(mats.tile.normalMap);
  out['deck_roughness.png'] = canvasToB64(mats.tile.roughnessMap);

  out['container_albedo.png'] = canvasToB64(mats.container.map);
  out['container_normal.png'] = canvasToB64(mats.container.normalMap);

  out['crate_wood_albedo.png'] = canvasToB64(mats.crate.map);
  out['crate_wood_normal.png'] = canvasToB64(mats.crate.normalMap);

  out['crate_metal_albedo.png'] = canvasToB64(mats.metalCrate.map);
  out['crate_metal_normal.png'] = canvasToB64(mats.metalCrate.normalMap);

  out['tunnel_albedo.png'] = canvasToB64(mats.tunnel.map);
  out['tunnel_normal.png'] = canvasToB64(mats.tunnel.normalMap);

  out['door_albedo.png'] = canvasToB64(mats.door.map);
  out['door_frame_albedo.png'] = canvasToB64(mats.doorFrame.map);
  out['holo_curtain.png'] = canvasToB64(mats.holoCurtainTex);
  out['glass_albedo.png'] = canvasToB64(mats.glass.map);

  // 2. Run buildDust2Map to capture ALL 6 murals, ALL 9 neon signs, skyscraper facade!
  window.__canvases.length = 0;
  const scene = new THREE.Scene();
  const fakeRenderer = {
    capabilities: { getMaxAnisotropy: () => 8 },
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

  buildDust2Map(scene, fakeRenderer);

  const murals256x160 = window.__canvases.filter((c) => c.width === 256 && c.height === 160);
  ['goose', 'siteA', 'siteB', 'cyberSkull'].forEach((name, idx) => {
    if (murals256x160[idx]) {
      out[`mural_${name}.png`] = canvasToB64(murals256x160[idx]);
    }
  });
  const muralWild = window.__canvases.find((c) => c.width === 320 && c.height === 140);
  if (muralWild) out['mural_wildstyle.png'] = canvasToB64(muralWild);
  const muralArrows = window.__canvases.find((c) => c.width === 256 && c.height === 128);
  if (muralArrows) out['mural_cyberArrows.png'] = canvasToB64(muralArrows);

  const signs512x160 = window.__canvases.filter((c) => c.width === 512 && c.height === 160);
  signs512x160.forEach((c, idx) => {
    out[`neon_sign_${idx}.png`] = canvasToB64(c);
  });

  const tower64x128 = window.__canvases.find((c) => c.width === 64 && c.height === 128);
  if (tower64x128) {
    out['skyscraper_facade.png'] = canvasToB64(tower64x128);
  }

  // Extract muzzle corona from buildWeaponMesh('ak47')
  const akMesh = buildWeaponMesh('ak47', 'T', true);
  akMesh.traverse((obj) => {
    if (obj.isMesh && obj.material?.map?.image) {
      const img = obj.material.map.image;
      if (img.width === 128 && img.height === 128 && !out['muzzle_corona.png']) {
        out['muzzle_corona.png'] = canvasToB64(img);
      }
    }
  });

  return {
    files: out,
    debug: {
      totalCanvases: window.__canvases.length,
      muralsFound: murals256x160.length,
      signsFound: signs512x160.length,
      hasTower: Boolean(tower64x128)
    }
  };
};
window.__ready = true;
</script></body></html>"""
            body = html.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        super().do_GET()


def main():
    httpd = socketserver.TCPServer(("127.0.0.1", 0), WebAssetHandler)
    port = httpd.server_address[1]
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()

    errors = []
    res = {}
    try:
        with sync_playwright() as p:
            browser = p.chromium.launch(headless=True)
            page = browser.new_page()
            page.on("pageerror", lambda e: errors.append(f"PAGEERROR: {e}"))
            page.on("console", lambda m: errors.append(f"CONSOLE[{m.type}]: {m.text}") if m.type == "error" else None)
            page.goto(f"http://127.0.0.1:{port}/extract.html", wait_until="networkidle")
            try:
                page.wait_for_function("window.__ready === true", timeout=10000)
                res = page.evaluate("window.__extractAll()")
            except Exception as exc:
                print("EXTRACT_FAILED:", exc, "\nERRORS:", json.dumps(errors, indent=2))
                raise
            finally:
                browser.close()
    finally:
        httpd.shutdown()

    files = res.get("files", {})
    written = []
    for fname, b64 in files.items():
        if not b64:
            continue
        raw = base64.b64decode(b64)
        (OUT_DIR / fname).write_bytes(raw)
        written.append((fname, len(raw)))

    print(json.dumps({
        "written_count": len(written),
        "debug": res.get("debug"),
        "errors": errors,
        "files": [f"{n} ({sz}B)" for n, sz in sorted(written)]
    }, indent=2))


if __name__ == "__main__":
    main()
