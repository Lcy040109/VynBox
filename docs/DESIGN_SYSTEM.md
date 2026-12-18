# VynBox UI Design System（继承 Bettbox v1.20.4 + 局部原创与跨平台主题规范）

> **定位声明**：VynBox 明确承认并致谢上游 `appshubcc/Bettbox` 的成熟界面架构与个性化体系，在此基础上保留全部既有功能，加入 VynBox 局部品牌辨识度、7 套官方预设主题与跨平台统一主题格式（`vynbox.theme.v1`），并同步复刻至 OpenWrt 轻量化 Web UI（零 Node.js / 零 Flutter / 零 CDN）。

---

## 1. 颜色与中性表面体系（来源：`lib/common/color.dart`）

- **中性表面降饱和（`toNeutralSurfaces()`）**：
  - 浅色纸面 `surface` / `surfaceBright` 色度上限 `chroma <= 1.5`，容器层级色度上限 `3.0`，分割线 `outlineVariant` 上限 `4.0`；
  - 浅色页面背景 `pageColor` = `surfaceContainer`（`#f1f3f5`），卡片背景 `cardColor` = `lerp(surface, surfaceContainerLowest, 0.5)`（`#fcfcfd`）；
  - 深色页面背景 `pageColor` = `surface`（`#121316`），卡片背景 `cardColor` = `surfaceContainerHigh`（`#1f2127`）；
- **状态透明度阶梯（`ColorExtension`）**：`opacity80 (0.80)`、`opacity60 (0.60)`、`opacity38 (0.38)`、`opacity15 (0.15)`、`opacity12 (0.12)`、`opacity10 (0.06)`；
- **主题强调色（支持自定义切换）**：默认中性科技蓝 / 灵枢青 / 曜石黑 / 靛紫 / 琥珀，严格通过 CSS 变量 `--vx-primary` 与 `--vx-primary-container` 驱动，同时支持浅色、深色与跟随系统。

---

## 2. 圆角与形状规范（来源：`lib/widgets/card.dart`, `lib/common/theme.dart`, `lib/widgets/list.dart`）

| 组件 | Flutter 源码值 | Web CSS Token |
| :--- | :--- | :--- |
| 仪表盘 / 主卡片（`CommonCard`） | `24px`（`RoundedSuperellipseBorder`） | `--vx-radius-card: 24px` |
| 浮动操作按钮（`FloatingActionButton`） | `20px` | `--vx-radius-fab: 20px` |
| 分组容器（`SectionContainer` / `generateSectionV2`） | `18px` | `--vx-radius-section: 18px` |
| 按钮 / 输入框 / 胶囊标签 | `14px` / `12px` / `999px` | `--vx-radius-control: 14px`, `--vx-radius-pill: 999px` |

---

## 3. 阴影层级（来源：`lib/widgets/card.dart` L81-108）

- **浅色主卡片阴影（`_lightShadows`）**：
  `0 0.5px 0 rgba(0,0,0,0.05), 0 2px 4px rgba(0,0,0,0.04), 0 10px 26px -6px rgba(0,0,0,0.08)`
- **深色主卡片阴影（`_darkShadows`）**：
  `0 1px 0 rgba(0,0,0,0.50), 0 8px 22px -6px rgba(0,0,0,0.50)`
- **轻量卡片阴影（`_lightSubtleShadows` / `_darkSubtleShadows`）**：
  浅色 `0 1.5px 3px rgba(0,0,0,0.055)`；深色 `0 1.5px 3.5px rgba(0,0,0,0.19)`
- **低资源模式**：可通过开关关闭所有 `box-shadow` 与 `backdrop-filter`，零重绘负担。

---

## 4. 动效与按压物理（来源：`lib/widgets/card.dart` L310-318）

- **交互卡片按压缩放（`_CardPressScale`）**：
  - 按下：`transform: scale(0.98)`，`100ms ease-out`
  - 抬起回弹：`transform: scale(1.0)`，`260ms cubic-bezier(0.34, 1.56, 0.64, 1)`（对应 `Curves.easeOutBack`）
- **交互悬停混合**：悬停叠加 `3%` 主色，按压叠加 `7%` 主色，选中态叠加 `1px` 主色内描边；
- **尊重 `prefers-reduced-motion` 及低资源动画开关**。

---

## 5. 排版与数字规范（来源：`lib/views/dashboard/widgets/start_button.dart`, `network_speed.dart`）

- 所有速率、运行时长、流量、延迟、内存数字强制启用等宽数字 `font-variant-numeric: tabular-nums`（对应 Flutter `FontFeature.tabularFigures()`），避免每秒刷新时数字抖动；
- 卡片头 `InfoHeader`：图标（`18–20px`，`onSurfaceVariant`）+ `8px` 间距 + `13px / 500` 标题；
- 主指标值：`22px / 600`，`line-height: 1.1`；单位与副标签：`12px`，`onSurfaceVariant`。

---

## 6. 响应式导航布局（来源：`lib/common/navigation.dart`）

- **桌面浏览器（`>= 860px`）**：左侧固定导航栏（`220px`，含 VynBox 品牌头 + 首页 / 代理 / 配置 / 连接 / 内核管理 / 更多），右侧主内容区（最大宽度 `1120px` 自适应卡片网格）；
- **手机浏览器（`< 860px`）**：底部固定悬浮胶囊导航栏（首页 / 代理 / 配置 / 内核 / 更多），大触控热区、零横向滚动条，与 Android 端 Bettbox 手感一致。
