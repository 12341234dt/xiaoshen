# 小深 DeepMate

一个自己写的 iOS AI 助手（SwiftUI），能装到 iPhone / iPad 上，填自己的 API，跟 DeepSeek 或豆包对话，并且带一套"能动手"的工具。

---

## 先看这三条（很重要）

**1. 我这边是 Windows，没法直接给你一个能装的 .ipa**

编译 iOS 必须有 macOS + Xcode。所以我给的是：**完整可编译的 Xcode 工程 + 一条 GitHub Actions 流水线**。你在 GitHub 网页上点一下，它会在苹果的机器上把 .ipa 编译好给你下载。全程不需要你自己有 Mac。

**2. 你提的"用漏洞读手机全部内容 / 卸载 App / 改本机名称"，普通 App 做不到**

这不是我偷懒，是 iOS 的规则。原因逐条写在下面「做不到的部分」里。我只能把系统允许 App 做的事做到位。

**3. 屏幕共享按你说的去掉了**

---

## 已经实现的功能

| 功能 | 怎么实现的 |
|---|---|
| 跟 DeepSeek 对话 | OpenAI 兼容接口 + SSE 流式输出，边生成边显示 |
| 跟豆包（火山方舟）对话 | 同一个客户端，换 Base URL 和模型即可 |
| 填自己的 API Key | 设置页粘贴，存进系统钥匙串（Keychain），不写进代码 |
| 像豆包一样聊天 | 气泡对话界面、流式打字、多轮上下文、语音输入、语音朗读 |
| "Harness 版"能看手机 | 用 function calling 做成 Agent：模型自己决定调哪个工具，工具在本机执行后把结果回给模型 |
| 看设备信息 | 机型、系统版本、电量、剩余存储、屏幕尺寸 |
| 看通讯录 | 按姓名搜索联系人，返回号码 |
| 看相册 | 列出最近照片，可对指定照片做 OCR |
| 看日程 / 建提醒 | 读当天日历事件；在提醒事项里新建待办并设闹钟 |
| 剪贴板 | 读 / 写 |
| 打开 App | 微信、支付宝、抖音、B 站、淘宝、知乎、微博、QQ、设置、快捷指令 |
| 打电话 / 发短信 | 跳到系统拨号 / 信息界面并填好号码（iOS 不允许 App 直接拨出去） |
| 快捷指令 · 一键识图 | App Intents，把"识别图片文字"做成快捷指令动作，可挂到「轻点背面」或「操作按钮」 |
| 快捷指令 · 问小深 | 把一句话发给模型，直接把回答返回给快捷指令 |
| 图片识别 | 端侧 Vision OCR（不联网）+ 可选把原图发给视觉模型 |

### 关于"DeepSeek 的 Harness 版本"

我理解你说的是**带工具调用能力的 Agent 模式**（不只是聊天，而是能自己决定"我现在该去看相册还是看通讯录"）。这个版本里就是用 `tools` + `tool_calls` 实现的：模型返回要调用的工具名和参数，App 在本机执行，再把结果作为 `tool` 消息喂回去，最多循环 6 轮。

注意：DeepSeek 的 `deepseek-chat` 支持工具调用，`deepseek-reasoner` 不支持，选模型时别选错。

---

## 做不到的部分（以及为什么）

| 你想要的 | 结论 | 原因 |
|---|---|---|
| 卸载其他 App | ❌ | 沙盒 App 没有删除其他 App 的权限。只有 MDM 监管设备、越狱、或用私有 entitlement 签名才行。 |
| 改"本机名称" | ❌ | iOS 16 起 `UIDevice.name` 对普通 App 只返回 "iPhone"/"iPad"，写也写不进去。改设备名是 MDM 的能力。 |
| 读别的 App 里的数据（微信聊天记录等） | ❌ | 每个 App 一个沙盒，互相隔离。跨沙盒读数据 = 越狱或系统漏洞。 |
| 后台截屏 / 监听屏幕 | ❌ | 系统级能力，普通 App 拿不到。屏幕录制只能走 ReplayKit 且必须用户主动触发。 |
| 通过 "GESTALT" 漏洞读手机 | ❌ | 那类工具本质是改 `mobilegestalt` 缓存里的机型标识来**伪装机型**（Cowabunga / Misaka 那一类），只能骗过系统对机型的判断，读不了数据、卸不了 App，而且只在特定老系统上有效、早就被苹果修了。它跟"AI 能看手机"没有关系。 |
| 后台常驻、随时被唤醒 | ⚠️ | 只能靠快捷指令 / Siri / 通知唤醒，不能像安卓那样常驻后台。 |

