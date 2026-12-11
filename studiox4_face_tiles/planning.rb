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
    [:auto, '自動（依點選側或相鄰牆面）'],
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

  # A lower wall edge can meet either a room floor or a beam soffit. A pick
  # on that wall can distinguish the two when its view is above/below the plane.
  def self.picked_horizontal_roles(faces, horizontal, neighbors, index, anchor)
    roles = {}
    if horizontal[index]
      roles[index] = anchor[:normal].z.negative? ? :ceiling : :floor
    elsif (eye = anchor[:eye])
      neighbors[index].each_key do |j|
        next unless horizontal[j]

        face = faces[j]
        n = face.normal
        above = ((eye - face.vertices.first.position) % n) * (n.z.negative? ? -1.0 : 1.0)
        roles[j] = above.positive? ? :floor : :ceiling if above.abs > mm(0.01)
      end
    end
    # A slab/soffit may be split into multiple connected faces.
    queue = roles.keys
    queue.each do |i|
      neighbors[i].each_key do |j|
        next unless horizontal[j] && !roles.key?(j)

        roles[j] = roles[i]
        queue << j
      end
    end
    roles
  end

  # Around a shared edge, consistently oriented face loops run in opposite
  # directions. This carries the picked side around a corner even if one of
  # the source faces is reversed. Junctions with more than two faces are ambiguous.
  def self.connected_face_sides(faces, neighbors, index, seed_side, work)
    sides = { index => seed_side }
    reference = faces[index]
    n = reference.normal
    if n.z.abs <= HORIZ_COS
      # A doorway can separate coplanar wall pieces completely.
      point = reference.vertices.first.position
      faces.each_with_index do |face, j|
        next if j == index

        work.record(:classifications)
        dot = face.normal % n
        next unless dot.abs >= 1.0 - 1e-9
        next if ((face.vertices.first.position - point) % n).abs > mm(0.01)

        sides[j] = dot.negative? ? -seed_side : seed_side
      end
    end
    queue = sides.keys
    queue.each do |i|
      neighbors[i].each do |j, shared|
        next if sides.key?(j)

        work.record(:classifications, shared.length)
        edge = shared.find { |candidate| candidate.faces.length == 2 }
        next unless edge

        flip = edge.reversed_in?(faces[i]) == edge.reversed_in?(faces[j])
        sides[j] = flip ? -sides[i] : sides[i]
        queue << j
      end
    end
    sides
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

  # Only a real floor in the picked wall's connected run establishes a room
  # grid. A soffit or a disconnected selection keeps its own reference face.
  def self.connected_floor?(index, roles, neighbors)
    return true if roles[index] == :floor
    return false unless roles[index] == :wall && roles.include?(:floor)

    visited = { index => true }
    queue = [index]
    queue.each do |wall|
      neighbors[wall].each_key do |other|
        return true if roles[other] == :floor
        next unless roles[other] == :wall && !visited[other]

        visited[other] = true
        queue << other
      end
    end
    false
  end

  def self.face_frames(faces, datum, dir, opts, neighbors, work, anchor = nil)
    bounds = faces.map { |face| [face.bounds.min.z.to_f, face.bounds.max.z.to_f] }
    horizontal = faces.map { |face| face.normal.z.abs > HORIZ_COS }
    picked = faces.index(anchor[:face]) if anchor && anchor[:normal]
    picked_roles = picked && opts[:horizontal] == :auto ? picked_horizontal_roles(faces, horizontal, neighbors, picked, anchor) : {}
    roles = horizontal.each_index.map do |i|
      horizontal[i] ? picked_roles[i] || horizontal_role(i, horizontal, bounds, neighbors, opts[:horizontal]) : :wall
    end
    # Enter in a room follows the longest horizontal edge across the selection.
    # Explicit two-point directions always use the picked plane.
    room_auto = dir == :auto && picked && connected_floor?(picked, roles, neighbors)
    u = layout_direction(faces, dir, room_auto ? nil : anchor, work)
    raise GenerationError, '兩點在放樣面上的位置重合，請重選磚縫方向。' unless u

    sides = {}
    if picked
      n = faces[picked].normal
      direction = horizontal[picked] ? (roles[picked] == :ceiling ? -n.z : n.z) : n % anchor[:normal]
      sides = connected_face_sides(faces, neighbors, picked, direction.negative? ? -1.0 : 1.0, work)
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
        [face, frame_for(face, ctx.merge(role: roles[i]))]
      else
        local_level, local_floors = levels[i]
        wall_context = ctx.merge(role: :wall, ffl: local_level + thickness,
                                 independent: !picked.nil? && local_floors.empty?, side: sides[i],
                                 wall_orientation: opts[:wall_orientation],
                                 floorface: local_floors.map { |j| faces[j] })
        [face, frame_for(face, wall_context)]
      end
    end
    # Set the wall phase only after establishing which portion of each floor
    # edge and first wall row is still visible past both corners.
    prepare_corners(frames, neighbors, opts, work)
    seam_seeds = []
    levels.each_with_index do |level, i|
      frame = frames[i][1]
      next unless level && frame[:ok]

      floor_ids_at_wall = level[1]
      candidates = floor_ids_at_wall.flat_map do |j|
        Array(neighbors[i][j]).filter_map do |edge|
          floor = frames[j][1]
          next unless floor[:ok]

          work.record(:classifications, 1 + floor[:boxes].length + frame[:boxes].length)
          wall_seam(frame, floor, edge.start.position, edge.end.position, thickness + opts[:grout], opts[:bond_frac],
                    grout: opts[:grout])
        end
      end
      if (match = candidates.min_by { |seam| [seam[:full] ? 0 : 1, seam[:distance], seam[:offset]] })
        frame[:off1] = match[:offset]
        frame[:alignment] = match[:full] ? :full : :shared
        seam_seeds << [i, match[:full] ? 0 : 1, match[:distance]]
      elsif floor_ids_at_wall.any? { |j| neighbors[i].key?(j) }
        frame[:alignment] = :missing
      end
    end
    inherit_wall_seams(frames, neighbors, seam_seeds)
    notes = []
    if picked && floor_ids.empty? && roles.include?(:wall)
      notes << '牆磚以放樣點高度起排，上下鋪至牆面邊界。'
    elsif floor_ids.empty? && roles.include?(:wall)
      notes << '未選取地板，相連的牆面以該區最低點計算完成面高度。'
    elsif floor_ids.map { |i| (to_mm(bounds[i][0]) * 10).round }.uniq.length > 1
      notes << '偵測到多個地板標高，牆磚依相鄰地板的完成面起算。'
    end
    shared = frames.count { |_, frame| frame[:alignment] == :shared }
    missing = frames.count { |_, frame| frame[:alignment] == :missing }
    continuous = frames.count { |_, frame| frame[:alignment] == :continuous }
    notes << "#{shared} 面牆以一條地坪接縫起排。受模數或夾角影響，其餘接縫不一定重合。" if shared.positive?
    notes << "#{missing} 面牆與地坪的共邊上沒有可用接縫，改用放樣點起排。" if missing.positive?
    notes << "#{continuous} 面牆沿用同平面的相連牆磚縫，地坪的接縫可能不同。" if continuous.positive?
    finished_floor = slab + thickness if !floor_ids.empty? || (!picked && roles.include?(:wall))
    [frames, finished_floor, notes]
  end

  def self.inherit_wall_seams(frames, neighbors, seeds)
    visited = {}
    seeds.sort_by { |index, priority, distance| [priority, distance, index] }.each do |index, _, _|
      next if visited[index]

      seed = frames[index][1]
      queue = [index]
      visited[index] = true
      queue.each do |wall|
        neighbors[wall].each_key do |other|
          next if visited[other]

          frame = frames[other][1]
          next unless frame[:ok] && frame[:kind] == :wall
          next if (frame[:o].z - seed[:o].z).abs > mm(0.01)
          next if (frame[:n] % seed[:n]).abs < 1.0 - 1e-9
          next if ((frame[:o] - seed[:o]) % seed[:n]).abs > mm(0.01)

          # Keep the grid continuous along coplanar wall pieces, including
          # faces above openings that have no direct floor edge.
          shift = (seed[:o] - frame[:o]) % frame[:a1]
          offset = (shift + seed[:off1] * (seed[:a1] % frame[:a1])) % frame[:p1]
          difference = (offset - frame[:off1]) % frame[:p1]
          same_phase = [difference, frame[:p1] - difference].min <= mm(0.02)
          frame[:alignment] = :continuous if frame[:alignment] && !same_phase
          frame[:off1] = offset
          visited[other] = true
          queue << other
        end
      end
    end
  end

  # Use the last visible floor row at the finished wall edge. In a staggered
  # floor this can have a different column phase from the unfinished slab edge.
  def self.wall_seam(wall, floor, start, finish, setback, bond, grout: 0.0)
    direction = wall[:a1]
    along = (start - wall[:o]) % direction
    span = (finish - start) % direction
    return if span.abs <= mm(0.01)

    floor_axes = floor.values_at(:o, :a1, :a2)
    sx, sy = local(start.offset(wall[:n], setback), *floor_axes)
    ex, ey = local(finish.offset(wall[:n], setback), *floor_axes)
    dx = ex - sx
    dy = ey - sy
    inset = mm(0.01)
    half_grout = grout * 0.5
    wall_foot = half_grout + inset
    inward_s = wall[:n] % floor[:a1]
    inward_t = wall[:n] % floor[:a2]
    sx += inset * inward_s
    sy += inset * inward_t
    if grout.positive? && dy.abs <= mm(0.05) && inward_t.abs > 1e-9
      # If the entire retained edge is inside transverse grout, the nearest
      # actual row is across that grout in the direction into the room.
      pitch, phase = floor.values_at(:p2, :off2)
      signed = (sy - phase + pitch * 0.5) % pitch - pitch * 0.5
      low, high = [signed, signed + dy].minmax
      if low >= -half_grout && high <= half_grout
        advance = inward_t.positive? ? (wall_foot - low) / inward_t : (-wall_foot - high) / inward_t
        sx += advance * inward_s
        sy += advance * inward_t
      end
    end
    floors = clipped_joint_ranges(floor[:boxes], [sx, sy], [dx, dy])
    walls = clipped_joint_ranges(wall[:boxes], [along, wall_foot], [span, 0.0])
    joint_margin = wall_foot / span.abs
    ranges = open_joint_ranges(floors + walls, joint_margin)
    target = (-along / span).clamp(0.0, 1.0)
    positions = ranges.flat_map do |low, high|
      joints_for_range(floor, wall[:p1] / span.abs, sx, sy, dx, dy, bond, target.clamp(low, high), low, high, half_grout)
    end
    ratio, full = positions.min_by { |value, repeat| [repeat ? 0 : 1, (target - value).abs, along + span * value] }
    return unless ratio

    offset = along + span * ratio
    { offset: offset % wall[:p1], full: full, distance: offset.abs }
  end

  def self.clipped_joint_ranges(boxes, start, step)
    Array(boxes).filter_map do |box|
      low, high = 0.0, 1.0
      box.each do |c0, c1, c2, k|
        value = c0 + c1 * start[0] + c2 * start[1] - k
        slope = c1 * step[0] + c2 * step[1]
        if slope.abs <= 1e-9
          if value < -1e-9
            high = -1.0
            break
          end
        elsif slope.positive?
          low = [low, -value / slope].max
        else
          high = [high, -value / slope].min
        end
      end
      [low, high] if low < high
    end
  end

  def self.open_joint_ranges(blocked, margin)
    open = []
    from = 0.0
    blocked.sort.each do |low, high|
      open << [from + margin, low - margin] if low - from > 2 * margin
      from = [from, high].max
    end
    open << [from + margin, 1.0 - margin] if 1.0 - from > 2 * margin
    open
  end

  def self.joints_for_range(floor, pitch_to_span, sx, sy, dx, dy, bond, target, allowed_low, allowed_high, half_grout)
    px, py = floor.values_at(:p1, :p2)
    ox, oy = floor.values_at(:off1, :off2)
    row = ((sy + dy * target - oy) / py).floor
    positions = []

    horizontal = nearest_joint(sy, dy, oy, py, target, allowed_low, allowed_high)
    if horizontal
      full = dx.abs <= mm(0.05) && (dy.abs * pitch_to_span - py).abs <= mm(0.02)
      positions << [horizontal, full]
    end
    # A more distant row lies beyond a closer horizontal floor joint.
    ((row - 1)..(row + 1)).each do |index|
      row_start = oy + index * py + half_grout
      row_end = oy + (index + 1) * py - half_grout
      low, high = if dy.abs <= 1e-9
                    next unless sy.between?(row_start, row_end)
                    [allowed_low, allowed_high]
                  else
                    [(row_start - sy) / dy, (row_end - sy) / dy].minmax
                  end
      low = [low, allowed_low].max
      high = [high, allowed_high].min
      next if high < low

      column_phase = ox + ((index * bond) % 1.0) * px
      vertical = nearest_joint(sx, dx, column_phase, px, target, low, high)
      next unless vertical

      full = dy.abs <= mm(0.05) && (dx.abs * pitch_to_span - px).abs <= mm(0.02)
      positions << [vertical, full]
    end
    positions
  end

  def self.nearest_joint(start, step, phase, pitch, target, low, high)
    return if step.abs <= 1e-9

    min, max = [start + step * low, start + step * high].minmax
    first = ((min - phase) / pitch - 1e-9).ceil
    last = ((max - phase) / pitch + 1e-9).floor
    return if first > last

    index = ((start + step * target.clamp(low, high) - phase) / pitch).round.clamp(first, last)
    (phase + index * pitch - start) / step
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
