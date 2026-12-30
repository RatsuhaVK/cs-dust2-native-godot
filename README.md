# CS Dust 2 Native (Godot 4 · Vulkan PC + Android)

Нативный кроссплатформенный 3D-шутер на движке **Godot 4.8** (Vulkan `Forward+` для ПК и `Vulkan Mobile` для Android), перенесённый из веб-версии [cs2-dust2-web-mobile](https://github.com/RatsuhaVK/cs2-dust2-web-mobile) с сохранением всех **37 PBR `.glb`-ассетов** (7 оперативников CT/T + 30 моделей оружия) и каноничной карты `de_dust2`.

## Ключевые преимущества нативной архитектуры

- **Графика и FPS (Vulkan / DX12 / Metal):**
  - ПК: `Forward+` — нативный Screen-Space Reflections (SSR) на мокром растрескавшемся асфальте, ACES Filmic Bloom/Glow, Volumetric Fog, каскадные тени (CSM), MSAA/FXAA.
  - Android: автоматический рендерер `Vulkan Mobile` + `ReflectionProbe` + GPU-сжатие текстур `ETC2/ASTC` (в 4–6× меньше VRAM).
- **Идеальная плавность на ПК (`120 Hz` + Physics Interpolation):**
  - Фиксированный тик физики `120 Hz` + встроенная интерполяция кадров Godot 4.8.
  - `Native VSync` по умолчанию на ПК + отключение буферизации мыши (`Input.use_accumulated_input = false`) для 1000-герцовых игровых мышей.
  - Живой счётчик `FPS · 1% low · p99 ms · Vulkan/Mobile` прямо под радаром.
- **Двухконтурные обновления (OTA + Автосборка):**
  - **Контур 1 (контент без переустановки):** [`AssetPatchManager`](scripts/autoload/asset_patch_manager.gd) сверяет `manifest.json` (SHA-256) при запуске, докачивает изменившиеся `.pck`-паки в `user://patches/` и подключает их через `ProjectSettings.load_resource_pack()`.
  - **Контур 2 (обновление приложения):** автоматическая сборка **Windows `.exe`** и **Android `.apk`** через [GitHub Actions](.github/workflows/build-release.yml) при публикации тега версии.

## Как выпустить новое обновление (Windows + Android + OTA)

1. Внесите правки в код, карту (`data/dust2_map.json`), баланс оружия (`data/weapons.json`) или 3D-модели (`assets/`).
2. Увеличьте `config/version` в `project.godot` и поставьте тег:
   ```bash
   git tag v1.0.0
   git push origin main --tags
   ```
3. **GitHub Actions** автоматически проверит проект в headless-режиме, соберёт `CS_Dust2_Native_Windows_x64.zip`, `CS_Dust2_Native_Android.apk`, `content_patch.pck` + `manifest.json` (SHA-256) и опубликует их в **GitHub Releases**. Установленные клиенты увидят обновление автоматически.

## Локальный запуск (Godot 4.8)

Откройте `project.godot` в Godot 4.8+ и нажмите **F5** (или проверьте в CLI):
```bash
godot --headless --import --quit
godot --headless res://tools/headless_smoke_test.tscn
```
