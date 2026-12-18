# point_cloud：火山灰扩散 · 航空告警（zenit 自定义 GPU 图层 demo）

**场景**：2010 年冰岛 Eyjafjallajökull 火山喷发。一个"设备线程"跑拉格朗日粒子扩散模拟（简化版 FLEXPART/HYSPLIT），每帧推送 10 万 / 50 万 / 150 万个火山灰粒子，频率 10–30 Hz；另一路 ADS-B 风格的数据流推送 6000 架航班的坐标，按大圆航线飞行。航班进入高浓度火山灰区就标红告警。视图可以在 3D 地球和**默多克圆锥投影（Murdoch III）**之间，在 GPU 上平滑变形切换。

这个 demo 要验证的是：原生 GPU UI 框架在"设备数据流 → GPU"这条通路上，能否做到 Qt 的水平。点数据不经过节点树，不经过 display list，也不用 `setBulkQuads`。框架只提供一个自定义 GPU 图层原语：业务方给出顶点数据和相机参数，框架用独立的管线（带深度缓冲，画方点、圆点或箭头，也可以换成业务自己的 shader）在某个 UI 节点的矩形区域里绘制，并按正常的 UI 顺序完成合成（裁剪、层级、resize、HiDPI、frame damage、空闲门控）。

```bash
examples/point_cloud/run.sh                       # 默认 50 万粒子 @ 20 Hz
examples/point_cloud/run.sh --particles=1500000 --spin
examples/point_cloud/e2e/run_e2e.sh               # 裁剪 / 层级 / resize 像素级 e2e
examples/point_cloud/tour/record_tour.sh          # harness 驱动完整功能演示 + 系统录屏
```

交互：拖动旋转或平移；滚轮缩放；工具栏提供复位视角、暂停、投影、粒子档位、设备频率、着色方式、降采样、渲染分辨率、点大小、自转、航班开关。侧栏实时显示数据流和性能指标，以及处于火山灰中、浓度最高的航班。

## 数据通路

```
设备线程 (SDK 回调形态)                         UI 线程 (zenit 主循环)
  stream.acquireWrite() ── 直接写已映射的 GPU 内存 (Metal shared, write-combined)
  w.commit(n, seq, ts)  ── 原子发布 latest，wakeFromAnyThread()
                                               poll: latest.swap()，O(1)，标记图层节点 render-dirty
                                               encode: 主 pass 之前，图层自己的 color+depth pass
                                               main pass: 图层作为 image 项按 UI 顺序合成
                                               submitted: 用 command buffer 作为 slot 回收栅栏
```

- **零拷贝、零逐帧分配**：设备线程把 16 字节的记录直接写进 GPU 缓冲区。UI 线程每帧只做一次 slot 下标交换，外加写入一小块 uniform。坐标变换（地球 / 默多克投影 / 变形）、着色、点的展开全部在 shader 里完成。
- **最新帧优先的 slot 环**（`slot_ring.zig`）：生产者永远不阻塞。UI 跟不上时旧帧会被覆盖（计数为 overwritten）；所有 slot 都被 GPU 占用时，当帧丢弃（计数为 dropped）。一个 slot 被 GPU 读过之后，要等对应的 command buffer 执行完才会回收。
- **空闲门控**：数据、相机、样式、尺寸都没变时，不出帧、不上传、不重新渲染。暂停后视口不再出帧。

## 框架改动（`zenit_app.gpu_layer`）

- `PointStream`：线程安全的数据源，slot 是持久映射的 GPU 缓冲区。一个数据源同一时间只属于一个 draw。
- `PointLayer`：`addDraw`（内置的方形 / 圆形 / 箭头）、`addMaterial` + `addMaterialDraw`（业务自己的 shader）、`setUniforms`、`setStyle`、`setView`、`setFrozen`、`replaceStream`、`bindNode`、`stats`。`View` 只有通用相机参数：`view_proj`、`aspect`（框架按真实目标宽高比自动校正，首帧和 resize 不会变形）、`render_scale`、`clear_color`。
- **框架不认识地球**：球面 / 默多克投影、地平线剔除、地球背景、火山灰配色都是本 demo 的材质（`globe.zig` + `shaders/globe.metal` / `globe.hlsl`），通过 `addMaterial` 接入。
- 五个后端都实现：Metal、D3D12、D3D11、Vulkan、OpenGL。RHI 新增 `DepthState`、`TextureMemory.transient`、`BufferDescriptor.in_place_stride`（CPU 直接写、shader 直接读的持久缓冲）、`PassTag.gpu_layer`。Metal 用点精灵，其余后端每条记录展开成 6 个顶点。
- `Cx.addFrameSource`：外部帧源参与 `wantsFrame` 门控；运行时在每次循环中都会轮询它，避免输入事件导致的强制帧把设备数据饿住。
- `AppRenderer.gpu_layers`：主 pass 之前的离屏 pass 钩子，以及提交后的栅栏钩子。
- `ImageTextureStore.registerBorrowedTexture` / `rebindBorrowedTexture`：持久的借用纹理句柄（图层渲染目标 resize 后句柄不变）。
- **修复**：`ui.view` 的 `.on_scroll` 原来不会把元素登记为滚轮目标，所以画布、地图这类自己处理滚轮缩放的普通元素永远收不到滚轮事件。已加回归测试，去掉修复时测试会失败。

