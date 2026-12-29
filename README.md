# flutter_exercise_3d

纯 Flutter 的 3D 健身动作播放器 demo：直接消费上游 `talktofit-3d-exercises` 的 `TTF1` 动作数据，用 [flutter_scene](https://pub.dev/packages/flutter_scene)（Flutter GPU / Impeller）做 GPU 蒙皮与自定义材质渲染，不使用 PlatformView、WebView 或视频。

| 肌肉高亮 | 错误区域引导 | 杠铃卧推（器械） |
| --- | --- | --- |
| ![肌肉高亮](docs/demo-muscle.png) | ![错误区域引导](docs/demo-mistake.png) | ![杠铃卧推](docs/demo-bench-press.png) |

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
  - `stationary` 固定器械、`pieces` 带位姿摆放的器械（卧推凳/架等）
  - `rigid` 随路径移动的机器部件、`parts` 两端拉伸的基础几何（钢索等）
- **肌肉高亮与错误引导**（移植上游 `paint.ts` + 自定义 `.fmat` 蒙皮材质）：
  - 全部目标肌群按 `catalog` 权重着色，或单独选择某块肌肉
  - 24 个错误动作路径切换：0.6s 平滑过渡权重，切换时即使暂停也会过渡
  - 错误部位 `paintSpot` 测地距离渐隐高亮：错误形态显示**红色**光斑、正确形态对比显示**绿色**光斑
  - 相机平滑飞到错误对应的 `guides` 特写取景（双击复位回整体取景）
  - 通过包内 `hook/build.dart` + `assets/materials/skin_paint.fmat` 编译 shader，绑定 `SkinnedGeometry` 的自定义顶点属性 `paint`（`setCustomAttribute`）
- **步骤 / 阶段同步（基于上游 `motions/sets` 的 `times`）**：
  - 阶段区间按帧导出到 `assets/steps.json`（`hold` 保持 / `move` 转换）
  - demo UI 支持点击阶段跳转、单阶段循环与循环次数统计
  - 预留说明：`talk-to-fit-mobile` 仓库公开地址不可达（私有），因此未复制其 `play.json` 文案，改用上游 `times` 精确推导相位区间。
- **皮肤 / 肌肉底图切换**：默认使用基础肤色贴图 `assets/skins/{male,female}_skin.jpg`，可切回上游肌肉解剖底图；肌肉高亮、错误区域光斑与切换过渡保持生效。
- **播放与视角**：播放/暂停、拖动进度、0.25×–2× 变速（支持 `tempo` 无独立 timing 时的加速）、拖动旋转视角、双击复位。

## 运行

需要 Flutter **3.47.6+**（本机验证版本 3.47.9）。

> **首次引入 `hook/build.dart` 或从 git 新拉代码后**：Flutter 的增量 `build_hooks` target 只看 `package_config.json` 和旧 depfile，首次新增 hook 文件时可能跳过编译 `.fmat`。先执行一次 `flutter clean` 再构建（之后正常增量即可，包内 `flutter_scene_generated/` 按 target 累积缓存）。

```bash
cd example
flutter clean   # 首次拉取含 hook 的代码后执行一次
flutter pub get
# iPhone 模拟器（example 的 Info.plist 已加 FLTEnableFlutterGPU=true）
flutter run -d <ios-simulator-udid> --enable-flutter-gpu
```

Android 设备（AndroidManifest 已加 `EnableFlutterGPU`）：

```bash
flutter run -d <android-device-id> --enable-flutter-gpu
```

`example` 支持 `--dart-define=DEMO_SHOWCASE=true` 开启自动轮播（覆盖男女动作、肌肉高亮、红/绿错误对比，便于连续截图回归）。

### 已验证环境

- **iPhone 17 模拟器**（iOS 27，Metal）：8 动作、男女模型、器械、肌肉高亮、红/绿错误区域高亮与引导相机均正常；`flutter analyze` 与 61 个单元测试全过。
- **LY-655 Android 12 真机**（Vulkan / Impeller，`22236324458883`）：`.fmat` 自定义蒙皮材质编译运行正常，肌肉与红/绿错误高亮正常。

## 结构

```text
lib/src/ttf_clip.dart                 # TTF1 header + layout 数组读取（float32/uint16/uint8）
lib/src/skin_pose.dart                # skin.ts 完整姿态混合（关节矩阵 + 器械轨迹）
lib/src/equipment_library.dart        # equipment json/bin -> 顶点色 MeshGeometry（纯解析与 GPU 分离）
lib/src/exercise_scene_content.dart   # 场景组装：关节、杠铃、手持器械、固定器械、pieces/rigid/parts
lib/src/glb_mesh_data.dart            # 从 GLB 二进制直接解析 POSITION/JOINTS_0/WEIGHTS_0/IBM/indices
lib/src/muscle_paint.dart             # paint.ts 移植：paintMuscles、paintSpot（LBS 点云测地 BFS）
lib/src/skin_paint_renderer.dart      # .fmat 蒙皮材质 + paint 顶点属性绑定与按帧/按状态更新
lib/src/exercise_3d_controller.dart   # 播放/变速/0.6s 权重过渡/单段循环/错误对比状态
lib/src/exercise_3d_player.dart       # SceneView、动作/性别热切换、引导相机过渡、肌肉/错误高亮调度
lib/src/exercise_3d_demo_page.dart    # demo 页面 UI（Cupertino）
lib/src/exercise_catalog.dart         # catalog / steps 模型与中文标签
lib/src/rig_meta.dart                 # GLB 旁车 .meta.json（joints、weld）
hook/build.dart                       # 编译 assets/ 下的 .fmat（不转 GLB，避免重复打包）
assets/materials/skin_paint.fmat      # 皮肤贴图 + 线性空间 mix 高亮的 lit 蒙皮材质
tool/convert_rig.py                   # 上游 rig -> GLB + .meta.json
tool/sync_assets.py                   # 同步 MVP clips、器械、catalog 子集与许可证
tool/export_steps.py                  # 从上游 motions/sets 的 times 导出阶段帧区间
tool/gen_pose_golden.py               # 生成 SkinPose 对比黄金向量
tool/gen_paint_golden.py              # 生成 MusclePaint 对比黄金向量
```

## 原理说明

- `tool/convert_rig.py` 把上游 rig 转成标准 glTF skinned mesh：19 个关节作为 `Armature` 的平级子节点，`inverseBindMatrices = M_rest^-1`，皮肤贴图内嵌（另导出 `.meta.json` 提供 `weld` 映射）。
- 运行时 `SkinPose.pose(frame, weights)` 算出的 `now` 是每个关节在 Armature 空间的 3×4 矩阵，直接写入关节节点的 `localTransform`（**必须赋 `.clone()` 新矩阵**），由 flutter_scene 在 GPU 上蒙皮。
- 高亮着色在 `skin_paint.fmat` 的 `Surface()` 中完成：采样皮肤贴图并 `SRGBToLinear`，再按 `smoothstep(0, 1, clamp(paint_bias + v_paint * paint_gain, 0, 1))` 把 `paint_tint` 混入线性颜色（与上游 three.js `onBeforeCompile` 公式一致）。
- 肌肉权重是拓扑驱动的，只在切换选择时重算；错误 `paintSpot` 用 LBS 点云做表面测地 BFS，只在整数帧变化时重算并重设 `paint` 流；tint uniform 只在模式切换时写入，避免每帧触发材质 mutation。

## 资源再生成

```bash
UP=<talktofit-3d-exercises 本地路径>
python3 tool/convert_rig.py $UP/data/rigs/<rig> $UP/data/skins/<sex>.jpg assets/rigs/<rig>.glb
python3 tool/sync_assets.py $UP
python3 tool/export_steps.py $UP
python3 tool/gen_pose_golden.py
python3 tool/gen_paint_golden.py
```

## 数据来源与许可

- 动作数据、rig、皮肤贴图来自 [cihataykas/talktofit-3d-exercises](https://github.com/cihataykas/talktofit-3d-exercises)，MIT，© Mustafa Cihat Aykaş；见 `THIRD_PARTY_LICENSE_upstream.txt`。
- 健身房器械网格（`data/equipment/gym-*`）来自 [gym3d](https://github.com/devteamdrew/gym3d)，MIT，Copyright (c) 2026 devteamdrew；许可文本见 `THIRD_PARTY_LICENSE_gym3d.txt` 与 `assets/licenses/gym3d-LICENSE.txt`（随 App 打包，并在 demo `main.dart` 中注册到 `LicenseRegistry`）。
- 不使用 TalktoFit 名称与 logo。