**为什么不能把漏洞打包进 IPA：** 就算把利用代码写进去，它也需要内核级的读写原语才能提权，而且依赖具体系统版本的偏移量；个人开发者证书签出来的 App 依然跑在沙盒里，签名本身也不会给它 root。所以这条路在工程上不成立，不是"藏起来不给你"。

---

## 目录结构

```
DeepMate/
├─ project.yml                  # XcodeGen 工程描述（生成 .xcodeproj）
├─ .github/workflows/
│  ├─ check.yml                 # 推代码就编译一次（只验证能不能过，不出 ipa）
│  └─ build-ipa.yml             # 手动触发才打包 ipa
├─ README.md
└─ App/
   ├─ DeepMateApp.swift         # 入口
   ├─ AppSettings.swift         # 服务商 / 模型 / 提示词 / Key / WDA 地址
   ├─ Keychain.swift            # 钥匙串封装
   ├─ ChatModels.swift          # 消息模型 + 图片压缩
   ├─ LLMClient.swift           # OpenAI 兼容客户端（流式 + 工具调用）
   ├─ ToolRegistry.swift        # 21 个工具的实现与 JSON Schema
   ├─ ChatStore.swift           # 对话状态机 + 工具循环 + 会话持久化
   ├─ ConversationStore.swift   # 多会话的模型与落盘
   ├─ MemoryStore.swift         # 长期记忆库（自动提炼 + 手动管理）
   ├─ WDAClient.swift           # 直连 WebDriverAgent，真正去点屏幕
   ├─ OCR.swift                 # Vision 端侧文字识别
   ├─ SpeechInput.swift         # 语音输入
   ├─ ChatView.swift            # 聊天界面
   ├─ ConversationsView.swift   # 会话列表 + 记忆库界面
   ├─ SettingsView.swift        # 设置界面
   ├─ ScanView.swift            # 识图界面
   └─ Intents.swift             # 快捷指令 / Siri
```

---

## 记忆 & 多会话（新）

**长期记忆**分三层：

1. 你在「记忆」页手动加，或者直接对小深说"记住我不吃香菜"，它会调 `remember` 工具自己写进去；
2. 每轮对话结束后，后台再让模型提炼 1–3 条稳定的用户信息（身份、偏好、习惯、正在做的事），去重后入库，可在设置里关掉；
3. 每次请求都会把「关于用户的长期记忆」拼进 system prompt，所以**换个对话也还记得你**。

全部存在本机 `UserDefaults`，不上传。条目可以临时停用（不删），也能一键清空。

**多会话**：左上角时钟图标是历史对话，右上角笔是新建。每个会话自动用第一句话做标题，可重命名、左滑删除，消息落盘到 `Documents/conversations.json`，重启 App 不丢。

---

## 让小深操控这台设备（WDA）

思路：**小深不需要 Appium**。WebDriverAgent 本身就是一个 W3C WebDriver 服务，小深直接跟它说 HTTP 就行。

```
小深（iPad 上） --HTTP--> WebDriverAgent:8100（同一台 iPad）--> XCTest --> 系统 UI
```

也可以反过来用：

```
小深（iPad 上） --HTTP--> 电脑上的 Appium:4723 --> 别的设备
```

### 一次性准备

1. 编译并签名安装 WebDriverAgentRunner（见仓库 `wda-build`，或自己用 Xcode / GitHub Actions 编）；
2. 在设备上打开它，屏幕出现 `ServerURLHere->http://192.168.x.x:8100<-ServerURLHere`；
3. 设置页 →「设备操控」→ 地址填 `http://127.0.0.1:8100`（同机）或 `http://电脑IP:4723`（跨机），点「检查连接」。

### 小深会用的工具

| 工具 | 作用 |
|---|---|
| `control_status` | 探测 WDA 是否在线、前台是哪个 App |
| `control_screen` | 读当前屏幕元素（文字、按钮、开关）和屏幕尺寸 |
| `control_tap_text` | 按文字点按，比如「设置」「Wi-Fi」「完成」 |
| `control_tap` | 按坐标点按 |
| `control_type` | 往输入框打字（可指定先点哪个框） |
| `control_swipe` | 滑动翻页 / 滚动 |
| `control_launch_app` | 按 bundle id 启动 App |
| `control_home` | 回主屏幕 |

