# 第三方代码与资料

| 组件 | 来源与适用范围 |
| --- | --- |
| `Driver/`、`MicAudio/` | 基于 [Misakago/dji-vibe-mic](https://github.com/Misakago/dji-vibe-mic/tree/b42b0ceaddbf2e37ab42409406a991cc45f0e321) 的音频插件与解码封装，保留 [MIT 许可](LICENSE-Misakago)。本项目调整了设备名、标识、插件工厂 UUID 和缓冲参数 |
| `Vendor/liblc3/` | [Google liblc3 1.1.3](https://github.com/google/liblc3/tree/96a3af0beb5487aca3b98a4b992a539a1f6d80d1)，[Apache 2.0](Vendor/liblc3/LICENSE)。源码及新增的 Swift 模块描述见[版本记录](Vendor/liblc3/UPSTREAM.txt) |

蓝牙按键解析参考了 [DJI-Mic-Bridge 的 Mini 2 事件记录](https://github.com/conradwhitmore/DJI-Mic-Bridge/blob/71d5ab88043ef87fb64f71b503ad8e1de511adeb/docs/MIC-MINI-2-KEY-EVENTS.md) 和 [bruiselea 的设备实验](https://github.com/bruiselea/dji-vibe-mic-mini2/blob/a76c1f260e905130b96c496f134266059bac19c8/Docs/Mini2.ja.md)，由本项目独立实现状态流解析。

第三方许可各自对应列明的组件。本仓库暂未为其余代码指定统一许可。
