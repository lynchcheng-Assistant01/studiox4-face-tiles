# ============================================================================
#  StudioX4 面磁磚分割 (StudioX4 Face Tiles)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
#  本外掛與其產生的幾何均帶有 StudioX4 數位戳印（屬性字典 "StudioX4"）。
#  未經授權不得移除本標示或散布修改版本。
# ============================================================================
#
# StudioX4 面磁磚分割 — main
#
# 用法：選取一個房間的多個面（地板＋牆面，數量與角度不限）→ 指定放樣點與方向 → 一鍵貼磚。
#
# 幾何約定（Lynch 2026-08-06 拍板）
#   * 「60×60 磚」的 60 是**模數**：網格 600 一格，勾縫 3mm 騎在格線上各佔 1.5mm，
#     磚身實際 597。這樣地磚與牆磚的縫才會落在同一條 600 的線上。
#   * 打底 20mm（整面一塊）＋ 磁磚 10mm（逐片），兩者皆可調。
#   * 牆的垂直方向從完成面地板往上起算。
#
# 對縫的硬限制（幾何，不是程式做不到）
#   地板縫線以間距 p 切過牆底線時，落點間距是 p / |cosθ|（θ＝牆與網格軸夾角）。
#   θ=0° → 間距 p，完美對縫；θ=45° → 間距 1.414p，永遠對不上。
#   ⇒ 只有「牆底線平行於網格某一軸」才對得到。其餘一律列入警訊，不硬畫。

# ⚠ 一律用 Sketchup.require 且**不帶副檔名** —— Extension Warehouse 加密後檔案會變成
#   .rbe，寫死 .rb 或用 require/require_relative 都會找不到檔。
Sketchup.require(File.join(File.dirname(__FILE__), 'studiox4_shared'))