典型过程：`control_status` 探活 → `control_screen` 看界面 → `control_tap_text "设置"` → `control_tap_text "Wi-Fi"`。关掉「允许小深操控设备」开关，这 8 个工具就不会被模型看到。

> 边界：XCUITest 只能操作**别的 App**，动不了它自己（WebDriverAgentRunner），系统级弹窗（授权、密码）也点不了。免费证书 7 天过期需重签。

---

## 方式 A：用 GitHub Actions 出 ipa（推荐，不需要 Mac）

1. 注册 / 登录 GitHub，新建一个仓库（**Private 也可以**，Actions 免费额度每月 2000 分钟，一次构建约 3 分钟，够用）。
2. 把 `DeepMate` 文件夹里的**全部内容**（包括 `.github` 这个隐藏文件夹）上传到仓库根目录。
   - 网页上传时如果 `.github` 传不上去，就在网页上手动新建文件 `.github/workflows/build-ipa.yml`，把内容粘进去。
3. 打开仓库的 **Actions** 标签 → 左侧选 **Build IPA** → 右侧 **Run workflow**。
4. 等 3~5 分钟，进入这次运行，页面底部 **Artifacts** 下载 `DeepMate-unsigned-ipa`。
5. 解压得到 `DeepMate-unsigned.ipa`。

> 这个 ipa 是**未签名**的。iOS 不允许装未签名应用，所以要下一步。

## 把它装到 iPhone / iPad 上（Windows 电脑）

### 方案 1：Sideloadly（免费，7 天有效）

1. 电脑装 **iTunes**（微软商店版）和 **Sideloadly**（sideloadly.io）。
2. 数据线连手机，手机上点「信任此电脑」。
3. 打开 Sideloadly，把 ipa 拖进去，Apple ID 填自己的，点 Start。
4. 手机上：设置 → 通用 → VPN与设备管理 → 信任你的开发者证书。
5. 免费 Apple ID 签的 App **7 天后过期**，过期重新签一次即可（聊天记录会保留在 App 内，但重签前建议别删 App）。

### 方案 2：AltStore（自动 7 天续签）

和 Sideloadly 同理，但可以在同一 Wi-Fi 下自动续签，适合长期用。

### 方案 3：TrollStore（永久，但限老系统）

只支持特定 iOS 版本（大约 14.0–15.4.1、16.0–16.6.1 等，具体看 TrollStore 官网的支持列表）。支持的话可以直接装未签名 ipa，永久有效、不掉签。

### 方案 4：有 Mac 的话

```bash
brew install xcodegen
cd DeepMate
xcodegen generate
open DeepMate.xcodeproj
```

然后在 Xcode 里选自己的 Team（免费 Apple ID 也行），连上手机直接 Run。

> 想上架 App Store 需要 99 美元/年的开发者账号，而且这类"能读通讯录/相册"的 App 审核会问用途，自己用没必要上架。

---

## 配置 API

打开 App 会自动弹设置页。

### DeepSeek

| 项 | 值 |
|---|---|
| Base URL | `https://api.deepseek.com` |
| 模型 | `deepseek-flash`（= V4.1 Flash，能读图、1M 上下文）；复杂任务用 `deepseek-v4-pro` |
| API Key | 到 platform.deepseek.com → API keys 创建，`sk-` 开头 |
| 图片 | 选 `deepseek-flash` 就可以打开「把图片一起发给模型」；`deepseek-v4-pro` 是纯文本，别开 |

### 豆包（火山方舟）

| 项 | 值 |
|---|---|
| Base URL | `https://ark.cn-beijing.volces.com/api/v3` |
| 模型 | 填你的**推理接入点 ID**（`ep-xxxxxxxx`）或模型 ID，例如 `doubao-seed-1-6-250615` |
| API Key | console.volcengine.com → 方舟 → API Key |
| 图片 | 想让模型"看懂画面"而不只是读文字，就打开开关，并把模型换成视觉模型，例如 `doubao-1-5-vision-pro-32k-250115` |

填完点「测试连接」，返回"正常"就通了。

### 选模型 & 思考深度

设置页的「模型」分区里有两项：

