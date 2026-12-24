# legado.koplugin

[![License](https://img.shields.io/badge/License-CC_BY--NC_3.0-lightgrey.svg)](https://creativecommons.org/licenses/by-nc/3.0/)
[![KOReader Version](https://img.shields.io/badge/KOReader-v2024.11+-green.svg)](https://github.com/koreader/koreader)
[![Plugin Version](https://img.shields.io/badge/Version-v1.1.5-blue.svg)](https://github.com/pengcw/legado.koplugin/releases)
[![Rust FFI Core](https://img.shields.io/badge/Rust_FFI-ABI_v2-orange.svg)](https://github.com/pengcw/legado.koplugin)

> 一个专为 **KOReader** 深度定制的 **Legado（开源阅读 3.0）** 全功能生态插件。\
> 采用**云端/本地双核引擎架构**，支持手机 APP、reader3/reader-rust、轻阅读 (QRead) 及 **Rust 原生离线解析**。\
> 针对墨水屏（Kindle、Kobo、文石 BOOX 等受限设备）进行了极端性能与功耗优化，首创**千章虚拟骨架 EPUB 原地热重载**，彻底消除翻页黑闪与卡顿，带来媲美甚至超越原生排版的极致网文与漫画阅读体验。

---

<p align="center">
  <img src="./assets/demo.gif" alt="demo" style="max-width:40%; height:auto;">
</p>

---

## 🌟 核心新特性概览 (Key Highlights)

### 📖 1. 虚拟骨架 EPUB 原地热重载 (Virtual Skeleton EPUB & In-place Reload)
- **千章瞬时骨架**：打开书籍时 <200ms 内瞬间生成标准 EPUB 2.0 骨架（含千章完整 TOC 目录树与轻量占位符）。
- **纯内存增量注水**：后台下载章节后，通过内存流批量注入 XHTML 正文，减少 80% 磁盘 I/O 与 Flash 磨损。
- **C++ 引擎原地重载**：直接调用 CoolReader（crengine）原地重载 DOM 树，**静音屏蔽进度条闪烁**，基于 XPointer 实现 **0 漂移视口锁定**，彻底告别切章黑闪与 ReaderUI 重绘卡顿。
- **双阅读模式自由切换**：
  - **整本阅读（推荐）**：全书在单一骨架 EPUB 中连续阅读，自动跨章预读、原地注水、丝滑无感。
  - **分章阅读（兼容）**：单章独立渲染，保留针对极老旧设备的极简资源占用。

### ⚡ 2. 本地极速解析引擎 (Rust Native FFI Core)
- **纯脱机离线解析**：内置高性能 Rust 动态链接库 `libreader_parser.so`（QuickJS + Jsoup + JavaString + Hutool 等兼容层），**无需依赖手机开启 Web 服务或远程服务器**，即可在 KOReader 本地直接执行书源规则。
- **交互式书源调试器 (Source Debugger)**：内置可视化单步调试工具，可直观测试搜索、书籍详情、目录解析与正文提取各阶段运行结果。
- **书源登录与鉴权**：支持需要账号密码或 Cookie 鉴权的书源，提供 UI 登录弹窗与会话状态隔离持久化。
- **扩展在线自愈与检查**：自动检测 Native 扩展兼容性与 ABI 版本，支持在插件设置中一键在线下载、安装与修复。

### 🎨 3. 流式漫画阅读器 2.0 (StreamImageView)
- **免缓存 / 离线全本双模式**：支持直接内存流式拉取（不占磁盘空间，阅读完毕即释放）与离线下载全本 CBZ。
- **96×96 稀疏网格白边智能裁剪**：自动识别扫描件四周留白，最大化利用墨水屏显示面积。
- **专业漫画排版**：支持日漫从右至左（RTL）阅读方向、双页横屏智能无缝拼接。
- **内存防 OOM 保护**：原始压缩字节降维存储 + 局部渲染缓冲池，保障低内存设备永不闪退。

### 💬 4. 正文段评与读者互动 (Reader Reviews)
- **段评徽标即时渲染**：正文段落末尾自动显示上标评语数（如 `¹²`），点击或长按即可弹出段评浏览窗口。
- **CSS 自由微调**：支持通过自定义样式表独立控制段评徽标的字号、字体颜色与上下标位置。

### 🧹 5. 替换净化与正文清洗 (Purification & Text Transform)
- **三大方言全兼容**：统一适配 Android Legado、Reader3 与 QRead 的文本替换规则语法。
- **智能净化**：支持单书适用规则实时过滤与查看、全局规则维护，强力过滤正文插播广告与引流字符。

### 🌐 6. 多端后端统一服务管理器 (WebConfigManager)
- **多协议全覆盖**：无缝对接手机阅读 3.0 APP、reader-server、reader-rust 及轻阅读 (QRead)。
- **智能路径前缀补全**：选择对应服务类型时**自动补全** `/reader3` 或 `/api/5`，免去手动输入烦恼。
- **多配置管理**：支持保存多套服务端配置，星标当前服务器，支持长按快速切换。

### 📂 7. 树状层级分卷目录与跨卷体验 (Hierarchical TOC)
- **自动识别卷名节点 (`isVolume`)**：树状层级缩进显示，支持一键全部展开/折叠。
- **跨卷连续阅读**：骨架 EPUB 彻底剔除卷扉页干扰，实现 1:1 TOC 目录精准对齐与连续无缝跨卷翻页。
- **全要素状态标记**：目录列表直观展示“当前书签 📌”、“已读完 ✔️”、“已下载缓存 ⬇️”。
- **排序切换**：支持目录正序（ASC）与倒序（DESC）一键切换。

### 💾 8. 可视化缓存与全格式导出 (BookCacheMgr & Export)
- **可视化缓存看板**：直观查看每本书籍的已缓存章数、总体积与磁盘占用，支持单书/整本批量管理。
- **SQLite 在线压缩 (VACUUM)**：随时压缩数据库释放空间，清晰呈现压缩前后体积。
- **全格式通用导出**：小说支持一键导出为标准 **EPUB**，漫画支持一键打包为含 `ComicInfo.xml` 的标准 **CBZ**。

### 🚀 9. 插件与核心引擎 OTA 在线更新
- **内置镜像加速**：集成国内高质量镜像代理通道，自动测速与失败无感切换。
- **一键在线热升级**：在插件菜单中一键检查 GitHub 最新发布，自动下载更新插件源码与 Native 解析动态库。

---

## 🛠️ 安装方法

### 1. 系统要求
- **KOReader 版本**：必须为 **v2024.11 或更高版本**（低版本会受限于事件分发与 FFI 接口导致无法运行）。

### 2. 插件安装
1. 前往 [Release 发布页](https://github.com/pengcw/legado.koplugin/releases/) 下载最新的插件包 `legado.koplugin.zip`。
2. 将解压出的 `legado.koplugin` 文件夹放置在设备的 KOReader 插件目录中：
   - Kindle / Kobo / Linux：`koreader/plugins/legado.koplugin`
   - Android：`Android/data/org.koreader.launcher/files/plugins/legado.koplugin`
3. 重启 KOReader。

### 3. 入口位置
- **文件管理器主界面**：点击顶部菜单 🔍 `搜索` → 即可找到 `Legado` 插件主菜单。
- **阅读界面**：在阅读 Legado 书籍时，顶部下拉菜单包含 `Legado 选项`，且系统的 `目录 (TOC)` 按钮会自动接管为 Legado 目录。

---

## ⚙️ 快速配置与服务连接

进入顶部菜单 `Legado > 设置 > 服务设置`：

### 方案 A：手机阅读 APP 局域网服务
1. 打开手机上的“开源阅读 3.0” APP，进入底部 `我的 > Web 服务`，开启服务。
2. 在 KOReader 中点击 `新增配置`，选择 **手机阅读**。
3. 输入手机显示的 Web 服务地址（例如 `http://192.168.1.8:1122`），保存并切换。

### 方案 B：自建 Reader3 / reader-rust 服务
1. 在 KOReader 中点击 `新增配置`，选择 **Reader3/Rust 服务**。
2. 输入服务器基础地址（例如 `http://192.168.1.100:8080`，**无需手动追加 `/reader3`，插件会自动适配**）。
3. 如有配置鉴权，填入用户名与口令。

### 方案 C：轻阅读 (QRead) 服务
1. 在 KOReader 中点击 `新增配置`，选择 **轻阅读服务**。
2. 输入基础地址（例如 `http://192.168.1.100:8080`，**无需手动追加 `/api/5`，插件会自动适配**）。
3. 填入对应的用户名与口令。

### 方案 D：本地离线解析模式 (无需手机与服务器)
1. 确保安装了 Native 解析库：进入 `Legado > 设置 > 本地解析 > 检查/修复扩展`，插件会自动在线下载并校验匹配机型的 `libreader_parser.so`。
2. 进入 `书源设置`，即可直接在本地管理、导入书源规则，并通过 `书源调试` 验证书源有效性。

---

## 🎮 手势与快捷动作 (Key & Gesture Bindings)

可在 KOReader 的 `设置 > 点击与手势 > 手势管理器` 中为以下动作绑定手势或硬件按键：

| 动作标识 (Action ID) | 动作名称 | 适用上下文 | 推荐操作 |
| :--- | :--- | :--- | :--- |
| `show_legado_libraryview` | **Legado：书架** | 全局 (General) | 文件管理器长按右下角 / 自定义快捷键 |
| `return_legado_chapterlisting` | **Legado：返回目录** | 阅读界面 (Reader) | 阅读界面长按右下角 |
| `show_legado_search` | **Legado：以书籍信息搜索** | 阅读界面 (Reader) | 阅读界面长按搜索同名/同作者书 |
| `refresh_legado_chapter` | **Legado：强制刷新章节** | 阅读界面 (Reader) | 内容有误时一键重新下载并刷新当前章 |

### 常见操作手势
- **书架与目录列表**：支持**下拉手势**或按 **Home / F5 键**刷新。
- **书籍卡片**：
  - 点击左侧/书名：进入目录或继续阅读；
  - 点击右侧 `⋮` 图标或长按：唤起书籍详情菜单（置顶、导出、同步至本地书库、删除）。
- **目录项**：
  - 点击普通章节：打开阅读；
  - 点击分卷节点：展开 / 折叠该卷；
  - 长按章节：唤出单章操作（标记已读/未读、下载/刷新本章、向后连续缓存、上传进度）。

---

## 📱 设备兼容性

本插件针对常见墨水屏底层与操作系统进行了深度适配与全量自动化回归测试：

- **Kindle 全系列**：K3、K4、K5、Touch、Paperwhite (PW1~5)、Voyage、Oasis (1~3)、Scribe
- **Kobo 全系列**：Touch、Glo、Aura、Clara (HD/2E)、Libra (H2O/2)、Forma、Sage、Elipsa
- **Android 墨水屏设备**：文石 BOOX 全系、汉王、墨案、小米多看、海信双屏/阅读手机（已实现 Android 私有目录具名 IPC 与 JNI 沙箱防护）
- **Linux / 桌面环境**：Ubuntu、Debian、Arch 等原生 KOReader 平台

---

## ❓ 常见问题排查 (FAQ)

<details>
<summary><b>1. 插件安装后找不到入口或提示“Koreader 版本低”？</b></summary>

- 本插件最低要求为 **KOReader v2024.11+**。若版本过低，插件主菜单会提示 `(Koreader 版本低，建议升级)` 且无法正常进入。请更新 KOReader 至最新稳定版或每日构建版。
- 确保处于 **文件管理器** 界面，点击顶部菜单 🔍 **搜索**，即可看到 `Legado` 菜单。
</details>

<details>
<summary><b>2. 什么是“整本阅读”与“分章阅读”？应该选哪个？</b></summary>

- **整本阅读（推荐，默认新架构）**：基于虚拟骨架 EPUB，全书各章节合并在同一本虚拟 EPUB 中无感连贯翻页，后台自动向后预载与原地增量注水。没有任何切章黑闪，体验与阅读标准本地电子书完全一致。
- **分章阅读（兼容模式）**：每一章作为独立临时文件加载，翻到章末时切换文档。推荐仅在极端老旧或内存特别紧缺的设备遇到故障时切回。
- 切换路径：顶部菜单 `Legado > 设置 > 阅读方式`。
</details>

<details>
<summary><b>3. 填写服务器地址后提示连接超时或无法加载书架？</b></summary>

- 检查设备与手机/服务器是否处于**同一局域网**，且路由器未开启 AP 隔离。
- 检查服务类型是否选对（手机阅读 / Reader3 / 轻阅读），**不要**重复在 URL 后手工追加 `/reader3` 或 `/api/5`。
- 在设备浏览器中直接访问服务测试地址（例如 `http://192.168.1.8:1122/test`），确认是否显示 `web/test`。
</details>

<details>
<summary><b>4. 如何使用本地离线解析，如何修复扩展库？</b></summary>

- 进入 `Legado > 设置 > 本地解析 > 检查/修复扩展`，插件会自动检测并下载安装对应 CPU 架构的 `libreader_parser.so`。
- 安装成功后，书架标题将显示为 `书架 (本地)`，可在 `书源设置` 中导入和管理书源，脱离服务端独立离线阅读。
</details>

<details>
<summary><b>5. 阅读进度是如何同步的？</b></summary>

- **自动同步**：在 `Legado > 设置` 中打开 **自动上传进度**，阅读翻页时会在后台自动将进度提交至服务端。
- **即时上传**：在阅读界面呼出顶部菜单，点击 `Legado 选项 > 立即上传进度`。
- **拉取远程进度**：在书籍目录界面左上角菜单中点击 `拉取进度`。
</details>

<details>
<summary><b>6. 如何管理、清理磁盘缓存与压缩数据库？</b></summary>

- **查看与清理书籍缓存**：进入 `Legado > 缓存管理 > 书籍缓存`，直观查看所有已下载书籍的缓存章节数与文件体积，可针对单本书或全部执行清理。
- **数据库压缩瘦身**：进入 `Legado > 设置 > 清理与维护 > 压缩数据库`，一键运行 SQLite `VACUUM` 整理数据库碎片并直观反馈缩减体积。
</details>

<details>
<summary><b>7. 漫画阅读体验如何优化（免缓存与白边裁剪）？</b></summary>

- **切换免缓存**：在漫画书籍目录左上角菜单或阅读界面的 `Legado 选项` 中，勾选 **漫画免缓存**。免缓存模式通过内存流式加载图片，不占用设备存储空间。
- **白边裁剪与方向**：流式漫画阅读器已内置 96×96 稀疏网格自动白边切除，并支持日漫 RTL 翻页与横屏双页智能拼合。
</details>

<details>
<summary><b>8. 如何开启或自定义段评与用户样式？</b></summary>

- **书评查看**：`Legado > 插件设置 > 阅读设置 > 书评设置 > 开启` 默认勾选。点击正文里的评论入口即可打开书评弹窗；「上一条／下一条」按同章入口切换。需要可用的本地解析扩展，但不一定需要书评适配器：无适配器时，扩展尝试渲染评论网页，由同一个 KOReader 弹窗显示静态快照。Kindle 不依赖外部浏览器；快照不能继续执行网页脚本或操作登录表单。
- **自定义样式**：确保已启用 KOReader 自带的“文本编辑器”插件；进入 `Legado > 设置 > 阅读设置 > 书评设置 > 自定义样式` 即可直接编辑 CSS 规则，随后在阅读界面进入 `样式微调 > 用户样式微调 > Legado 自定义` 启用。
</details>

---

## 📚 架构设计与技术文档 (Documentation Index)

本项目沉淀了详尽的底层架构规范与设计考量，开发者与高阶用户可查阅 [`docs/`](./docs/INDEX.md)：

- [总体分层架构与系统文件分布](./docs/Architecture.md)
- [虚拟骨架 EPUB 与 CoolReader 原地热重载架构](./docs/Virtual_Skeleton_Epub_And_Inplace_Reload_Design.md)
- [Rust FFI 极速执行引擎架构与 QuickJS 扩展](./docs/Rust_FFI_Architecture.md)
- [QueueV2 统一异步任务调度与多进程流式通信机制](./docs/QueueV2_Design_And_Specification.md)
- [流式漫画架构演进与 OPDSForComic 整合方案](./docs/StreamImageView_Evolution_And_OPDSForComic_Integration_Design.md)
- [BookInfoDB SQLite 数据库设计、Schema 与多进程并发安全](./docs/BookInfoDB_Design_And_Optimization.md)
- [全场景探针可观测性分析系统 (Probe Analyzer v3.0)](./docs/Probe_Observability_And_Analysis_Guide.md)

---

## 🔗 相关项目与生态致敬

- [KOReader](https://github.com/koreader/koreader) - 优秀的跨平台电子书阅读引擎
- [开源阅读 (Legado)](https://github.com/gedoor/legado) - 强大的 Android 开源阅读工具
- [reader (hectorqin)](https://github.com/hectorqin/reader) - Legado 多平台服务端实现
- [reader-rust (givenge)](https://github.com/givenge/reader-rust) - 高性能 Rust 版 Legado 服务端
- [轻阅读 (read)](https://github.com/autobcb/read) - 现代化的轻量级阅读服务端
- [reader-next (Maple0517)](https://github.com/Maple0517/reader-next) - 新一代 Web 阅读服务端

---

## 📄 开源许可与声明

- 本项目基于 [Creative Commons Attribution-NonCommercial 3.0 (CC BY-NC 3.0)](https://creativecommons.org/licenses/by-nc/3.0/) 协议开源。
- **免责声明**：本插件仅为技术工具，不提供任何内容服务；书源及网络内容均由用户自行配置，如有侵权请联系相关源站或权利人。
