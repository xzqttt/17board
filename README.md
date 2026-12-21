# 17board

极简跨端 120Hz 手写白板（Flutter），对标 Apple Freeform 核心手写与多对象协作体验，覆盖 **iPad / iPhone / Android / macOS / Windows** 五端，支持可选的 **6 位配对码实时云同步**（默认 100% 本地优先，零强制账号）。

## v0.3.0 核心特性

- **五端角色自适应**：iPad/平板默认手写优先；iPhone/Android 手机默认单指惯性浏览防误触 + 一键进入标注；macOS/Windows 默认选择与文本框优先（支持双击直输、Marquee 框选与右键菜单）。
- **120Hz 笔迹与性能底座**：`IncrementalInkSession` O(1) 增量烘焙、`SpatialHashIndex` 空间裁剪、LRU `TextLayoutCache` 与图片缓存（≤2048px）、大文档 `Isolate.run` 异步保存；支持 EMA 平滑、压感/逆速度双引擎、起收笔锋与铅笔侧锋颗粒。
- **Freeform 多对象与精密交互**：便签（7 色纸感）、文本框（唯一原生 `TextField` 叠加编辑）、8 种矢量图形（内嵌文字）、智能吸附连线、内容寻址去重图片、Hold-to-Shape（420ms 自动规整）、对齐/等距参考线、8 点缩放与自由旋转、虚拟直尺（45° 吸附）、跨端 `Scenes` 场景书签平滑飞跃。
- **五端实时云同步（可选）**：Go + SQLite WAL 轻量同步服务（`server/`）+ WebSocket 实时推送 + 火山 TOS 图片 CAS 去重；元素级 LWW + 墓碑无冲突合并（跨端隔离视口，保留离线待推队列），6 位配对码 10 分钟内可接入多台设备，断开仅清除凭据并完整保留本地白板。
- **安全与分发**：原子化本地 JSON 持久化、无损导出 PNG（2x / ≤4096px）/ 矢量 SVG / 矢量 PDF / `.17board`；macOS `.dmg` 已通过 Apple Developer ID 签名、公证与离线装订；Windows 提供 Inno Setup `.exe` 安装程序。

## 交互与快捷键

| 场景 | 操作 |
| --- | --- |
| 触摸屏 | 双指轻点撤销、三指轻点重做、双指捏合缩放平移 |
| 触控板 (macOS) | 双指滚动平移、双指捏合绕光标缩放 |
| 鼠标 | 滚轮定点缩放、按住 `Space` / 右键 / 中键拖动平移、右键菜单 |
| 工具切换 | `1` 钢笔、`2` 马克笔、`3` 荧光笔、`4` 铅笔、`E` 橡皮、`L` 套索、`V` 选择、`H` 抓手、`N` 便签、`T` 文本、`S` 图形、`C` 连线、`R` 直尺、`P` 笔盒 |
| 编辑视图 | `Cmd/Ctrl+Z` 撤销、`Cmd/Ctrl+Shift+Z` 重做、`Cmd/Ctrl+A/C/D/V` 全选/复制/副本/粘贴、`Cmd/Ctrl+G` 组合、`Cmd/Ctrl+0` 适应内容、`PageUp/PageDown` 切换场景 |

## 目录结构

```text
lib/
  models/     # Schema v2 数据模型（Stroke / BoardItem / BoardScene / DeviceRole）
  engine/     # InkEngine / SpatialHashIndex / AlignmentEngine / ShapeRecognizer / BoardController
  storage/    # BoardRepository / BoardMerger / HttpBoardSyncBackend / SyncCoordinator / Exporter
  ui/         # theme / canvas / toolbar（含 sync_dialog）/ screens
server/       # Go + SQLite WAL + WebSocket + 火山 TOS CAS 同步服务端
test/         # 引擎、擦除/套索、五端 UI、性能基准、同步合并与端到端联调测试
deploy/       # macOS 公证 DMG 打包与 TOS/GitHub Pages 发布脚本
```

## 开发与验证

```bash
# Go 同步服务端测试
cd server && go vet ./... && CGO_ENABLED=0 go test ./...

# Flutter 检查与测试
flutter pub get
flutter analyze
flutter test

# 构建各端包
./deploy/package_macos_dmg.sh --notarize
flutter build apk --release
flutter build ios --release
```
