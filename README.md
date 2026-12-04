# 我的排班 · HarmonyOS 原生版

HarmonyOS 原生排班应用，使用 ArkTS + ArkUI 开发，不是 Android APK 兼容运行方案。

## 当前已实现

- 月历浏览，可前后切换月份，显示日期、班次和农历日期（农历能力依赖系统 Intl 日历支持，需真机验证）。
- 连续循环排班：以起始日期为锚点，按自定义班次序列循环。
- 循环有效期可设置为 1～36500 天；超过有效期显示“未排班”。
- 单日覆盖：只保存指定日期的覆盖班次，不改变锚点和后续循环。
- 自定义班次：名称、开始时间、结束时间和颜色。
- 本地 Preferences 持久化，无需账号。
- 月度班次统计和五个主导航入口。

## 与 Android 版保持一致的核心规则

Android： https://github.com/ztesfyfi/MySchedule

1. 循环序列以锚点日期为第 1 天。
2. 单日调整写入日期覆盖表，不重置循环。
3. 循环天数到期后不再自动排班。
4. 班次名称、时间、颜色由用户自定义。

## 构建

使用 DevEco Studio 打开工程，安装匹配的 HarmonyOS SDK 后构建 HAP。

> 当前仓库代码尚未在 DevEco Studio / HarmonyOS SDK 环境完成编译验证；请勿将当前提交视为已验证可安装的 HAP。后续会补齐提醒、统计细化、备份恢复，并在可用的 HarmonyOS 构建环境中验证。

## 技术栈

ArkTS、ArkUI、HarmonyOS SDK、Preferences。
