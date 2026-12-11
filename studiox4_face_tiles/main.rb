# ============================================================================
#  StudioX4 面磁磚分割 (StudioX4 Face Tiles)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
#  本外掛與其產生的幾何均帶有 StudioX4 數位戳印（屬性字典 "StudioX4"）。
#  免費供非商業使用。修改、再散布和商業使用須另行授權。詳見 LICENSE.txt。
# ============================================================================
#
# StudioX4 面磁磚分割 — main
#
# 用法：選取要貼磚的牆面、地坪或樑底，點選放樣位置及方向。
#
# 幾何約定（Lynch 2026-08-06 拍板）
#   * 「60×60 磚」的 60 是**模數**：網格 600 一格，勾縫 3mm 騎在格線上各佔 1.5mm，
#     磚身實際 597。這樣地磚與牆磚的縫才會落在同一條 600 的線上。
#   * 打底 20mm（整面一塊）＋ 磁磚 10mm（逐片），兩者皆可調。
#   * 有地坪時牆磚從完成地坪起排；獨立牆面依點選高度向上、向下排磚。
#
# 牆的長邊可獨立水平或垂直。標準模數一致時延續所有地坪垂直接縫，
# 不同模數或斜交時使用實際地坪接縫作共同基準點。

# ⚠ 一律用 Sketchup.require 且**不帶副檔名** —— Extension Warehouse 加密後檔案會變成
#   .rbe，寫死 .rb 或用 require/require_relative 都會找不到檔。
require 'json'
Sketchup.require(File.join(File.dirname(__FILE__), 'studiox4_shared'))
Sketchup.require(File.join(File.dirname(__FILE__), 'update_entry'))
Sketchup.require(File.join(File.dirname(__FILE__), 'planning'))
Sketchup.require(File.join(File.dirname(__FILE__), 'tool'))

