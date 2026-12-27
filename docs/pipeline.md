# BeanMic 音频管线与工程说明

本文说明 BeanMic 从录音豆 BLE 音频到虚拟麦克风的完整链路、代码与系统框架的边界、构建签名流程、认证文件安全约定以及验证范围。

## 1. 总体数据流

```text
录音豆 D3200 (BLE)
  │  广播/通知包
  ▼
Link（CoreBluetooth 中心模式，特征 UUID 固定）
  │  可选：ECDH 握手 2E/01 → 0B/8B 绑定密钥认证（有 email 时先发 0B/03）
  ▼
Frame / Session（帧组装、校验、ECDH 会话密钥、文件密钥解密、分片重组）
  │  1A/07 文件头 + 1A/08 / 1A/12 分片
  ▼
OpusDecoder（AudioToolbox Opus 解码，48 kHz 单声道 Float32）
  ▼
AudioRingBuffer（线程安全环形缓冲，高水位裁剪防积压）
  ▼
AudioBridge（CoreAudio HALOutput AudioUnit，硬绑定 BlackHole 2ch，双声道镜像）
  ▼
BlackHole 2ch 虚拟输入设备 → 任意 macOS 语音输入法/应用
```

### 1.1 连接与绑定密钥认证

- `Link` 通过 `CoreBluetooth` 连接设备并订阅通知特征；连接后可调用 `retrieveConnected()` 复用系统已连接的设备。
- `D3200Session.handshake()` 先完成 `2E/01` ECDH 握手，再用派生会话密钥解密后续文件流。
- 认证为**可选路径**：仅当外部存在合法 `d3200-auth.json` 时，`Binding.swift` 解析凭据并在每次连接发送 `0B/8B`（带 `email` 时先发 `0B/03`）；无凭据时不发任何认证帧，旧固件（如 `04.82` / `04.92`）行为不变。
- `0B/8B` 载荷为 `[len] | AES-256-CTR(key, nonce, accountId || timestamp_u32_LE) | [0x10] | nonce(16)`；设备返回 `0x00` 通过、`0xFF` 拒绝、`0xFD` 未存密钥。
- BeanMic 刻意不实现绑定（`0B/87`）、解绑、重置或密钥提取，只读使用外部已有凭据。

### 1.2 帧解析、解密与 Opus 解码

- `Frame.swift` 负责帧头魔数、长度、校验和与流式重组（`FrameAssembler`）。
- `Crypto.swift` 基于 CryptoKit 实现 ECDH P-256 共享密钥派生与 AES-256-CTR 加解密。
- `Session.swift` 解析 `1A/07` 文件头（fileId、size、文件 nonce、加密文件密钥）与 `1A/08` / `1A/12` 分片（每片 166 字节线上格式、160 字节明文 Opus 帧），按 seq 重组并回调；支持实时流模式（`discardFrames`，常驻内存 O(1)）与落盘模式（`FrameSpool`）。
- `OpusDecoder.swift` 用系统 `AVAudioConverter` 将 160 字节 Opus 帧解成 48 kHz 单声道 Float32 PCM；`OggOpus.swift` 负责 Ogg Opus 封装。

### 1.3 音频输出

- `AudioBridge.swift` 直接创建 CoreAudio HALOutput AudioUnit，按设备名硬绑定 `BlackHole 2ch`，系统切换默认输出或插拔耳机时不会误切到扬声器。
- 单声道样本经 `AudioRingBuffer` 缓冲（容量 300 ms，超过 250 ms 自动裁回 100 ms）后写入输出声道，并镜像到其余声道。
- 缓冲设计保证实时回调零内存分配，常开模式下内存占用恒定。

## 2. 模块分工

### 录制与实时桥接（`Sources/BeanMic`）

- `BeanController.swift`：状态机与编排——连接循环、握手、开始/停止实时收音、看门狗与重连、按键与快捷键模式、认证状态记录、临时文件清理。
- `AudioBridge.swift`：CoreAudio 输出与环形缓冲。
- `HotkeyManager.swift`：辅助功能权限、键盘事件 tap、合成 `fn` / `⌥ Space` / `⌃ Space`。
- `main.swift`：`NSStatusItem` 菜单栏界面、启动项（`ServiceManagement`）、权限轮询。
- `Logger.swift`：写入用户目录下的本地日志文件（日志不入库）。

### 协议与传输（`Sources/OpenBeanKit`）

- 连接与认证：`Link.swift`、`ConnectPlan.swift`、`Binding.swift`、`Crypto.swift`。
- 帧与命令：`Frame.swift`、`Commands.swift`、`Session.swift`、`Models.swift`。
- 解码与封装：`OpusDecoder.swift`、`OggOpus.swift`。
- 下载与存储：`Downloader.swift`、`FrameSpool.swift`、`Resume.swift`、`SeqRanges.swift`。
- 同步策略与估计：`SyncPolicy.swift`、`SyncEstimate.swift`。
- 恢复与保护：`TransferRecovery.swift`、`RecordingGuard.swift`（不打断他人录音、只结束自己开始的录音）。
- 诊断与日志：`TransferDiagnostics.swift`、`DeviceFileLog.swift`（续航统计日志行）。
- 设备管理与 Wi‑Fi：`Delete.swift`、`WifiExport.swift`、`WifiSyncFlow.swift`。

## 3. 确定性代码与系统框架边界

