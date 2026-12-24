# JSON Studio

[English](README.md) | [简体中文](README.zh-CN.md)

使用 Swift 和 AppKit 实现的 macOS 原生 JSON / JSONL 工作台。双栏阅读、检查和编辑结构化数据，所有处理均在本机完成。应用界面目前为简体中文。

![JSON Studio 双栏阅读虚构的多行 JSON 示例](docs/images/reading-mode.png)

**直接在浏览器使用：** [JSON Studio Web](https://yuchengpersonal.github.io/json-studio/) — 纯前端本地 JSON / JSONL 编辑、格式化和阅读工具，无需后台或登录。网页仅在内存中处理文档，支持本地文件导入与下载，不影响原生 macOS 应用。 支持时使用系统只读选择器；兼容选择器的“上传”提示仅表示本地读取授权。

## 功能

- 原文与格式化结果双栏实时同步。保留键序、重复键、数字原始写法与字符串转义。
- 只读阅读模式显示解码后的 Unicode、多行字符串，不修改原始 JSON。可折叠单独的长字符串与嵌套结构，复制时保留完整内容。
- 多标签工作区、未保存标记、草稿恢复和最多 100 条本地导入历史；标签溢出时可横向滚动。
- 原生查找与替换、格式化、压缩、错误定位、撤销与重做、明暗主题、字号和换行设置。
- 支持大文档渲染、可取消解析；保存保留原文字符，导出保留完整数据。
- 无需网络服务、云同步、遥测或其他运行时。恢复副本与历史保存在 `~/Library/Application Support/JSON Studio/`。

## 系统要求

Apple Silicon Mac、macOS 13 或更新版本。从源码构建需要 Xcode Command Line Tools（Swift）和 Python 3。未全面验证 Intel 或其他 macOS 版本。发行包使用临时签名，未进行 Developer ID 签名或 Apple 公证。

## 安装

从 [Releases](https://github.com/yuchengpersonal/json-studio/releases) 下载 macOS 压缩包及相应的 SHA-256 校验文件。以 1.7.6 为例，在解压前进行校验：

```sh
shasum -a 256 -c JSON-Studio-1.7.6.zip.sha256
```

解压后将 `JSON Studio.app` 拖入「应用程序」。覆盖旧版前请保存文档并退出旧应用。如果 macOS 阻止未公证的 App，建议从已审查的源码自行构建，而不是关闭系统安全防护。

## 构建与测试

```sh
./scripts/build.sh
./scripts/test.sh
./scripts/test-ui.sh
./scripts/test-performance.sh
./scripts/package.sh
```

界面与性能测试需要图形 macOS 会话。原生界面测试使用系统剪贴板与窗口截图（测试后恢复剪贴板快照），执行期间请勿操作应用。构建产物、日志、截图与自动生成的验证报告均为本地忽略文件。发行包命名为 `JSON-Studio-<version>.zip`；打包脚本会验证签名及解压后的文件清单。

## 快捷键

| 操作 | 快捷键 |
| --- | --- |
| 打开文件 | `⌘O` |
| 新建 / 关闭标签 | `⌘T` / `⌘W` |
| 下一个 / 上一个标签 | `⌃Tab` / `⌃⇧Tab` |
| 导入历史 | `⇧⌘H` |
| 保存原文 / 原文另存为 | `⌘S` / `⌘⌥S` |
| 导出右侧完整结果 | `⇧⌘S` |
| 查找 / 替换 | `⌘F` / `⌘⌥F` |
| 格式化 / 压缩原文 | `⇧⌘F` / `⇧⌘M` |
| 定位错误 | `⌘⌥E` |
| 折叠 / 展开当前字段 | `⌘⌥[` / `⌘⌥]` |
| 阅读 / JSON 编辑 | `⌘⌥R` |
| 放大 / 缩小 / 重置字号 | `⌘=` / `⌘−` / `⌘0` |

## 数据格式与限制

自动模式优先解析 JSON，其次尝试 JSONL；`.jsonl`、`.ndjson` 自动指定 JSONL。支持 UTF-8 / BOM、LF / CRLF，不支持 JSON5、注释、单引号或尾随逗号。单文件或文本限制为 20 MiB，嵌套不超过 256 层，最多 50 万数据节点；展开内容过大时提示拆分。仓库所有示例数据均为虚构，请勿在 Issue 或测试样例中提交敏感输入。

## 目录

- `Sources/`：解析器与原生应用。
- `Tests/`：核心、精度、恢复与资源限制测试。
- `Resources/`：应用元数据和图标。
- `scripts/`：构建、打包及测试工具。
- `samples/`：虚构数据样例。

[变更记录](docs/changelog.md) · [贡献指南](CONTRIBUTING.md) · [安全说明](SECURITY.md)

## 许可证

[MIT](LICENSE)。本项目使用 macOS 系统框架，源码未打包第三方库。
