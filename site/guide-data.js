export const GALLERY_DATA = {
  desktop: [
    {
      id: 'styles',
      labelZh: '四套主页风格',
      labelEn: '4 Home Styles',
      items: [
        {
          id: 'landmark',
          nameZh: '城市地标全景',
          nameEn: 'Landmark Panorama',
          light: './shots/landmark-light.png',
          dark: './shots/landmark-dark.png',
          w: 1475,
          h: 925,
          altZh: 'VynBox v2.0 桌面端城市地标全景主页实拍',
          altEn: 'VynBox v2.0 Desktop Landmark Panorama home screenshot',
          captionZh: '根据真实出口地区与当前节点呈现 24 国矢量城市天际线，集成 Concord 五核能力条、实时延迟徽章、双曲线网速波形与出口 IP 隐私保护。',
          captionEn: 'Panoramic vector skyline across 24 countries/regions paired with active 5-core capabilities, live latency badge, dual-curve traffic beat chart, and egress IP privacy controls.',
          doc: './docs/#home-styles'
        },
        {
          id: 'classic',
          nameZh: '经典卡片',
          nameEn: 'Classic Cards',
          light: './shots/classic-light.png',
          dark: './shots/classic-dark.png',
          w: 1475,
          h: 925,
          altZh: 'VynBox v2.0 桌面端经典卡片网格主页实拍',
          altEn: 'VynBox v2.0 Desktop Classic Cards home screenshot',
          captionZh: '完整保留可拖拽排序、缩放尺寸与自由增删的模块化卡片网格，顶部新增实时五内核能力状态条。',
          captionEn: 'Preserves the modular editable card grid (drag, resize, add/remove tiles) enhanced with a live top 5-core capability strip.',
          doc: './docs/#home-styles'
        },
        {
          id: 'spotlight',
          nameZh: '沉浸聚光',
          nameEn: 'Spotlight Hero',
          light: './shots/spotlight-light.png',
          dark: './shots/spotlight-dark.png',
          w: 1475,
          h: 925,
          altZh: 'VynBox v2.0 桌面端沉浸聚光主页实拍',
          altEn: 'VynBox v2.0 Desktop Spotlight Hero home screenshot',
          captionZh: '居中环境光晕与立体电源棱镜主控，搭配等宽计时器与下方圆角遥测主舱，聚焦一键连接体验。',
          captionEn: 'Centered ambient radial spotlight with 3D prism power trigger, tabular uptime clock, and elevated telemetry deck below.',
          doc: './docs/#home-styles'
        },
        {
          id: 'minimal',
          nameZh: '极简列表',
          nameEn: 'Minimal List',
          light: './shots/minimal-light.png',
          dark: './shots/minimal-dark.png',
          w: 1475,
          h: 925,
          altZh: 'VynBox v2.0 桌面端极简列表主页实拍',
          altEn: 'VynBox v2.0 Desktop Minimal List home screenshot',
          captionZh: '无卡片瑞士排版设计，超大实时下行速率、通栏流量波形与高密度单行仪表清单，一屏掌控所有核心指标。',
          captionEn: 'Cardless Swiss typographic layout featuring bold download speed, full-bleed traffic waveform, and hairline instrument rows.',
          doc: './docs/#home-styles'
        }
      ]
    },
    {
      id: 'modules',
      labelZh: '核心功能界面',
      labelEn: 'Core Modules',
      items: [
        {
          id: 'cores',
          nameZh: '五内核管理中心',
          nameEn: '5-Core Manager',
          light: './shots/cores-light.png',
          dark: './shots/cores-dark.png',
          w: 1475,
          h: 925,
          altZh: 'VynBox v2.0 五内核管理中心实拍',
          altEn: 'VynBox v2.0 5-Core Manager screenshot',
          captionZh: '统一管理 Concord（默认）、Mihomo、Mihomo Smart、sing-box 与 Xray-core；支持 SHA-256 校验、版本锁定、历史回滚与动态能力识别。',
          captionEn: 'Unified management for Concord (default), Mihomo, Mihomo Smart, sing-box, and Xray-core with SHA-256 verification, version lock, rollback, and dynamic capabilities.',
          doc: './docs/#cores'
        },
        {
          id: 'theme',
          nameZh: '外观与 OLED 纯黑',
          nameEn: 'Theme & OLED Black',
          light: './shots/theme-light.png',
          dark: './shots/theme-dark.png',
          w: 1475,
          h: 925,
          altZh: 'VynBox v2.0 外观与主页风格设置页实拍',
          altEn: 'VynBox v2.0 Theme & Home Style settings screenshot',
          captionZh: '四套主页风格实时缩略图切换、跟随系统 / 浅色 / 深色 / 真 #000000 OLED 纯黑模式，以及 8 套精选强调色与 JSON 预设导入导出。',
          captionEn: '2x2 visual home-style switcher, System / Light / Dark / true #000000 OLED Black appearance modes, 8 curated accent swatches, and JSON theme presets.',
          doc: './docs/#home-styles'
        }
      ]
    }
  ],
  android: [
    {
      id: 'styles',
      labelZh: '四套主页风格',
      labelEn: 'Home Styles',
      items: [
        {
          id: 'landmark',
          nameZh: '城市地标全景',
          nameEn: 'Landmark',
          light: './shots/android-landmark-light.png',
          dark: './shots/android-landmark-dark.png',
          w: 702,
          h: 1476,
          altZh: 'VynBox v2.0 Android 地标全景主页实拍',
          altEn: 'VynBox v2.0 Android Landmark home screenshot',
          captionZh: 'Android 单 VPN 统一接管 + 进程内 16 KB 对齐 libconcord.so，免 Root 享受 24 国城市地标全景视觉。',
          captionEn: 'Single Android VpnService + in-process 16 KB aligned libconcord.so with 24-country panoramic city landmarks.',
          doc: './docs/#home-styles'
        },
        {
          id: 'spotlight',
          nameZh: '沉浸聚光',
          nameEn: 'Spotlight',
          light: './shots/android-spotlight-light.png',
          dark: './shots/android-spotlight-dark.png',
          w: 702,
          h: 1476,
          altZh: 'VynBox v2.0 Android 沉浸聚光主页实拍',
          altEn: 'VynBox v2.0 Android Spotlight home screenshot',
          captionZh: '移动端单手友好布局，大尺寸发光电源主控与底部悬浮导航自然衔接。',
          captionEn: 'One-handed mobile ergonomics with centered glowing power prism and rounded telemetry deck.',
          doc: './docs/#home-styles'
        },
        {
          id: 'minimal',
          nameZh: '极简列表',
          nameEn: 'Minimal',
          light: './shots/android-minimal-light.png',
          dark: './shots/android-minimal-dark.png',
          w: 702,
          h: 1476,
          altZh: 'VynBox v2.0 Android 极简列表主页实拍',
          altEn: 'VynBox v2.0 Android Minimal home screenshot',
          captionZh: '高信息密度无卡片仪表视图，实时下行速率、波形、内核与出口 IP 一目了然。',
          captionEn: 'High-density cardless instrument rows showing real-time speed, active core, node latency, and egress IP.',
          doc: './docs/#home-styles'
        }
      ]
    },
    {
      id: 'modules',
      labelZh: '内核与主题',
      labelEn: 'Cores & Theme',
      items: [
        {
          id: 'cores',
          nameZh: '五内核切换',
          nameEn: '5-Core Switch',
          light: './shots/android-cores-light.png',
          dark: './shots/android-cores-dark.png',
          w: 702,
          h: 1476,
          altZh: 'VynBox v2.0 Android 五内核管理实拍',
          altEn: 'VynBox v2.0 Android 5-Core Manager screenshot',
          captionZh: 'APK 直接随包内置全部五核，默认启用 Concord，切换失败安全回滚，无需 Root 或 Termux。',
          captionEn: 'All 5 cores bundled inside the signed APK with Concord enabled by default and automatic rollback on failure.',
          doc: './docs/#cores'
        },
        {
          id: 'theme',
          nameZh: 'OLED 纯黑主题',
          nameEn: 'OLED Black Theme',
          light: './shots/android-theme-light.png',
          dark: './shots/android-theme-dark.png',
          w: 702,
          h: 1476,
          altZh: 'VynBox v2.0 Android 外观与 OLED 纯黑设置实拍',
          altEn: 'VynBox v2.0 Android Appearance & OLED Black settings screenshot',
          captionZh: '针对 OLED 屏幕优化的纯黑深色模式与 8 套精选强调色，夜间阅读舒适省电。',
          captionEn: 'True #000000 OLED dark surface paired with 8 curated accents for comfortable low-light usage.',
          doc: './docs/#home-styles'
        }
      ]
    }
  ]
}
