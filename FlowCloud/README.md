# FlowCloud

macOS 26+，使用 SwiftUI Liquid Glass 和 AppKit。双击 build.command 编译并启动，需要 Xcode Command Line Tools。再次启动可直接打开 FlowCloud.app。点顶部胶囊展开，支持暂停、继续、结束专注及退出。重编译前先退出。

每秒采样 CPU 和电池，每 15 秒读取可用磁盘空间。连接或拔掉电源、倒计时结束、任务完成会提示 5 秒。无网络上传。专注计时关闭应用后重置。

## 接入自己的脚本

在本目录执行以下命令，或在构建、渲染脚本中用 progress 的绝对路径传入实际整数进度。

    ./progress 35 "视频导出"
    ./progress 100 "视频导出"
    ./progress clear

仅显示最近一个任务，优先于计时。任务信息保存在 ~/Library/Application Support/FlowCloud/progress，清除会覆盖该文件。不会读取其他应用的私有通知。顶部面板可能遮挡窗口，点胶囊收起。