| 层次 | 归属 | 说明 |
| --- | --- | --- |
| 帧格式、加解密、分片重组、续传区间、同步/恢复策略、授权文件解析 | 确定性 Swift 代码（`OpenBeanKit`） | 纯逻辑或仅依赖 Foundation/CryptoKit，可用合成数据离线单测 |
| BLE 外设发现与 GATT 读写 | 系统框架 CoreBluetooth | 依赖真实硬件与蓝牙权限 |
| Opus 解码与音频格式转换 | 系统框架 AudioToolbox / AVFoundation | 依赖系统解码器 |
| 虚拟声卡输出与设备绑定 | 系统框架 CoreAudio | 依赖已安装的 BlackHole 2ch |
| 菜单栏 UI、快捷键合成、启动项 | 系统框架 AppKit / ApplicationServices / ServiceManagement | 依赖桌面会话与辅助功能权限 |
| 热点加入与本地网络 | 系统命令 / Network 框架 | 依赖真实 Wi‑Fi 与本地网络权限 |

离线测试只覆盖第一层；其余层次需在装有 BlackHole 2ch 的 macOS 14+ 真机上人工验证，不得以离线测试通过冒充真机验收。

## 4. 构建、打包与签名

- `Package.swift`（swift-tools-version 5.10）定义三个 target：`OpenBeanKit`（库）、`BeanMic`（可执行文件）、`OpenBeanKitTests`（测试），无外部包依赖。
- `swift build` / `swift test` 完全离线；构建产物写入工作区内 `.build/`（已忽略）。
- `scripts/build-app.sh` 流程：
  1. `swift build -c release`；
  2. 组装 `BeanMic.app`（`Contents/MacOS/BeanMic` 与 `Contents/Info.plist`，`LSUIElement` 菜单栏应用、`LSMinimumSystemVersion` 14.0、蓝牙权限说明）；
  3. 签名：优先使用 `BEANMIC_SIGN_IDENTITY`；未设置时尝试本机 `Apple Development` 证书；否则 ad-hoc 签名。
- `scripts/build-app.sh` 读取的环境变量（占位符见 `.env.example`）：
  - `BEANMIC_BUNDLE_ID`：写入 `CFBundleIdentifier` 与签名 identifier；
  - `BEANMIC_INSTALL_DIR`：`BeanMic.app` 安装目录（默认 `<HOME>/Applications`）；
  - `BEANMIC_SIGN_IDENTITY`：codesign 签名身份。
- 打包会结束正在运行的 `BeanMic` 进程并覆盖安装目录下的应用包；仅在本地使用，产物（`dist/`、`*.dmg`）不入库。

## 5. 认证文件安全约定

- 查找顺序（命中第一个存在的文件）：`BEANMIC_AUTH_FILE` 环境变量 → `<HOME>/.local/share/beanmic/d3200-auth.json` → `<HOME>/Library/Application Support/openbean/d3200-auth.json`。
- 文件格式：`{"accountId": "<账号ID>", "bindingKeyHex": "<64位十六进制密钥>"}`，可选 `"email"` 字段仅在显式提供时发送 `0B/03`。
- 凭据文件由外部工具生成，BeanMic 只读不写、不修改、不复制；建议权限 `chmod 600`。
- 凭据文件、真实路径、真实账号/邮箱/密钥一律不入库；`.gitignore` 已忽略 `d3200-auth.json`、`auth*.json`、`.env`、`.env.*` 等。`fixtures/` 中仅保留明显合成的占位样例。
- 禁止在仓库、测试、文档或提交信息中读取、打印或引用本机真实凭据文件。

## 6. 验证与离线测试范围

- `bash scripts/verify.sh` 为唯一离线自检入口，可在任意目录执行、零网络、零外部副作用，失败返回非 0：
  1. 必需文件齐全检查；
  2. `AGENTS.md` 行数 `< 80` 断言；
  3. `.env.example` 仅含占位符、键格式合法、不被 `.gitignore` 忽略；
  4. `.gitignore` 覆盖敏感/数据/临时/音视频文件，且不忽略基线文件；
  5. 全仓敏感扫描（绝对路径、真实邮箱、序列号、私有 ID、密钥前缀、私钥块、UUID、手机号、未替换占位符、二进制/凭据/数据文件）；
  6. `fixtures/` 正例与负例冒烟断言（授权文件解析规则与序号区间一致性）；
  7. 离线 `swift test`（当前 9 个测试、1 个 suite）。
- `Tests/OpenBeanKitTests/BindingAuthTests.swift` 覆盖：`0B/8B` 载荷布局与 AES-CTR 往返、`0B/03` 编码、认证结果码映射、授权文件加载优先级与畸形输入拒绝、文件列表命令与拒绝分类、`1A/07` 拒绝帧、加密实时流解密、默认查找路径顺序、`OpusHead` 回归。
- 不在离线测试范围：真实 BLE 连接、真实固件认证、BlackHole 2ch 实际输出、Wi‑Fi 热点同步、辅助功能快捷键。

## 7. 已知限制

- 仅支持 macOS 14+（Apple Silicon 推荐），需要 Swift 工具链与已安装的 `BlackHole 2ch`。
- 录音豆仅在录音状态下推流，停止时 `BlackHole 2ch` 输出静音。
- 物理按键起录存在约 0.5–1 秒硬件启动延迟，桌面场景推荐常驻外置麦模式。
- 需要绑定密钥认证的固件（如飞书版 `05.00`）必须由外部提供合法 `d3200-auth.json`；解绑或重绑官方 App 可能清空设备录音或使 Mac 端密钥失效。
- 升级官方固件可能改变 BLE 握手/认证帧，导致认证或实时流失效。
- 仓库未内置绑定/解绑能力，不提供凭据生成工具。
