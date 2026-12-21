# Ooblo 性能基线

在已登录图形会话的 Mac 上，从仓库根目录运行。使用 Xcode 26.3 和随开发工具提供的 Python 3。测试只使用本机工具和模拟数据，无需 GitHub 凭据或网络连接。

```sh
caffeinate -i /usr/bin/python3 -B Benchmarks/run.py
```

脚本将 Release 基准构建放在 `.build/Benchmarks/DerivedData/`，不连接调试器。它依次为四个场景启动独立进程。每次等 AppKit 启动并完成对应的数据加载，预热 10 秒，按 1 秒间隔采样 60 秒，然后终止并回收进程。采样期间保持相同电源条件，避免操作界面或并行运行其他测量。

| 场景 | 进程内启用的功能 |
| --- | --- |
| `empty` | AppKit 事件循环 |
| `0` | AppKit 事件循环与空通知快照 |
| `100` | AppKit 事件循环与两个模拟账号的 100 条通知快照 |
| `1000` | AppKit 事件循环与两个模拟账号的 1000 条通知快照 |

每档数据由 `run.py` 确定性地生成。100 条是 1000 条的前缀。每对记录共享同一远端 ID 和条目链接，账号和已读状态分别保存。通知链接使用保留域名 `example.invalid`。快照仅保存在测量进程内，菜单栏、面板、轮询和持久化均未启用。Xcode 常规构建不编译基准入口。CPU 和唤醒统计在预热结束后开始，内存足迹包含采样时仍驻留的启动与解码开销。

## 结果与比较

脚本在终端汇总结果，并输出 `.build/Benchmarks/result.json`。使用 `--output <路径>` 保留多次采样。`--warmup` 和 `--seconds` 可调整时长，同组比较应使用相同设置。构建日志位于 `.build/Benchmarks/build.log`。

- **内存足迹**是 `ri_phys_footprint` 的样本均值，JSON 用字节，终端用 MiB。
- **单核 CPU**是采样首尾的进程用户态与内核态 CPU 时间增量之和除以实际采样时长。采样器通过 `mach_timebase_info` 将 Mach 时钟计数转换为纳秒。一颗核心持续满载计为 100%。[Apple Mach 时间换算](https://developer.apple.com/documentation/kernel/mach_timebase_info_data_t)
- **唤醒次数**分别记录 `ri_interrupt_wkups` 和 `ri_pkg_idle_wkups` 的首尾差值，两项不相加。

所有计数均由进程外的采样器通过 Darwin `proc_pid_rusage` 读取。[Apple XNU 资源计数结构](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/resource.h)

运行 `/usr/bin/python3 -B Benchmarks/test_sampler.py` 可单独验证 CPU 时间换算。

[首轮基线](baseline.json)记录了设备、系统、构建标识、预热和实际采样时长、快照摘要以及四个场景的结果。后续比较沿用同一指标口径，覆盖面板首次展开、关闭后待机、重复开关与正常轮询，并单列新增第二个账号的开销。
