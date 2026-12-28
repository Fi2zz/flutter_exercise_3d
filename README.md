# flutter_exercise_3d

纯 Flutter 的 3D 健身动作播放器 demo：直接消费上游 `talktofit-3d-exercises` 的 `TTF1` 动作数据，用 [flutter_scene](https://pub.dev/packages/flutter_scene)（Flutter GPU / Impeller）做 GPU 蒙皮与 PBR 渲染，不使用 PlatformView、WebView 或视频。

![iOS simulator demo](docs/demo-ios.png)

## 当前已实现

- **8 个核心动作 × 男女双模型（16 个 clip）**：
  - 自重深蹲、杠铃深蹲、俯卧撑、哑铃卧推、杠铃卧推、引体向上、高位下拉、杠铃推举
  - 涉及 4 种手型/姿态 rig 的男女版本共 8 套（`body-palm`、`body-grip`、`body-overhead`、`body-palm-flat`）
- **完整姿态驱动 `SkinPose`**（移植上游 `skin.ts`）：
  - 多路径按权重混合、关节 pivot 四元数 slerp（避免肩肘手腕线性插值变细）
  - `timings`、`overheadSwitch`、叠加偏移 `offsets` + `<mode>Ramp`
  - `bar`（`<path>Bar`）、活动部件两端点 `ends`（`<path>Parts`）、刚体运动部件 `places`（`<path>Rigid`）、手持有器械 `hold(joint)`（`propJoints`）
  - 与 Python 参考实现逐矩阵对比的 golden test
- **器械渲染**（运行时解析上游 `data/equipment` 的 `.json/.bin`）：
  - `prop` 跟随 `<path>Bar` 或 `propJoints`（哑铃双手各自跟手）
  - `stationary` 固定器械、`pieces` 带位姿摆放的器械（卧推凳等）
  - `rigid` 随路径移动的机器部件、`parts` 两端拉伸的基础几何（钢索等）
- **步骤 / 阶段同步（基于上游 `motions/sets` 的 `times`）**：
  - 阶段区间按帧导出到 `assets/steps.json`（`hold` 保持 / `move` 转换）
  - demo UI 支持点击阶段跳转、单阶段循环与循环次数统计
- **播放与视角**：播放/暂停、拖动进度、0.25×–2× 变速、拖动旋转视角、双击复位、按动作 header `camera` 自动取景。

## 运行

需要 Flutter **3.47.6+**（本机验证版本 3.47.9）。

```bash
cd example
flutter pub get
# iPhone 模拟器（example 的 Info.plist 已加 FLTEnableFlutterGPU=true）
flutter run -d <ios-simulator-udid> --enable-flutter-gpu
```

Android 设备（AndroidManifest 已加 `EnableFlutterGPU`）：

```bash
flutter run -d <android-device-id> --enable-flutter-gpu
```

`example` 支持 `--dart-define=DEMO_SHOWCASE=true` 开启动作自动轮播（便于连续截图回归）。

## 结构

```text
lib/src/ttf_clip.dart                 # TTF1 header + layout 数组读取（float32/uint16/uint8）
lib/src/skin_pose.dart                # skin.ts 完整姿态混合（关节矩阵 + 器械轨迹）
lib/src/equipment_library.dart        # equipment json/bin -> 顶点色 MeshGeometry（纯解析与 GPU 分离）
lib/src/exercise_scene_content.dart   # 场景组装：关节、杠铃、手持器械、固定器械、pieces/rigid/parts
lib/src/exercise_3d_controller.dart   # 播放/变速/权重过渡/单段循环/错误动作对比状态
lib/src/exercise_3d_player.dart       # flutter_scene SceneView、动作/性别热切换、取景与相机过渡
lib/src/exercise_3d_demo_page.dart    # demo 页面 UI（Cupertino）
lib/src/exercise_catalog.dart         # catalog / steps 模型与加载
lib/src/rig_meta.dart                 # GLB 旁车 .meta.json（joints、weld）
tool/convert_rig.py                   # 上游 rig -> GLB + .meta.json
tool/sync_assets.py                   # 同步 MVP clips、器械、catalog 子集与许可证
tool/export_steps.py                  # 从上游 motions/sets 的 times 导出阶段帧区间
tool/gen_pose_golden.py               # 生成 SkinPose 对比黄金向量
```

## 原理说明

- `tool/convert_rig.py` 把上游 rig 转成标准 glTF skinned mesh：19 个关节作为 `Armature` 的平级子节点（初始 `localTransform` 为 rest 矩阵 `M_rest`），`inverseBindMatrices = M_rest^-1`，皮肤贴图内嵌。
- 运行时 `SkinPose.pose(frame, weights)` 算出的 `now` 是每个关节在世界/Armature 空间的 3×4 矩阵，直接写入关节节点的 `localTransform`（**必须赋 `.clone()` 新矩阵**，避免 flutter_scene 原地修改缓存检查），由 flutter_scene 计算 `globalTransform * inverseBind` 在 GPU 上蒙皮。
- `propJoints` 非空时器械跟手（`hold(joint)`）；否则跟随 `<path>Bar` 平移（杠铃自身不旋转，与上游一致）。

## 资源再生成

```bash
UP=<talktofit-3d-exercises 本地路径>
python3 tool/convert_rig.py $UP/data/rigs/<rig> $UP/data/skins/<sex>.jpg assets/rigs/<rig>.glb
python3 tool/sync_assets.py $UP
python3 tool/export_steps.py $UP
python3 tool/gen_pose_golden.py
```

## 数据来源与许可

- 动作数据、rig、皮肤贴图来自 [cihataykas/talktofit-3d-exercises](https://github.com/cihataykas/talktofit-3d-exercises)，MIT，© Mustafa Cihat Aykaş；见 `THIRD_PARTY_LICENSE_upstream.txt`。
- 健身房器械网格（`data/equipment/gym-*`）来自 [gym3d](https://github.com/devteamdrew/gym3d)，MIT，Copyright (c) 2026 devteamdrew；许可文本见 `THIRD_PARTY_LICENSE_gym3d.txt` 与 `assets/licenses/gym3d-LICENSE.txt`（随 App 打包，并在 demo `main.dart` 中注册到 `LicenseRegistry`）。
- 不使用 TalktoFit 名称与 logo。
