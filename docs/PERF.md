# Performance Traces (Android Profile Mode)

Measured on Poco F5 (Android 15, Flutter `--profile`, Impeller/Vulkan) using a local 500-item list and 5 synthetic 2048x2048 PNG assets.

| Trace | Optimization | Before | After | Delta |
|---|---|---|---|---|
| 1. Rebuild scope | Broad `BlocBuilder` -> `BlocSelector` + `const` list | UI `6.2 ms`, Raster `5.9 ms` | UI `5.0 ms`, Raster `3.3 ms` | UI -19%, Raster -44% |
| 2. Lazy list + repaint | Eager `SingleChildScrollView` + `Column` -> `ListView.builder(itemExtent: 72)` + `RepaintBoundary` | Peak UI `65.7 ms`; scroll UI `8.7 ms`, Raster `6.7 ms` | Peak UI `9.8 ms`; scroll UI `1.6 ms`, Raster `3.2 ms` | Peak UI -85%, Raster -52% |
| 3. Image cache | Full 2048x2048 decode -> `cacheWidth: 144, cacheHeight: 144` (48x48 @ 3x DPR) | `80.00 MB` (5 images) | `0.40 MB` (5 images) | -99.5% `ImageCache` |

## Notes
- All frame timings were captured in `--profile` mode (AOT), not `--debug`.
- On Android with Impeller/Vulkan, baseline process RSS stayed around ~240-245 MB because GPU textures do not always show up directly in CPU RSS; `PaintingBinding.instance.imageCache.currentSizeBytes` gave the exact decoded image footprint.