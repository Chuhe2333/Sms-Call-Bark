<div align="center">

<img src="assets/icon.png" alt="Sms & Call Bark" width="128" />

# Sms & Call Bark

**兼容 KernelSU / APatch / Magisk 的 Android 短信、来电与低电量 Bark 推送模块**

</div>

---

轻量级 Android Root 模块，兼容 **KernelSU / APatch / Magisk**，在后台实时监听设备收到的**短信**与**来电**并通过 [Bark](https://github.com/Finb/Bark) 推送至一个或多个设备。

## 目录

- [功能特性](#功能特性)
- [推送格式](#推送格式)
- [安装与使用](#安装与使用)
- [WebUI 与配置文件](#webui-与配置文件)
- [兼容性说明](#兼容性说明)
- [目录结构](#目录结构)
- [故障排查](#故障排查)

---

## 功能特性

- **零外部二进制依赖**：直接调用 Root 环境内置 BusyBox（自动适配 KernelSU / APatch / Magisk）与 Android 原生 `content`、`dumpsys` 命令；若设备存在 `curl` 则自动优先使用并带 5 次自动重试机制。
- **实时短信转发**：
  - 使用 `inotifyd` 监听短信数据库写入事件实现秒级触发，配合定时轮询兜底。
  - 断网推送失败时不推进已读进度，网络恢复后自动补发；首次安装自动跳过历史短信，避免刷屏。
  - 按列读取短信内容并做严格 JSON 转义，完整支持多行文本、引号、反斜杠与特殊字符。
- **实时来电转发**：
  - 每 2 秒监听 `dumpsys telephony.registry`，来电响铃瞬间即可触发推送。
  - 结合 `call_log` 自动补漏瞬间挂断的未接来电（90 秒内同号码自动去重）。
  - 来电推送自动附加 `"call": 1`，触发 Bark 持续响铃提醒。
- **低电量提醒（30% / 20% / 10%）**：
  - 放电时电量跌至 30%、20%、10% 各触发一次 Bark `电量提醒`（充电中不触发，充电或电量回升后自动重置对应档位，避免波动重复刷屏）。
- **极简 WebUI**：
  - 在模块管理器中打开 WebUI，支持配置**自定义服务器**（留空使用默认 `https://api.day.app`）与 `Device Keys`（一行一个 Key），保存后立即热生效，无需重启设备。
  - 自适应系统浅色 / 深色模式。
- **持久化配置**：
  - 配置与运行状态均保存在 `/data/adb/sms_call_bark/`，模块升级重刷不会覆盖已有配置。

---

## 推送格式

模块通过 `POST https://api.day.app/push`（可在 `config.sh` 中修改为自建 Bark 服务地址）发送 JSON 请求：

### 短信通知

```json
{
  "device_keys": ["key1", "key2"],
  "title": "短信通知",
  "body": "发件人: 10086\n内容: 短信正文内容\n时间: 2026-12-20 18:00:00\n卡槽: China Telecom",
  "level": "timeSensitive"
}
```

### 来电通知

```json
{
  "device_keys": ["key1", "key2"],
  "title": "来电通知",
  "body": "来电号码: 13800138000\n状态: 来电响铃 (SIM1)\n时间: 2026-12-20 18:00:00",
  "level": "timeSensitive",
  "call": 1
}
```

### 电量提醒

```json
{
  "device_keys": ["key1", "key2"],
  "title": "电量提醒",
  "body": "当前电量: 20%",
  "level": "timeSensitive"
}
```

---

## 安装与使用

1. 前往本仓库 [Releases](https://github.com/Chuhe2333/Sms-Call-Bark/releases) 页面下载最新的 `Sms-Call-Bark.zip`。
2. 在 **KernelSU Manager** / **APatch** / **Magisk** 中刷入模块 ZIP 并重启设备。
3. 重启后在模块列表中点击 **Sms & Call Bark** 的 **WebUI** 按钮，填入你的 Bark `Device Keys`（每行一个）并点击 **保存配置**。
4. 可点击模块卡片的 **操作（Action）** 按钮，查看守护进程状态并发送一条测试短信通知。

### 本地打包（Windows）

```powershell
powershell -ExecutionPolicy Bypass -File .\build_zip.ps1
```

脚本会自动统一换行符为 Unix LF（无 BOM）并输出可刷入的 `Sms-Call-Bark.zip`。

---

## WebUI 与配置文件

所有持久化数据位于设备上的 `/data/adb/sms_call_bark/`：

| 文件路径 | 说明 |
| :--- | :--- |
| `/data/adb/sms_call_bark/server_url.txt` | 自定义 Bark 服务器地址（通过 WebUI 配置，留空表示默认服务器） |
| `/data/adb/sms_call_bark/device_keys.txt` | Bark 设备密钥列表，一行一个（推荐通过 WebUI 编辑，修改立即生效） |
| `/data/adb/sms_call_bark/config.sh` | Bark 接口地址、推送级别、轮询间隔、超时与日志上限配置 |
| `/data/adb/sms_call_bark/service.log` | 模块运行与转发日志（自动保留最近 500 行） |
| `/data/adb/sms_call_bark/last_sms_id` | 已转发的最大短信 `_id` |
| `/data/adb/sms_call_bark/last_call_id` | 已检查的最大通话记录 `_id` |

### `config.sh` 默认参数

```sh
BARK_URL="https://api.day.app/push"
BARK_LEVEL="timeSensitive"
POLL_INTERVAL="15"
CALL_POLL_INTERVAL="2"
USE_INOTIFY="1"
HTTP_TIMEOUT="15"
BATTERY_THRESHOLDS="30 20 10"
LOG_MAX_LINES="500"
```

---

## 兼容性说明

- **Root 框架**：KernelSU、APatch、Magisk（自动按 `$KSU` / `$APATCH` / Magisk 路径查找 BusyBox，并带可执行文件兜底检测）。
- **Android 版本**：已在 Android 13（API 33 / `arm64-v8a`）真机实测通过，理论上支持 Android 10+。
- **卸载清理**：卸载模块后，`uninstall.sh` 会自动停止守护进程并清理 `/data/adb/sms_call_bark/`。

---

## 目录结构

```text
├── module/
│   ├── module.prop           # 模块元数据（作者：Chuhe）
│   ├── customize.sh          # 安装脚本（初始化配置与权限）
│   ├── service.sh            # 开机自启脚本
│   ├── sms_forwarder.sh      # 短信与来电监听守护进程
│   ├── inotify_handler.sh    # 短信数据库写入事件回调
│   ├── send_bark.sh          # Bark HTTPS JSON 推送脚本
│   ├── action.sh             # 模块 Action 按钮测试与状态脚本
│   ├── uninstall.sh          # 卸载清理脚本
│   ├── config.sh             # 默认运行参数模板
│   ├── device_keys.txt       # 默认 device_keys 模板
│   └── webroot/index.html    # WebUI（仅配置 device_keys）
├── build_zip.ps1             # Windows PowerShell 本地打包脚本
└── .github/workflows/release.yml
```

---

## 故障排查

- **查看运行日志**：
  ```sh
  su -c 'cat /data/adb/sms_call_bark/service.log'
  ```
- **检查守护进程**：
  ```sh
  su -c 'ps -ef | grep -E "sms_forwarder|inotifyd" | grep -v grep'
  ```
- **手动触发一次测试推送**：
  ```sh
  su -c 'sh /data/adb/modules/sms_call_bark/action.sh'
  ```

---

## 作者

**Chuhe**
