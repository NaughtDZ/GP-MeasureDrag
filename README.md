# GP-MeasureDrag

在 REAPER 里像 Guitar Pro 8 音频轨那样——**拖动小节线，自动重算拍速**。

一个纯 ReaScript（Lua）浮动面板，不需要编译，不依赖任何扩展。

![界面截图](docs/screenshot.png)

---

## 它解决什么问题

扒带、对轨的时候，你经常要做两件相反的事：

| 阶段 | 你要的 | 面板模式 |
|---|---|---|
| **1. 先对音符** | 扒出来的 MIDI 没有拍速标记，速度还不恒定。让**小节线**去对音符 | **模式 A（对音符）** |
| **2. 再对音频** | 谱面有了，再把 MIDI **拉伸**去对齐固定音频（GP8 音频轨逻辑） | **模式 B（对音频）** |

REAPER 原生没有“拖小节线自动算 BPM”的操作，SWS 那个动作也只能一条一条拖、不能吸音符。这个面板把两件事都做了，还能吸附到网格、marker、MIDI 音符头/尾。

---

## 功能

- **拖小节线改 BPM**：拖到哪，那一段的拍速自动重算，让小节线正好落在鼠标位置
- **双模式**
  - 模式 A「对音符」：音符/标记/音频全部钉死，只有网格动
  - 模式 B「对音频」：MIDI 跟着 BPM 变速，音频和标记钉死
- **三级吸附**：音符头/尾 → marker → REAPER 网格
- **可视化时间轴**：小节号、时间、项目 marker/region、当前轨 MIDI 音符
- **轨道跟随**：默认显示 REAPER 选中轨道，也可以按键循环切换
- **可停靠**：可以停靠到 REAPER 的 docker，也可以浮窗
- **整次拖动一个 undo 块**：`Ctrl+Z` 一次回退

---

## 安装

### 1. 放置脚本

把 `GP_MeasureDrag.lua` 复制到 REAPER 的 Scripts 目录：

```
Windows : %APPDATA%\REAPER\Scripts\
macOS   : ~/Library/Application Support/REAPER/Scripts/
Linux   : ~/.config/REAPER/Scripts/
```

### 2. 加载脚本

REAPER 菜单 → `Actions` → `Show action list...`

1. 点右下角 `New action...` → `Load ReaScript...`
2. 选择 `GP_MeasureDrag.lua`
3. 列表里出现 `Script: GP_MeasureDrag.lua`，双击运行

### 3. 绑定快捷键（可选）

在 Action List 里选中该脚本 → `Add...` → 按你想用的键（推荐 `Shift+M` 之类）。

### 4. 固定到工具栏（可选）

1. 先把 `icon/GP_MeasureDrag.png` 复制到 REAPER 工具栏图标目录：
   ```
   %APPDATA%\REAPER\Data\toolbar_icons\
   ```
   （没有这个目录就自己建一个）
2. REAPER 菜单 → `Options` → `Customize toolbars...`
3. 选中要放图标的那条工具栏 → `Add...` → 找到 `Script: GP_MeasureDrag.lua`
4. 添加后右键该按钮 → `Change icon...` → 选择 `GP_MeasureDrag.png`

图标也提供了矢量的 `icon/GP_MeasureDrag.svg`，方便你自己改颜色/造型。

---

## 操作

| 操作 | 作用 |
|---|---|
| **左键拖动小节线** | 改那一段的 BPM，让小节线落在鼠标处 |
| **左键点击时间轴空白处** | 定位编辑光标 |
| **滚轮** | 以鼠标为中心缩放时间轴 |
| **中键 / 右键拖动** | 平移视图 |
| **空格** | 播放 / 停止 |
| **`T`** | 循环切换显示轨道 |
| **`M`** | 切换模式 A（对音符）/ 模式 B（对音频） |
| **`F`** | 播放时自动跟随开关 |
| **`D`** | 停靠 / 取消停靠到 docker |
| **`ESC`** | 取消当前拖动；没在拖动时关闭窗口 |

顶栏会显示：根 BPM、当前模式、状态提示、markers 计数。

---

## 两个模式的区别

### 模式 A：对音符（默认）

> 用场景：扒带 MIDI 没有拍速标记，先把小节线对到音符上。

拖小节线时：

| 对象 | 结果 |
|---|---|
| 网格 / BPM | **动** |
| MIDI 音符秒位置 | **钉死不动** |
| MIDI item | 钉死 |
| marker / 音频 | 钉死 |

拖动过程中不重写音符（保证流畅），松手时一次性把音符 PPQ 重算写回，所以音符始终停在原地，只有网格在动。

### 模式 B：对音频

> 用场景：把 MIDI 拉伸去对固定音频，就是 Guitar Pro 8 音频轨的逻辑。

拖小节线时：

| 对象 | 结果 |
|---|---|
| 网格 / BPM | **动** |
| MIDI 音符 | **跟着 BPM 变速**（拉长小节 → 音符变慢） |
| MIDI item | 不钉，跟着伸缩 |
| marker / 音频 | **钉死不动** |

---

## 吸附

拖动小节线时的落点优先级：

```
MIDI 音符头/尾  >  marker  >  REAPER 网格
```

- 音符吸附：当前显示轨道里所有 MIDI 音符的起点和终点，9 像素内吸住
- marker 吸附：项目 marker，9 像素内吸住
- 网格吸附：跟随 REAPER 的 `Snap/Grid Settings` 和项目 Grid 精度

---

## 实现要点

- 循环用 `reaper.defer()`，纯 `gfx` 绘制，零依赖
- 时间换算：`TimeMap2_beatsToTime` / `TimeMap2_timeToBeats` / `TimeMap2_QNToTime`
- 改拍速：`SetTempoTimeSigMarker`。拖拽点前后的 tempo marker 是硬锚点，分别重算前段和拖拽点后段的 BPM，保证两个锚点的秒位置不动
- 音符钉住：记录每个音符的工程秒位置，改完 tempo 用 `MIDI_GetPPQPosFromProjTime` 反算 PPQ 写回
- marker / item 固定：拖动前快照秒位置，每帧回写
- MIDI 缓存同时按音符 hash 与 tempo 版本失效；音频波形按 take + item + 视图做多条目缓存

---

## 已知限制

- 模式 A 拖动过程中，主窗口的 MIDI 音符会跟着动，松手才归位（ReaScript 单线程，无法在拖动中实时重写还不卡）
- 音符特别多（几千个）时，松手那一刻会有一次短暂卡顿
- 不能真正嵌进 REAPER 的 arrange 时间轴条里——那需要 C++ 扩展

---

## License

MIT
