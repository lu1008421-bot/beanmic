# AGENTS.md — BeanMic 工程契约

本文件只保留代理协作所需的短契约；音频管线、模块分工与安全约定详见 `docs/pipeline.md`。实测行数必须 `< 80`。

## 项目定位

- 原生 macOS 菜单栏应用，把安克 soundcore Work（D3200）录音豆的 BLE 实时加密音频流本地解密解码，桥接到 `BlackHole 2ch` 虚拟声卡。
- 纯 Swift + 系统框架（CoreBluetooth、CryptoKit、AudioToolbox、AVFoundation、CoreAudio、AppKit），零第三方依赖、零云端。
- 仓库为公开仓，按最高敏标准维护：只存代码、文档、测试与合成夹具。

## 目录契约

- `Sources/BeanMic`：菜单栏应用与运行时装配（`main.swift`、`BeanController.swift`、`AudioBridge.swift`、`HotkeyManager.swift`、`Logger.swift`）；未经明确任务不得改动核心业务逻辑。
- `Sources/OpenBeanKit`：设备协议与传输库（BLE 连接、绑定密钥认证、帧解析/加解密、Opus 解码、下载/续传/同步/恢复/诊断、Wi‑Fi 导出）。
- `Tests/OpenBeanKitTests`：离线单测，仅用合成数据与临时目录，不依赖真实设备、凭据或网络。
- `scripts/`：`build-app.sh`（本地打包与签名）、`verify.sh`（离线自检入口）。
- `fixtures/`：极小、明显合成的文本夹具（授权文件正/负例、序号区间样例），仅供 `verify.sh` 冒烟；禁止真实数据。
- `docs/`：详细工程文档（`docs/pipeline.md`）。
- 根目录契约：`AGENTS.md`、`.env.example`、`.gitignore`、`README.md`、`README.zh-CN.md`、`Package.swift`、`LICENSE`、`NOTICE`。

## 构建与验证命令

```sh
# 编译（离线，无外部依赖）
swift build

# 离线单测
swift test

# 离线自检：文件契约、敏感扫描、夹具冒烟、swift test，失败返回非 0
bash scripts/verify.sh

# 本地打包安装（仅本机使用，产出写入本机安装目录，不入库）
bash scripts/build-app.sh
```

- 验证必须离线、零外部副作用；`swift test` 的构建缓存只写工作区内已忽略的 `.build/`。
- 运行 Python 辅助脚本时设置 `PYTHONDONTWRITEBYTECODE=1`，避免生成字节码文件。
- 启用本地 pre-push 门禁：`git config --local core.hooksPath .githooks`（push 前自动执行 `scripts/verify.sh`）。

## 环境变量

- 仅以 `KEY=<PLACEHOLDER>` 形式记录在 `.env.example`：`BEANMIC_BUNDLE_ID`、`BEANMIC_INSTALL_DIR`、`BEANMIC_SIGN_IDENTITY`（`scripts/build-app.sh` 读取）与 `BEANMIC_AUTH_FILE`（运行时读取）。
- 本地可复制 `.env.example` 为 `.env` 后填入本机值；`.env` 已被忽略，绝不可提交。
- 认证文件约定：只读引用外部已有凭据，权限 `600`，默认查找顺序见 `docs/pipeline.md`；仓库任何位置不得出现真实凭据内容、真实路径或真实值。

## 硬红线

- 公开仓零敏感：仓库、文档、夹具、测试、脚本与提交信息中不得出现本机用户名或绝对路径、真实邮箱、真实设备序列号、个人私有 ID、Token/密钥、私钥块、未替换占位符。
- 认证文件（`d3200-auth.json` 等）、音视频、数据库、日志、二进制与临时产物一律不入库；不得读取、打印或复制本机真实认证文件。
- 不得伪造功能或测试结果，不得绕过 `scripts/verify.sh` 门禁，不得放宽敏感扫描规则。
- 不得改动 `Sources/` 与 `Tests/OpenBeanKitTests/` 生产逻辑（仅发现敏感内容时做最小脱敏）；`scripts/build-app.sh` 保持可用。
- 不得改 GitHub 仓库可见性/设置/描述/权限，不得 merge PR，不得 push 或开 PR（除非任务明确授权）。
- 不确定时先读 `docs/pipeline.md` 与 `README.md`，保持改动最小、可复核、可回退。