module StudioX4
module FaceTiles

  # ---- 數位戳印（Lynch 2026-08-07）----
  # 目的：打開檔案就知道是誰做的、用什麼參數做的。
  # 誠實話：這是**辨識與嚇阻**，不是防拷貝 —— Ruby 外掛是明碼，任何檢查都拿得掉。
  # 真正有用的是「戳印跟著幾何走」：屬性字典存在 .skp 裡，轉手、改名、重新群組都還在。
  VERSION  = '1.13.1'
  TOOLNAME = 'X4面磁磚分割系統'
  SETTINGS_SECTION = 'StudioX4.FaceTiles'.freeze
  SETTINGS_KEY = 'LastSettings'.freeze
  # 作者／網址／版權／字典名一律取自共用層（studiox4_shared.rb），
  # 這樣以後新增的 StudioX4 外掛改一處就好。共用層沒載入時退回本地值。
  AUTHOR     = defined?(StudioX4::AUTHOR)     ? StudioX4::AUTHOR     : 'StudioX4 乘四建築師事務所'
  URL        = defined?(StudioX4::URL)        ? StudioX4::URL        : 'https://www.studiox4.com'
  COPYRIGHT  = defined?(StudioX4::COPYRIGHT)  ? StudioX4::COPYRIGHT  : '© 2026 StudioX4'
  STAMP_DICT = defined?(StudioX4::STAMP_DICT) ? StudioX4::STAMP_DICT : 'StudioX4'

  # 水平面判定放寬到 15°，讓「有洩水坡的浴室地板」仍當地板處理；
  # 座標系建在面自己的平面上（見 frame_for），所以斜面也會貼在斜面上。
  HORIZ_COS    = 0.966     # cos(15°)
  SURFACE_LABELS = { floor: '地板', wall: '牆面', ceiling: '天花' }.freeze
  WALL_ORIENTATIONS = [[:horizontal, '水平（長邊橫放）'], [:vertical, '垂直（長邊直放）']].freeze
  SIZE_FIELDS = { mod_u: '磁磚模數 寬 (cm)', mod_v: '磁磚模數 長 (cm)', grout: '勾縫寬 (cm)',
                  tile_t: '磁磚厚 (cm)', base_t: '打底厚 (cm)' }.freeze
  MIN_MOD_MM   = 20.0
  MAX_MOD_MM   = 3000.0
  MAX_GROUT_MM = 30.0
  MAX_T_MM     = 200.0
  METRIC_UNITS_MM = { 'mm' => 1.0, 'cm' => 10.0, 'm' => 1000.0 }.freeze
  WARN_TILES   = 4000

  # 勾縫不做模型（空縫），所以沒有勾縫材質 —— 縫裡看到的就是打底
  MAT = {
    # 磁磚不列在這裡：故意不上材質，讓使用者自己貼（見 tile_one 尾端說明）
    base:  ['X4_打底',   [168, 164, 158]],
    trim:  ['X4_收邊條', [148, 150, 155]]
  }

  # L 型角條（鳩尾接用）—— Lynch 2026-08-07 指定，兩個值固定不開放調整
  L_TRIM_T_MM   = 2.0    # 料厚
  L_TRIM_OUT_MM = 5.0    # 突出磚面多少

  # 排列方式 —— 錯縫（running bond）沿「面內第一軸」逐列位移。
  # 地板沿 v 排列、沿 u 位移；牆面水平錯縫，列高從完成地坪或獨立放樣點起算。
  BOND_MODES = [
    [:stack,   0.0,       '齊縫（正貼，縫對縫）'],
    [:half,    1.0 / 2.0, '錯縫 1/2（工字砌 running bond）'],
    [:third,   1.0 / 3.0, '錯縫 1/3（長條磚常用）'],
    [:quarter, 1.0 / 4.0, '錯縫 1/4']
  ]

  # 凸角（外角）的收法 —— Lynch 指定的三種實務做法
  CORNER_MODES = [
    [:butt,  '鳩尾接＋L型角條（兩邊露磚斷面，料厚 0.2 cm、突出磚面 0.5 cm）'],
    [:trim,  '收邊條（口字型，斷面＝磚厚見方，兩面的磚撞上去）'],
    [:miter, '45° 對接（兩面的磚各切 45，在角上合成尖角）']
  ]

  # ============================ 數位戳印 ============================
  # 戳印寫進 SketchUp 的屬性字典，跟著 .skp 走 —— 轉手、改名、重新群組都還在，
  # 而且順便就是一份「這批磚是用什麼參數做的」紀錄（比註解可靠，因為它不會忘記更新）。
  def self.stamp_payload(o = nil)
    h = { 'tool' => 'StudioX4 面磁磚分割',
          'version' => VERSION,
          'author' => AUTHOR,
          'url' => URL,
          'copyright' => COPYRIGHT,
          'stamped_at' => Time.now.strftime('%Y-%m-%d %H:%M:%S %z') }
    h['build'] = fingerprint if fingerprint
    if o
      h['module_mm']  = "#{o[:mod_u_mm].round(1)}×#{o[:mod_v_mm].round(1)}"
      h['grout_mm']   = o[:grout_mm].round(2)
      h['tile_t_mm']  = o[:tile_t_mm].round(2)
      h['base_t_mm']  = o[:base_t_mm].round(2)
      h['bond']       = o[:bond].to_s
      h['bond_label'] = o[:bond_label].to_s
      h['corner']     = o[:corner].to_s
      h['datum_mode'] = o[:mode].to_s
      h['horizontal'] = o[:horizontal].to_s
      h['wall_orientation'] = o[:wall_orientation].to_s
    end
    h
  end

  def self.stamp!(ent, o = nil)
    return unless ent && ent.respond_to?(:set_attribute)
    stamp_payload(o).each { |k, v| ent.set_attribute(STAMP_DICT, k, v) }
  rescue => e
    dbg("戳印失敗：#{e.class}")
  end

  # 檔案指紋只給我們自己核對版本用，**不放進「關於」視窗** ——
  # 那段字對外人來說又長又怪（Lynch 2026-08-07）。要看就在 Ruby 主控台打：
  #   StudioX4::FaceTiles.build_info
  def self.fingerprint
    @fingerprint ||= begin
      # 用 __FILE__ 而不是寫死 'main.rb' —— 加密後這支檔案叫 main.rbe
      src = __FILE__
      if defined?(StudioX4.fingerprint)
        StudioX4.fingerprint(src)
      else
        require 'digest'
        Digest::SHA256.file(src).hexdigest[0, 16]
      end
    rescue StandardError, LoadError
      nil
    end
  end

  def self.build_info
    "StudioX4 面磁磚分割 v#{VERSION}  build #{fingerprint || '?'}  (#{__FILE__})"
  end

  # 對外的「關於」：只講這是什麼、誰做的、去哪裡找我們。
  def self.about_text
    "StudioX4 面磁磚分割　v#{VERSION}\n\n" \
    "可單獨選取牆面、地坪或樑底，在面上點選起排位置。\n" \
    "地坪與牆面一起放樣時可依地磚接縫起排，並可選齊縫、錯縫與凸角收邊。\n\n" \
    "#{AUTHOR}\n#{URL}\n#{COPYRIGHT}\n\n" \
      "產生的每個群組都會記錄本次使用的參數，方便日後查對。\n" \
      "免費供非商業使用。修改及商業使用須另行授權。"
  end

  # ---- 除錯掛勾（測試腳本可設 FaceTiles.dbg = lambda { |m| ... }）----
  def self.dbg=(pr); @dbg = pr; end
  def self.dbg(m); @dbg.call(m) if @dbg; end

  # ============================ 小工具 ============================
  def self.mm(v); v.to_f.mm; end
  def self.to_mm(len); len.to_f / 1.mm; end
  def self.cm_text(millimetres); format('%.12g', millimetres.to_f / 10.0); end

  def self.material(model, key)
    name, rgb = MAT[key]
    m = model.materials[name]
    return m if m
    m = model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb)
    m
  end

  def self.vscale(v, k); Geom::Vector3d.new(v.x * k, v.y * k, v.z * k); end
  def self.vsub(a, b);   Geom::Vector3d.new(a.x - b.x, a.y - b.y, a.z - b.z); end

  def self.unit(v)
    l = v.length.to_f
    return nil if l < 1e-9
    Geom::Vector3d.new(v.x / l, v.y / l, v.z / l)
  end

  # 面的重心（外環頂點平均）——磚片與縫條都是凸形，足夠可靠
  def self.centroid(face)
    pts = face.outer_loop.vertices.map(&:position)
    x = pts.inject(0.0) { |a, p| a + p.x }
    y = pts.inject(0.0) { |a, p| a + p.y }
    z = pts.inject(0.0) { |a, p| a + p.z }
    n = pts.length.to_f
    Geom::Point3d.new(x / n, y / n, z / n)
  end

  def self.copy_face(ents, face)
    base = ents.add_face(face.outer_loop.vertices.map(&:position))
    raise GenerationError, '無法複製打底面。' unless base && base.valid?

    loops = face.loops
    loops.each do |lp|
      next if lp.outer?
      opening = ents.add_face(lp.vertices.map(&:position))
      raise GenerationError, '無法完整複製打底開口。' unless opening && opening.valid? && opening != base

      opening.erase!
    end
    unless base.valid? && base.loops.length == loops.length
      raise GenerationError, '無法完整複製打底開口。'
    end
    base
  end

  # ============================ 面的局部座標系 ============================
  # 【2026-08-06 對抗性審查修正】舊版把座標系原點放在「放樣點」、軸向用全域 u/v/Z，
  # 而 local() 只保留 s、t 兩個分量、丟掉沿法向的分量；world() 再從放樣點重建
  #   ⇒ 磚會被放到「通過放樣點的平面」上，而不是面上。
  #   放樣點離牆 3m，磚就浮在離牆 2.98m 的半空中（打底/勾縫走真實頂點，留在牆上，三層分家）。
  # 修正：座標系一律建在**面自己的平面**上 —— 原點投影到 face.plane、兩軸取面內分量。
  #      s/t 的相位不受影響（投影方向 ⟂ a1、a2），所以對縫仍然成立。
  #
  # 回傳 { ok:, kind:, o:, a1:, a2:, p1:, p2:, off1:, off2:, n:, why: }
  def self.frame_for(face, ctx)
    n0 = face.normal
    z  = Geom::Vector3d.new(0, 0, 1)
    u  = ctx[:u]; v = ctx[:v]
    pu = ctx[:mod_u]; pv = ctx[:mod_v]
    o1 = ctx[:off_u]; o2 = ctx[:off_v]
    ffl = ctx[:ffl]; datum = ctx[:datum]

    if n0.z.abs > HORIZ_COS
      # ---- 水平面（地板／天花，含洩水坡）----
      # 天花只改變擠出方向，列軸維持與地板相同，讓錯縫相位一致。
      upward = n0.z.positive? ? n0 : vscale(n0, -1.0)
      n   = ctx[:role] == :ceiling ? vscale(upward, -1.0) : upward
      a1  = unit(vsub(u, vscale(upward, u % upward)))
      return { ok: false, why: '面幾何退化，無法建立座標系' } unless a1
      a2  = unit(upward * a1)
      return { ok: false, why: '面幾何退化，無法建立座標系' } unless a2
      o   = datum.project_to_plane(face.plane)
      { ok: true, kind: ctx[:role] == :ceiling ? :ceiling : :floor, n: n, o: o, a1: a1, a2: a2,
        p1: pu, p2: pv, off1: o1, off2: o2 }
    else
      # ---- 立面 ----
      w = unit(z * n0)                          # 牆底線方向（水平、在牆面內）
      return { ok: false, why: '面法向異常' } unless w
      base = (w % u).abs >= (w % v).abs ? u : v
      short, long = [pu, pv].minmax
      ph, pvt = ctx[:wall_orientation] == :vertical ? [short, long] : [long, short]
      # 有地坪先判室內側；獨立牆或樑側採用點選面側及共邊方向。
      cen = face.bounds.center
      sd  = interior_side(face, n0, ctx[:floorface], ctx[:work]) || ctx[:side]
      sd  = ((vsub(datum, cen)) % n0) >= 0 ? 1.0 : -1.0 if sd.nil?
      n   = sd > 0 ? n0 : vscale(n0, -1.0)
      a2  = unit(vsub(z, vscale(n, z % n)))     # 面內的「上」
      return { ok: false, why: '面近乎水平，無法定義垂直方向' } unless a2
      a1c = unit(a2 * n)                        # 面內水平
      return { ok: false, why: '面幾何退化，無法建立座標系' } unless a1c
      sgn = (a1c % base) >= 0 ? 1.0 : -1.0
      a1  = vscale(a1c, sgn)
      # 在原面內移到共同標高，斜牆也能保留正確的磚面位置。
      o0  = datum.project_to_plane(face.plane)
      level = ctx[:independent] ? datum.z.to_f : ffl
      o   = a2.z.abs > 1e-9 ? o0.offset(a2, (level - o0.z.to_f) / a2.z) : o0
      { ok: true, kind: :wall, n: n, o: o, a1: a1, a2: a2,
        p1: ph, p2: pvt, off1: (o1.zero? ? 0.0 : -ph * 0.5),
        off2: (ctx[:independent] && !o2.zero? ? -pvt * 0.5 : 0.0), independent: ctx[:independent] }
    end
  end

  # ============================ 2D 裁切（Sutherland–Hodgman）============================
  # 用「磚格矩形」（凸）去裁「面的輪廓」（可凹）——這個方向 SH 才成立。
  def self.sh_clip(poly, smin, tmin, smax, tmax)
    out = poly
    tests = [
      [lambda { |q| q[0] >= smin - 1e-9 }, :s, smin],
      [lambda { |q| q[0] <= smax + 1e-9 }, :s, smax],
      [lambda { |q| q[1] >= tmin - 1e-9 }, :t, tmin],
      [lambda { |q| q[1] <= tmax + 1e-9 }, :t, tmax]
    ]
    tests.each do |ins, axis, val|
      inp = out
      return [] if inp.empty?
      out = []
      prev = inp.last
      inp.each do |cur|
        ci = ins.call(cur); pi = ins.call(prev)
        if ci
          out << cross(prev, cur, axis, val) unless pi
          out << cur
        elsif pi
          out << cross(prev, cur, axis, val)
        end
        prev = cur
      end
    end
    dedupe(out)
  end

  # 牆的構造往哪一側長？
  #
  # 舊做法是「往放樣點那一側」，因為面的法向不可信（SketchUp 畫圖翻面極常見）。
  # 但只要房間不是凸多邊形 —— 有柱子、有轉折、有隔間端部 —— 放樣點就可能落在某個面的
  # **背面**，那一面的 30mm 構造就整包往牆裡／柱裡長。Lynch 2026-08-06 的檔案就是這樣。
  #
  # 改用地板輪廓當權威：地板面的多邊形就是房間的可用範圍（柱子的腳印本來就被挖掉了）。
  # 從牆的底線中點往兩側各推 50mm 投影到地板平面，哪一側落在地板裡面，哪一側就是室內。
  # 回傳 +1 / -1（相對 n0），無法判定時回傳 nil，由呼叫端退回放樣點法。
  def self.interior_side(face, n0, floorfaces, work)
    ff = Array(floorfaces).select { |f| f && f.valid? }
    return nil if ff.empty?
    h = Geom::Vector3d.new(n0.x, n0.y, 0)
    return nil if h.length.to_f < 1e-9
    h = unit(h)
    eps = mm(50.0)
    zmin = face.vertices.map { |v| v.position.z.to_f }.min
    cands = []
    face.edges.each do |e|
      a = e.start.position; b = e.end.position
      next unless (a.z.to_f - zmin).abs < mm(1.0) && (b.z.to_f - zmin).abs < mm(1.0)
      cands << Geom::Point3d.linear_combination(0.5, a, 0.5, b)
    end
    cands << face.bounds.center
    inside = lambda do |m, sgn|
      ff.any? do |f0|
        work.record(:classifications)
        q = Geom::Point3d.new(m.x + h.x * eps * sgn, m.y + h.y * eps * sgn, m.z)
                       .project_to_plane(f0.plane)
        begin
          f0.classify_point(q) == Sketchup::Face::PointInside
        rescue
          false
        end
      end
    end
    cands.each do |m|
      ip = inside.call(m,  1.0)
      im = inside.call(m, -1.0)
      return  1.0 if ip && !im
      return -1.0 if im && !ip
    end
    nil
  end

  # 一般半平面裁切：保留 c0 + c1*s + c2*t >= k 的部分
  def self.clip_halfplane(poly, c0, c1, c2, k)
    return [] if poly.empty?
    return c0 >= k ? poly : [] if c1.abs < 1e-12 && c2.abs < 1e-12
    out = []
    prev = poly.last
    pv = c0 + c1 * prev[0] + c2 * prev[1] - k
    poly.each do |cur|
      cv = c0 + c1 * cur[0] + c2 * cur[1] - k
      if cv >= 0
        if pv < 0
          r = pv / (pv - cv)
          out << [prev[0] + (cur[0] - prev[0]) * r, prev[1] + (cur[1] - prev[1]) * r]
        end
        out << cur
      elsif pv >= 0
        r = pv / (pv - cv)
        out << [prev[0] + (cur[0] - prev[0]) * r, prev[1] + (cur[1] - prev[1]) * r]
      end
      prev = cur; pv = cv
    end
    dedupe(out)
  end

  # 凸多邊形減去凸方塊，回傳「在方塊外」的碎片（每片仍是凸的）。
  # hps = 4 個半平面 [a0,a1,a2,k]（意義：a0+a1*s+a2*t >= k），交集就是要挖掉的方塊。
  # 標準的凸差分解：第 i 片 = poly ∩ NOT(h_i) ∩ h_1 ∩ … ∩ h_(i-1)。
  # 方塊沒碰到 poly 時，第一刀就把整個 poly 原封不動吐回來。
  def self.subtract_box(poly, hps)
    out = []
    acc = poly
    hps.each do |a0, a1, a2, k|
      piece = clip_halfplane(acc, -a0, -a1, -a2, -k)
      out << piece if piece.length >= 3
      acc = clip_halfplane(acc, a0, a1, a2, k)
      break if acc.length < 3
    end
    out
  end

  # 半平面交集 → 凸多邊形（用一個夠大的框當起點）
  def self.box_polygon(hps, smin, tmin, smax, tmax)
    poly = [[smin, tmin], [smax, tmin], [smax, tmax], [smin, tmax]]
    hps.each do |a0, a1, a2, k|
      poly = clip_halfplane(poly, a0, a1, a2, k)
      return [] if poly.length < 3
    end
    poly
  end

  # ============================ 凸角（外角）的角落元件 ============================
  # 角落元件是「沿共用邊擠出的稜柱」。斷面用 (dA, dB) 表示：
  #   dA ＝ 離 A 面的距離（沿 A 的室內法向），dB ＝ 離 B 面的距離。
  # 兩個法向不一定正交（非 90° 的柱角），所以解 2×2 還原成世界座標。
  def self.wedge_pt(p0, na, nb, ev, da, db, e)
    c = na % nb
    den = 1.0 - c * c
    return nil if den.abs < 1.0e-9
    al = (da - c * db) / den
    be = (db - c * da) / den
    p0.offset(na, al).offset(nb, be).offset(ev, e)
  end

  # 把「角磚」跟旁邊那片整磚焊成一片 —— Lynch 2026-08-07：
  # 45° 對接應該是「左邊那塊整磚切 45 接右邊那塊整磚切 45」，不是又多切兩小塊。
  # 幾何上兩者一樣，差別在中間那道面留著就會多兩條線，看起來就是「多貼了一塊」。
  # 做法：刪掉平面 (p−gp)·gn = dist 上的**內部**面（每條邊都被 ≥3 個面共用），
  #       再把因此變成共面的邊焊掉。沒有鄰磚時那道面是外表面，會被自動略過。
  # 45° 對接：把角落那片**整磚**的「外緣端邊」往外推一個磚厚 —— 端面自然變成 45°，
  # 而且從頭到尾都是同一片磚。Lynch 2026-08-07：「應該是左邊那塊完整的切 45 接右邊那塊
  # 完整的切 45，而不是又切兩個小塊」。
  #
  # 為什麼不用「另做一塊角磚再焊掉中間那道面」：試過，SketchUp 會把角磚底面跟鄰磚底面
  # 自動合併，導致「內部面」的判準失準 —— 條件嚴就焊不掉（留下兩條線），
  # 條件鬆就刪錯面把實體開 24 條破邊。移動頂點不刪任何面，實體全程封閉。
  def self.miter_edge(ents, org, n, corner, bt, tt)
    tol = mm(0.05)
    gp, gn, ev, elo, ehi = corner.values_at(:p0, :nb, :ev, :elo, :ehi)
    vs = ents.grep(Sketchup::Face).flat_map { |f| f.valid? ? f.vertices : [] }.uniq.select do |v|
      p = v.position
      d = p - gp
      along = d % ev
      along >= elo - tol && along <= ehi + tol &&
        (((p - org) % n) - (bt + tt)).abs < tol && ((d % gn) - bt).abs < tol
    end
    return 0 if vs.empty?
    ents.transform_entities(Geom::Transformation.translation(vscale(gn, tt)), vs)
    vs.length
  end

  # 一段稜柱：斷面 cross = [[dA,dB], …]，沿 ev 從 e0 擠到 e1
  def self.corner_seg(group, p0, na, nb, ev, cross, e0, e1)
    return nil if (e1 - e0).abs < mm(0.2)
    pts = cross.map { |da, db| wedge_pt(p0, na, nb, ev, da, db, e0) }
    return nil if pts.any?(&:nil?) || pts.length < 3
    ents = group.entities
    f = ents.add_face(pts)
    return nil unless f && f.valid?

    depth = e1 - e0
    f.pushpull((f.normal % ev) > 0 ? depth : -depth)
    origin = pts.first
    area = (1...(pts.length - 1)).sum do |i|
      ((pts[i] - origin) * (pts[i + 1] - origin)) % ev
    end.abs * 0.5
    expected = area * depth.abs
    volume = group.volume
    volume > 0 && (volume - expected).abs <= [expected * 1e-5, mm(0.05)**3].max
  end

  def self.erase_loose_edges(ents)
    loose = ents.grep(Sketchup::Edge).select { |edge| edge.faces.empty? }
    ents.erase_entities(loose) unless loose.empty?
  end

  def self.cross(a, b, axis, val)
    if axis == :s
      d = b[0] - a[0]
      r = d.abs < 1e-12 ? 0.0 : (val - a[0]) / d
      [val, a[1] + (b[1] - a[1]) * r]
    else
      d = b[1] - a[1]
      r = d.abs < 1e-12 ? 0.0 : (val - a[1]) / d
      [a[0] + (b[0] - a[0]) * r, val]
    end
  end

  # ⚠ 容差一定要**大於** SketchUp 自己的併點容差（0.001 inch ≈ 0.0254mm）。
  #   原本用 1e-7 inch（≈2.5 奈米）：0.01mm 寬的細長裁磚不會被我併掉，
  #   卻會被 SketchUp 併掉 → add_face 抱怨重複點 → 那片磚缺掉。
  DEDUPE_TOL = 0.05.mm
  def self.dedupe(pts)
    return pts if pts.length < 2
    t = DEDUPE_TOL
    o = []
    pts.each do |p|
      l = o.last
      next if l && (p[0] - l[0]).abs < t && (p[1] - l[1]).abs < t
      o << p
    end
    o.pop if o.length > 1 && (o.first[0] - o.last[0]).abs < t && (o.first[1] - o.last[1]).abs < t
    o
  end

  def self.area2d(pts)
    signed_area2d(pts).abs
  end

  def self.signed_area2d(pts)
    return 0.0 if pts.length < 3
    x, y = pts.first
    (1...(pts.length - 1)).sum do |i|
      a, b = pts[i], pts[i + 1]
      (a[0] - x) * (b[1] - y) - (b[0] - x) * (a[1] - y)
    end * 0.5
  end

  def self.local(p, org, a1, a2)
    d = p - org
    [d % a1, d % a2]
  end

  def self.world(torg, a1, a2, s, t)
    torg.offset(a1, s).offset(a2, t)
  end

  # ============================ 單一面貼磚 ============================
  def self.tile_one(model, ents, face, fr, o, cells)
    n, a1, a2, org = fr.values_at(:n, :a1, :a2, :o)
    bt, tt = o.values_at(:base_t, :tile_t)

    fails = []
    # pushpull 失敗多半不 raise（回傳 nil），必須自己驗。
    # 注意：SketchUp 擠出後原 face 參照留在**底面**不動，所以不能用「面移動了多少」判斷
    #      （實測全部回報位移 0，但幾何其實是對的）。改驗「有沒有長成實體」：
    #      獨立面的每條邊只有 1 個相鄰面；成功擠出後側牆補上，每條邊都會有 ≥2 個面。
    push = lambda do |f, dist, tag|
      return false unless f && f.valid?
      begin
        f.pushpull(dist)
      rescue => e
        fails << "#{tag}: #{e.class}"
        return false
      end
      unless f.valid?
        fails << "#{tag}: 擠出後面失效"
        return false
      end
      unless f.edges.all? { |e| e.faces.length >= 2 }
        fails << "#{tag}: 擠出未生效（仍是零厚度平面）"
        return false
      end
      true
    end

    gb = nil
    if bt > mm(0.01)
      gb = ents.add_group
      gb.name = '打底'
      bf = copy_face(gb.entities, face)
      bf.reverse! if (bf.normal % n) < 0
      raise GenerationError, '無法擠出打底。' unless push.call(bf, bt, '打底')
      base_material = material(model, :base)
      gb.entities.grep(Sketchup::Face).each { |f| f.material = base_material }
    end

    gt = ents.add_group
    gt.name = '磁磚'
    tents = gt.entities
    torg = org.offset(n, bt)
    # Stitch complex outlines in an almost-empty collection before filling it
    # with closed prisms. This preserves the topology around openings/corners.
    simple, fragments = cells.partition { |cell| cell[:parts].length == 1 }
    fragments.each do |cell|
      label = "第 #{cell[:key].reverse.join(', ')} 格"
      made = cell[:parts].map do |poly|
        new_face = tents.add_face(poly.map { |s, t| world(torg, a1, a2, s, t) })
        raise GenerationError, "#{label}建面失敗。" unless new_face && new_face.valid?
        new_face
      end
      made.flat_map { |f| f.valid? ? f.edges : [] }.uniq.each do |edge|
        edge.erase! if edge.valid? && edge.faces.length == 2
      end
      survivors = made.select(&:valid?).uniq
      raise GenerationError, "#{label}無法合併裁切面。" if survivors.empty?
      survivors.each do |f|
        f.reverse! if (f.normal % n) < 0
        raise GenerationError, "#{label}擠出失敗。" unless push.call(f, tt, label)
      end
    end
    # The native face stitcher can leave construction edges in the cut-out
    # region. They have no adjacent faces and are safe to remove in bulk.
    erase_loose_edges(tents) if fragments.any?
    if simple.any?
      if tents.respond_to?(:build)
        tents.build { |builder| simple.each { |cell| add_tile_prism(builder, cell[:parts].first, torg, a1, a2, n, tt) } }
      else
        simple.each do |cell|
          poly = cell[:parts].first
          part = tents.add_face(poly.map { |s, t| world(torg, a1, a2, s, t) })
          raise GenerationError, '無法建立磁磚底面。' unless part && part.valid?
          part.reverse! if (part.normal % n) < 0
          raise GenerationError, '無法擠出磁磚。' unless push.call(part, tt, '磁磚')
        end
      end
    end

    # ---- 凸角的角落元件（只由主面蓋，避免兩面各蓋一次）----
    (fr[:corns] || []).each do |cn|
      p0 = cn[:p0]; ev = cn[:ev]; nb = cn[:nb]
      elo = cn[:elo]; ehi = cn[:ehi]
      # ① 打底轉角填充：實物上打底是連續的，不會斷在轉角（Lynch 2026-08-06）
      if cn[:main] && gb && gb.valid?
        sq = [[0.0, 0.0], [bt, 0.0], [bt, bt], [0.0, bt]]
        # The fill meets the backing at its edge. Giving it its own solid
        # prevents push/pull merging the touching faces into an open shell.
        fill = gb.entities.add_group
        fill.name = '轉角打底'
        fails << "轉角：打底填角沒做出來" \
          unless corner_seg(fill, p0, n, nb, ev, sq, elo, ehi)
        fill.entities.grep(Sketchup::Face).each { |f| f.material = base_material }
      end
      lo = bt; hi = bt + tt
      case o[:corner]
      when :butt, :trim
        next unless cn[:main]
        trim = ents.add_group
        trim.name = '收邊條'
        if o[:corner] == :butt
          lt = mm(L_TRIM_T_MM)
          lg = tt + mm(L_TRIM_OUT_MM)
          contour = [[lo, lo], [lo + lg, lo], [lo + lg, lo + lt], [lo + lt, lo + lt],
                     [lo + lt, lo + lg], [lo, lo + lg]]
        else
          contour = [[lo, lo], [hi, lo], [hi, hi], [lo, hi]]
        end
        fails << '轉角收邊條未形成封閉幾何。' unless corner_seg(trim, p0, n, nb, ev, contour, elo, ehi)
        trim_material = material(model, :trim)
        trim.entities.grep(Sketchup::Face).each { |f| f.material = trim_material }
      when :miter
        # ③ 45° 對接：把角落那片整磚的外緣端邊往外推一個磚厚，端面就變成 45°
        nv = miter_edge(tents, org, n, cn, bt, tt)
        dbg("    45°對接：推移 #{nv} 個外緣頂點")
        # ⚠ 推不到頂點 = 使用者指定的收角方式根本沒發生。
        #   原本只有 dbg（正常使用時 @dbg 是 nil）＝完全無聲。
        fails << "轉角：45° 對接沒生效（角落那片磚可能被裁掉了）" if nv.zero?
      end
    end

    # ⚠ 磁磚**故意不上材質**（Lynch 2026-08-10 指定）—— 讓同事自己貼。
    #   SketchUp 的規則：對群組上材質時，只會套用到**沒有材質**的面。
    #   所以留白反而讓「選整個磚層一次刷上去」變得直觀；先上了灰色反而擋路。
    #   打底與收邊條保留材質，才分得出構造層次。
    raise GenerationError, fails.join('、') unless fails.empty?
    unless tents.grep(Sketchup::Edge).all? { |edge| edge.faces.length == 2 }
      raise GenerationError, '磁磚未形成完整的封閉幾何。'
    end
  end

  def self.add_tile_prism(builder, poly, origin, a1, a2, n, thickness)
    lower = poly.map { |s, t| world(origin, a1, a2, s, t) }
    lower.reverse! if signed_area2d(poly) * ((a1 * a2) % n) < 0
    upper = lower.map { |point| point.offset(n, thickness) }
    unless builder.add_face(lower.reverse) && builder.add_face(upper)
      raise GenerationError, '無法寫入磁磚的頂面或底面。'
    end
    lower.each_index do |i|
      j = (i + 1) % lower.length
      unless builder.add_face([lower[i], lower[j], upper[j], upper[i]])
        raise GenerationError, '無法寫入磁磚的側面。'
      end
    end
  end

  # Build the plan before starting an undoable model operation.
  def self.prepare_plan(request, datum, dir, opts, anchor = nil, &progress)
    problem = request.problem
    return { ok: false, msg: problem } if problem

    options = sanitize(opts)
    work = Workload.new(&progress)
    faces = request.faces
    neighbors = selected_neighbors(faces, work)
    source_geometry = faces.map do |face|
      work.record(:sources)
      face_signature(face)
    end
    frames, ffl, notes = face_frames(faces, datum, dir, options, neighbors, work, anchor)
    notes.concat(options[:adjustments])

    skipped = []
    jobs = []
    frames.each_with_index do |(face, frame), i|
      unless frame[:ok]
        skipped << [i + 1, frame[:why], face]
        next
      end
      prior_discarded = work.counts[:discarded_cells]
      cells = tile_cells(face, frame, options, work)
      if cells.empty?
        reason = if work.counts[:discarded_cells] > prior_discarded
                   "裁切後的碎格小於 #{MIN_TILE_AREA_MM2 / 100.0} cm²，請調整放樣。"
                 else
                   '裁切後沒有可生成的磁磚。'
                 end
        skipped << [i + 1, reason, face]
        next
      end
      if options[:corner] == :miter && frame[:corns].any?
        vertices = cells.sum { |cell| cell[:parts].sum(&:length) * 2 }
        work.record(:miters, vertices * frame[:corns].length)
      end
      jobs << [face, frame, cells, i + 1]
    end
    if jobs.empty?
      detail = skipped.first(6).map { |index, why, _| "第 #{index} 個面　#{why}" }
      return { ok: false, msg: (['沒有可生成的磁磚。'] + detail).join("\n"), skipped: skipped }
    end

    tiles = jobs.sum { |_, _, cells, _| cells.length }
    if !Sketchup::Entities.method_defined?(:build) && tiles > WARN_TILES
      return { ok: false, msg: '這個 SketchUp 版本一次最多處理 4,000 片。請分批執行。' }
    end
    { ok: true, jobs: jobs, skipped: skipped, ffl: ffl, notes: notes,
      options: options, work: work.counts, tiles: tiles, source_geometry: source_geometry }
  rescue GenerationError => error
    { ok: false, msg: error.message }
  end

  def self.joined_edge_spans(edges, origin, axis)
    intervals = edges.map do |edge|
      [(edge.start.position - origin) % axis, (edge.end.position - origin) % axis].minmax
    end
    intervals.sort.each_with_object([]) do |(lower, upper), spans|
      previous = spans.last
      if previous && lower <= previous[1] + 1e-9
        previous[1] = [previous[1], upper].max
      else
        spans << [lower, upper]
      end
    end
  end

  def self.prepare_corners(frames, neighbors, o, work)
    # ---- 轉角退讓：決定每一對相鄰面誰通、誰退 ----
    # 規則：牆 > 地板／天花（牆磚做到地板，地磚頂到牆磚面，牆的分割才能從 FFL 起算不被切）；
    #      牆與牆之間，面積大的優先；面積相同時用選取順序。
    # 退讓量 = 對方構造厚（打底＋磚）＋ 一個勾縫寬 → 退出來的縫就是轉角那條線。
    back = o[:base_t] + o[:tile_t] + o[:grout]
    pri = frames.map { |_, fr| fr[:ok] ? (fr[:kind] == :wall ? 2 : 1) : -1 }
    areas = frames.map { |face, _| face.area }
    points = frames.map { |face, _| face.vertices.map(&:position) }
    frames.each_with_index do |(_, fra), ia|
      next unless fra[:ok]
      # 有地板時 t = 0 是完成面；獨立牆的 t = 0 是放樣點，兩側都要鋪。
      fra[:keeps] = fra[:kind] == :wall && !fra[:independent] ? [[0.0, 0.0, 1.0, 0.0]] : []
      boxes = []
      adds  = []
      corns = []
      neighbors[ia].each do |ib, shared|
        frb = frames[ib][1]
        next unless frb[:ok]
        work.record(:classifications, points[ia].length + points[ib].length + shared.length)
        gn = frb[:n]
        gp = points[ib].first
        c1 = fra[:a1] % gn
        c2 = fra[:a2] % gn
        next if c1.abs < 1e-9 && c2.abs < 1e-9        # 兩面平行，不會撞
        c0 = (fra[:o] - gp) % gn                      # d：沿 fb 室內法向的距離
        ev = unit(vsub(shared.first.end.position, shared.first.start.position))
        next unless ev
        e1 = fra[:a1] % ev
        e2 = fra[:a2] % ev
        k0 = (fra[:o] - gp) % ev
        # 凹角還是凸角：看 fa 有沒有伸進 fb 的室內側。
        # 凸角時 fa 整片都在 fb 平面的外側（d ≤ 0），兩邊構造只在稜線相碰、不重疊。
        dv = points[ia].map { |point| (point - gp) % gn }
        convex = dv.max <= mm(0.01)
        wins = if pri[ib] != pri[ia]
                 pri[ib] > pri[ia]
               elsif (areas[ib] - areas[ia]).abs > 1e-9
                 areas[ib] > areas[ia]
               else
                 ib < ia
               end

        if convex
          # 凸角：兩邊要接起來，不是各自收在自己的邊界（實物上打底是連續的）。
          # 三種收法的磚都一樣：延伸到「對方打底的外表面」為止，露出自己的斷面；
          # 差別在角上放什麼（L 型角條／口字型收邊條／把外緣頂點推成 45°）。
          ext = o[:base_t]
          # 角落元件：打底填充與收邊條只由「主面」蓋一次（避免重複）；
          # 45° 角磚則兩面各蓋自己那一半 —— 蓋在同一個群組裡的話，中間那道 45° 面
          # 會變成內部面而看不見，等於沒有斜接。
          p0 = shared.first.start.position
          low, high = points[ib].map { |point| (point - p0) % ev }.minmax
          shift = (p0 - gp) % ev
          joined_edge_spans(shared, p0, ev).each do |lower, upper|
            rlo, rhi = [lower, low].max, [upper, high].min
            next unless rlo < rhi

            adds << [[ c0,  c1,  c2, 0.0],
                     [-c0, -c1, -c2, -ext],
                     [ k0,  e1,  e2, rlo + shift],
                     [-k0, -e1, -e2, -(rhi + shift)]]
            corns << { nb: gn, ev: ev, p0: p0, elo: rlo, ehi: rhi, main: !wins }
          end
          next
        end

        # 凹角：兩面都要讓開對方的構造，差別只在讓多少。
        #   退讓的那面：打底＋磚＋一條勾縫（轉角那條縫就是這樣來的）
        #   通過的那面：至少讓開對方的**打底**，否則磚會直接長進對方打底裡
        #               （Lynch 2026-08-07 指出「凹角處的磁磚有一塊不要進去打底層」）
        depth = wins ? back : o[:base_t]
        next if depth <= mm(0.01)
        # 沿共用邊方向把方塊限制在 fb 真正存在的那一段 ——
        # 少了這一段就是全域半平面：柱子兩個對面的牆會給地板互相矛盾的約束，整片裁光。
        qs = points[ib].map { |point| (point - gp) % ev }
        qmin, qmax = qs.minmax
        boxes << [[ c0,  c1,  c2, 0.0],                # d >= 0（fb 的室內側）
                  [-c0, -c1, -c2, -depth],             # d <= 退讓量
                  [ k0,  e1,  e2, qmin],               # 沿邊 >= fb 的起點
                  [-k0, -e1, -e2, -qmax]]              # 沿邊 <= fb 的終點
      end
      fra[:boxes] = boxes
      fra[:adds]  = adds
      fra[:corns] = corns
    end
  end

  def self.apply_plan(request, plan, changes)
    return plan unless plan[:ok]
    problem = request.problem
    return { ok: false, msg: problem } if problem
    if changes.changed? || !same_geometry?(request, plan)
      return { ok: false, msg: '模型在貼磚前已變更，請重新放樣。' }
    end

    model = request.model
    o = plan[:options]
    started = model.start_operation('StudioX4 面磁磚分割', true)
    return { ok: false, msg: 'SketchUp 無法開始貼磚操作。' } unless started
    # Starting an operation can flush a previous extension's pending model edit.
    unless request.current? && !changes.changed? && same_geometry?(request, plan)
      return { ok: false, msg: '模型在貼磚前已變更，請重新放樣。' }
    end

    box = model.active_entities.add_group
    bond = o[:bond] == :stack ? '' : " #{o[:bond_label].to_s[/錯縫 \S+/] || o[:bond]}"
    box.name = StudioX4.gname('磁磚分割', "#{cm_text(o[:mod_u_mm])}×#{cm_text(o[:mod_v_mm])} cm#{bond}")
    ents = box.entities
    plan[:jobs].each do |face, frame, cells, index|
      begin
        tile_one(model, ents, face, frame, o, cells)
      rescue StandardError => error
        raise GenerationError, "第 #{index} 個面　#{error.message}"
      end
    end

    clipped = plan[:jobs].sum { |_, _, cells, _| cells.count { |cell| cell[:clipped] } }
    layout_m2 = plan[:jobs].sum { |_, _, cells, _| cells.sum { |cell| cell[:area] } } * 0.0254**2
    surface_counts = plan[:jobs].each_with_object(Hash.new(0)) { |(_, frame, _, _), counts| counts[frame[:kind]] += 1 }
    stamp!(box, o)
    box.set_attribute(STAMP_DICT, 'tile_count', plan[:tiles])
    box.set_attribute(STAMP_DICT, 'cut_count', clipped)
    box.set_attribute(STAMP_DICT, 'discarded_cut_count', plan[:work].fetch(:discarded_cells, 0))
    box.set_attribute(STAMP_DICT, 'layout_m2', layout_m2)
    if StudioX4.respond_to?(:stamp_model!)
      StudioX4.stamp_model!(model, TOOLNAME, VERSION)
    else
      stamp!(model, o)
    end
    committed = model.commit_operation
    raise GenerationError, 'SketchUp 未能提交貼磚操作。' unless committed

    { ok: true, faces: plan[:jobs].length, skipped: plan[:skipped], tiles: plan[:tiles],
      clipped: clipped, layout_m2: layout_m2, surface_counts: surface_counts,
      fails: [], notes: plan[:notes], group: box, ffl: plan[:ffl], work: plan[:work],
      tile_size: [o[:mod_u_mm] - o[:grout_mm], o[:mod_v_mm] - o[:grout_mm]] }
  rescue StandardError => error
    dbg(error.full_message)
    { ok: false, msg: "#{error.message} 已取消本批寫入。" }
  ensure
    model.abort_operation if started && !committed
  end

  def self.generate_on(faces, datum, dir, opts, silent = false)
    request = TileRequest.new(Sketchup.active_model, faces)
    problem = request.problem
    return { ok: false, msg: problem } if problem

    observer = TileModelChanges.new
    request.model.add_observer(observer)
    plan = prepare_plan(request, datum, dir, opts)
    return plan unless plan[:ok]
    if !silent && !confirm_work(plan)
      return { ok: false, cancelled: true, msg: '使用者取消' }
    end
    apply_plan(request, plan, observer)
  rescue StandardError => error
    dbg(error.full_message)
    { ok: false, msg: error.message }
  ensure
    request.model.remove_observer(observer) if observer
  end

  def self.dimension_mm(raw, default_unit: 'mm')
    return Float(raw) * METRIC_UNITS_MM.fetch(default_unit) unless raw.is_a?(String)

    value = raw.unicode_normalize(:nfkc).strip
    suffix = /\A(.+?)\s*(mm|cm|m)\z/i.match(value)
    return Float(value) * METRIC_UNITS_MM.fetch(default_unit) unless suffix

    Float(suffix[1]) * METRIC_UNITS_MM.fetch(suffix[2].downcase)
  rescue ArgumentError, TypeError, EncodingError
    nil
  end

  def self.sanitize(opts, default_unit = 'mm')
    adjustments = []
    cl = lambda do |key, label, lo, hi|
      number = dimension_mm(opts.fetch(key, 0), default_unit: default_unit)
      unless number && number.finite?
        raise GenerationError, "#{label}請輸入數值，可使用 cm、mm 或 m。"
      end

      value = number.clamp(lo, hi)
      adjustments << "#{label}由 #{cm_text(number)} 調整為 #{cm_text(value)} cm。" if value != number
      value
    end
    mu = cl.call(:mod_u, '模數寬', MIN_MOD_MM, MAX_MOD_MM)
    mv = cl.call(:mod_v, '模數長', MIN_MOD_MM, MAX_MOD_MM)
    # 勾縫 0 會讓相鄰磚共邊、在同一群組內互相焊接，行為不可預期 → 下限 0.5mm
    g  = cl.call(:grout, '勾縫寬', 0.5, [MAX_GROUT_MM, mu * 0.4, mv * 0.4].min)
    tt = cl.call(:tile_t, '磁磚厚', 1.0, MAX_T_MM)
    bt = cl.call(:base_t, '打底厚', 0.0, MAX_T_MM)
    cn = opts[:corner]
    cn = :butt unless CORNER_MODES.any? { |k, _| k == cn }
    bd = BOND_MODES.find { |k, _, _| k == opts[:bond] } || BOND_MODES.first
    horizontal = HORIZONTAL_MODES.any? { |k, _| k == opts[:horizontal] } ? opts[:horizontal] : :auto
    { mod_u: mm(mu), mod_v: mm(mv), grout: mm(g), tile_t: mm(tt), base_t: mm(bt),
      adjustments: adjustments, mode: (opts[:mode] || :joint), corner: cn, horizontal: horizontal,
      wall_orientation: opts[:wall_orientation] == :vertical ? :vertical : :horizontal,
      bond: bd[0], bond_frac: bd[1], bond_label: bd[2],
      mod_u_mm: mu, mod_v_mm: mv, grout_mm: g, tile_t_mm: tt, base_t_mm: bt }
  end

  def self.auto_dir(faces, work = nil, picked = nil)
    pool = picked ? [picked] : faces.select { |f| f.normal.z.abs > HORIZ_COS }
    pool = faces if pool.empty?
    best = nil
    best_rank = nil
    pool.each do |f|
      f.outer_loop.edges.each do |e|
        work.record(:axes) if work
        edge = e.end.position - e.start.position
        x, y, z = edge.x, edge.y, picked ? edge.z : 0.0
        length = picked ? edge.length.to_f : Math.hypot(x, y)
        next if length < 1e-6

        # Normalize the direction and resolve equal lengths independently of loop order.
        x, y, z = -x, -y, -z if [x, y, z].find { |value| value.abs >= 1e-9 }.negative?
        rank = [length.round(9), (x.abs / length).round(9), (y / length).round(9), (z / length).round(9)]
        next if best_rank && (rank <=> best_rank) <= 0

        best_rank = rank
        best = Geom::Vector3d.new(x, y, z)
      end
    end
    best || Geom::Vector3d.new(1, 0, 0)
  end

  def self.layout_direction(faces, dir, anchor = nil, work = nil)
    face = anchor[:face] if anchor && faces.include?(anchor[:face])
    dir = auto_dir(faces, work, face) if dir == :auto
    return unit(Geom::Vector3d.new(dir.x, dir.y, 0)) unless face

    normal = face.normal
    normal = vscale(normal, -1.0) if anchor[:normal] && (normal % anchor[:normal]).negative?
    direction = unit(dir)
    return unless direction
    tangent = unit(vsub(direction, vscale(normal, direction % normal)))
    return unless tangent

    if normal.z.abs > HORIZ_COS
      # frame_for projects this horizontal reference onto the surface. Undo
      # that projection here so the resulting axis follows the exact pick.
      axis = vsub(tangent, vscale(normal, tangent.z / normal.z))
      return unit(Geom::Vector3d.new(axis.x, axis.y, 0))
    end

    # The wall tile setting fixes the two pitches. A vertical second pick can
    # establish the wall's horizontal reference even when its XY delta is zero.
    run = unit(Geom::Vector3d.new(0, 0, 1) * normal)
    along = tangent % run
    sign = along.abs > 1e-9 ? along : tangent.z
    sign.negative? ? vscale(run, -1.0) : run
  end

  def self.report_result(r, model)
    return if r[:cancelled]

    sk = Array(r[:skipped]).map { |entry| entry[2] }.compact
    sk.select! { |face| face.valid? && face.parent == model.active_entities.parent }
    unless sk.empty?
      sel = model.selection
      sel.clear
      sel.add(sk)
    end
    if r[:ok]
      UI.messagebox(completion_text(r.merge(highlighted_skipped: sk.length)))
    else
      message = r[:msg].to_s
      message += "\n\n已選取 #{sk.length} 個面供檢查。" unless sk.empty?
      StudioX4.say_error(TOOLNAME, message)
    end
  end

  def self.completion_text(r)
    surfaces = SURFACE_LABELS.each_with_object([]) do |(kind, label), parts|
      count = r.fetch(:surface_counts, {}).fetch(kind, 0)
      parts << "#{label} #{count} 面" if count.positive?
    end
    breakdown = "（#{surfaces.join('、')}）" unless surfaces.empty?
    msg = "完成\n\n" \
          "貼磚面數：#{r[:faces]}#{breakdown}\n" \
          "磁磚 #{r[:tiles]} 片（整磚 #{r[:tiles] - r[:clipped]} 片，裁切 #{r[:clipped]} 片）\n" \
          "整磚尺寸 #{r[:tile_size].map { |length| cm_text(length) }.join('×')} cm\n" \
          "放樣淨面積 #{format('%.3f', r[:layout_m2])} m²（扣磚縫）\n" \
          '選取整個磁磚群組即可套用材質。'
    msg += "\n最低完成面基準 Z = #{cm_text(to_mm(r[:ffl]).round(3))} cm" if r[:ffl]
    discarded = r.fetch(:work, {}).fetch(:discarded_cells, 0)
    msg += "\n小於 #{MIN_TILE_AREA_MM2 / 100.0} cm² 的裁切略過 #{discarded} 格。" if discarded.positive?
    r[:notes].to_a.each { |t| msg += "\nⓘ #{t}\n" }
    unless r[:skipped].empty?
      highlighted = r.fetch(:highlighted_skipped, 0)
      msg += "\n\n有 #{r[:skipped].length} 個面未貼磚。"
      msg += "已選取 #{highlighted} 個面供檢查。" if highlighted.positive?
      msg += "\n"
      r[:skipped].first(12).each { |a| msg += "　・第 #{a[0]} 個面　#{a[1]}\n" }
    end
    msg
  end

  # ============================ 選單 ============================
  def self.saved_prompt_settings(defaults, choices)
    saved = JSON.parse(Sketchup.read_default(SETTINGS_SECTION, SETTINGS_KEY, ''), symbolize_names: true)
    return defaults unless saved.is_a?(Hash)

    restored = defaults.merge(saved.slice(*defaults.keys))
    choices.each do |key, values|
      restored[key] = defaults[key] unless values.include?(restored[key])
    end
    sanitize(restored)[:adjustments].empty? ? restored : defaults
  rescue JSON::ParserError, GenerationError, ArgumentError, TypeError
    defaults
  end

  def self.remember_prompt_settings(settings)
    @last = settings
    Sketchup.write_default(SETTINGS_SECTION, SETTINGS_KEY, JSON.generate(settings))
  rescue StandardError => error
    dbg(error.message)
  end

  def self.prompt
    model = Sketchup.active_model
    faces = model ? model.selection.grep(Sketchup::Face) : []
    request = TileRequest.new(model, faces)
    if (problem = request.problem)
      UI.messagebox(problem)
      return
    end
    choices = { mode: ['對縫（縫交點落在放樣點）', '對心（磚中心落在放樣點）'],
                bond: BOND_MODES.map(&:last), corner: CORNER_MODES.map(&:last),
                horizontal: HORIZONTAL_MODES.map(&:last), wall_orientation: WALL_ORIENTATIONS.map(&:last) }
    initial = { mod_u: 600.0, mod_v: 600.0, grout: 3.0, tile_t: 10.0, base_t: 20.0 }.merge(choices.transform_values(&:first))
    saved = initial.merge(@last || saved_prompt_settings(initial, choices))
    size_keys = SIZE_FIELDS.keys
    fields = size_keys + choices.keys
    labels = SIZE_FIELDS.values + ['放樣點語意', '排列方式', '凸角（外角）收法', '水平面用途', '牆磚方向']
    lists = Array.new(size_keys.length, '') + choices.values.map { |values| values.join('|') }
    draft = saved.merge(saved.slice(*size_keys).transform_values { |value| cm_text(value) })
    title = StudioX4.title(TOOLNAME, VERSION, "已選 #{faces.length} 個面")
    loop do
      if (problem = request.problem)
        StudioX4.say_error(TOOLNAME, problem)
        return
      end
      res = UI.inputbox(labels, draft.values_at(*fields), lists, title)
      return unless res
      if (problem = request.problem)
        StudioX4.say_error(TOOLNAME, problem)
        return
      end

      draft = fields.zip(res).to_h
      bkey = (BOND_MODES.find { |_, _, label| label == draft[:bond].to_s } || BOND_MODES.first).first
      ckey = (CORNER_MODES.find { |_, label| label == draft[:corner].to_s } || CORNER_MODES.first).first
      hkey = (HORIZONTAL_MODES.find { |_, label| label == draft[:horizontal].to_s } || HORIZONTAL_MODES.first).first
      wkey = (WALL_ORIENTATIONS.find { |_, label| label == draft[:wall_orientation].to_s } || WALL_ORIENTATIONS.first).first
      opts = draft.merge(mode: draft[:mode].to_s.start_with?('對心') ? :center : :joint,
                         bond: bkey, corner: ckey, horizontal: hkey, wall_orientation: wkey)

      begin
        normalized = sanitize(opts, 'cm')
      rescue GenerationError => error
        StudioX4.say_error(TOOLNAME, error.message)
        next
      end
      if normalized[:adjustments].any?
        message = (normalized[:adjustments] + ['採用以上尺寸繼續放樣？', '按「取消」返回修改尺寸。']).join("\n")
        next if UI.messagebox(message, MB_OKCANCEL) == IDCANCEL
        if (problem = request.problem)
          StudioX4.say_error(TOOLNAME, problem)
          return
        end
      end
      size_keys.each { |key| opts[key] = draft[key] = normalized.fetch(:"#{key}_mm") }
      remember_prompt_settings(draft)
      model.select_tool(DatumTool.new(request, opts))
      return
    end
  end

  unless file_loaded?(__FILE__)
    label = '面磁磚分割…'
    action = proc { StudioX4.with_plugins_modeling_command('face_tiles') { prompt } }
    command = UI::Command.new(label, &action)
    command.tooltip = '面磁磚分割（牆面、地坪、樑底）'
    command.status_bar_text = '選取牆面、地坪或樑底，在面上指定放樣點與方向，依模數生成磁磚。'
    icon_path = File.join(__dir__, 'icons', 'tiles.svg')
    vector = icon_path if Sketchup.version.to_i >= 27 && File.file?(icon_path)
    command.small_icon = vector || File.join(__dir__, 'icons', 'tiles_24.png')
    command.large_icon = vector || File.join(__dir__, 'icons', 'tiles_32.png')
    StudioX4.register_plugin_action('face_tiles', 'launch', label, &action)

    @toolbar = UI::Toolbar.new(TOOLNAME)
    @toolbar.add_item(command)
    @toolbar.get_last_state == TB_NEVER_SHOWN ? @toolbar.show : @toolbar.restore
    # 「關於」由共用層統一放在分頁最後，每支外掛不要各放一個
    StudioX4.register_tool(TOOLNAME, VERSION) if StudioX4.respond_to?(:register_tool)
    file_loaded(__FILE__)
  end

end
end
