--[[
  GP_MeasureDrag.lua  v0.6
  拖动小节线，自动重算前一段 tempo（Guitar Pro 8 风格）
  面板显示：时间轴（小节/拍线）+ 项目标记/区域 + 当前轨道的 items 与 MIDI 音符

  交互：
    左键拖动小节线   移动该小节线，实时重算它前面那一段的 BPM
    滚轮             以鼠标为中心缩放
    中键 / 右键拖动  平移视图
    T                切换显示轨道（默认跟随 REAPER 选中轨道）
    M                对音符 / 对音频模式
    F                播放时自动跟随开关
    空格             播放 / 停止
    D                停靠 / 取消停靠到 REAPER docker
    ESC              取消当前拖动；没在拖动时关闭窗口
]]

local proj = 0

-- 布局（自上而下）：
--   0 .. HANDLE_H              光标把手条（只放把手，不参与小节线命中）
--   STATUS_Y .. TIMELINE_Y     状态栏
--   TIMELINE_Y .. +TIMELINE_H  小节/拍时间轴
--   TRACK_Y ..                 轨道区
local HANDLE_H   = 24
local TOP_BAR    = 28
local TIMELINE_H = 108
local TRACK_GAP  = 4
local PAD        = 12
local HIT_PX     = 9
local EPS        = 1e-6

local HANDLE_Y   = 0
local STATUS_Y   = HANDLE_H
local TIMELINE_Y = HANDLE_H + TOP_BAR

gfx.init("GP-MeasureDrag", 980, 240, 0, 90, 90)
gfx.setfont(1, "Arial", 20)
gfx.setfont(2, "Arial", 18)
gfx.setfont(3, "Arial", 16)

local W, H      = gfx.w or 980, gfx.h or 240
local view_span = 16.0
local view_t0   = reaper.GetCursorPosition() - view_span / 2
local drag      = nil
local hover_m   = nil
local pan       = nil
local cursor_drag = false
local follow_play = true   -- 播放时自动滚动（F 键切换）
local forced_track = nil
local status    = "左键拖小节线 | 滚轮缩放 | 中键/右键平移 | 空格播放 | T 换轨 | M 模式 | F 跟随 | D 停靠 | ESC 关闭"
local diag      = ""
-- 模式：
--   "note"  = 对音符：音符秒位置钉死，拖小节线只动网格（给"扒带 MIDI 不带拍速"用）
--   "audio" = 对音频：音符跟着 BPM 变速，拖小节线把它们拉伸去对音频（GP8 逻辑）
local mode      = "note"
local pinned    = false

-- ---------------------------------------------------------------- helpers

local function clamp(v, a, b)
  if v < a then return a elseif v > b then return b else return v end
end

local function canvas_w() return math.max(80, W - PAD * 2) end

local function t2x(t)
  return PAD + (t - view_t0) / view_span * canvas_w()
end

local function x2t(x)
  return view_t0 + (x - PAD) / canvas_w() * view_span
end

-- 探测 TimeMap2_beatsToTime 的 measure 基准是 1-based 还是 0-based
local MBASE = 1
do
  local ok, t = pcall(reaper.TimeMap2_beatsToTime, proj, 0, 1)
  if ok and type(t) == "number" and math.abs(t) > 0.01 then
    MBASE = 0
  end
end

local function measure_start(m)
  if m < 1 then return nil end
  local ok, t = pcall(reaper.TimeMap2_beatsToTime, proj, 0, m - 1 + MBASE)
  if ok and type(t) == "number" then return t end
  return nil
end

local function measure_at(t)
  local ok, _, m = pcall(reaper.TimeMap2_timeToBeats, proj, t)
  if ok and type(m) == "number" and m >= 1 then return m end
  return 1
end

local function snap_time(t)
  local best, bestd = nil, 1e9

  -- 1) 按项目 Grid 的精确 division 吸附（不用 SnapToGrid 的“可见网格”）
  local _, grid_div = reaper.GetSetProjectGrid(proj, false)
  if grid_div and grid_div > 0 then
    local ok, qn = pcall(reaper.TimeMap2_timeToQN, proj, t)
    if ok and type(qn) == "number" then
      local sq = math.floor(qn / grid_div + 0.5) * grid_div
      local ok2, tt = pcall(reaper.TimeMap2_QNToTime, proj, sq)
      if ok2 and type(tt) == "number" then
        local d = math.abs(tt - t)
        if d < bestd then best, bestd = tt, d end
      end
    end
  end

  -- 2) 项目 marker（9px 阈值内）
  local n = 0
  local ca, cb, cc = reaper.CountProjectMarkers(proj)
  if type(ca) == "number" then n = ca end
  if type(cb) == "number" and type(cc) == "number" then n = math.max(n, cb + cc) end

  local tol = HIT_PX / math.max(80, W - PAD * 2) * view_span
  for i = 0, n - 1 do
    local ret, isrgn, pos = reaper.EnumProjectMarkers3(proj, i)
    if ret and type(pos) == "number" then
      local d = math.abs(pos - t)
      if d <= tol and d < bestd then best, bestd = pos, d end
    end
  end

  return best or t
end

