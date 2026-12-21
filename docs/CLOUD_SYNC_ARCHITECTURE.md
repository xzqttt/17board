# 17board 五端云同步架构方案

> 适用范围：iPad / iPhone / Android / macOS / Windows 五端跨平台白板（基于 Schema v2 数据模型与 `BoardSyncBackend` 契约）。

## 一、候选后端对比

| 维度 | 方案 A：火山 TOS + 乐观锁 JSON | **方案 B：Beijing VPS（Go + SQLite）+ 火山 TOS 图片 CAS（推荐）** | 方案 C：WebDAV / iCloud |
| --- | --- | --- | --- |
| 五端覆盖 | ✅ 全五端可用 | ✅ 全五端统一协议 | ❌ iCloud 缺失 Android/Windows；WebDAV 体验弱 |
| 增量同步延迟 | ⚠️ 需整文件覆盖与轮询 | ✅ 毫秒级增量 cursor + WebSocket 推送 | ⚠️ 全文件覆盖，易冲突 |
| 并发冲突处理 | ⚠️ 无服务端原子 merge，只能整板覆盖 | ✅ 服务端事务 + 元素级 LWW + 墓碑合并 | ❌ 双端同改极易产生冲突副本 |
| 大图片存储成本 | ✅ 直传对象存储便宜 | ✅ 图片走火山 TOS 内容寻址（SHA-256 去重） | ⚠️ 受网盘限速制约 |
| 客户端密钥安全 | ⚠️ 客户端需配受限 STS | ✅ 仅发短时效配对 token，密钥绝不下发客户端 | ⚠️ 明文账密存储风险 |
| 运维复杂度 | 低 | 低（单 Go 二进制 + 单 SQLite 文件） | 极低 |

**推荐结论**：采用 **方案 B — Beijing VPS 轻量元数据同步服务 + 火山 TOS 内容寻址图片存储（CAS）**。既兼顾国内五端低延迟直连与原子合并能力，又把大体积图片流量卸载到对象存储，单机运维成本极低。

---

## 二、整体架构与数据流

```text
iPad / iPhone / Android / macOS / Windows
   │
   ├── 1. 元数据增量同步 (HTTPS + WSS) ──▶ Beijing VPS (Go + SQLite WAL)
   │      • board 列表 / cursor 拉取        • boards(id, rev, updated_at, body_json)
   │      • 元素级 upsert + tombstones      • sync_log(cursor, board_id, op_ts)
   │
   └── 2. 图片资产 CAS 直传/拉取 ────────▶ 火山 TOS (17board-assets/<sha256>.<ext>)
          • 本地已用 sha256Hex 去重          • VPS 签发短时效 PUT/GET 预签名 URL
```

---

## 三、Schema v2 已预留的同步字段

- `BoardDocument`: `schemaVersion = 2`, `rev`（单调递增版本号）, `deviceId`, `updatedAtMs`, `deletedIds: Map<String, int>`（墓碑表：`id -> deletedAtMs`）。
- `BoardItem`: `id`, `updatedAtMs`, `rev`, `groupId`, `locked`, `zIndex`。
- `Stroke`: `id`, `createdAtMs`, `updatedAtMs`, `zIndex`。
- `ImageItem`: `assetHash`（纯 Dart FIPS 180-4 SHA-256）, `relativePath`（`assets/<hash>.<ext>`）。
- 抽象接口：`lib/storage/sync_interface.dart` 中的 `BoardSyncBackend` 与默认 `LocalOnlySyncBackend`。

---

## 四、HTTP / WebSocket 增量同步协议

| 接口 | 方法 | 请求 / 响应要点 |
| --- | --- | --- |
| `/v1/pair/create` | POST | 生成一次性 6 位配对码（5 分钟过期），换取设备 Bearer Token |
| `/v1/boards?since={cursor}` | GET | 返回 `SyncChangeSet { cursor, boards[], deletedBoardIds[] }` |
| `/v1/boards/{id}` | PUT | 携带 `baseRev` 与增量/全量 `BoardDocument`；服务端执行元素级合并并返回新 `rev` 与 `cursor` |
| `/v1/assets/presign` | POST | 传入 `{ assetHash, ext, size }`；若服务端已有同哈希则直接秒传返回 `exists: true`，否则返回预签名 PUT URL |
| `/v1/assets/{hash}` | GET | 返回短时效预签名 GET URL（前端走 `ImageCacheManager` 异步解码缓存） |
| `/v1/ws` | WSS | 实时广播 `{ type: "board_updated", boardId, rev, cursor, deviceId }`，触发其他在线端增量拉取 |

---

## 五、无冲突合并算法（Element-level LWW + Tombstone）

以单张白板的 `strokes` 与 `items` 为独立合并单元（而非整板覆盖）：

1. **墓碑优先比较**：对任一元素 `id`，比较其 `updatedAtMs` 与对方 `deletedIds[id]`。
   - 若 `deletedAtMs >= updatedAtMs`，视为已删除（保留墓碑，保留期 30 天后清理）。
   - 若 `updatedAtMs > deletedAtMs`，视为重新编辑/撤销恢复（清除墓碑，保留最新元素）。
2. **并发修改决胜**：两端均修改同一元素 `id` 时，按 `(rev DESC, updatedAtMs DESC, deviceId ASC)` 确定性选出胜出版本，保证五端最终完全收敛一致。
3. **跨端视口隔离**：`viewport`（`panX/panY/scale`）按设备本地存储，**不参与云端强制同步**，避免手机查看缩小视口影响 iPad 正在书写的画幅。
4. **离线队列**：客户端每次 `saveBoard` 同时写入本地原子 JSON 与待推队列 `sync_queue.json`；弱网/离线时零阻塞，恢复网络后按 `baseRev` 自动重放并合并。

---

## 六、可选端到端加密（E2EE）

- 配对时通过设备间 QR 码交换 256-bit 主密钥（保存在系统 Keychain / Keystore / DPAPI）。
- 元数据 JSON 与 TOS 图片字节在上传前使用 AES-256-GCM 加密，VPS 与 TOS 仅存储密文与哈希指纹（零明文接触）。

---

## 七、分阶段落地清单

1. **Phase 3A（最小闭环）**：在 Beijing VPS 部署 Go + SQLite 服务，实现 `HttpBoardSyncBackend` 替换 `LocalOnlySyncBackend`，打通五端元数据同步与图片秒传。
2. **Phase 3B（实时协同体验）**：接入 `/v1/ws` 实时推送与顶部轻量化同步状态点（离线 / 同步中 / 已同步）。
3. **Phase 3C（E2EE 加固）**：引入设备扫码配对与 AES-256-GCM 端到端加密。
