# © 2026 StudioX4 乘四建築師事務所

module StudioX4
module FaceTiles
  class GenerationError < StandardError; end

  class Workload
    LIMITS = {
      edges: 30_000, joins: 30_000, axes: 30_000, sources: 2_000, classifications: 120_000,
      polygons: 100_000, rows: 160_000, clips: 250_000,
      tiles: 30_000, discarded_cells: 30_000, fragments: 2_000, vertices: 180_000, miters: 300_000
    }.freeze

    LABELS = { edges: '選取邊數', joins: '面與面接合數', axes: '方向判斷邊數', sources: '來源面數',
               classifications: '樓層判斷次數', polygons: '輪廓數', rows: '排磚列數', clips: '裁切格數',
               tiles: '磁磚片數', discarded_cells: '略過的碎格', fragments: '多片段磚數', vertices: '頂點數', miters: '對接頂點比對數' }.freeze

    attr_reader :counts

    def initialize(&progress)
      @counts = Hash.new(0)
      @progress = progress
      @steps = 0
    end

    def record(kind, amount = 1)
      @counts[kind] += amount
      if @counts[kind] > LIMITS.fetch(kind)
        raise GenerationError, "#{LABELS.fetch(kind)}超過單批上限 #{LIMITS.fetch(kind)}。請縮小選取範圍、分區貼磚，或加大模數。"
      end
      @steps += 1
      @progress.call(@counts[:clips]) if @progress && (@steps % 64).zero?
    end
  end

  MAX_SELECTED_FACES = 2_000
  GRID_ALIGNMENT_TOLERANCE = 1e-9
  MIN_TILE_AREA_MM2 = 4
  HORIZONTAL_MODES = [
    [:auto, '自動（共邊牆頂判為天花）'],
    [:floor, '地板（水平面全部向上）'],
    [:ceiling, '天花（水平面全部向下）']
  ].freeze

  def self.face_signature(face)
    [face.normal.to_a, face.loops.map { |loop| loop.vertices.map { |vertex| vertex.position.to_a } }]
  end

  def self.same_geometry?(request, plan)
    request.faces.each_with_index.all? do |face, i|
      face.valid? && face_signature(face) == plan[:source_geometry][i]
    end
  end

  def self.selected_neighbors(faces, work)
    edge_faces = Hash.new { |h, edge| h[edge] = [] }
    faces.each_with_index do |face, index|
      edges = face.edges
      work.record(:edges, edges.length)
      edges.each { |edge| edge_faces[edge] << index }
    end
    neighbors = Array.new(faces.length) { {} }
    edge_faces.each do |edge, ids|
      ids.combination(2) do |a, b|
        work.record(:joins)
        (neighbors[a][b] ||= []) << edge
        (neighbors[b][a] ||= []) << edge
      end
    end
    neighbors
  end

  def self.horizontal_role(index, horizontal, bounds, neighbors, requested)
    return requested unless requested == :auto

    # A ceiling shares a wall's upper boundary. A face on a higher story can
    # still share the lower boundary of its own wall.
    ends = neighbors[index].flat_map do |other, edges|
      next [] if horizontal[other]
      bottom, top = bounds[other]
      next [] if top - bottom < mm(10)
      edges.map do |edge|
        lo, hi = [edge.start.position.z, edge.end.position.z].minmax
        mid = (bottom + top) * 0.5
        if (hi - top).abs <= mm(2) && lo > mid
          :ceiling
        elsif (lo - bottom).abs <= mm(2) && hi < mid
          :floor
        end
      end.compact
    end
    ends.include?(:ceiling) && !ends.include?(:floor) ? :ceiling : :floor
  end

  def self.wall_levels(roles, bounds, neighbors, floor_ids, work)
    levels = Array.new(roles.length)
    walls = roles.each_index.select { |i| roles[i] == :wall }
    seeded = []
    walls.each do |i|
      z = bounds[i][0]
      adjacent = neighbors[i].keys.select { |j| roles[j] == :floor }
      candidates = adjacent.empty? ? floor_ids : adjacent
      matching = candidates.select do |j|
        work.record(:classifications)
        z >= bounds[j][0] - mm(2) && z <= bounds[j][1] + mm(2)
      end
      next if matching.empty?

      levels[i] = [matching.map { |j| bounds[j][0] }.min, matching]
      seeded << i
    end
    # Keep each connected wall on its floor's grid, including wall pieces above
    # an opening or above a split. Explicit floor seeds keep distinct levels.
    expand = lambda do |queue|
      queue.each do |i|
        neighbors[i].each_key do |j|
          next unless roles[j] == :wall && !levels[j]

          levels[j] = levels[i]
          queue << j
        end
      end
    end
    expand.call(seeded)
    walls.each do |i|
      next if levels[i]

      component = [i]
      levels[i] = [nil, []]
      expand.call(component)
      low = component.map { |j| bounds[j][0] }.min
      if floor_ids.one? && bounds[floor_ids.first][0] <= low + mm(2)
        levels[i].replace([bounds[floor_ids.first][0], floor_ids])
      else
        levels[i][0] = low
      end
    end
    levels
  end

  def self.face_frames(faces, datum, u, opts, neighbors, work)
    bounds = faces.map { |face| [face.bounds.min.z.to_f, face.bounds.max.z.to_f] }
    horizontal = faces.map { |face| face.normal.z.abs > HORIZ_COS }
    roles = horizontal.each_index.map do |i|
      horizontal[i] ? horizontal_role(i, horizontal, bounds, neighbors, opts[:horizontal]) : :wall
    end
    floor_ids = roles.each_index.select { |i| roles[i] == :floor }
    levels = wall_levels(roles, bounds, neighbors, floor_ids, work)
    slab = (floor_ids.empty? ? bounds.map(&:first) : floor_ids.map { |i| bounds[i][0] }).min
    thickness = opts[:base_t] + opts[:tile_t]
    center = opts[:mode] == :center ? 0.5 : 0.0
    v = unit(Geom::Vector3d.new(0, 0, 1) * u)
    # 對心時讓第 0 列包含放樣點，錯縫的累進位移從相鄰列開始。
    ctx = { u: u, v: v, datum: datum, mod_u: opts[:mod_u], mod_v: opts[:mod_v],
            off_u: -center * opts[:mod_u], off_v: -center * opts[:mod_v], work: work }
    frames = faces.each_with_index.map do |face, i|
      if horizontal[i]
        next [face, frame_for(face, ctx.merge(role: roles[i]))]
      end
      local_level, local_floors = levels[i]
      frame = frame_for(face, ctx.merge(role: roles[i], ffl: local_level + thickness,
                                       floorface: local_floors.map { |j| faces[j] }))
      [face, frame]
    end
    notes = []
    if floor_ids.empty? && roles.include?(:wall)
      notes << '未選取地板，相連的牆面以該區最低點計算完成面高度。'
    elsif floor_ids.map { |i| (to_mm(bounds[i][0]) * 10).round }.uniq.length > 1
      notes << '偵測到多個地板標高，牆磚依相鄰地板的完成面起算。'
    end
    finished_floor = slab + thickness unless roles.all? { |role| role == :ceiling }
    [frames, finished_floor, notes]
  end

  # Only four distinct corners on local grid axes qualify for rectangular clipping.
  def self.aligned_bounds(poly)
    return unless poly.length == 4

    left, right = poly.map(&:first).minmax
    bottom, top = poly.map(&:last).minmax
    tolerance = GRID_ALIGNMENT_TOLERANCE
    return if right - left < DEDUPE_TOL || top - bottom < DEDUPE_TOL
    corners = poly.map do |s, t|
      return unless (s - left).abs <= tolerance || (s - right).abs <= tolerance
      return unless (t - bottom).abs <= tolerance || (t - top).abs <= tolerance
      [(s - left).abs <= tolerance, (t - bottom).abs <= tolerance]
    end
    [left, bottom, right, top] if corners.uniq.length == 4
  end

  def self.grid_outline_corners(outline)
    return outline if outline.length <= 4

    tolerance = GRID_ALIGNMENT_TOLERANCE
    outline.each_index.each_with_object([]) do |i, corners|
      previous = outline[i - 1]
      point = outline[i]
      following = outline[(i + 1) % outline.length]
      on_row = (previous[1] - point[1]).abs <= tolerance && (following[1] - point[1]).abs <= tolerance &&
               point[0].between?(*[previous[0], following[0]].minmax)
      on_column = (previous[0] - point[0]).abs <= tolerance && (following[0] - point[0]).abs <= tolerance &&
                  point[1].between?(*[previous[1], following[1]].minmax)
      corners << point unless on_row || on_column
    end
  end

  def self.tile_polygons(face, frame, work)
    org, a1, a2 = frame.values_at(:o, :a1, :a2)
    if frame[:adds].empty? && frame[:keeps].empty? && frame[:boxes].empty? && face.loops.length == 1
      outline = face.outer_loop.vertices.map { |vertex| local(vertex.position, org, a1, a2) }
      corners = grid_outline_corners(outline)
      if aligned_bounds(corners)
        work.record(:polygons)
        return [corners]
      end
    end
    mesh = face.mesh
    work.record(:polygons, mesh.count_polygons)
    points = mesh.points.map { |p| local(p, org, a1, a2) }
    # The mesh already excludes openings. Negative indices denote hidden edges.
    pieces = mesh.polygons.map { |pg| pg.map { |ix| points[ix.abs - 1] } }.select { |pg| pg.length >= 3 }
    raise GenerationError, '選取面沒有可用的三角網格。' if pieces.empty?

    unless frame[:adds].empty?
      all = pieces.flatten(1)
      s0, s1 = all.map(&:first).minmax
      t0, t1 = all.map(&:last).minmax
      pad = mm(500)
      frame[:adds].each do |hps|
        work.record(:polygons)
        poly = box_polygon(hps, s0 - pad, t0 - pad, s1 + pad, t1 + pad)
        pieces << poly if poly.length >= 3
      end
    end
    frame[:keeps].each do |c0, c1, c2, k|
      pieces = pieces.map do |poly|
        work.record(:polygons)
        clip_halfplane(poly, c0, c1, c2, k)
      end.select { |poly| poly.length >= 3 }
    end
    frame[:boxes].each do |hps|
      pieces = pieces.flat_map do |poly|
        work.record(:polygons)
        subtract_box(poly, hps)
      end
    end
    pieces
  end

  def self.tile_cells(face, frame, opts, work)
    p1, p2, o1, o2 = frame.values_at(:p1, :p2, :off1, :off2)
    gap = opts[:grout]
    half = gap * 0.5
    bond = opts[:bond_frac]
    cells = {}

    tile_polygons(face, frame, work).each do |poly|
      rectangle = aligned_bounds(poly)
      tmin, tmax = poly.map(&:last).minmax
      row0 = ((tmin - o2) / p2).floor
      row1 = ((tmax - o2) / p2).floor
      (row0..row1).each do |row|
        work.record(:rows)
        t0 = o2 + row * p2 + half
        t1 = o2 + (row + 1) * p2 - half
        next if t1 <= tmin || t0 >= tmax
        # Use each polygon's bounds within the row, so a long diagonal strip
        # does not visit its entire rectangular bounding box.
        if rectangle
          smin, smax = rectangle[0], rectangle[2]
        else
          band = clip_halfplane(poly, 0, 0, 1, t0)
          next if band.length < 3
          band = clip_halfplane(band, 0, 0, -1, -t1)
          next if band.length < 3
          smin, smax = band.map(&:first).minmax
        end
        shift = ((row * bond) % 1.0) * p1
        origin = o1 + shift
        col0 = ((smin - origin - DEDUPE_TOL) / p1).floor
        col1 = ((smax - origin + DEDUPE_TOL) / p1).floor
        (col0..col1).each do |col|
          s0 = origin + col * p1 + half
          s1 = origin + (col + 1) * p1 - half
          next if s1 <= smin - DEDUPE_TOL || s0 >= smax + DEDUPE_TOL
          work.record(:clips)
          if rectangle
            left, right = [s0, smin].max, [s1, smax].min
            bottom, top = [t0, tmin].max, [t1, tmax].min
            next if right - left < DEDUPE_TOL || top - bottom < DEDUPE_TOL
            piece = [[left, bottom], [right, bottom], [right, top], [left, top]]
            area = (right - left) * (top - bottom)
          else
            piece = sh_clip(poly, s0, t0, s1, t1)
            area = area2d(piece)
          end
          next if area < mm(0.05)**2
          key = [row, col]
          unless cells.key?(key)
            work.record(:tiles)
            cells[key] = { key: key, parts: [], area: 0.0, rect: [s0, t0, s1, t1] }
          end
          cell = cells[key]
          cell[:parts] << piece
          cell[:area] += area
        end
      end
    end

    full_area = (p1 - gap) * (p2 - gap)
    min_area = MIN_TILE_AREA_MM2 * mm(1.0)**2
    kept = cells.values.select { |cell| cell[:area] >= min_area }
    discarded = cells.length - kept.length
    work.record(:discarded_cells, discarded) if discarded.positive?
    kept.each do |cell|
      difference = (cell[:area] - full_area).abs
      cell[:clipped] = difference > min_area
      if frame[:adds].empty? && difference <= [full_area * 1e-9, mm(0.001)**2].max
        s0, t0, s1, t1 = cell[:rect]
        cell[:parts] = [[[s0, t0], [s1, t0], [s1, t1], [s0, t1]]]
      end
      work.record(:fragments) if cell[:parts].length > 1
      work.record(:vertices, cell[:parts].sum(&:length))
    end
  end

  def self.work_warning?(plan)
    work = plan[:work]
    plan[:tiles] + work[:clips] / 4 + work[:fragments] * 4 + work[:polygons] * 2 > WARN_TILES
  end

  def self.confirm_work(plan)
    return true unless work_warning?(plan)

    work = plan[:work]
    UI.messagebox("預估將生成 #{plan[:tiles]} 片磁磚，已檢查 #{work[:clips]} 個裁切格。\n" \
                  "寫入模型需等本批完成。要繼續嗎？", MB_OKCANCEL) != IDCANCEL
  end
end
end
