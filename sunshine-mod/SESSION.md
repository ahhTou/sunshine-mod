# 推流桌面设置

> 2026-12-14 · 新增推流期间镜像其他屏幕（§屏幕镜像）。2026-10-28 · 指针与程序坞功能已部署，本机独立 MoonSession 已卸载；切换前已通过 macOS 权限、采集自检及真实桌面检查。

## 行为

在 Web 管理界面「配置 → 音频/视频 → Sunshine Mod · 本机桌面」配置：

- `macos_hide_cursor`：推流期间隐藏本机真实指针，默认 `disabled`。
- `macos_dock_position`：`0` 保持原位、`2` 底部、`3` 左侧、`4` 右侧，默认 `0`。

第一个连接开始时应用，最后一个连接结束时恢复；正常退出也恢复。程序坞原位置及对齐方式先写入配置目录的 `session-dock.plist`，保存失败则不移动，异常退出后下次启动重试恢复。指针隐藏只配平本进程成功持有的计数，不循环强制显示其他进程隐藏的指针。

隐藏真实指针与 SCK 的 `showsCursor = NO` 是两个独立行为。实现使用现有 macOS 私有接口，失效时保留推流；桌面模块独立于采集器，不通过电源断言猜测会话状态，不安装独立 LaunchAgent。

## 屏幕镜像

`macos_mirror_displays`（默认 `enabled`，2026-12-22 起；Web 设置里可关）：第一个连接开始时，把推流屏以外的屏幕设为推流屏的镜像，整个系统只剩一块桌面，窗口自然并到推流屏；最后一个连接结束时取消镜像。

- 为什么不关内屏：关屏要用私有的 `CGSConfigureDisplayEnabled`，进程退出不会自动恢复，出错时屏幕黑掉不好找回。镜像只用公开的 `CGConfigureDisplayMirrorOfDisplay`（`kCGConfigureForSession`），即使没恢复，屏幕也还亮着，在系统设置里取消镜像即可。
- 本机实测（2026-12-14，MacBook 内屏 + 4K 外接屏，推流中）：镜像约 0.4 秒生效；推流屏保持 3840×2160@120，Sunshine 采集不重新初始化；内屏上可见窗口并到推流屏，取消镜像后窗口回到原位置（逐像素一致），内屏的位置和分辨率也由系统恢复。
- 只在推流屏就是主屏时镜像：输入的指针范围在采集初始化时算好，镜像若改变主屏或推流屏坐标，鼠标会偏。镜像后核对推流屏位置和主屏，变了就立即撤回。
- 推流屏或其他屏幕已在镜像组里（用户自己设的镜像）时不接管。
- 镜像前先把每块屏幕的位置和分辨率写入配置目录的 `session-mirror.plist`，写不进去就不镜像；启动时、每次开始前先按遗留记录恢复。恢复时只取消记录里、且仍在镜像的屏幕；已拔掉的屏幕跳过；位置或分辨率没被系统恢复时按记录补设。
- 已知限制：隐藏 / 关到托盘的窗口（如微信、Slack 主窗口）坐标不会被系统改动，镜像期间再调出来时由系统决定放在哪。

## 上游接入范围

新增 `src/platform/macos/session*`（含 `session_mirror.*`）模块和独立 `MacSessionSettings.vue`。上游文件仅增加配置字段、解析/默认值、macOS 构建清单，以及平台初始化、首个连接/最后断开的回调接入。其他平台没有新的桌面行为，不重写原设置页面。

## 验证

- 完整 Web 回归：217 项通过，包含新增 5 项桌面设置测试。
- 会话状态及配置解析：7 项通过。
- 空闲时真实桌面检查：1 项通过，验证本机指针隐藏/显示、程序坞移动/恢复及恢复记录清除。
- 真实检查发现 CoreDock 异步更新，已改为最多等待 1 秒确认恢复，避免过早判断失败并遗留恢复记录。
- 完整原生程序和 Web UI 构建、Runtime 打包通过。
- 真实桌面 API 检查需显式运行；默认跳过，且检测到正在采集或指针已被其他程序隐藏时也跳过：

真实屏幕镜像检查同样默认跳过，至少两块屏且没有已有镜像时才运行，会让屏幕闪一下：

```sh
SUNSHINE_MOD_MIRROR_TEST=1 cmake-build-sunshine-mod-upgrade/tests/test_sunshine \
  --gtest_filter='MacSessionMirrorNativeTest.*'
```

```sh
SUNSHINE_MOD_DESKTOP_TEST=1 cmake-build-sunshine-mod-upgrade/tests/test_sunshine \
  --gtest_filter='MacSessionNativeTest.*'
```

实际服务切换前先为候选应用授予录屏、辅助功能权限，并运行 `--sck-self-test`；检查结果文件时间，不能接受上轮残留结果。2026-12-22 起 `build-macos.sh` 用本机长期证书签名（`sign-macos.sh`），系统按 Bundle ID + 证书认应用，授权一次后换版本不用再授权；临时（ad-hoc）签名的构建每次都要重新授权；若系统开关开启却提示代码签名要求不匹配，应由用户在系统设置中移除旧条目，重新添加这份应用，不能改 TCC 数据库绕过。

## 本机部署记录

2026-10-28 正式应用仍为 `~/Dev/Sunshine Mod.app`；本机启用隐藏指针及程序坞右侧，沿用此前行为。已观察到真实客户端连接、SCK + H.264 1080p 推流、系统音频采集，以及本机指针不可见、程序坞右侧；独立启动观察通过。

`wang.ahhtou.moonsession` 已从 launchd 卸载，原安装目录、plist 和活动日志移入迁移备份，主服务不再依赖它。备份在 `~/Dev/remote-desktop/session-migration-20261028-123827/`。需要恢复旧桌面管理方式时运行其中 `migrate.py restore <备份目录>`：继续用已授权的当前程序、关闭新增桌面设置、恢复其他配置并重新加载 MoonSession。临时签名旧构建的权限已失效，回退不直接换回旧二进制。

### 屏幕镜像待部署（2026-12-14）

`603eef7f` 已构建到 `cmake-build-sunshine-mod-upgrade/SunshineMod.app`，尚未替换正式应用；2026-12-22 默认改为开启，按最新 `main` 重新构建后再替换。新构建改用固定签名，和旧版的临时签名不是同一身份，所以还要最后授权一次；替换时推流会断开，要在本机（或 UU 远程）操作：

1. 新版装在 `/Applications/Sunshine Mod.app`（以后都装这里），镜像默认开启，不用改 `sunshine.conf`；旧版留在 `~/Dev/Sunshine Mod.app`。
2. 系统设置「屏幕与系统录音」「辅助功能」里删掉 Sunshine Mod 旧条目，添加 `/Applications` 里的这份并打开开关。
3. 运行 `~/Dev/remote-desktop/sunshine-mod-deploy/switch-mirror.sh`：等新版自检通过、确认没有客户端在推流后，把 LaunchAgent 改为启动新版并重新加载；异常时自动还原服务配置。日志 `switch-mirror.log`。
4. 真实推流验证通过后，删掉 `~/Dev/sunshine-mod-next` 和旧版。
5. 真实推流验证：内屏窗口并到推流屏、鼠标点击位置不偏、断开后窗口回到内屏、`session-mirror.plist` 已删除；日志有「已把 N 块屏幕设为推流屏的镜像」「已取消…镜像」。
6. 回退：用 `sunshine-mod-deploy/plist-*.before` 还原 LaunchAgent 并重新加载（旧版条目已删，需重新授权），或在 Web 设置里关掉镜像。

