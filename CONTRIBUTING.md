# Contributing / 贡献指南

Bug reports and focused pull requests are welcome. Include the macOS version, app version, steps, and a minimal **synthetic** JSON example; do not include personal data, credentials, private logs or screenshots. Run `./scripts/test.sh`; for UI changes, also run `./scripts/test-ui.sh` on an Apple Silicon Mac. Keep changes scoped, document limitations, and don't commit generated bundles or local evidence. Please use a release version bump only for a new release, with matching bundle metadata and changelog updates.

欢迎提交问题反馈和聚焦的 PR。请提供 macOS 版本、应用版本、复现步骤和最小**虚构** JSON 样例，勿提交个人数据、凭证、私有日志或截图。运行 `./scripts/test.sh`；界面改动还应在 Apple Silicon Mac 上运行 `./scripts/test-ui.sh`。改动尽量聚焦，说明限制，勿提交生成的 App、安装包或本地验收产物。新发行版本需同步更新应用元数据与变更记录。