## 自定义材质

一个材质由 Metal 和 HLSL 两份同名入口的源码组成（Linux 在构建期把 HLSL 编译成 SPIR-V / GLSL），前面自动拼上框架的 `point_layer_prelude`：

```zig
// build.zig
exe.root_module.addImport("my_shader", zenit.addPointShader(b, zenit_dep, .{
    .name = "my_shader",
    .metal = b.path("shaders/my.metal"),
    .hlsl = b.path("shaders/my.hlsl"),
    .target = target,
}));

// 应用
const material = try layer.addMaterial(.{
    .program = .of(@import("my_shader")),
    .vertex = "my_vs",
    .fragment = "my_fs",
    .uniform_size = @sizeOf(MyUniforms),
});
try layer.setUniforms(std.mem.asBytes(&uniforms));
_ = try layer.addMaterialDraw(material, stream, .{ .size_px = 3 });
```

缓冲槽位是固定的：0 = 图层常量，1 = draw 常量，2 = 业务常量，3 = 点记录。

## Windows / Linux

```bash
zig build windows-point-cloud -Dgpu-backend=d3d12 -Dwindows-arch=x86_64 -Doptimize=ReleaseSafe   # 或 d3d11
zig build point-cloud-exe -Dgpu-backend=vulkan                                                   # Linux 本机，或 opengl
```

像素用例可以脱离窗口，在目标机器上直接跑：`windows-point-layer-probe`、`linux-point-layer-probe`（OpenGL 需要 Wayland 会话）。Linux 默认拒绝软件渲染；在 llvmpipe / lavapipe 上跑要加 `--allow-software`，演示还可以加 `--validation` 强制启用 Vulkan 校验层。

## 测试

- **单测**：slot 环（含多线程压测：生产者永不阻塞、消费者看到的帧单调递增、slot 不会被共享）；矩阵求逆；帧源门控（空闲时不出帧）；借用纹理句柄；宽高比校正。
- **图层生命周期**（`gpu_layer/layer_tests.zig`）：真实 `Cx` + GPU 设备。没有绑定节点、节点隐藏、零尺寸时数据流不产生帧；节点卸载后不再被访问；编码失败只重试有限次；一帧内多次修改仍会更新画面；换数据源后 slot 全部归还。
- **像素用例**（`gpu_layer/gpu_cases.zig`，五个后端同一份）：深度遮挡与写入、加法混合累加、降采样、HiDPI 点大小（4×4 → 8×8）、圆点面积、箭头朝向、上下方向、原地读取 slot。
- **demo 材质**（`zig build test-point-layer`）：默多克投影的三条性质（沿经线等距、标准纬线之间的纬度带面积守恒、正反算互逆）、风场表与解析公式一致、**GPU 与 CPU 投影结果一致（误差小于 1 像素）**、地球背面遮挡、错误宽高比下地球仍为正圆。
- **e2e**（`e2e/run_e2e.sh`）：真实窗口加截图逐像素断言。图层可见；UI 浮层盖在图层之上；圆角裁剪在边框以内、圆弧以外的像素生效；没有越界溢出；隐藏侧栏后视口变宽，图层渲染目标按新尺寸重建。共 22 项断言。

## 演示视频

`tour/record_tour.sh`：用 test-mode 构建，由 zenit harness（文件 RPC）按 test_id 和坐标驱动点击、拖拽、滚轮，`/demo/caption` 路由显示字幕。macOS `screencapture -v` 录下整个屏幕，ffmpeg 再按窗口位置裁剪（自动换算 screencapture 的缩放比例）。

地理数据来自 Natural Earth 1:50m 海岸线（公共领域），见 `data/README.md`。
