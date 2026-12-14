# FlowCloud

## flowcloud

入口见 [run.json](run.json)，启动已构建的 [FlowCloud.app](../../FlowCloud/Release/FlowCloud.app)。需要 macOS 26 或以上。

构建使用 [build.command](../../FlowCloud/build.command)，转换依赖安装在用户 Application Support 中。更新前先退出正在运行的 FlowCloud；应用使用单实例锁，旧进程未退出时新版本不会启动。安装必须完整替换 app，合并复制会遗留签名资源。

已验证原生应用启动和运行路径；原生离屏预览用于亮暗、最小宽度和任务层级检查。跨应用拖放、真实音乐及会议需在对应应用和权限下单独验证。
