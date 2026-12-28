# flutter_exercise_3d

纯 Flutter 的 3D 健身动作播放 demo：直接读取上游 `talktofit-3d-exercises` 的 `TTF1` 动作数据，用 [flutter_scene](https://pub.dev/packages/flutter_scene)（Flutter GPU / Impeller）做 GPU 蒙皮渲染，不使用 PlatformView、WebView 或视频。

![iOS simulator demo](docs/demo-ios.png)

## 当前 demo 已实现

- 单个动作：`bodyweight-squat`（自重深蹲，男模，`body-palm-male` rig）
- 读取 `TTF1` 的 `depth` / `good` 路径，按帧驱动 19 个关节节点
- 男模皮肤贴图（上游 `male.jpg` 内嵌进 GLB）
- 播放 / 暂停 / 拖动帧 / 0.25×–2× 变速
- 拖动旋转视角、双击复位
- 相机取上游 clip header 的 `camera` 取景参数

## 运行

需要 Flutter **3.47.6+**（本机验证版本 3.47.9）。

```bash
cd example
flutter pub get
# iPhone 模拟器（需要 --enable-flutter-gpu；example 的 Info.plist 已加开启键）
flutter run -d <ios-simulator-udid> --enable-flutter-gpu
```

也可用 Android 设备：

```bash
flutter run -d <android-device-id> --enable-flutter-gpu
```

截图（iOS 模拟器）：

```bash
xcrun simctl io <udid> screenshot /tmp/demo.png
```

## 结构

```text
lib/src/ttf_clip.dart              # TTF1 header / arrays 解析，采样 good 路径
lib/src/exercise_3d_player.dart    # flutter_scene 场景 + 关节节点驱动 + 相机/手势
lib/src/exercise_3d_demo_page.dart # demo 页面 UI（Cupertino）
tool/convert_rig.py                # 上游 rig json/bin + 皮肤图 -> GLB
assets/rigs/body-palm-male.glb     # 19 关节 + 蒙皮网格 + 内嵌贴图
assets/clips/bodyweight-squat-male.bin
example/                           # 可运行的 demo app
docs/demo-ios.png                  # iPhone 17 模拟器截图
HANDOFF.md                         # 会话交接文档（进度/待办/风险）
```

## 原理说明

上游 rig 的 `bind` 存的是各关节局部坐标乘以权重；`TTF1` 的 `good` 路径存的是每个关键帧、每个关节的 3×4 矩阵。demo 的做法：

1. `tool/convert_rig.py` 把 rig 转成标准 glTF skinned mesh：
   - 用上游同一套 `joint()` 规则计算 grip 关节的 rest 旋转与原点；
   - `inverseBindMatrices` = rest 关节矩阵的逆；
   - 顶点 rest 位置由各影响项累加得到。
2. 运行时每帧从 clip 采样 19 个关节矩阵，写入对应关节节点的 `localTransform`：
   - 注意必须赋值 `Matrix4.clone()`（见 `HANDOFF.md` 的踩坑记录）。
3. flutter_scene 用 `jointGlobal * inverseBind` 在 GPU 上蒙皮；demo 相机由 clip header 的 `center/from/height/width` 初始化。

当前 demo 只做了线性矩阵插值、只读 `good` 路径，尚未接入错误动作、器械、肌肉高亮、步骤同步。

## 数据来源与许可

- 动作数据、rig、皮肤贴图来自 [cihataykas/talktofit-3d-exercises](https://github.com/cihataykas/talktofit-3d-exercises)，MIT，© Mustafa Cihat Aykaş；见 `THIRD_PARTY_LICENSE_upstream.txt`。
- 若后续接入 `gym-*` 健身房器械模型，还需保留 [gym3d](https://github.com/devteamdrew/gym3d) 的 MIT 声明。
- 不使用 TalktoFit 名称与 logo。
