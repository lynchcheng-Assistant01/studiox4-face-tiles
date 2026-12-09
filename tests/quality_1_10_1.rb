# Run with SketchUp's Ruby Console in an empty, disposable test model.
# Calling this runner on an opened test copy requires its exact path.
module X4FaceTilesQuality
  extend self
  FT = StudioX4::FaceTiles

  def options
    { mod_u: 600, mod_v: 450, grout: 3, tile_t: 10, base_t: 20,
      bond: :stack, mode: :joint, corner: :butt, horizontal: :floor }
  end

  def run(model = Sketchup.active_model, scratch_path: nil, suite: :all, iterations: 5)
    exact_copy = scratch_path && model.path == File.expand_path(scratch_path)
    unless model == Sketchup.active_model && (model.path.empty? || exact_copy) &&
           Array(model.active_path).empty? && model.entities.length.zero?
      raise ArgumentError, '需要空白未儲存模型或路徑相符的空白測試副本'
    end
    raise ArgumentError, '無效的測試套件' unless %i[layout benchmark all].include?(suite)

    cases = {}
    cases[:rollback_undo] = run_case(model) { rollback_undo(model) } if suite == :all
    unless suite == :benchmark
      cases[:centered_bond] = run_case(model) { centered_bond(model) }
      cases[:ceiling_bond] = run_case(model) { ceiling_bond(model) }
    end
    if suite == :all
      cases[:slope] = run_case(model) { slope(model) }
      cases[:opening] = run_case(model) { opening(model) }
      cases[:scaled_edit] = run_case(model) { scaled_edit(model) }
      cases[:shared_edit] = run_case(model) { shared_edit(model) }
      cases[:stale_plan] = run_case(model) { stale_plan(model) }
      cases[:work_limit] = run_case(model) { work_limit(model) }
      cases[:cancel_planning] = run_case(model) { cancel_planning(model) }
      cases[:prompt_retry] = run_case(model) { prompt_retry(model) }
    end
    if suite == :benchmark || suite == :all
      cases[:benchmark] = run_case(model) { benchmark(model, iterations) }
    end
    { ok: cases.values.all? { |result| result[:ok] }, version: FT::VERSION,
      sketchup: Sketchup.version, cases: cases }
  end

  def run_case(model)
    yield
  rescue StandardError => error
    { ok: false, error: "#{error.class}: #{error.message}", location: error.backtrace.first(3) }
  ensure
    model.active_path = nil unless Array(model.active_path).empty?
    model.entities.erase_entities(model.entities.to_a) unless model.entities.length.zero?
  end

  def point_mm(x, y, z)
    Geom::Point3d.new(x.mm, y.mm, z.mm)
  end

  def rect(entities, left, bottom, right, top, height)
    corners = [[left, bottom], [right, bottom], [right, top], [left, top]]
    entities.add_face(corners.map { |x, y| point_mm(x, y, height) })
  end

  def tile_layer(result, index = 0)
    raise result.fetch(:msg) unless result[:ok]

    result[:group].entities.grep(Sketchup::Group).select { |group| group.name == '磁磚' }.fetch(index)
  end

  def outward_faces(tile_layer, normal)
    tile_layer.entities.grep(Sketchup::Face).select { |face| (face.normal % normal) > 0.99999 }
  end

  def footprint(face)
    points = face.vertices.map(&:position)
    [:x, :y].flat_map do |axis|
      points.map { |point| (point.public_send(axis).to_f / 1.mm).round(3) }.minmax
    end
  end

  def centered_bond(model)
    modes = %i[stack half third quarter]
    central = [-298.5, 298.5, -223.5, 223.5]
    next_start = { stack: -298.5, half: 1.5, third: -98.5, quarter: -148.5 }
    center_results = modes.each_with_index.to_h do |mode, index|
      z = 400 + 100 * index
      face = rect(model.entities, -1000, -900, 1000, 900, z)
      result = FT.generate_on([face], point_mm(0, 0, z), X_AXIS, options.merge(bond: mode, mode: :center), true)
      candidates = outward_faces(tile_layer(result), Z_AXIS).map { |top| footprint(top) }
      row = candidates.select { |a| a[2] == central[2] && a[3] == central[3] }
      next_row = [next_start[mode], next_start[mode] + 597, 226.5, 673.5]
      [mode, { centered: row.include?(central), next_shift_correct: candidates.include?(next_row),
               first_row_x_mm: row.map { |a| a[0, 2] }.sort, expected_next_tile_mm: next_row }]
    end
    { ok: center_results.values.all? { |details| details[:centered] && details[:next_shift_correct] },
      modes: center_results, expected_mm: central }
  end

  def ceiling_bond(model)
    modes = %i[stack half third quarter]
    results = modes.each_with_index.to_h do |mode, i|
      room = rect(model.entities, 0, 0, 1800, 900, i * 400 + 500)
      z = i * 400 + 500
      floor = FT.generate_on([room], point_mm(0, 0, z), X_AXIS, options.merge(bond: mode), true)
      ceiling = FT.generate_on([room], point_mm(0, 0, z), X_AXIS, options.merge(bond: mode, horizontal: :ceiling), true)
      f = outward_faces(tile_layer(floor), Z_AXIS)
      c = outward_faces(tile_layer(ceiling), Z_AXIS.reverse)
      z_floor = f.flat_map { |top| top.vertices.map { |v| (v.position.z.to_f / 1.mm).round(4) } }.uniq
      z_ceiling = c.flat_map { |top| top.vertices.map { |v| (v.position.z.to_f / 1.mm).round(4) } }.uniq
      f_footprints = f.map { |top| footprint(top) }.sort
      c_footprints = c.map { |top| footprint(top) }.sort
      [mode, { equal_layout: f_footprints == c_footprints, floor_tiles: f.length, ceiling_tiles: c.length,
               correct_side: z_floor == [z + 30] && z_ceiling == [z - 30],
               first_floor_tile_mm: f_footprints.first, first_ceiling_tile_mm: c_footprints.first }]
    end
    { ok: results.values.all? { |mode| mode[:equal_layout] && mode[:correct_side] }, modes: results }
  end

  def slope(model)
    angle = Math::PI / 18
    cosine = Math.cos(angle)
    sine = Math.sin(angle)
    origin = point_mm(0, 0, 600)
    points = [[0, 0], [1800, 0], [1800, 1350], [0, 1350]].map do |x, s|
      point_mm(x, s * cosine, 600 + s * sine)
    end
    surface = model.entities.add_face(points)
    normal = Geom::Vector3d.new(0, -sine, cosine)
    result = FT.generate_on([surface], origin, X_AXIS, options, true)
    layer = tile_layer(result)
    top_faces = outward_faces(layer, normal)
    thickness = top_faces.flat_map { |f| f.vertices.map { |v| (((v.position - origin) % normal) / 1.mm).round(6) } }.uniq
    actual = top_faces.sum(&:area) * 25.4**2
    expected = 9 * 597 * 447
    bad = bad_edges(layer)
    { ok: top_faces.length == 9 && thickness == [30.0] && (actual - expected).abs < 0.01 && bad.zero?,
      tile_count: result[:tiles], top_count: top_faces.length, net_mm2: actual, expected_mm2: expected,
      surface_offset_mm: thickness, bad_edges: bad }
  end

  def opening(model)
    source = rect(model.entities, 0, 0, 2400, 1800, 500)
    left, bottom, right, top = [870, 770, 1460, 1240]
    rect(model.entities, left, bottom, right, top, 500).erase!
    result = FT.generate_on([source], point_mm(0, 0, 500), X_AXIS, options, true)
    layer = tile_layer(result)
    plan_net = result[:layout_m2] * 1_000_000
    actual_net = outward_faces(layer, Z_AXIS).sum(&:area) * 25.4**2
    # Calculate the grout-free area directly from rectangle overlaps in millimetres.
    overlap = lambda { |a, b, lo, hi| [[b, hi].min - [a, lo].max, 0].max }
    window_areas = 4.times.flat_map do |row|
      4.times.map do |col|
        overlap.call(600 * col + 1.5, 600 * (col + 1) - 1.5, left, right) *
          overlap.call(450 * row + 1.5, 450 * (row + 1) - 1.5, bottom, top)
      end
    end
    expected_net = 16 * 597 * 447 - window_areas.sum
    count = window_areas.count(&:positive?)
    bad = bad_edges(layer)
    { ok: result[:tiles] == 16 && result[:clipped] == count && (expected_net - plan_net).abs < 0.01 &&
          (expected_net - actual_net).abs < 0.01 && bad.zero?,
      tile_count: result[:tiles], clipped_tiles: result[:clipped], expected_cuts: count,
      measured_mm2: actual_net, reported_mm2: plan_net, expected_mm2: expected_net, bad_edges: bad }
  end

  def bad_edges(layer)
    layer.entities.grep(Sketchup::Edge).count { |edge| edge.faces.length != 2 }
  end

  def scaled_edit(model)
    parent = model.entities.add_group
    face = rect(parent.entities, 0, 0, 2400, 1800, 0)
    origin = point_mm(2200, 550, 700)
    rotation = Geom::Transformation.rotation(ORIGIN, Z_AXIS, Math::PI / 6)
    parent.transformation = Geom::Transformation.translation(origin.to_a) * rotation *
                            Geom::Transformation.scaling(2, 0.5, 3)
    model.active_path = [parent]
    result = FT.generate_on([face], origin, X_AXIS.transform(rotation), options, true)
    model.active_path = nil
    layer = tile_layer(result)
    transform = parent.transformation * result[:group].transformation * layer.transformation
    top_faces = outward_faces(layer, Z_AXIS)
    offsets = top_faces.flat_map do |f|
      f.vertices.map { |v| ((v.position.transform(transform).z - origin.z).to_f / 1.mm).round(5) }
    end.uniq
    measured = top_faces.sum { |f| f.area(transform) } * 25.4**2
    expected = 16 * 597 * 447
    { ok: top_faces.length == 16 && result[:tiles] == 16 && offsets == [30.0] &&
          (measured - expected).abs < 0.01 && (result[:layout_m2] * 1_000_000 - expected).abs < 0.01,
      tiles: result[:tiles], world_mm2: measured, expected_mm2: expected, world_tile_offset_mm: offsets }
  end

  def shared_edit(model)
    definition = model.definitions.add('測試共用元件')
    face = rect(definition.entities, 0, 0, 2400, 1800, 0)
    first = model.entities.add_instance(definition, Geom::Transformation.new)
    model.entities.add_instance(definition, Geom::Transformation.translation([5000.mm, 0, 0]))
    model.active_path = [first]
    result = FT.generate_on([face], ORIGIN, X_AXIS, options, true)
    { ok: !result[:ok] && result[:msg].include?('共用元件') && definition.entities.grep(Sketchup::Group).empty?,
      message: result[:msg], instance_count: definition.instances.length }
  end

  def work_limit(model)
    face = rect(model.entities, 0, 0, 21_000, 15_000, 500)
    before = model.entities.length
    result = FT.generate_on([face], point_mm(0, 0, 500), X_AXIS, options.merge(mod_u: 100, mod_v: 100), true)
    { ok: !result[:ok] && result[:msg].include?('30000') && model.entities.length == before,
      rejected: !result[:ok], result: result[:msg], source_unchanged: face.valid? && model.entities.length == before }
  end

  def stale_plan(model)
    face = rect(model.entities, 0, 0, 2400, 1800, 500)
    request = FT::TileRequest.new(model, [face])
    plan = FT.prepare_plan(request, point_mm(0, 0, 500), X_AXIS, options)
    raise plan.fetch(:msg) unless plan[:ok]

    face.reverse!
    before = model_snapshot(model)
    # Exercise the direct geometry signature check even without observer history.
    result = FT.apply_plan(request, plan, FT::TileModelChanges.new)
    { ok: !result[:ok] && result[:msg].include?('貼磚前已變更') && before == model_snapshot(model),
      result: result[:msg], source_unchanged: face.valid? }
  end

  def with_override(receiver, name, replacement)
    owner = receiver.singleton_class
    original = owner.instance_methods(false).include?(name) ? owner.instance_method(name) : nil
    owner.send(:define_method, name, &replacement)
    yield
  ensure
    if original
      owner.send(:define_method, name, original)
    else
      owner.send(:remove_method, name)
    end
  end

  def model_snapshot(model)
    [model.entities.map(&:persistent_id).sort, model.materials.map(&:name).sort,
     model.get_attribute('StudioX4', 'tool')]
  end

  def rollback_undo(model)
    model.start_operation('建立測試來源面', true)
    first = rect(model.entities, 0, 0, 2400, 1800, 600)
    second = rect(model.entities, 0, 0, 2400, 1800, 1400)
    model.commit_operation
    before = model_snapshot(model)
    datum = point_mm(0, 0, 600)
    generate = -> { FT.generate_on([first, second], datum, X_AXIS, options, true) }
    original = FT.method(:tile_one)
    calls = 0
    broken = proc do |*args|
      calls += 1
      raise '測試寫入中斷' if calls == 2

      original.call(*args)
    end
    rejected = with_override(FT, :tile_one, broken) { generate.call }
    rolled_back = !rejected[:ok] && calls == 2 && rejected[:msg].include?('取消本批寫入') &&
                  before == model_snapshot(model)
    first_success = generate.call
    raise first_success.fetch(:msg) unless first_success[:ok]

    after = model_snapshot(model)
    Sketchup.undo
    undone = before == model_snapshot(model)
    Sketchup.redo
    redone = after == model_snapshot(model)
    Sketchup.undo
    repeated = generate.call
    { ok: rolled_back && undone && redone && repeated[:ok] &&
          repeated[:tiles] == first_success[:tiles] && first.valid? && second.valid?,
      injected_calls: calls, rollback: rolled_back, one_step_undo: undone, redo: redone,
      rebuilt_tiles: repeated[:tiles], result: rejected[:msg] }
  end

  def cancel_planning(model)
    surface = rect(model.entities, 0, 0, 20_000, 14_000, 500)
    native_tool = FT::DatumTool.new(FT::TileRequest.new(model, [surface]), options.merge(mod_u: 100, mod_v: 100))
    pending = []
    confirmed = false
    phase_when_cancelled = nil
    before = model_snapshot(model)
    enqueue = proc { |&callback| pending << callback }
    confirm = proc { |_plan| confirmed = true; false }
    with_override(native_tool, :after_callback, enqueue) do
      with_override(FT, :confirm_work, confirm) do
        model.select_tool(native_tool)
        native_tool.instance_variable_set(:@datum, point_mm(0, 0, 500))
        native_tool.run(X_AXIS, model.active_view)
        pending.shift.call
        phase_when_cancelled = native_tool.instance_variable_get(:@phase)
        native_tool.onCancel(0, model.active_view)
        pending.shift.call until pending.empty?
      end
    end
    finished = native_tool.instance_variable_get(:@phase) == :done
    observer_removed = native_tool.instance_variable_get(:@changes).nil?
    unchanged = before == model_snapshot(model)
    { ok: phase_when_cancelled == :planning && finished && observer_removed && unchanged && !confirmed,
      api_driven: true, phase_when_cancelled: phase_when_cancelled, finished: finished,
      observer_removed: observer_removed, source_unchanged: unchanged, confirmed: confirmed }
  ensure
    model.select_tool(nil)
  end

  def prompt_retry(model)
    face = rect(model.entities, 0, 0, 1800, 900, 700)
    model.selection.add(face)
    had_last = FT.instance_variable_defined?(:@last)
    last = FT.instance_variable_get(:@last)
    FT.remove_instance_variable(:@last) if had_last
    plain = [60, 45, 0.3, 1, 2, '對縫（縫交點落在放樣點）', FT::BOND_MODES[2].last,
             FT::CORNER_MODES.first.last, FT::HORIZONTAL_MODES.first.last, FT::WALL_ORIENTATIONS.first.last]
    invalid = plain.dup
    invalid[0] = '600abc'
    clamp = plain.dup
    clamp[2] = '3.15'
    good = plain.dup
    good[0], good[2] = ['60.05', '0.15']
    responses = [invalid, clamp, good, false]
    seen = []
    alerts = []
    tools = []
    inputbox = proc do |_labels, defaults, _lists, _title|
      seen << defaults.dup
      responses.shift
    end
    messagebox = proc do |message, *_flags|
      alerts << message
      message.include?('採用以上尺寸') ? IDCANCEL : IDOK
    end
    with_override(UI, :inputbox, inputbox) do
      with_override(UI, :messagebox, messagebox) do
        with_override(model, :select_tool, proc { |tool| tools << tool }) do
          FT.prompt
          FT.prompt
        end
      end
    end
    selection = tools.first&.instance_variable_get(:@opts) || {}
    invalid_retained = seen[1] && seen[1][0].to_s == '600abc' && seen[1][6] == plain[6]
    rejected_retained = seen[2] && seen[2][2].to_s == '3.15'
    remembered = seen[3] && seen[3][0].to_s == '60.05' && seen[3][2].to_s == '0.15'
    { ok: !!(invalid_retained && rejected_retained && remembered && tools.length == 1 &&
             (selection[:mod_u].to_f - 600.5).abs < 1e-8 && selection[:grout].to_f == 1.5 && selection[:bond] == :third),
      api_driven: true, dialog_count: seen.length, tool_count: tools.length, invalid_retained: invalid_retained,
      rejected_retained: rejected_retained, remembered: remembered, alerts: alerts }
  ensure
    FT.remove_instance_variable(:@last) if FT.instance_variable_defined?(:@last)
    FT.instance_variable_set(:@last, last) if had_last
  end

  def benchmark(model, iterations)
    raise ArgumentError, '取樣次數必須為正整數' unless iterations.is_a?(Integer) && iterations.positive?

    face = rect(model.entities, 0, 0, 20_000, 12_000, 500)
    request = FT::TileRequest.new(model, [face])
    datum = point_mm(0, 0, 500)
    args = options.merge(mod_u: 200, mod_v: 200)
    observed = []
    times = Array.new(iterations + 1) do
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      plan = FT.prepare_plan(request, datum, X_AXIS, args)
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
      raise plan.fetch(:msg) unless plan[:ok]

      cells = plan[:jobs].flat_map { |_, _, list, _| list }
      observed << [cells.length, cells.sum { |cell| cell[:area] } * 0.0254**2, cells.count { |cell| cell[:clipped] }]
      elapsed * 1000.0
    end.drop(1)
    expected_area = 6_000 * 0.197**2
    middle = times.sort
    median = (middle[(middle.length - 1) / 2] + middle[middle.length / 2]) / 2
    valid = observed.all? { |n, area, cuts| n == 6_000 && (area - expected_area).abs < 1e-8 && cuts.zero? }
    { ok: valid, observed: observed.last, expected: [6_000, expected_area, 0],
      prepare_ms: times.map { |ms| ms.round(6) }, median_ms: median.round(6) }
  end
end