- **预设 / 模型名**：下拉里是当前服务商的常用模型，也可以直接在「模型名」里手填任意名字，填什么就发什么。
  - DeepSeek：`deepseek-flash`（V4.1 Flash，多模态、1M 上下文、便宜快）、`deepseek-v4-pro`（旗舰，1M，纯文本）、`deepseek-v4-flash`（旧名，已路由到 V4.1 Flash）。`deepseek-chat` 和 `deepseek-reasoner` 这两个老别名 2026-07-24 已停用，只留着兼容老账号。
- **思考深度**：默认 / 关闭 / 高 / 最高，对应两种参数组合。
  - 关闭 → `thinking: {type: "disabled"}`，回答快，适合闲聊和简单操作
  - 高 → `thinking: {type: "enabled"}` + `reasoning_effort: "high"`
  - 最高 → 同上，`reasoning_effort: "max"`
  - 默认 → 一个参数都不发，用服务端自己的默认值
  - 说明：DeepSeek 那边 `low` / `medium` 会被映射成 `high`，所以这里只给三档有效深度。开启思考后 `temperature` / `top_p` 会失效（不报错）。

聊天页顶部也有同样的两个快捷菜单，不用每次跳进设置。

### 用别的模型（自定义接口）

服务商选「其他（自己填网址）」，然后填三样东西：

| 项 | 说明 |
|---|---|
| Base URL | 任何 OpenAI 兼容地址，结尾自动补 `/chat/completions`，例如 `https://openrouter.ai/api/v1`、`https://api.siliconflow.cn/v1`、自建网关 |
| 模型名 | 那边怎么写就怎么填，比如 `qwen3-max`、`gpt-5`、`gemini-3-pro` |
| API Key | 存钥匙串，和其他两家分开存 |

自定义接口默认不带思考参数（思考深度选「默认」最稳），如果对方也吃 `reasoning_effort`，手选「高 / 最高」就会带上。

---

## 快捷指令：点一下就能识图

1. 装好 App 后打开系统「快捷指令」。
2. 新建快捷指令 → 搜索「小深」，能看到两个动作：
   - **识别图片文字**（输入图片，输出文字，纯本机、不联网）
   - **问小深**（输入一句话，输出回答）
3. 做一个"一键识图"：
   `选择照片` → `识别图片文字` → `拷贝到剪贴板`（或 `朗读文本` / `添加到备忘录`）
4. 想真正做到"点一下"：
   - 设置 → 辅助功能 → 触控 → **轻点背面** → 轻点两下 → 选这个快捷指令
   - 或者 iPhone 15 Pro 以上：设置 → 操作按钮 → 选「快捷指令」
5. 也可以对 Siri 说："用小深识别图片"。

---

## 安全说明

- API Key 只存在 **Keychain**，不写进源码、不写进 UserDefaults、不会随工程上传。**不要把 Key 提交到 GitHub**。
- 通讯录、相册、日历数据都是**用到才读**，读完即用即弃，App 不做本地数据库存储。
- 识别图片文字用的是系统 Vision 框架，**完全离线**。只有你打开「把图片一起发给模型」时，图片才会发给对应服务商。
- 每次调用工具都会在对话里留下痕迹，你能看到它到底读取了什么。

---

## 常见问题

**装完打开就闪退？**
证书没签好，或者描述文件和 Bundle ID 不匹配。重新用 Sideloadly 签一次，Bundle ID 保持 `com.deepmate.app`。

**打开就弹设置页？**
正常，第一次要先填 Key。

**模型说"我没有工具"或答非所问？**
确认模型是 `deepseek-chat`（不是 `deepseek-reasoner`），并且 Base URL 没有多写 `/v1` 之类。

**工具调用报"权限被拒绝"？**
去 设置 → 小深 → 打开对应的通讯录 / 照片 / 日历 / 提醒事项开关。

**"打开微信"打不开？**
需要在 `project.yml` 的 `LSApplicationQueriesSchemes` 里登记对应 scheme（已经预置了常见的几个），改完要重新构建。

**能改成自己的名字和图标吗？**
改 `project.yml` 里的 `CFBundleDisplayName`、`PRODUCT_BUNDLE_IDENTIFIER`，再往 `App` 目录里放一个 `Assets.xcassets` 加 AppIcon 就行。

---

## 一句话总结

聊天、识图、看设备、查通讯录、读日程、建提醒、开 App、拨号、语音 —— 这些都能用，全在自己手机上跑。
卸载别人的 App、改设备名、读别的 App 数据、用漏洞提权 —— 这些 iOS 不给，写进 IPA 也跑不起来。
