# 17board

极简跨端手写白板（Flutter 120Hz），对标 Apple Freeform 核心手写体验：无冗余文档控件、95%+ 纯画布占比、零延迟落笔、压感/速度/倾斜动态笔锋、智能防误触、无限画布与多格式导出。

## 特性

- **120Hz 双层渲染**：静态笔迹层（视口裁剪 + 不可变轮廓缓存）与活跃笔迹层（独立 `ValueNotifier`）完全分离，书写过程中零 Widget 重建。
- **Freeform 级笔迹引擎**（`lib/engine/ink_engine.dart`）：
  - EMA 平滑（Streamline）、真实压感与逆速度双引擎、起收笔锋（Taper）
  - 铅笔侧锋倾斜阴影 + 确定性石墨微纹理
  - 二次中点贝塞尔封闭轮廓，屏幕、SVG、PDF 几何一致
- **工具体系**：钢笔 / 马克笔 / 荧光笔 / 铅笔 / 橡皮擦（局部矢量切分擦 + 整笔擦） / 套索选择（移动、四角缩放、改色、复制、删除）
- **智能防误触**：
  - 首次检测到手写笔自动开启手写笔防误触模式（单指平移、双指缩放、掌触过滤），可随时在右上角一键切换
  - 手指书写模式下，双指落点 120ms 内静默取消暂定笔迹并平滑转入缩放/平移，避免脏点
  - 手写笔倒置或侧键临时自动切换橡皮擦
- **自适应极简 UI**：毛玻璃悬浮胶囊、书写时自动淡出、Mobile 折叠色板 / Pad & PC 展开色板与缩放步进器、浅色纸感 / 深色画布自动反色。
- **本地优先 + 无损导出**：原子化本地 JSON 持久化，支持导出 PNG（2x / ≤4096px 防 OOM）、矢量 SVG、矢量 PDF、以及 `.17board` 跨端无损文件导入/导出。

## 交互与快捷键

| 场景 | 操作 |
| --- | --- |
| 触摸屏 | 双指轻点撤销、三指轻点重做、双指捏合缩放平移 |
| 触控板 (macOS) | 双指滚动平移、双指捏合绕光标缩放 |
| 鼠标 | 滚轮定点缩放、按住 `Space` / 右键 / 中键拖动平移 |
| 工具切换 | `1` 钢笔、`2` 马克笔、`3` 荧光笔、`4` 铅笔、`E` 橡皮、`L` 套索 |
| 编辑视图 | `Cmd/Ctrl+Z` 撤销、`Cmd/Ctrl+Shift+Z` 重做、`Cmd/Ctrl+0` 适应内容、`Cmd/Ctrl+=/-` 缩放、`Delete`/`Backspace` 删除选中、`Esc` 取消选中 |

## 目录结构

```text
lib/
  models/     # Stroke / Board / CanvasAction 数据模型
  engine/     # InkEngine / ViewportController / HitTest / BoardController
  storage/    # BoardRepository (原子读写) / BoardExporter (PNG/SVG/PDF/.17board)
  ui/         # theme / canvas / toolbar / screens
test/         # 引擎、擦除/套索、控制器、存储导出、Widget 交互回归测试
```

## 开发与构建

```bash
flutter pub get
flutter analyze
flutter test

# macOS / Android / iOS 构建
flutter build macos --release
flutter build apk --release
flutter build ios --release --no-codesign

# 直连已连接 iPhone / iPad 安装运行
flutter devices
flutter run --release -d <device_id>
```