module StudioX4
module FaceTiles

  # ---- 數位戳印（Lynch 2026-08-07）----
  # 目的：打開檔案就知道是誰做的、用什麼參數做的。
  # 誠實話：這是**辨識與嚇阻**，不是防拷貝 —— Ruby 外掛是明碼，任何檢查都拿得掉。
  # 真正有用的是「戳印跟著幾何走」：屬性字典存在 .skp 裡，轉手、改名、重新群組都還在。
  VERSION  = '1.8.2'
  TOOLNAME = 'X4面磁磚分割系統'
  # 作者／網址／版權／字典名一律取自共用層（studiox4_shared.rb），
  # 這樣以後新增的 StudioX4 外掛改一處就好。共用層沒載入時退回本地值。
  AUTHOR     = defined?(StudioX4::AUTHOR)     ? StudioX4::AUTHOR     : 'StudioX4 乘四建築師事務所'
  URL        = defined?(StudioX4::URL)        ? StudioX4::URL        : 'https://www.studiox4.com'
  COPYRIGHT  = defined?(StudioX4::COPYRIGHT)  ? StudioX4::COPYRIGHT  : '© 2026 StudioX4'
  STAMP_DICT = defined?(StudioX4::STAMP_DICT) ? StudioX4::STAMP_DICT : 'StudioX4'

  # 平行容差：1-|cos θ|。舊值 0.002 ≈ 3.6°，太鬆 —— 「幾乎平行」的牆會被硬吸到網格軸，
  # 產生「看起來對齊、其實磚面脫離牆面」的假貨，比直接跳過危險。收緊到 ≈0.26°。
  PAR_TOL      = 1.0e-5
  # 水平面判定放寬到 15°，讓「有洩水坡的浴室地板」仍當地板處理；
  # 座標系建在面自己的平面上（見 frame_for），所以斜面也會貼在斜面上。
  HORIZ_COS    = 0.966     # cos(15°)
  MIN_MOD_MM   = 20.0
  MAX_MOD_MM   = 3000.0
  MAX_GROUT_MM = 30.0
  MAX_T_MM     = 200.0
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
  # 地板：列沿 v 方向堆疊、沿 u 位移；牆：列由 FFL 往上堆疊、水平位移（＝實際貼法）。
  # 相鄰的兩面牆列編號都從 FFL 起算，所以錯縫相位一致，牆與牆之間仍然接得起來。
  BOND_MODES = [
    [:stack,   0.0,       '齊縫（正貼，縫對縫）'],
    [:half,    1.0 / 2.0, '錯縫 1/2（工字砌 running bond）'],
    [:third,   1.0 / 3.0, '錯縫 1/3（長條磚常用）'],
    [:quarter, 1.0 / 4.0, '錯縫 1/4']
  ]

  # 凸角（外角）的收法 —— Lynch 指定的三種實務做法
  CORNER_MODES = [
    [:butt,  '鳩尾接＋L型角條（兩邊露磚斷面，料厚 2mm、突出磚面 5mm）'],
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
    "選取房間的地板與牆面，一鍵依磁磚模數分割成 3D 磚塊；\n" \
    "地磚與牆磚自動對縫，可選齊縫／錯縫與凸角收邊方式。\n\n" \
    "#{AUTHOR}\n#{URL}\n#{COPYRIGHT}\n\n" \
    "產生的每個群組都會記錄本次使用的參數，方便日後查對。"
  end

  # ---- 除錯掛勾（測試腳本可設 FaceTiles.dbg = lambda { |m| ... }）----
  def self.dbg=(pr); @dbg = pr; end
  def self.dbg(m); @dbg.call(m) if @dbg; end

  # ============================ 小工具 ============================
  def self.mm(v); v.to_f.mm; end
  def self.to_mm(len); len.to_f / 1.mm; end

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

  # 把 face（含內環開口）複製進 ents，可沿 off 平移
  def self.copy_face(ents, face, off = nil)
    tr = off ? Geom::Transformation.translation(off) : nil
    pts = face.outer_loop.vertices.map { |v| tr ? v.position.transform(tr) : v.position }
    f = ents.add_face(pts)
    return nil unless f
    bad = 0
    face.loops.each do |lp|
      next if lp.outer?
      ip = lp.vertices.map { |v| tr ? v.position.transform(tr) : v.position }
      begin
        hf = ents.add_face(ip)
        if hf && hf.valid?
          hf.erase!
        else
          bad += 1
        end
      rescue
        bad += 1
      end
    end
    # ⚠ 挖洞失敗以前是空 rescue 吞掉 —— 20mm 打底會把窗洞整片封死，
    #   而磚層走 face.mesh 有洞，於是窗洞位置露出一片實心打底，全程無訊息。
    @copy_face_holes_failed = bad
    return nil unless f.valid?
    f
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
      # 厚度方向：地板往上、天花往下。用 FFL 判斷是哪一種，不信任面的法向朝向
      # （SketchUp 畫圖時翻面極常見；照抄法向會把 30mm 構造長進樓板裡且俯視看不出來）
      fz  = face.bounds.min.z.to_f
      up  = fz <= ctx[:slab] + mm(1.0)     # 用樓板毛面判斷，不用 FFL（FFL 已含 30mm 完成面）
      n   = ((n0.z > 0) == up) ? n0 : vscale(n0, -1.0)
      a1  = unit(vsub(u, vscale(n, u % n)))     # u 在面內的分量
      return { ok: false, why: '面幾何退化，無法建立座標系' } unless a1
      a2  = unit(n * a1)
      return { ok: false, why: '面幾何退化，無法建立座標系' } unless a2
      o   = datum.project_to_plane(face.plane)
      { ok: true, kind: :floor, n: n, o: o, a1: a1, a2: a2,
        p1: pu, p2: pv, off1: o1, off2: o2 }
    else
      # ---- 立面 ----
      w = unit(z * n0)                          # 牆底線方向（水平、在牆面內）
      return { ok: false, why: '面法向異常' } unless w
      du = (w % u).abs; dv = (w % v).abs
      if (1.0 - du) < PAR_TOL
        ph = pu; oh = o1; base = u; pvt = pv
      elsif (1.0 - dv) < PAR_TOL
        ph = pv; oh = o2; base = v; pvt = pu
      else
        ang = Math.acos([[du, 1.0].min, 0.0].max) * 180.0 / Math::PI
        return { ok: false, why: format('牆面與網格夾角 %.2f°，磚縫無法對齊地板', [ang, 90 - ang].min) }
      end
      # 厚度方向：以地板輪廓判室內側（權威）；判不出來才退回「朝放樣點那一側」。
      # 不信任面的法向朝向（畫圖翻面極常見），也不能只信放樣點（柱子的側面會判反）。
      cen = face.bounds.center
      sd  = interior_side(face, n0, ctx[:floorface])
      sd  = ((vsub(datum, cen)) % n0) >= 0 ? 1.0 : -1.0 if sd.nil?
      n   = sd > 0 ? n0 : vscale(n0, -1.0)
      a2  = unit(vsub(z, vscale(n, z % n)))     # 面內的「上」
      return { ok: false, why: '面近乎水平，無法定義垂直方向' } unless a2
      a1c = unit(a2 * n)                        # 面內水平
      return { ok: false, why: '面幾何退化，無法建立座標系' } unless a1c
      sgn = (a1c % base) >= 0 ? 1.0 : -1.0
      a1  = vscale(a1c, sgn)
      # 原點：先投影到面平面，再沿面內「上」移到完成面地板高度
      o0  = datum.project_to_plane(face.plane)
      o   = a2.z.abs > 1e-9 ? o0.offset(a2, (ffl - o0.z.to_f) / a2.z) : o0
      { ok: true, kind: :wall, n: n, o: o, a1: a1, a2: a2,
        p1: ph, p2: pvt, off1: (sgn > 0 ? oh : -oh), off2: 0.0 }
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
  def self.interior_side(face, n0, floorfaces)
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
    return poly if c1.abs < 1e-12 && c2.abs < 1e-12
    val = lambda { |q| c0 + c1 * q[0] + c2 * q[1] - k }
    out = []
    prev = poly.last
    pv = val.call(prev)
    poly.each do |cur|
      cv = val.call(cur)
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
  def self.miter_edge(ents, org, n, gp, gn, bt, tt)
    tol = mm(0.05)
    vs = ents.grep(Sketchup::Face).flat_map { |f| f.valid? ? f.vertices : [] }.uniq.select { |v|
      p = v.position
      (((p - org) % n) - (bt + tt)).abs < tol && (((p - gp) % gn) - bt).abs < tol }
    return 0 if vs.empty?
    ents.transform_entities(Geom::Transformation.translation(vscale(gn, tt)), vs)
    vs.length
  end

  # 一段稜柱：斷面 cross = [[dA,dB], …]，沿 ev 從 e0 擠到 e1
  def self.corner_seg(ents, p0, na, nb, ev, cross, e0, e1)
    return nil if (e1 - e0).abs < mm(0.2)
    pts = cross.map { |da, db| wedge_pt(p0, na, nb, ev, da, db, e0) }
    return nil if pts.any?(&:nil?) || pts.length < 3
    f = begin
      ents.add_face(pts)
    rescue
      nil
    end
    return nil unless f && f.valid?
    d = e1 - e0
    # ⚠ 失敗時一定要把已經建好的平面清掉。留著就是一片**零厚度的假收邊條**，
    #   還會被上材質 —— 看起來有做，湊近才發現是張紙。
    begin
      f.pushpull((f.normal % ev) > 0 ? d : -d)
    rescue
      f.erase! if f.valid?
      return nil
    end
    unless f.valid? && f.edges.all? { |e| e.faces.length >= 2 }
      f.erase! if f.valid?
      return nil
    end
    f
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
    return 0.0 if pts.length < 3
    a = 0.0
    n = pts.length
    n.times { |i| j = (i + 1) % n; a += pts[i][0] * pts[j][1] - pts[j][0] * pts[i][1] }
    a.abs * 0.5
  end

  def self.local(p, org, a1, a2)
    d = p - org
    [d % a1, d % a2]
  end

  def self.world(torg, a1, a2, s, t)
    torg.offset(a1, s).offset(a2, t)
  end

  # ============================ 單一面貼磚 ============================
  def self.tile_one(model, ents, face, fr, o)
    n = fr[:n]; a1 = fr[:a1]; a2 = fr[:a2]; org = fr[:o]
    g  = o[:grout]; bt = o[:base_t]; tt = o[:tile_t]
    half = g * 0.5
    minarea = mm(2.0) * mm(2.0)

    # 【對抗性審查修正】不再用「外環＋內環各自裁切、貼面再 erase 挖洞」——
    # 開口角落落在磚內時，裁出來的洞會同時碰到磚的兩條邊，erase! 會把整片磚一起毀掉
    # （每個窗角固定缺一片磚，而且原本是靜默的）。
    # 改用 SketchUp 自己的三角網格：face.mesh 已經扣掉所有開口，而且三角形是凸的，
    # 拿它當 Sutherland–Hodgman 的 subject 永遠不會產生自相交／橋接邊的退化。
    mesh = face.mesh
    tris = mesh.polygons.map { |pg|
      pg.map { |ix| local(mesh.point_at(ix.abs), org, a1, a2) } }.select { |t| t.length >= 3 }
    return [0, 0, ['面沒有可用的三角網格']] if tris.empty?
    # 凸角：把磚往鄰面那一側延伸出去（面自己的輪廓到此為止，但構造要接過去）
    unless (fr[:adds] || []).empty?
      ap = tris.flatten(1)
      as0, as1 = ap.map { |q| q[0] }.minmax
      at0, at1 = ap.map { |q| q[1] }.minmax
      pad = mm(500.0)
      fr[:adds].each do |hps|
        pg = box_polygon(hps, as0 - pad, at0 - pad, as1 + pad, at1 + pad)
        tris << pg if pg.length >= 3
      end
    end
    # 牆不貼到 FFL 以下
    (fr[:keeps] || []).each do |c0, c1, c2, kk|
      tris = tris.map { |t| clip_halfplane(t, c0, c1, c2, kk) }.select { |t| t.length >= 3 }
    end
    # 轉角退讓：挖掉「相鄰面構造實際佔住的方塊」（含退讓量），退出來的縫就是轉角那條線
    (fr[:boxes] || []).each do |hps|
      tris = tris.flat_map { |t| subtract_box(t, hps) }.select { |t| t.length >= 3 }
    end
    return [0, 0, ['整個面被轉角退讓裁光（相鄰面關係異常）']] if tris.empty?
    allpt = tris.flatten(1)
    smin, smax = allpt.map { |q| q[0] }.minmax
    tmin, tmax = allpt.map { |q| q[1] }.minmax
    cellarea = (fr[:p1] - g) * (fr[:p2] - g)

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

    # ---- 打底：整面一塊 ----
    gb = ents.add_group; gb.name = '打底'
    @copy_face_holes_failed = 0
    bf = copy_face(gb.entities, face)
    if @copy_face_holes_failed.to_i > 0
      fails << "打底: #{@copy_face_holes_failed} 個開口沒挖出來（窗洞會被打底封住）"
    end
    if bt > mm(0.01)
      if bf
        bf.reverse! if (bf.normal % n) < 0
        push.call(bf, bt, '打底')
      else
        fails << '打底: 複製面失敗'
      end
      gb.entities.grep(Sketchup::Face).each { |f| f.material = material(model, :base) }
    else
      gb.erase! if gb.valid?
    end

    # 勾縫不另做一層：磚縫就是空的，直接看到打底（Lynch 2026-08-06 指示）
    off = bt > mm(0.01) ? Geom::Vector3d.new(n.x * bt, n.y * bt, n.z * bt) : nil

    # ---- 磁磚：逐格裁切後擠出（獨立 group，不與勾縫互相干涉）----
    gt = ents.add_group; gt.name = '磁磚'
    tents = gt.entities
    torg = off ? org.offset(off) : org
    p1 = fr[:p1]; p2 = fr[:p2]; o1 = fr[:off1]; o2 = fr[:off2]
    bf = o[:bond_frac].to_f
    j0 = ((tmin - o2) / p2).floor - 1
    j1 = ((tmax - o2) / p2).ceil + 1
    ntile = 0; nclip = 0
    # 錯縫（running bond）：列在外圈，因為每一列的 s 起點都不一樣。
    # 位移量 = (列號 × 比例) 取小數 × 模數 ⇒ 1/2 交替、1/3 三循環，依此類推。
    (j0..j1).each do |j|
      rt0 = o2 + j * p2 + half
      rt1 = o2 + (j + 1) * p2 - half
      next if rt1 <= tmin || rt0 >= tmax
      sh = if bf.abs < 1e-9
             0.0
           else
             r = (j * bf) % 1.0
             r < 0 ? (r + 1.0) * p1 : r * p1
           end
      i0 = ((smin - o1 - sh) / p1).floor - 1
      i1 = ((smax - o1 - sh) / p1).ceil + 1
      (i0..i1).each do |i|
        rs0 = o1 + sh + i * p1 + half
        rs1 = o1 + sh + (i + 1) * p1 - half
        next if rs1 <= smin || rs0 >= smax
        pieces = []
        pa = 0.0
        tris.each do |tri|
          cp = sh_clip(tri, rs0, rt0, rs1, rt1)
          next if cp.length < 3
          ar = area2d(cp)
          next if ar < mm(0.05) * mm(0.05)
          pieces << cp
          pa += ar
        end
        next if pieces.empty? || pa < minarea
        made = []
        bad = false
        pieces.each do |cp|
          begin
            nf = tents.add_face(cp.map { |q| world(torg, a1, a2, q[0], q[1]) })
            made << nf if nf && nf.valid?
          rescue => e
            fails << "磚(#{i},#{j}): #{e.class}"
            bad = true
          end
        end
        if made.empty?
          fails << "磚(#{i},#{j}): 建面失敗" unless bad
          next
        end
        # 把同平面的內部邊合併回一片磚（相鄰磚之間有勾縫間隙，不會誤併到隔壁）
        made.flat_map { |f| f.valid? ? f.edges : [] }.uniq.each do |e|
          e.erase! if e.valid? && e.faces.length == 2
        end
        surv = made.select(&:valid?).uniq
        okc = 0
        surv.each do |f|
          f.reverse! if (f.normal % n) < 0
          if push.call(f, tt, "磚(#{i},#{j})")
            okc += 1
          else
            f.erase! if f.valid?   # 別留 0 厚假磚（會被上磁磚材質、俯視看不出來）
          end
        end
        next if okc == 0
        ntile += 1
        nclip += 1 if (pa - cellarea).abs > minarea
      end
    end
    # ---- 凸角的角落元件（只由主面蓋，避免兩面各蓋一次）----
    gtrim = nil
    (fr[:corns] || []).each do |cn|
      p0 = cn[:p0]; ev = cn[:ev]; nb = cn[:nb]
      elo = cn[:elo]; ehi = cn[:ehi]
      # ① 打底轉角填充：實物上打底是連續的，不會斷在轉角（Lynch 2026-08-06）
      if cn[:main] && bt > mm(0.01) && gb.valid?
        sq = [[0.0, 0.0], [bt, 0.0], [bt, bt], [0.0, bt]]
        fails << "轉角：打底填角沒做出來" \
          unless corner_seg(gb.entities, p0, n, nb, ev, sq, elo, ehi)
        gb.entities.grep(Sketchup::Face).each { |f| f.material = material(model, :base) }
      end
      lo = bt; hi = bt + tt
      case o[:corner]
      when :butt
        next unless cn[:main]
        # ② 鳩尾接：兩邊的磚都露出斷面，角上一支 L 型角條把兩個斷面包起來。
        #    外角落在「兩面打底外表面」的交點，兩腳各長「磚厚＋突出量」，料厚固定。
        lt = mm(L_TRIM_T_MM); lg = tt + mm(L_TRIM_OUT_MM)
        gtrim ||= begin
          gg = ents.add_group; gg.name = '收邊條'; gg
        end
        fails << "轉角：L 型角條沒做出來" \
          unless corner_seg(gtrim.entities, p0, n, nb, ev,
                            [[lo, lo], [lo + lg, lo], [lo + lg, lo + lt], [lo + lt, lo + lt],
                             [lo + lt, lo + lg], [lo, lo + lg]], elo, ehi)
      when :trim
        next unless cn[:main]
        # ③ 收邊條：斷面 = 磚厚見方的金屬條，整支連續（不隨磚縫斷開）
        gtrim ||= begin
          gg = ents.add_group; gg.name = '收邊條'; gg
        end
        fails << "轉角：收邊條沒做出來" \
          unless corner_seg(gtrim.entities, p0, n, nb, ev,
                            [[lo, lo], [hi, lo], [hi, hi], [lo, hi]], elo, ehi)
      when :miter
        # ③ 45° 對接：把角落那片整磚的外緣端邊往外推一個磚厚，端面就變成 45°
        nv = miter_edge(tents, org, n, p0, nb, bt, tt)
        dbg("    45°對接：推移 #{nv} 個外緣頂點")
        # ⚠ 推不到頂點 = 使用者指定的收角方式根本沒發生。
        #   原本只有 dbg（正常使用時 @dbg 是 nil）＝完全無聲。
        fails << "轉角：45° 對接沒生效（角落那片磚可能被裁掉了）" if nv.zero?
      end
    end
    gtrim.entities.grep(Sketchup::Face).each { |f| f.material = material(model, :trim) } if gtrim

    # ⚠ 磁磚**故意不上材質**（Lynch 2026-08-10 指定）—— 讓同事自己貼。
    #   SketchUp 的規則：對群組上材質時，只會套用到**沒有材質**的面。
    #   所以留白反而讓「選整個磚層一次刷上去」變得直觀；先上了灰色反而擋路。
    #   打底與收邊條保留材質，才分得出構造層次。
    dbg("  面局部 s[#{to_mm(smin).round(1)}..#{to_mm(smax).round(1)}] t[#{to_mm(tmin).round(1)}..#{to_mm(tmax).round(1)}]mm" \
        "　磚 #{ntile} 片（其中裁切 #{nclip} 片）#{fails.empty? ? '' : "　⚠失敗 #{fails.length}"}")
    dbg("    失敗明細：#{fails.first(6).inspect}") unless fails.empty?
    [ntile, nclip, fails]
  end

  # ============================ 主流程 ============================
  # opts(mm): mod_u, mod_v, grout, tile_t, base_t, mode(:joint|:center)
  # datum: Geom::Point3d, dir: Geom::Vector3d（水平）
  def self.generate_on(faces, datum, dir, opts, silent = false)
    model = Sketchup.active_model
    o = sanitize(opts)
    faces = faces.select { |f| f.is_a?(Sketchup::Face) && f.valid? }
    return { ok: false, msg: '選取的面已失效或不是面（可能中途被刪除／Undo）' } if faces.empty?
    z = Geom::Vector3d.new(0, 0, 1)
    dh = Geom::Vector3d.new(dir.x, dir.y, 0)
    return { ok: false, msg: '兩點重合或方向垂直，無法決定磚縫方向' } if dh.length.to_f < 1e-9
    u = unit(dh)
    v = unit(z * u)

    notes = []
    floors = faces.select { |f| f.normal.z.abs > HORIZ_COS }
    if floors.empty?
      slab = faces.map { |f| f.bounds.min.z }.min
      notes << format('選取內容沒有水平面，改以最低點 Z=%.1fmm 當樓板面', to_mm(slab))
    else
      slab = floors.map { |f| f.bounds.min.z }.min
      lv = floors.map { |f| (to_mm(f.bounds.min.z) / 5.0).round }.uniq
      if lv.length > 1
        hs = floors.map { |f| to_mm(f.bounds.min.z).round(1) }.uniq.sort
        notes << format('選取內有 %d 種高度的水平面（%s mm），牆磚一律以最低者 %.1fmm 起算；' \
                        '不同高度的區域請分批執行', lv.length, hs.inspect, to_mm(slab))
      end
    end
    # 牆磚由「完成面地板」起算（Lynch 2026-08-06）：師傅是站在貼好的地磚上放樣，
    # 不是從樓板毛面。FFL = 樓板面 + 打底 + 磚厚；第一列牆磚才會是完整的一片。
    ffl = slab + o[:base_t] + o[:tile_t]

    # 判牆的室內側要用「最低那一層水平面」的輪廓（柱子的腳印本來就被挖掉了）
    ffaces = floors.select { |f| (f.bounds.min.z.to_f - slab.to_f).abs < mm(1.0) }

    half_shift = o[:mode] == :center ? 0.5 : 0.0
    ctx = { u: u, v: v, datum: datum, ffl: ffl, slab: slab, floorface: ffaces,
            mod_u: o[:mod_u], mod_v: o[:mod_v],
            off_u: half_shift * o[:mod_u], off_v: half_shift * o[:mod_v] }

    # 先估片數
    est = 0
    frames = []
    faces.each do |f|
      fr = frame_for(f, ctx)
      frames << [f, fr]
      next unless fr[:ok]
      a = f.area
      est += (a / (fr[:p1] * fr[:p2])).ceil + 4
    end
    # ---- 轉角退讓：決定每一對相鄰面誰通、誰退 ----
    # 規則：牆 > 地板／天花（牆磚做到地板，地磚頂到牆磚面，牆的分割才能從 FFL 起算不被切）；
    #      牆與牆之間，面積大的優先；面積相同時用選取順序。
    # 退讓量 = 對方構造厚（打底＋磚）＋ 一個勾縫寬 → 退出來的縫就是轉角那條線。
    back = o[:base_t] + o[:tile_t] + o[:grout]
    pri = frames.map { |f, fr| fr[:ok] ? (fr[:kind] == :wall ? 2 : 1) : -1 }
    frames.each_with_index do |(fa, fra), ia|
      next unless fra[:ok]
      # 牆不貼到 FFL 以下（t 是沿面內「上」、從 FFL 起算）：否則會在地板構造背後
      # 生出一片看不到的碎磚。t >= 0 ⇒ [c0, c1, c2, k] = [0, 0, 1, 0]
      fra[:keeps] = fra[:kind] == :wall ? [[0.0, 0.0, 1.0, 0.0]] : []
      boxes = []
      adds  = []
      corns = []
      frames.each_with_index do |(fb, frb), ib|
        next if ia == ib || !frb[:ok]
        shared = fa.edges & fb.edges
        next if shared.empty?                         # 只處理真的相鄰的面
        gn = frb[:n]
        gp = fb.vertices.first.position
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
        dv = fa.vertices.map { |vx| (vx.position - gp) % gn }
        convex = dv.max <= mm(0.01)
        wins = if pri[ib] != pri[ia]
                 pri[ib] > pri[ia]
               elsif (fb.area - fa.area).abs > 1e-9
                 fb.area > fa.area
               else
                 ib < ia
               end

        if convex
          # 凸角：兩邊要接起來，不是各自收在自己的邊界（實物上打底是連續的）。
          # 三種收法的磚都一樣：延伸到「對方打底的外表面」為止，露出自己的斷面；
          # 差別在角上放什麼（L 型角條／口字型收邊條／把外緣頂點推成 45°）。
          ext = o[:base_t]
          qs2 = fb.vertices.map { |vx| (vx.position - gp) % ev }
          smin2, smax2 = shared.flat_map { |e|
            [(e.start.position - gp) % ev, (e.end.position - gp) % ev] }.minmax
          qmin2 = [qs2.min, smin2].max
          qmax2 = [qs2.max, smax2].min
          adds << [[ c0,  c1,  c2, 0.0],
                   [-c0, -c1, -c2, -ext],
                   [ k0,  e1,  e2, qmin2],
                   [-k0, -e1, -e2, -qmax2]]
          # 角落元件：打底填充與收邊條只由「主面」蓋一次（避免重複）；
          # 45° 角磚則兩面各蓋自己那一半 —— 蓋在同一個群組裡的話，中間那道 45° 面
          # 會變成內部面而看不見，等於沒有斜接。
          p0 = shared.first.start.position
          rlo, rhi = shared.flat_map { |e|
            [(e.start.position - p0) % ev, (e.end.position - p0) % ev] }.minmax
          corns << { nb: gn, ev: ev, p0: p0, elo: rlo, ehi: rhi, main: !wins }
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
        qs = fb.vertices.map { |vx| (vx.position - gp) % ev }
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

    if est > WARN_TILES && !silent
      r = UI.messagebox("預估將生成約 #{est} 片磁磚，可能較慢。要繼續嗎？", MB_OKCANCEL)
      return { ok: false, msg: '使用者取消' } if r == IDCANCEL
    end

    model.start_operation('StudioX4 面磁磚分割', true)
    begin
      root = model.active_entities
      box = root.add_group
      bl = o[:bond] == :stack ? '' : " #{o[:bond_label].to_s[/錯縫 \S+/] || o[:bond]}"
      box.name = StudioX4.gname('磁磚分割',
                                "#{o[:mod_u_mm].round}×#{o[:mod_v_mm].round}#{bl}")
      ents = box.entities
      # 數位戳印：群組本身、以及模型層級各蓋一次
      stamp!(box, o)
      if StudioX4.respond_to?(:stamp_model!)
        StudioX4.stamp_model!(model, TOOLNAME, VERSION)
      else
        stamp!(model, o)
      end
      tot_t = tot_g = 0
      done = 0
      skipped = []
      allfails = []
      frames.each_with_index do |(f, fr), i|
        unless fr[:ok]
          skipped << [i + 1, fr[:why], f]
          next
        end
        nt, nc, fl = tile_one(model, ents, f, fr, o)
        tot_t += nt; tot_g += nc; done += 1
        allfails << [i + 1, fl] unless fl.nil? || fl.empty?
      end
      model.commit_operation
      { ok: true, faces: done, skipped: skipped, tiles: tot_t, clipped: tot_g,
        fails: allfails, notes: notes,
        group: box, ffl: ffl,
        tile_size: [o[:mod_u_mm] - o[:grout_mm], o[:mod_v_mm] - o[:grout_mm]] }
    rescue => e
      model.abort_operation
      { ok: false, msg: "#{e.class}: #{e.message}" }
    end
  end

  def self.sanitize(opts)
    cl = lambda { |x, lo, hi| [[x.to_f, lo].max, hi].min }
    mu = cl.call(opts[:mod_u], MIN_MOD_MM, MAX_MOD_MM)
    mv = cl.call(opts[:mod_v], MIN_MOD_MM, MAX_MOD_MM)
    # 勾縫 0 會讓相鄰磚共邊、在同一群組內互相焊接，行為不可預期 → 下限 0.5mm
    g  = cl.call(opts[:grout], 0.5, [MAX_GROUT_MM, mu * 0.4, mv * 0.4].min)
    tt = cl.call(opts[:tile_t], 1.0, MAX_T_MM)
    bt = cl.call(opts[:base_t], 0.0, MAX_T_MM)
    cn = opts[:corner]
    cn = :butt unless CORNER_MODES.any? { |k, _| k == cn }
    bd = BOND_MODES.find { |k, _, _| k == opts[:bond] } || BOND_MODES.first
    { mod_u: mm(mu), mod_v: mm(mv), grout: mm(g), tile_t: mm(tt), base_t: mm(bt),
      mode: (opts[:mode] || :joint), corner: cn,
      bond: bd[0], bond_frac: bd[1], bond_label: bd[2],
      mod_u_mm: mu, mod_v_mm: mv, grout_mm: g, tile_t_mm: tt, base_t_mm: bt }
  end

  # ============================ 放樣點工具 ============================
  class DatumTool
    def initialize(faces, opts)
      @faces = faces; @opts = opts
      @ip = Sketchup::InputPoint.new
      @ip2 = Sketchup::InputPoint.new
      @datum = nil
    end

    def activate
      @datum = nil
      Sketchup.status_text = '① 點一個放樣基準點（Esc 取消）'
    end

    def deactivate(view); view.invalidate; end

    def onMouseMove(flags, x, y, view)
      @datum ? @ip2.pick(view, x, y, @ip) : @ip.pick(view, x, y)
      view.invalidate
      Sketchup.vcb_value = ''
    end

    def onLButtonDown(flags, x, y, view)
      if @datum.nil?
        @ip.pick(view, x, y)
        return unless @ip.valid?
        @datum = @ip.position
        Sketchup.status_text = '② 點第二點決定磚縫方向（或按 Enter 用地板最長邊）'
      else
        @ip2.pick(view, x, y, @ip)
        return unless @ip2.valid?
        run(@ip2.position - @datum, view)
      end
    end

    def onReturn(view)
      return if @datum.nil?
      run(FaceTiles.auto_dir(@faces), view)
    end

    def onCancel(reason, view)
      Sketchup.status_text = ''
      view.model.select_tool(nil)
    end

    def draw(view)
      @ip.draw(view) if @ip.valid?
      if @datum
        view.draw_points([@datum], 10, 4, 'red')
        if @ip2.valid?
          view.line_width = 2
          view.drawing_color = 'red'
          view.draw(GL_LINE_STRIP, [@datum, @ip2.position])
        end
      end
    end

    def run(dir, view)
      Sketchup.status_text = ''
      model = view.model
      # InputPoint 給的是全域座標，face.vertices 是編輯情境的區域座標 —— 不換算會整批偏移
      inv = model.edit_transform.inverse
      # ⚠⚠ 先把需要的東西複製成**區域變數**，不要在延後執行時再碰 @ivar。
      #    這個 tool 物件馬上就會被銷毀，@faces / @opts 到時候可能已經不存在。
      faces = @faces.to_a
      opts  = @opts
      d     = @datum.transform(inv)
      dv    = dir.transform(inv)
      model.select_tool(nil)
      # ⚠⚠ 絕對不可以在這裡直接跑幾何運算。
      #    `select_tool(nil)` 是在**這個 tool 自己的 onLButtonDown 裡**呼叫的，
      #    SketchUp 會在 callback 還在堆疊上時就把 tool 物件拆掉；後面若繼續跑
      #    大量 Ruby（產生上千片磚）＋ 開 modal 訊息框，等於踩在已釋放的框架上，
      #    會**硬當在 Ruby 直譯器**（Windows 上是 x64-ucrt-ruby320），
      #    而且不是可捕捉的例外 —— 日誌裡什麼錯誤都不會留下。
      #    2026-08-14 同事的機器連當 7 次就是這個原因；我的機器模型小、跑得快，
      #    GC 還沒回收就結束了，所以一直沒重現。
      #    正解：延到下一個事件迴圈，讓 callback 先乾淨返回。
      # ⚠ 延遲**不可以用 0**。Windows 版 SketchUp 的 0 秒 timer 有機會同步立即觸發，
      #   那就等於沒有延後 —— callback 還在堆疊上，當機照舊。
      #   給 0.1 秒，保證是從訊息迴圈觸發、callback 已經乾淨返回。
      #   （Mac 上兩者沒差，所以本機測不出來；同事是 Windows。）
      UI.start_timer(0.1, false) do
        begin
          FaceTiles.finish(faces.select(&:valid?), d, dv, opts)
        rescue StandardError => e
          UI.messagebox("#{TOOLNAME}\n\n產生磁磚時發生錯誤：\n#{e.class}: #{e.message}")
        end
      end
    end
  end

  def self.auto_dir(faces)
    fl = faces.select { |f| f.normal.z.abs > HORIZ_COS }
    pool = fl.empty? ? faces : fl
    best = nil; blen = -1
    pool.each do |f|
      f.edges.each do |e|
        d = e.end.position - e.start.position
        d = Geom::Vector3d.new(d.x, d.y, 0)
        next if d.length.to_f < 1e-6
        if d.length.to_f > blen
          blen = d.length.to_f; best = d
        end
      end
    end
    best || Geom::Vector3d.new(1, 0, 0)
  end

  def self.finish(faces, datum, dir, opts)
    r = generate_on(faces, datum, dir, opts)
    unless r[:ok]
      StudioX4.say_error(TOOLNAME, r[:msg])
      return
    end
    # 把「無法對齊」的面選起來，使用者才知道是哪幾面（只報第幾個面沒人對得上）
    sk = r[:skipped].map { |a| a[2] }.compact.select(&:valid?)
    unless sk.empty?
      sel = Sketchup.active_model.selection
      sel.clear
      sel.add(sk)
    end
    msg = "完成\n\n" \
          "貼磚面數：#{r[:faces]}\n" \
          "磁磚 #{r[:tiles]} 片（整磚 #{r[:tile_size][0].round(1)}×#{r[:tile_size][1].round(1)} mm，其中裁切 #{r[:clipped]} 片）\n" \
          "磁磚**沒有上材質**，請自行貼圖（選整個磚層直接刷即可）\n" \
          "完成面地板 FFL Z = #{(r[:ffl].to_f / 1.mm).round(1)} mm"
    r[:notes].to_a.each { |t| msg += "\nⓘ #{t}\n" }
    unless r[:skipped].empty?
      msg += "\n\n⚠ 地板與牆面無法對齊，須手動調整（這些面未貼磚，已幫你選取起來）：\n"
      r[:skipped].each { |a| msg += "　・第 #{a[0]} 個面：#{a[1]}\n" }
      msg += "\n（原因是幾何限制：牆底線沒有平行網格軸時，\n" \
             "　地磚縫切過牆底線的間距 ≠ 磚模數，不可能對縫。）"
    end
    unless r[:fails].to_a.empty?
      tot = r[:fails].inject(0) { |a, x| a + x[1].length }
      msg += "\n\n❌ 有 #{tot} 處生成失敗（磚可能缺片，請檢查）：\n"
      r[:fails].first(6).each { |i, fl| msg += "　・第 #{i} 個面：#{fl.first(3).join('、')}#{fl.length > 3 ? " …等 #{fl.length} 處" : ''}\n" }
    end
    UI.messagebox(msg)
  end

  # ============================ 選單 ============================
  def self.prompt
    model = Sketchup.active_model
    faces = model.selection.grep(Sketchup::Face)
    if faces.empty?
      UI.messagebox('請先選取要貼磚的面（地板＋牆面，數量不限），再執行本指令。')
      return
    end
    # 在元件內編輯時，幾何會寫進 definition —— 共用同一元件的其他實例會一起長出磚，
    # 但網格只對目前這一間有意義。直接擋掉。
    path = model.active_path
    if path && !path.empty?
      host = path.last
      if host.is_a?(Sketchup::ComponentInstance) && host.definition.instances.length > 1
        UI.messagebox("目前在元件「#{host.definition.name}」內編輯，該元件有 " \
                      "#{host.definition.instances.length} 個實例。\n" \
                      '貼磚會寫進元件定義，其他實例會一起長出磚但網格相位不對。\n' \
                      '請先「設定為唯一」（Make Unique）或退出元件再執行。')
        return
      end
    end
    clist = CORNER_MODES.map { |_, lbl| lbl }
    blist = BOND_MODES.map { |_, _, lbl| lbl }
    d = @last || { mod_u: 600, mod_v: 600, grout: 3, tile_t: 10, base_t: 20,
                   mode: '對縫（縫交點落在放樣點）', bond: blist.first, corner: clist.first }
    res = UI.inputbox(
      ['磁磚模數 寬 (mm)', '磁磚模數 長 (mm)', '勾縫寬 (mm)',
       '磁磚厚 (mm)', '打底厚 (mm)', '放樣點語意', '排列方式', '凸角（外角）收法'],
      [d[:mod_u], d[:mod_v], d[:grout], d[:tile_t], d[:base_t], d[:mode],
       d[:bond] || blist.first, d[:corner]],
      ['', '', '', '', '', '對縫（縫交點落在放樣點）|對心（磚中心落在放樣點）',
       blist.join('|'), clist.join('|')],
      StudioX4.title(TOOLNAME, VERSION, "已選 #{faces.length} 個面")
    )
    return unless res
    @last = { mod_u: res[0], mod_v: res[1], grout: res[2], tile_t: res[3],
              base_t: res[4], mode: res[5], bond: res[6], corner: res[7] }
    bkey = (BOND_MODES.find { |_, _, lbl| lbl == res[6].to_s } || BOND_MODES.first).first
    ckey = (CORNER_MODES.find { |_, lbl| lbl == res[7].to_s } || CORNER_MODES.first).first
    opts = @last.merge(mode: res[5].to_s.start_with?('對心') ? :center : :joint,
                       bond: bkey, corner: ckey)
    model.select_tool(DatumTool.new(faces, opts))
  end

  unless file_loaded?(__FILE__)
    # 共用同一個 Extensions › StudioX4 分頁。
    # ⚠ 千萬不要在這裡自己 add_submenu('StudioX4') —— 每呼叫一次就多一個同名分頁，
    #   以後多個 StudioX4 外掛就會各自開一個。一律走共用層的 StudioX4.menu。
    m = StudioX4.respond_to?(:menu) ? StudioX4.menu : UI.menu('Extensions').add_submenu('StudioX4')
    m.add_item('面磁磚分割…') { prompt }
    # 「關於」由共用層統一放在分頁最後，每支外掛不要各放一個
    StudioX4.register_tool(TOOLNAME, VERSION) if StudioX4.respond_to?(:register_tool)
    file_loaded(__FILE__)
  end

end
end
