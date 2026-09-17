# F4 自身声音校准与复核（源码实验版）

当前正式 EXE 不包含这条实验路径。默认不启用双方联合时间匹配；更改游戏音量、乐器、音效或输出设备后，应重新检查或录制校准。已有结果都是合成音频，尚未完成真实游戏验证。

## 1. 录制自己的乐器

在 `D:\domiso` 运行以下命令。把示例 `1234` 换成真实游戏进程 ID，把 `Lyre` 换成自己的乐器：`Lyre` 风物之诗琴、`HarmonicKey` 谐律键琴、`LeapingSpiritPiano` 跃律琴。

```powershell
python -m tools.follower_ml.calibration_recording --game-pid 1234 --instrument Lyre --own-only --output artifacts/my-own-calibration
```

- 游戏进入前台、采集成功后才开始。采集的是所选输出设备的混合声音，所以对方须停弹，并关闭其他背景音。
- 21 个音各弹两次，每次至少间隔 5.9 秒，让尾音结束；默认最多录制 360 秒。
- 最后一个音再等待至少 5.5 秒，用 F8 或切离游戏停止。工具只记录手动按键，不自动向游戏发送按键。
- 默认键序为低音到高音 `zxcvbnmasdfghjqwertyu`。不同键位需用 `--keys` 明确提供。
- 输出目录必须是新的。录音、按键和时钟日志会保留；丢帧、重叠、削波、截断或不可靠时间会导致对应试次拒绝。

构建校准档：

```powershell
python -m tools.follower_ml.self_calibration artifacts/my-own-calibration/recording.wav artifacts/my-own-calibration/annotations.json artifacts/my-own-profile.json --bank artifacts/f4-optimization-20260915/acoustic_templates.npz --require-all-notes
```

## 2. 用新录音复核旧校准

重新录制到 `artifacts/my-own-check`。复核可以只弹至少三个不同音，各两次；录制工具提示 21 音是完整建档要求。复核会明确列出未检查的音，不能据此保证所有音符或之后的设置始终有效。

```powershell
python -m tools.follower_ml.calibration_check artifacts/my-own-profile.json artifacts/my-own-check/recording.wav artifacts/my-own-check/annotations.json --bank artifacts/f4-optimization-20260915/acoustic_templates.npz
```

检查实际幅度、完整尾音形状及记录的按键到声音时间差。结果不会自动修改旧档，也不会从两人合奏中猜测自己的音量。设备元数据缺失或来自合成录音时，会明确标为未验证。

**时间测量限制：** 手动按键轮询最多允许 10 ms 的单次不确定性，而当前时间差复核阈值是 3 ms；稳定的轮询偏差也可能使复核失败。时间差失败应先检查测量质量，不能直接认定游戏延迟变了。音量和波形检查不受这种纯按键时间偏差影响。

## 3. 检查并启动源码版

下面的 `-CheckOnly` 只检查文件、模型和新录音，不启动应用或采集设备。

```powershell
.\tools\start_f4_reference.ps1 -CalibrationProfile artifacts/my-own-profile.json -CheckRecording artifacts/my-own-check/recording.wav -CheckAnnotations artifacts/my-own-check/annotations.json -CheckOnly
```

确认需要运行时去掉 `-CheckOnly`。源码版打开后，F4 设置里选择**对方**乐器；自己的乐器从校准档读取。

联合时间匹配需要额外显式添加 `-JointTiming`，且启动脚本要求同时提供上述新录音复核。此模式能改善同时起音与近距离错开，但仍会在音量改变、按键未实际发声或复杂不同音高重叠时误判，因此默认关闭。音量在复核后变化不会被自动监控。

启动 F4 时还会核对设备名称、采样率和声道数。设备编号可能变化，因此不作为身份依据；同名设备仍可能无法区分。

## 开发验证

- 第三轮结果：`artifacts/f4-optimization-round3-20260915/FINAL_EVALUATION.md`
- 联合算法默认关闭：`EchoConfig.calibrated_joint_timing=False`
- 联合路径只使用已采集音频，独立测得的自身幅度固定不变，另一方波形不会从返回音频中扣除。
- 无录制设备测试：`test_calibration_check`、`test_calibrated_event_safety`、`test_reference_capture`、`test_reference_runtime`、`test_joint_echo`。
