"""Generate the Bilibili article DOCX for GP-MeasureDrag."""
import os

from docx import Document
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml.ns import qn
from docx.shared import Cm, Inches, Pt, RGBColor

ROOT = r"G:\Doc\Programing\GP_MeasureDrag"
SCREEN = os.path.join(ROOT, "docs", "screenshot.png")
ICON = os.path.join(ROOT, "icon", "GP_MeasureDrag_preview.png")
OUT = os.path.join(ROOT, "GP-MeasureDrag-Bilibili-Article.docx")

CN_FONT = "微软雅黑"
ACCENT = RGBColor(0x2F, 0x6F, 0xD8)
GREY = RGBColor(0x66, 0x66, 0x66)

doc = Document()

sec = doc.sections[0]
sec.page_width = Cm(21)
sec.page_height = Cm(29.7)
sec.left_margin = Cm(2.2)
sec.right_margin = Cm(2.2)
sec.top_margin = Cm(2.0)
sec.bottom_margin = Cm(2.0)

normal = doc.styles["Normal"]
normal.font.name = CN_FONT
normal.element.rPr.rFonts.set(qn("w:eastAsia"), CN_FONT)
normal.font.size = Pt(11)


def cn(run, size=None, bold=None, color=None, name=CN_FONT):
    run.font.name = name
    run._element.rPr.rFonts.set(qn("w:eastAsia"), name)
    if size is not None:
        run.font.size = Pt(size)
    if bold is not None:
        run.bold = bold
    if color is not None:
        run.font.color.rgb = color


def para(text="", size=11, bold=False, color=None, align=None, space_after=6):
    p = doc.add_paragraph()
    if align is not None:
        p.alignment = align
    p.paragraph_format.space_after = Pt(space_after)
    p.paragraph_format.line_spacing = 1.35
    if text:
        cn(p.add_run(text), size=size, bold=bold, color=color)
    return p


def h1(text):
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(14)
    p.paragraph_format.space_after = Pt(6)
    cn(p.add_run(text), size=16, bold=True, color=ACCENT)
    return p


def h2(text):
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(10)
    p.paragraph_format.space_after = Pt(4)
    cn(p.add_run(text), size=13, bold=True)
    return p


def bullet(text, size=11):
    p = doc.add_paragraph(style="List Bullet")
    p.paragraph_format.line_spacing = 1.3
    cn(p.add_run(text), size=size)
    return p


def code(text):
    p = doc.add_paragraph()
    p.paragraph_format.left_indent = Cm(0.6)
    p.paragraph_format.space_after = Pt(6)
    r = p.add_run(text)
    cn(r, size=10, name="Consolas")
    return p


def picture(path, width_in=6.0, caption=None):
    if not os.path.exists(path):
        return
    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_after = Pt(2)
    p.add_run().add_picture(path, width=Inches(width_in))
    if caption:
        c = doc.add_paragraph()
        c.alignment = WD_ALIGN_PARAGRAPH.CENTER
        c.paragraph_format.space_after = Pt(10)
        cn(c.add_run(caption), size=9, color=GREY)


# ------------------------------------------------------------------ title
t = doc.add_paragraph()
t.alignment = WD_ALIGN_PARAGRAPH.CENTER
t.paragraph_format.space_after = Pt(4)
cn(t.add_run("REAPER 也能像 Guitar Pro 8 那样拖小节线了！"),
   size=20, bold=True)

sub = doc.add_paragraph()
sub.alignment = WD_ALIGN_PARAGRAPH.CENTER
sub.paragraph_format.space_after = Pt(14)
cn(sub.add_run("免费开源脚本 GP-MeasureDrag ｜ 扒带对轨一条龙"),
   size=11, color=GREY)

picture(ICON, width_in=0.9, caption="GP-MeasureDrag 工具栏图标")

# ------------------------------------------------------------------ intro
h1("一、先说痛点")
para("扒带的朋友应该都懂这个流程：")
bullet("把歌转成 MIDI，但扒出来的文件没有拍速标记，速度一变化，小节线就全乱了；")
bullet("REAPER 原生没有“拖小节线自动算 BPM”的操作，只能手动插 tempo marker，一个一个小节地算；")
bullet("SWS 有个拖动动作，但一次只能拖一条线，还吸不到音符；")
bullet("Guitar Pro 8 的音频轨可以拖小节线，但那是收费的，而且只能在 GP 里用。")
para("所以我写了个脚本，把这件事做成了 REAPER 里的一个浮动面板。")

# ------------------------------------------------------------------ screenshot
h1("二、它长什么样")
picture(SCREEN, width_in=5.4,
        caption="浮窗面板：时间轴 + 项目标记 + 当前轨道 MIDI 音符")
para("面板分三块：顶栏状态、时间轴、轨道行。时间轴上画着小节线、时间、项目 marker / region；"
     "轨道行显示当前选中轨道的 MIDI 音符，拖动时会跟着你缩放、平移。")

# ------------------------------------------------------------------ what
h1("三、这个脚本在干什么")
para("它就是一个“拖小节线改拍速”的面板。拖到哪，那一段的 BPM 就自动重算，"
     "让小节线正好落在鼠标位置。")
para("但它不止这一个功能——因为扒带其实分两个阶段，而这两个阶段的需求正好是反的：")
h2("阶段 1：先对音符")
para("扒出来的 MIDI 没有拍速标记，速度还忽快忽慢。这时候你要做的是：让小节线去对音符。")
h2("阶段 2：再对音频")
para("谱面对好了，再把 MIDI 拉伸去对齐固定的音频。这就是 Guitar Pro 8 音频轨的逻辑："
     "音符跟着 BPM 变快变慢，音频不动。")