local function tempo_markers()
  local n = reaper.CountTempoTimeSigMarkers(proj)
  local list = {}
  for i = 0, n - 1 do
    local ret, pos, mp, bp, bpm, num, den = reaper.GetTempoTimeSigMarker(proj, i)
    if ret then
      list[#list + 1] = { idx = i, pos = pos, bpm = bpm, num = num, den = den }
    end
  end
  return list
end

local function marker_before(t, exclude)
  local best = nil
  for _, m in ipairs(tempo_markers()) do
    if m.pos <= t - 1e-9 then
      if not exclude or math.abs(m.pos - exclude) > EPS then best = m end
    end
  end
  return best
end

local function marker_at(t)
  for _, m in ipairs(tempo_markers()) do
    if math.abs(m.pos - t) <= EPS then return m end
  end
  return nil
end

local function timesig_at(t)
  local ok, n, d = pcall(reaper.TimeMap_GetTimeSigAtTime, proj, t)
  if ok and type(n) == "number" and n > 0 and type(d) == "number" and d > 0 then
    return n, d
  end
  return 4, 4
end

local function display_track()
  local cnt = reaper.CountTracks(proj)
  if cnt == 0 then return nil end
  if forced_track then
    return reaper.GetTrack(proj, (forced_track - 1) % cnt)
  end
  local sel = reaper.GetSelectedTrack(proj, 0)
  if sel then return sel end
  return reaper.GetTrack(proj, 0)
end

local function track_name(tr)
  if not tr then return "(no track)" end
  local _, name = reaper.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
  if not name or name == "" then name = "(unnamed)" end
  return name
end

-- ---------------------------------------------------------------- MIDI cache

local midi_cache = {}
local tempo_generation = 0
local last_tempo_sig = nil
local last_tempo_check = 0.0

local function tempo_signature()
  local n = reaper.CountTempoTimeSigMarkers(proj)
  local out = { tostring(n) }
  for i = 0, n - 1 do
    local ret, pos, _, _, bpm, num, den = reaper.GetTempoTimeSigMarker(proj, i)
    if ret then
      out[#out + 1] = string.format("%.9f:%.6f:%d:%d", pos, bpm, num, den)
    end
  end
  return table.concat(out, "|")
end

-- 外部在主窗口改 tempo 时，也要让缓存里的“秒位置”失效。
local function watch_tempo_map()
  local now = reaper.time_precise()
  if now - last_tempo_check < 0.20 then return end
  last_tempo_check = now
  local sig = tempo_signature()
  if last_tempo_sig and sig ~= last_tempo_sig then
    tempo_generation = tempo_generation + 1
  end
  last_tempo_sig = sig
end

local function take_note_hash(take)
  if not reaper.MIDI_GetTrackHash then return nil end
  local item = reaper.GetMediaItemTake_Item(take)
  local tr = item and reaper.GetMediaItem_Track(item)
  if not tr then return nil end
  local ok, a, b = pcall(reaper.MIDI_GetTrackHash, tr, true)
  if ok then
    if type(a) == "string" then return a end
    if type(b) == "string" then return b end
  end
  return nil
end

local function get_midi_notes(take)
  local key = tostring(take)
  local hash = take_note_hash(take)
  -- note 模式 pin 后音符秒位置固定；audio 模式或未 pin 时必须跟随 tempo 版本。
  local version = ((mode == "audio") or not pinned) and tempo_generation or 0
  local c = midi_cache[key]
  if c and hash and c.hash == hash and c.version == version then
    return c.notes
  end

  local notes = {}
  local _, notecnt = reaper.MIDI_CountEvts(take)
  if notecnt and notecnt > 0 then
    for i = 0, notecnt - 1 do
      local ok, _, _, sp, ep, _, pitch, vel = reaper.MIDI_GetNote(take, i)
      if ok then
        -- 返回的是工程绝对时间，不需要再手动加 item offset。
        local t1 = reaper.MIDI_GetProjTimeFromPPQPos(take, sp)
        local t2 = reaper.MIDI_GetProjTimeFromPPQPos(take, ep)
        if type(t1) == "number" and type(t2) == "number" then
          notes[#notes + 1] = { t1 = t1, t2 = t2, pitch = pitch, vel = vel }
          notes.min_t = math.min(notes.min_t or t1, t1)
          notes.max_t = math.max(notes.max_t or t2, t2)
          notes.pmin = math.min(notes.pmin or pitch, pitch)
          notes.pmax = math.max(notes.pmax or pitch, pitch)
        end
      end
    end
  end

  if hash then
    midi_cache[key] = { notes = notes, hash = hash, version = version }
  end
  return notes
end

-- 吸附到当前显示轨道 MIDI 音符的头 / 尾
local function snap_to_notes(t)
  local tol = 14 / math.max(80, W - PAD * 2) * view_span
  local best, bestd = nil, tol
  local tr = display_track()
  if not tr then return nil end
  for j = 0, reaper.CountTrackMediaItems(tr) - 1 do
    local it = reaper.GetTrackMediaItem(tr, j)
    local take = reaper.GetActiveTake(it)
    if take and reaper.TakeIsMIDI(take) then
      for _, nt in ipairs(get_midi_notes(take)) do
        -- 只把屏幕上看得见的头/尾作为候选，避免吸到视口外。
        if nt.t1 >= view_t0 and nt.t1 <= view_t0 + view_span then
          local d1 = math.abs(nt.t1 - t)
          if d1 <= bestd then best, bestd = nt.t1, d1 end
        end
        if nt.t2 >= view_t0 and nt.t2 <= view_t0 + view_span then
          local d2 = math.abs(nt.t2 - t)
          if d2 <= bestd then best, bestd = nt.t2, d2 end
        end
      end
    end
  end
  return best
end

-- ---------------------------------------------------------------- pin to time

-- 说明：PROJECT_TIMEBASE 在 ReaScript 里是只读的，改不了项目时间基准。
-- 所以采用"快照 + 回写"：拖动期间把 marker / item 的秒位置钉住。
-- pinned 在 pin_to_time() 第一次成功后置为 true
local pin_note = ""
local pins = nil

local function pin_to_time()
  if pinned then return end
  pinned = true

  local ntr = reaper.CountTracks(proj)
  local midi_cnt = 0
  for i = 0, ntr - 1 do
    local tr = reaper.GetTrack(proj, i)
    for j = 0, reaper.CountTrackMediaItems(tr) - 1 do
      local it = reaper.GetTrackMediaItem(tr, j)
      pcall(reaper.SetMediaItemInfo_Value, it, "C_BEATATTACHMODE", 0)
      local take = reaper.GetActiveTake(it)
      if take and reaper.TakeIsMIDI(take) then
        local ign = reaper.GetMediaItemTakeInfo_Value(take, "B_IGNORETEMPO")
        if ign == 0 or ign == false or ign == nil then
          reaper.SetMediaItemTakeInfo_Value(take, "D_TEMPO", reaper.Master_GetTempo())
          reaper.SetMediaItemTakeInfo_Value(take, "B_IGNORETEMPO", 1)
          midi_cnt = midi_cnt + 1
        end
      end
    end
  end
  pin_note = string.format("已钉住音符/标记（MIDI %d 条）", midi_cnt)
end

-- 记录 marker 和 item 的秒位置
local function snapshot_pins()
  pins = { markers = {}, items = {} }

  local n = 0
  local a, b, c = reaper.CountProjectMarkers(proj)
  if type(a) == "number" then n = a end
  if type(b) == "number" and type(c) == "number" then n = math.max(n, b + c) end

  for i = 0, n - 1 do
    local ret, isrgn, pos, rgnend, name, idx, color =
      reaper.EnumProjectMarkers3(proj, i)
    if ret and type(pos) == "number" then
      pins.markers[#pins.markers + 1] = {
        idx = idx, isrgn = isrgn, pos = pos, rgnend = rgnend,
        name = name, color = color,
      }
    end
  end

  for t = 0, reaper.CountTracks(proj) - 1 do
    local tr = reaper.GetTrack(proj, t)
    for j = 0, reaper.CountTrackMediaItems(tr) - 1 do
      local it = reaper.GetTrackMediaItem(tr, j)
      local take = reaper.GetActiveTake(it)
      pins.items[#pins.items + 1] = {
        item = it,
        pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION"),
        len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH"),
        is_midi = (take ~= nil and reaper.TakeIsMIDI(take)),
      }
    end
  end
end

-- 把 marker / item 的秒位置写回去
local set_marker_fn = reaper.SetProjectMarker2 or reaper.SetProjectMarker3
                   or reaper.SetProjectMarker

local function restore_pins()
  if not pins then return end
  for _, m in ipairs(pins.markers) do
    pcall(set_marker_fn, proj, m.idx, m.isrgn, m.pos, m.rgnend, m.name,
      m.color or 0)
  end
  for _, e in ipairs(pins.items) do
    -- 对音符模式：所有 item 都钉住
    -- 对音频模式：只钉非 MIDI item，让 MIDI 跟着 BPM 伸缩
    if mode == "note" or not e.is_midi then
      local cp = reaper.GetMediaItemInfo_Value(e.item, "D_POSITION")
      if math.abs(cp - e.pos) > 1e-8 then
        pcall(reaper.SetMediaItemInfo_Value, e.item, "D_POSITION", e.pos)
      end
      if e.len then
        local cl = reaper.GetMediaItemInfo_Value(e.item, "D_LENGTH")
        if math.abs(cl - e.len) > 1e-8 then
          pcall(reaper.SetMediaItemInfo_Value, e.item, "D_LENGTH", e.len)
        end
      end
    end
  end
end

-- ---------------------------------------------------------------- note pins
-- REAPER 的 MIDI 音符按"拍"存，改 tempo 必然改秒位置。
-- 兜底：记录每个音符的工程绝对时间，改完 tempo 后重算 PPQ 写回。

local note_pins = nil

local function snapshot_notes()
  note_pins = {}
  for t = 0, reaper.CountTracks(proj) - 1 do
    local tr = reaper.GetTrack(proj, t)
    for j = 0, reaper.CountTrackMediaItems(tr) - 1 do
      local it = reaper.GetTrackMediaItem(tr, j)
      local take = reaper.GetActiveTake(it)
      if take and reaper.TakeIsMIDI(take) then
        local _, n = reaper.MIDI_CountEvts(take)
        local notes = {}
        for k = 0, n - 1 do
          local ok, sel, muted, sp, ep, chan, pitch, vel =
            reaper.MIDI_GetNote(take, k)
          if ok then
            notes[#notes + 1] = {
              t1 = reaper.MIDI_GetProjTimeFromPPQPos(take, sp),
              t2 = reaper.MIDI_GetProjTimeFromPPQPos(take, ep),
              pitch = pitch, chan = chan, vel = vel, muted = muted,
            }
          end
        end
        if #notes > 0 then
          note_pins[#note_pins + 1] = { take = take, notes = notes }
        end
      end
    end
  end
end

local function restore_notes()
  if not note_pins then return end
  for _, tp in ipairs(note_pins) do
    local take = tp.take
    local _, n = reaper.MIDI_CountEvts(take)
    if n == #tp.notes then
      for k = 0, n - 1 do
        local note = tp.notes[k + 1]
        local sp = reaper.MIDI_GetPPQPosFromProjTime(take, note.t1)
        local ep = reaper.MIDI_GetPPQPosFromProjTime(take, note.t2)
        if ep <= sp then ep = sp + 0.001 end
        reaper.MIDI_SetNote(take, k, nil, note.muted, sp, ep,
          note.chan, note.pitch, note.vel, true)
      end
      reaper.MIDI_Sort(take)
    end
  end
end

-- ---------------------------------------------------------------- drag

-- 拖动语义：前后 tempo 标记是硬锚点，位置绝不变动。
-- 拖第 m 小节线时，只有「前锚点到后锚点」这一段内部的节奏被重新分配：
--   前段 BPM 让第 m 小节线落到 target
--   anchor 的 BPM 让后锚点回到它原来的时间
-- 没有后锚点时，anchor 保持原来的 BPM，后面自然延伸。
local function begin_drag(m)
  local T_old = measure_start(m)
  if not T_old then return end

  -- 前锚点：严格位于 T_old 之前的最后一个 tempo marker
  local prev = marker_before(T_old, T_old)

  -- 后锚点：严格位于 T_old 之后的第一个 tempo marker
  local nextm = nil
  for _, tm in ipairs(tempo_markers()) do
    if tm.pos > T_old + 1e-6 then
      if not nextm or tm.pos < nextm.pos then nextm = tm end
    end
  end

  -- T_old 处可能已经有一个 marker（拖动小节本身就是 tempo 标记）
  local here = marker_at(T_old)

  local m_time, num, den, bpm_m
  if prev then
    m_time = prev.pos
    num, den = prev.num, prev.den
    if num <= 0 or den <= 0 then num, den = timesig_at(m_time) end
  else
    m_time = 0.0
    num, den = timesig_at(0)
  end
  if here then
    bpm_m = here.bpm
  elseif prev then
    bpm_m = prev.bpm
  else
    bpm_m = reaper.Master_GetTempo()
  end

  local qn_m    = reaper.TimeMap2_timeToQN(proj, T_old)
  local qn_prev = reaper.TimeMap2_timeToQN(proj, m_time)
  if not qn_m or not qn_prev or qn_m - qn_prev <= 1e-6 then
    status = "这个小节起点没有可调整的前段"
    return
  end

  -- Undo 必须包住 pin_to_time()：它会实际修改 item/take 属性。
  reaper.Undo_BeginBlock()
  pin_to_time()
  snapshot_pins()
  if mode == "note" then snapshot_notes() end

  -- 没有前锚点时，先在工程起点建立一个基准 marker，并记住它的索引。
  -- 旧实现每帧用 ptidx=-1 在 0 秒插入，可能产生重复 marker。
  local prev_idx
  if prev then
    prev_idx = prev.idx
  else
    reaper.SetTempoTimeSigMarker(proj, -1, 0.0, -1, -1,
      bpm_m, num, den, false)
    local base = marker_at(0.0)
    prev_idx = base and base.idx or nil
  end

  -- 旧 marker 交给 anchor 重建，避免同一位置出现两个标记
  if here then reaper.DeleteTempoTimeSigMarker(proj, here.idx) end
  reaper.SetTempoTimeSigMarker(proj, -1, T_old, -1, -1, bpm_m, num, den, false)
  local anchor = marker_at(T_old)

  if not prev_idx or not anchor then
    reaper.Undo_EndBlock("GP: 取消拖动", -1)
    reaper.Undo_DoUndo2(proj)
    pins, note_pins = nil, nil
    status = "无法创建拖动所需的速度标记"
    return
  end

  drag = {
    m = m, T_old = T_old, m_time = m_time, bpm_m = bpm_m,
    num = num, den = den,
    qn_m = qn_m, qn_prev = qn_prev,
    prev_idx = prev_idx,
    anchor_idx = anchor.idx,
    next_t  = nextm and nextm.pos or nil,
    next_qn = nextm and reaper.TimeMap2_timeToQN(proj, nextm.pos) or nil,
    anchor_pos = T_old,
    target = T_old,
  }

  if drag.next_t then
    status = string.format("拖动第 %d 小节线   锚点 %.3fs → %.3fs",
      m, m_time, drag.next_t)
  else
    status = string.format("拖动第 %d 小节线   原速 %.3f（无后锚点）", m, bpm_m)
  end
  reaper.UpdateTimeline()
end

local function apply_drag(target)
  if not drag then return end
  local d = drag
  if math.abs(target - d.target) < 1e-9 then return end

  -- 必须落在两个锚点之间
  if target <= d.m_time + 0.0005 then return end
  if d.next_t and target >= d.next_t - 0.0005 then return end

  local qn_dist = d.qn_m - d.qn_prev
  if qn_dist <= 1e-6 then return end

  -- 1) 前一段：让第 m 小节线精确落到 target
  local new_bpm = qn_dist * 60.0 / (target - d.m_time)
  if new_bpm <= 0.1 or new_bpm > 1000 then return end

  -- 先算出 anchor BPM；越界就拒绝本次移动，不能用钳位值让后锚点漂移。
  local anchor_bpm = d.bpm_m
  if d.next_t and d.next_qn and (d.next_t - target) > 1e-6 then
    local qn_gap = d.next_qn - d.qn_m
    if qn_gap > 1e-6 then
      anchor_bpm = qn_gap * 60.0 / (d.next_t - target)
      if anchor_bpm <= 0.1 or anchor_bpm > 1000 then return end
    end
  end

  reaper.PreventUIRefresh(1)
  reaper.SetTempoTimeSigMarker(proj, d.prev_idx, d.m_time, -1, -1,
    new_bpm, d.num, d.den, false)
  reaper.SetTempoTimeSigMarker(proj, d.anchor_idx, target, -1, -1,
    anchor_bpm, d.num, d.den, false)
  reaper.PreventUIRefresh(-1)
  d.anchor_pos = target
  d.target = target
  tempo_generation = tempo_generation + 1

  status = string.format("第 %d 小节 → %.3fs   前段 %.3f BPM   后段 %.3f BPM",
    d.m, target, new_bpm, anchor_bpm)
  restore_pins()
  reaper.UpdateTimeline()
end

local function end_drag(commit)
  if not drag then return end
  if not commit then
    reaper.Undo_EndBlock("GP: 取消拖动", -1)
    reaper.Undo_DoUndo2(proj)
  else
    if mode == "note" then
      -- 松手时才重写音符 PPQ，拖动期间不阻塞渲染
      restore_notes()
    end
    reaper.Undo_EndBlock("GP: 拖动小节线重算拍速", -1)
  end
  drag = nil
  pins = nil
  note_pins = nil
  midi_cache = {}
  status = "左键拖小节线 | 滚轮缩放 | 中键/右键平移 | 空格播放 | T 换轨 | M 模式 | F 跟随 | D 停靠 | ESC 关闭"
  reaper.UpdateTimeline()
end

-- ---------------------------------------------------------------- draw

local function draw_topbar()
  -- 手柄条底色（比状态栏更深一点，视觉上和水时间轴分开）
  gfx.set(0.11, 0.11, 0.13, 1)
  gfx.rect(0, HANDLE_Y, W, HANDLE_H, true)

  gfx.set(0.16, 0.16, 0.19, 1)
  gfx.rect(0, STATUS_Y, W, TOP_BAR, true)

  -- 模式色条放在底色之后绘制，避免被覆盖。
  if mode == "note" then gfx.set(1.0, 0.62, 0.20, 1)
  else gfx.set(0.30, 1.0, 0.90, 1) end
  gfx.rect(0, STATUS_Y, 4, TOP_BAR, true)

  gfx.set(0.85, 0.88, 0.95, 1)
  gfx.setfont(1, "Arial", 15)
  gfx.x, gfx.y = PAD, STATUS_Y + 5
  gfx.drawstr(string.format("ROOT %.3f BPM  |  %s  |  %s  |  %s",
    reaper.Master_GetTempo(),
    (mode == "note") and "模式A 对音符(钉住)" or "模式B 对音频(变速)",
    status, diag))

  gfx.setfont(3, "Arial", 14)
  gfx.set(follow_play and 0.45 or 0.65, 0.75, 0.85, 0.9)
  gfx.x, gfx.y = math.max(PAD, W - PAD - 72), STATUS_Y + 7
  gfx.drawstr(follow_play and "F 跟随" or "F 手动")
end

local function draw_markers(y0, h)
  local a, b, c = reaper.CountProjectMarkers(proj)
  local n = 0
  if type(a) == "number" then n = a end
  if type(b) == "number" and type(c) == "number" then n = math.max(n, b + c) end
  local drawn = 0

  for i = 0, n - 1 do
    local ret, isrgn, pos, rgnend, name, idx, color =
      reaper.EnumProjectMarkers3(proj, i)
    if ret and type(pos) == "number" then
      -- region 底色（isrgn 在不同版本可能是 1 或 true）
      local is_region = (isrgn == 1 or isrgn == true)
      if is_region and rgnend and rgnend > pos then
        local x1, x2 = t2x(pos), t2x(rgnend)
        if x2 > PAD and x1 < W - PAD then
          local cx1 = clamp(x1, PAD, W - PAD)
          local cx2 = clamp(x2, PAD, W - PAD)
          gfx.set(0.20, 0.34, 0.22, 0.55)
          gfx.rect(cx1, y0, math.max(1, cx2 - cx1), h, true)
        end
      end

      local x = t2x(pos)
      if x >= PAD - 60 and x <= W - PAD + 60 then
        drawn = drawn + 1
        gfx.set(1.0, 0.62, 0.20, 1)
        gfx.line(x, y0, x, y0 + h)

        -- 三角用线画（避免 gfx.triangle 不存在）
        gfx.set(1.0, 0.72, 0.30, 1)
        gfx.line(x - 5, y0, x, y0 + 8)
        gfx.line(x + 5, y0, x, y0 + 8)
        gfx.line(x - 5, y0, x + 5, y0)

        if name and name ~= "" then
          gfx.setfont(3, "Arial", 16)
          gfx.set(1.0, 0.80, 0.45, 1)
          gfx.x, gfx.y = x + 6, y0 + 1
          gfx.drawstr(name)
        end
      end
    end
  end
  diag = string.format("markers %d/%d", drawn, n)
end

local function draw_midi_notes(notes, y0, h)
  if #notes == 0 then return end

  local pmin = notes.pmin or 0
  local pmax = notes.pmax or 127
  local span = math.max(1, pmax - pmin)

  local t1v = view_t0
  local t2v = view_t0 + view_span
  local key_h = math.max(1, h / (span + 1))

  for _, nt in ipairs(notes) do
    if nt.t2 > t1v and nt.t1 < t2v then
      local x1 = t2x(nt.t1)
      local x2 = t2x(nt.t2)
      local cx1 = clamp(x1, PAD, W - PAD)
      local cx2 = clamp(x2, PAD, W - PAD)
      if cx2 > cx1 then
        local y = y0 + h - (nt.pitch - pmin + 1) * key_h
        gfx.set(0.55, 0.78, 1.0, 1)
        gfx.rect(cx1, y, math.max(1, cx2 - cx1), math.max(1, key_h - 0.5), true)
      end
    end
  end
end

-- 音频波形：按 take + item + 视图缓存。保留多个条目，多个 item 不再互相覆盖。
local wave_cache = {}
local wave_cache_count = 0
local WAVE_CACHE_MAX = 12

local function draw_audio_wave(take, item_pos, item_len, y0, h)
  local key = string.format("%s|%.6f|%.6f|%.4f|%.4f|%d|%d|%d",
    tostring(take), item_pos, item_len, view_t0, view_span,
    W, math.floor(y0), math.floor(h))
  local entry = wave_cache[key]

  if not entry then
    local t_start = math.max(item_pos, view_t0)
    local t_end = math.min(item_pos + item_len, view_t0 + view_span)
    local dur = t_end - t_start

    local data, x_start = {}, 0
    if dur > 0 then
      x_start = t2x(t_start)
      local x_end = t2x(t_end)
      local px_w = math.max(1, math.floor(x_end - x_start))

      -- GetAudioAccessorSamples 的 samplerate / numsamples 必须是整数。
      local out_rate = math.floor(math.max(50, math.min(2000, px_w * 2 / dur)))
      local n = math.max(2, math.floor(dur * out_rate))

      local accessor = reaper.CreateTakeAudioAccessor(take)
      if accessor then
        local buf = reaper.new_array(n)
        local ok = reaper.GetAudioAccessorSamples(accessor, out_rate, 1, t_start, n, buf)
        reaper.DestroyAudioAccessor(accessor)

        if ok and ok > 0 then
          local cols = math.min(px_w, n)
          for c = 0, cols - 1 do
            local i0 = math.floor(c / cols * n)
            local i1 = math.max(i0 + 1, math.floor((c + 1) / cols * n))
            local mn, mx = 0, 0
            for i = i0, math.min(i1 - 1, n - 1) do
              local v = buf[i + 1] or 0
              if v < mn then mn = v end
              if v > mx then mx = v end
            end
            data[#data + 1] = { math.max(-1, mn), math.min(1, mx) }
          end
        end
      end
    end

    -- 简单有界缓存：避免长时间平移/缩放后无限增长。
    if wave_cache_count >= WAVE_CACHE_MAX then
      wave_cache, wave_cache_count = {}, 0
    end
    entry = { data = data, x_start = x_start }
    wave_cache[key] = entry
    wave_cache_count = wave_cache_count + 1
  end

  local midy = y0 + h / 2
  local half = h / 2 - 2
  gfx.set(0.45, 0.72, 0.95, 0.9)
  for c, v in ipairs(entry.data) do
    local x = entry.x_start + c - 1
    if x >= PAD and x <= W - PAD then
      gfx.line(x, midy - v[2] * half, x, midy - v[1] * half)
    end
  end
end

local function draw_items(track, y0, h)
  if not track then return end
  local n = reaper.CountTrackMediaItems(track)
  for i = 0, n - 1 do
    local item = reaper.GetTrackMediaItem(track, i)
    local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
    local take = reaper.GetActiveTake(item)
    local is_midi = take and reaper.TakeIsMIDI(take)
    local notes = is_midi and get_midi_notes(take) or nil

    -- MIDI 数据可能超出 item 的 D_LENGTH。内容边界必须取 item 与音符的并集，
    -- 否则音符会画出 item 背景，而放大后 item 离屏又会把音符一起隐藏。
    local content_pos, content_end = pos, pos + len
    if notes and #notes > 0 then
      content_pos = math.min(content_pos, notes.min_t)
      content_end = math.max(content_end, notes.max_t)
    end

    local cx1 = clamp(t2x(content_pos), PAD, W - PAD)
    local cx2 = clamp(t2x(content_end), PAD, W - PAD)
    if cx2 > PAD and cx1 < W - PAD and cx2 > cx1 then
      local ix1 = clamp(t2x(pos), PAD, W - PAD)
      local ix2 = clamp(t2x(pos + len), PAD, W - PAD)
      local item_visible = ix2 > ix1

      -- 底色按内容并集连续绘制；真实 item 范围只保留描边，
      -- 不再出现“背景已经结束、音符还继续”的突兀色块。
      gfx.set(0.14, 0.21, 0.32, 1)
      gfx.rect(cx1, y0, math.max(1, cx2 - cx1), h, true)
      if item_visible then
        gfx.set(0.35, 0.55, 0.80, 1)
        gfx.rect(ix1, y0, math.max(1, ix2 - ix1), h, false)
      end

      if take then
        if is_midi then
          draw_midi_notes(notes, y0 + 14, math.max(10, h - 16))
        else
          draw_audio_wave(take, pos, len, y0 + 14, math.max(10, h - 16))
        end

        -- 只有真实 item 在视口内时才显示它的名字。
        if item_visible then
          local _, nm = reaper.GetSetMediaItemTakeInfo_String(take, "P_NAME", "", false)
          if nm == "" then
            local src = reaper.GetMediaItemTake_Source(take)
            if src then nm = reaper.GetMediaSourceFileName(src, "") end
          end
          if nm and nm ~= "" then
            gfx.setfont(3, "Arial", 16)
            gfx.set(0.85, 0.90, 1, 1)
            gfx.x, gfx.y = ix1 + 4, y0 + 2
            gfx.drawstr(nm)
          end
        end
      end
    end
  end
end

-- 当前视图的网格竖线（跟随 REAPER 项目 Grid）
local function draw_grid_lines(y0, h)
  local _, grid_div = reaper.GetSetProjectGrid(proj, false)
  if not grid_div or grid_div <= 0 then grid_div = 1 end
  local ok1, qn0 = pcall(reaper.TimeMap2_timeToQN, proj, view_t0)
  local ok2, qn1 = pcall(reaper.TimeMap2_timeToQN, proj, view_t0 + view_span)
  if not (ok1 and ok2) or type(qn0) ~= "number" or type(qn1) ~= "number" then
    return
  end

  local step = grid_div
  local qn_span = math.abs(qn1 - qn0)
  while step > 0 and qn_span / step > 300 do step = step * 2 end

  gfx.set(0.19, 0.20, 0.24, 1)
  local qn = math.floor(qn0 / step) * step
  local last_x = -1e9
  while qn <= qn1 do
    local okq, tt = pcall(reaper.TimeMap2_QNToTime, proj, qn)
    if okq and type(tt) == "number" then
      local x = t2x(tt)
      if x >= PAD and x <= W - PAD and x - last_x >= 3 then
        gfx.line(x, y0, x, y0 + h)
        last_x = x
      end
    end
    qn = qn + step
  end
end

-- 小节线（只画线，不带文字），用于轨道区
local function draw_measure_lines_only(y0, h)
  local m0 = math.max(1, measure_at(view_t0) - 1)
  local m1 = measure_at(view_t0 + view_span) + 2
  for m = m0, m1 do
    local t = measure_start(m)
    if t and t > view_t0 - view_span and t < view_t0 + view_span * 2 then
      local x = t2x(t)
      if x >= PAD and x <= W - PAD then
        if drag and m == drag.m then gfx.set(1.0, 0.62, 0.20, 0.95)
        elseif hover_m == m then gfx.set(0.58, 0.80, 1.0, 0.95)
        else gfx.set(0.35, 0.62, 0.95, 0.9) end
        gfx.line(x, y0, x, y0 + h)
      end
    end
  end
end

local function draw_timeline()
  local y0 = TIMELINE_Y
  gfx.set(0.10, 0.11, 0.13, 1)
  gfx.rect(PAD, y0, canvas_w(), TIMELINE_H, true)

  local m0 = math.max(1, measure_at(view_t0) - 1)
  local m1 = measure_at(view_t0 + view_span) + 2

  -- 网格线：跟随 REAPER 项目 Grid 设置（1/4、1/8、1/16…）
  draw_grid_lines(y0, TIMELINE_H)

  draw_markers(y0, TIMELINE_H)

  for m = m0, m1 do
    local t = measure_start(m)
    if t and t > view_t0 - view_span and t < view_t0 + view_span * 2 then
      local x = t2x(t)
      local hot = drag and (m == drag.m)
      if hot then gfx.set(1, 0.55, 0.15, 1)
      elseif hover_m == m then gfx.set(0.62, 0.84, 1.0, 1)
      else gfx.set(0.35, 0.62, 0.95, 1) end
      gfx.line(x, y0, x, y0 + TIMELINE_H)

      gfx.setfont(2, "Arial", 18)
      gfx.set(0.80, 0.85, 0.95, 1)
      gfx.x, gfx.y = x + 3, y0 + 3
      gfx.drawstr(tostring(m))

      gfx.set(0.55, 0.58, 0.65, 1)
      gfx.x, gfx.y = x + 3, y0 + TIMELINE_H - 16
      gfx.drawstr(string.format("%.3fs", t))
    end
  end

  if drag then
    local x = t2x(drag.target)
    if x >= PAD and x <= W - PAD then
      gfx.set(1, 0.85, 0.2, 0.95)
      local yy = y0
      while yy < y0 + TIMELINE_H do
        gfx.line(x, yy, x, math.min(yy + 3, y0 + TIMELINE_H))
        yy = yy + 6
      end
    end
  end

  gfx.set(0.35, 0.37, 0.42, 1)
  gfx.rect(PAD, y0, canvas_w(), TIMELINE_H, false)
end

local function draw_track_row()
  local y0 = TIMELINE_Y + TIMELINE_H + TRACK_GAP
  local h = math.max(40, H - y0 - 8)
  local tr = display_track()

  gfx.set(0.09, 0.10, 0.12, 1)
  gfx.rect(PAD, y0, canvas_w(), h, true)

  gfx.setfont(2, "Arial", 18)
  gfx.set(0.70, 0.75, 0.85, 1)
  gfx.x, gfx.y = PAD + 4, y0 + 2
  gfx.drawstr(string.format("TRACK: %s   (T 切换)", track_name(tr)))

  draw_items(tr, y0 + 18, math.max(8, h - 22))

  -- 网格线也延伸到轨道区
  draw_grid_lines(y0, h)

  -- 小节线也延伸到轨道区
  draw_measure_lines_only(y0, h)

  -- marker 竖线贯穿到轨道区
  local mn = 0
  local ca, cb, cc = reaper.CountProjectMarkers(proj)
  if type(ca) == "number" then mn = ca end
  if type(cb) == "number" and type(cc) == "number" then mn = math.max(mn, cb + cc) end
  for i = 0, mn - 1 do
    local ret, isrgn, pos = reaper.EnumProjectMarkers3(proj, i)
    if ret and type(pos) == "number" then
      local x = t2x(pos)
      if x >= PAD and x <= W - PAD then
        gfx.set(1.0, 0.62, 0.20, 0.85)
        gfx.line(x, y0, x, y0 + h)
      end
    end
  end

  gfx.set(0.35, 0.37, 0.42, 1)
  gfx.rect(PAD, y0, canvas_w(), h, false)
end

-- ---------------------------------------------------------------- loop

-- 播放位置 + 编辑游标
-- 把手放在时间轴上方的独立条带里（HANDLE_Y..HANDLE_H），
-- 与标尺完全不重叠，拖把手时不可能误触小节线。
local function draw_cursors(y0, h)
  -- 播放位置：青色，实时跟随
  local playing = (reaper.GetPlayState() & 1) ~= 0
  local px = t2x(reaper.GetPlayPosition())
  if px >= PAD and px <= W - PAD then
    gfx.set(0.30, 1.0, 0.90, playing and 0.95 or 0.55)
    gfx.line(px, y0, px, y0 + h)
    -- 手柄条里的播放位置小方块（只读）
    gfx.set(0.30, 1.0, 0.90, 0.9)
    gfx.rect(px - 4, HANDLE_Y + HANDLE_H - 9, 9, 7, true)
  end

  -- 编辑光标：黄色线 + 手柄条里的三角把手
  local x = t2x(reaper.GetCursorPosition())
  if x >= PAD and x <= W - PAD then
    gfx.set(1.0, 0.95, 0.30, 0.95)
    gfx.line(x, y0, x, y0 + h)

    gfx.set(1.0, 0.95, 0.30, 1)
    local ty0 = HANDLE_Y + 3
    local ty1 = HANDLE_Y + HANDLE_H - 3
    gfx.line(x - 7, ty0, x, ty1)
    gfx.line(x + 7, ty0, x, ty1)
    gfx.line(x - 7, ty0, x + 7, ty0)
  end
  return x
end

local function find_line_at(mx)
  local best, bestd = nil, HIT_PX
  local m0 = math.max(1, measure_at(view_t0) - 1)
  local m1 = measure_at(view_t0 + view_span) + 2
  for m = m0, m1 do
    local t = measure_start(m)
    if t then
      local d = math.abs(t2x(t) - mx)
      if d <= bestd then best, bestd = m, d end
    end
  end
  return best
end

local function main()
  local nw, nh = gfx.w, gfx.h
  if nw and nw > 100 then W = nw end
  if nh and nh > 80 then H = nh end
  watch_tempo_map()

  -- 一帧内可能积压多个按键，循环取干净，避免空格被吞掉
  local quit = false
  while true do
    local ch = gfx.getchar()
    if ch == 0 then break end
    if ch == -1 then quit = true break end

    if ch == 27 then                      -- ESC：取消拖动 / 关窗
      if drag then end_drag(false) else quit = true end
      break
    elseif ch == 32 then                  -- 空格：播放 / 停止
      reaper.Main_OnCommand(40044, 0)
    elseif ch == 100 or ch == 68 then     -- D：停靠
      local d = gfx.dock()
      gfx.dock((d and d > 0) and 0 or 1)
    elseif ch == 116 or ch == 84 then     -- T：换轨
      local cnt = reaper.CountTracks(proj)
      if cnt > 0 then
        forced_track = ((forced_track or 0) % cnt) + 1
        midi_cache = {}
      end
    elseif ch == 109 or ch == 77 then     -- M：模式
      mode = (mode == "note") and "audio" or "note"
      midi_cache = {}
    elseif ch == 102 or ch == 70 then     -- F：自动跟随
      follow_play = not follow_play
    end
  end

  if quit then
    if drag then end_drag(false) end
    gfx.quit()
    return
  end

  local mx, my = gfx.mouse_x, gfx.mouse_y
  local cap = gfx.mouse_cap
  local y0 = TIMELINE_Y
  local in_canvas = (my >= y0 and my <= y0 + TIMELINE_H)
  hover_m = nil
  if not drag and my >= TIMELINE_Y then hover_m = find_line_at(mx) end

  -- 播放时自动滚动：播放头越过 85% 就把视图推过去（平滑，不跳）
  if follow_play and (reaper.GetPlayState() & 1) ~= 0 and not drag and not pan then
    local pp = reaper.GetPlayPosition()
    local frac = (pp - view_t0) / view_span
    if frac > 0.85 or frac < 0.0 then
      local target_t0 = pp - view_span * 0.25
      view_t0 = view_t0 + (target_t0 - view_t0) * 0.15
    end
  end

  local wheel = gfx.mouse_wheel
  if wheel and wheel ~= 0 then
    local mt = x2t(mx)
    view_span = clamp(view_span * (wheel > 0 and 0.85 or 1 / 0.85), 0.5, 600)
    local frac = (mx - PAD) / canvas_w()
    view_t0 = mt - frac * view_span
    gfx.mouse_wheel = 0
  end

  -- 中键或右键平移
  if (cap & 4) ~= 0 or (cap & 2) ~= 0 then
    if not pan then
      pan = { x = mx, t0 = view_t0 }
    else
      view_t0 = pan.t0 - (mx - pan.x) / canvas_w() * view_span
    end
  else
    pan = nil
  end

  if (cap & 1) ~= 0 then
    if drag then
      local raw = x2t(mx)
      local tgt = snap_time(raw)
      local nt = snap_to_notes(raw)
      if nt and math.abs(nt - raw) < math.abs(tgt - raw) then
        tgt = nt
      end
      apply_drag(tgt)
    elseif cursor_drag then
      local raw = x2t(mx)
      local tgt = snap_time(raw)
      local nt = snap_to_notes(raw)
      if nt then tgt = nt end
      reaper.SetEditCurPos(tgt, false, false)
    else
      local cx = t2x(reaper.GetCursorPosition())
      -- 把手只在上方独立条带里命中，绝不与小节线重叠
      if my >= HANDLE_Y and my <= HANDLE_Y + HANDLE_H and math.abs(mx - cx) <= 10 then
        cursor_drag = true
      elseif my >= TIMELINE_Y then
        local m = find_line_at(mx)
        if m then begin_drag(m) end
        if not m and in_canvas then
          -- 与 REAPER 标尺一致：空白处点击直接定位编辑光标。
          reaper.SetEditCurPos(snap_time(x2t(mx)), true, false)
        end
      end
    end
  else
    if drag then end_drag(true) end
    cursor_drag = false
  end

  draw_topbar()
  draw_timeline()
  draw_track_row()
  draw_cursors(TIMELINE_Y, H - TIMELINE_Y - 4)
  gfx.update()
  reaper.defer(main)
end

reaper.defer(main)
