# TiebaFrosted v1.1.6

这一版将全部贴吧黄豆表情替换为新版高清移动端样式，并内置打包进应用资源（离线秒开、高分屏清晰渲染），同时补全独立构建所需的本地插件依赖。

## 安装

| 文件 | 适用 |
| --- | --- |
| `TiebaFrosted-1.1.6-release.apk` | 通用包（arm64-v8a + armeabi-v7a + x86_64） |

```powershell
adb install -r TiebaFrosted-1.1.6-release.apk
```

- 最低 Android 7.0（API 24），targetSdk 36
- 包名 `com.tiebafrosted.app`，可覆盖升级或与 TiebaLite 共存
- 本包使用 debug 签名，仅供测试；正式分发请自行签名

## 更新内容

### 全部黄豆表情替换为新版高清样式

- **内置 127 个新版高清表情资源**（`assets/emoticons/image_emoticon1.png`–`50.png`、`61.png`–`137.png`），全面替换此前从 `tb2.bdstatic.com` 加载的旧版低分辨率 30×30 黄豆表情。
- **全场景统一生效**：帖子正文富文本、楼中楼预览行、发帖/回帖表情选择面板均优先使用本地新版高清资源，离线即刻渲染、零网络等待；未收录的未来表情 ID 自动回退远程加载与 `#(表情名)` 文本兜底。
- **修正并扩充表情映射**：修正 `暗中观察`（85）、`吃瓜`（86）、`喝酒`（87）等名称与 ID 错位问题，兼容新旧两代 `生气`（`image_emoticon31` / `image_emoticon61`），并在表情面板中补充 `小乖`、`捂嘴笑`、`你懂的`、`what`、`酸爽`、`呀咩爹`、`笑尿`、`挖鼻`、`犀利`、`小红脸`、`懒得理`、`噗`、`欢呼`、`奥特曼`、`不听`、`望远镜`、`鼠2` 等新版常用表情。

### 构建与工程自包含

- 内置 `plugins/prism_ui` 与 `plugins/dynamic_color` 依赖，解除对原仓库作者本机路径的硬编码依赖，支持本地与 GitHub Actions 独立构建发布。
- 版本号 `1.1.6`（build 14）。

## 开源许可

GPL-3.0。详见 `LICENSE` 与 `THIRD-PARTY-NOTICES.md`。