para("所以脚本内置了两个模式，按 M 切换。")

# ------------------------------------------------------------------ modes
h1("四、两种模式")
h2("模式 A：对音符（默认）")
para("拖小节线时，音符、标记、音频全部钉死不动，只有网格在动。")
bullet("网格 / BPM：动")
bullet("MIDI 音符：钉死不动")
bullet("marker / 音频：钉死不动")
para("这是给“扒带 MIDI 不带拍速”用的：你把小节线一条条拖到音符上，"
     "最后得到一条贴合实际演奏的 tempo map。")
h2("模式 B：对音频")
para("拖小节线时，MIDI 跟着 BPM 变速，marker 和音频钉死不动。")
bullet("网格 / BPM：动")
bullet("MIDI 音符：跟着 BPM 变快变慢")
bullet("marker / 音频：钉死不动")
para("这就是 Guitar Pro 8 音频轨的逻辑：拉长小节，音符变慢，直到和音频对齐。")

# ------------------------------------------------------------------ install
h1("五、安装（4 步）")
h2("第 1 步：放脚本")
para("把 GP_MeasureDrag.lua 复制到 REAPER 的 Scripts 目录：")
code("%APPDATA%\\REAPER\\Scripts\\")
h2("第 2 步：加载脚本")
para("REAPER 菜单 → Actions → Show action list...")
bullet("点右下角 New action... → Load ReaScript...")
bullet("选择 GP_MeasureDrag.lua")
bullet("列表里出现 Script: GP_MeasureDrag.lua，双击运行")
h2("第 3 步：绑快捷键（可选）")
para("在 Action List 里选中脚本 → Add... → 按你想用的键。")
h2("第 4 步：固定到工具栏（可选）")
bullet("把 icon\\GP_MeasureDrag.png 复制到 %APPDATA%\\REAPER\\Data\\toolbar_icons\\")
bullet("菜单 → Options → Customize toolbars...")
bullet("选中工具栏 → Add... → 找到脚本")
bullet("右键按钮 → Change icon... → 选 GP_MeasureDrag.png")
picture(ICON, width_in=0.6, caption="图标也已提供矢量 SVG，可自行改色")

# ------------------------------------------------------------------ keys
h1("六、按键")
table = doc.add_table(rows=1, cols=2)
table.style = "Table Grid"
hdr = table.rows[0].cells
for i, text in enumerate(["按键 / 操作", "作用"]):
    hdr[i].text = ""
    cn(hdr[i].paragraphs[0].add_run(text), size=10, bold=True)

rows = [
    ("左键拖动小节线", "改那一段的 BPM，让小节线落在鼠标处"),
    ("滚轮", "以鼠标为中心缩放时间轴"),
    ("中键 / 右键拖动", "平移视图"),
    ("T", "循环切换显示轨道"),
    ("M", "切换模式 A（对音符）/ 模式 B（对音频）"),
    ("D", "停靠 / 取消停靠到 docker"),
    ("ESC", "取消当前拖动；没在拖动时关闭窗口"),
]
for k, v in rows:
    cells = table.add_row().cells
    cells[0].text = ""
    cells[1].text = ""
    cn(cells[0].paragraphs[0].add_run(k), size=10, bold=True)
    cn(cells[1].paragraphs[0].add_run(v), size=10)

# ------------------------------------------------------------------ snap
h1("七、吸附")
para("拖动小节线时，落点会按这个优先级吸附：")
p = doc.add_paragraph()
p.paragraph_format.left_indent = Cm(0.6)
cn(p.add_run("MIDI 音符头/尾  >  marker  >  REAPER 网格"), size=11, bold=True, color=ACCENT)
para("音符吸附：当前显示轨道里所有 MIDI 音符的起点和终点，9 像素内吸住。"
     "你想让小节线对齐某个乐句的第一个音，直接把线拖过去就会吸上。")
para("网格吸附：跟随 REAPER 的 Snap/Grid Settings 和项目 Grid 精度，"
     "你把 Grid 设成 1/8、1/16、1/32，面板里的网格线也跟着变。")

# ------------------------------------------------------------------ limit
h1("八、已知限制")
bullet("模式 A 拖动过程中，主窗口的 MIDI 音符会跟着动，松手才归位"
       "（ReaScript 单线程，没法在拖动中实时重写还不卡）")
bullet("音符特别多（几千个）时，松手那一刻会有一次短暂卡顿")
bullet("不能真正嵌进 REAPER 的 arrange 时间轴条里——那需要 C++ 扩展")

# ------------------------------------------------------------------ download
h1("九、下载")
para("GitHub 开源，MIT 协议，免费使用：")
p = doc.add_paragraph()
p.paragraph_format.left_indent = Cm(0.6)
cn(p.add_run("https://github.com/NaughtDZ/GP-MeasureDrag"), size=12, bold=True, color=ACCENT)
para("脚本本体只有 GP_MeasureDrag.lua 一个文件，不需要编译，不依赖任何扩展。"
     "图标、README、更新都会在这个仓库里。")

para()
closing = doc.add_paragraph()
closing.alignment = WD_ALIGN_PARAGRAPH.CENTER
cn(closing.add_run("如果这个脚本帮到了你，欢迎去 GitHub 点个 Star。"), size=10, color=GREY)

doc.save(OUT)
print("saved:", OUT)
