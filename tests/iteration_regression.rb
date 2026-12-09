# frozen_string_literal: true

require 'minitest/autorun'
require 'minitest/mock'
$LOADED_FEATURES << 'sketchup.rb'

# Drive the production logic with small stand-ins for SketchUp's host objects.
class Numeric
  def mm
    to_f / 25.4
  end
end

module Geom
  Vector3d = Struct.new(:x, :y, :z) do
    def -(other)
      self.class.new(x - other.x, y - other.y, z - other.z)
    end

    def length
      Math.sqrt(x * x + y * y + z * z)
    end

    def %(other)
      x * other.x + y * other.y + z * other.z
    end

    def *(other)
      self.class.new(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
    end

    def to_a
      [x, y, z]
    end
  end

  Point3d = Struct.new(:x, :y, :z) do
    def -(other)
      Vector3d.new(x - other.x, y - other.y, z - other.z)
    end

    def offset(axis, distance)
      self.class.new(x + axis.x * distance, y + axis.y * distance, z + axis.z * distance)
    end

    def project_to_plane(plane)
      a, b, c, d = plane
      length = a * a + b * b + c * c
      delta = (a * x + b * y + c * z + d) / length
      self.class.new(x - delta * a, y - delta * b, z - delta * c)
    end
  end
end

module Sketchup
  class ModelObserver; end
  class Face; end

  class InputPoint
    attr_reader :position

    def pick(view, x, y, _previous = nil)
      @position = view.points.fetch([x, y])
    end

    def valid?
      !position.nil?
    end

    def tooltip
      'Fixture endpoint'
    end
  end

  class << self
    attr_accessor :active_model, :status_text, :preferences

    def read_default(section, key, default)
      (@preferences ||= {}).fetch([section, key], default)
    end

    def write_default(section, key, value)
      (@preferences ||= {})[[section, key]] = value
    end
  end

  def self.require(path)
    Kernel.require(path) unless File.basename(path) == 'update_entry'
  end
end

MB_OK = 0
MB_OKCANCEL = 1
IDCANCEL = 2
IDOK = 1
module UI
  class << self
    attr_accessor :messages, :input_responses, :input_defaults

    def messagebox(message, *)
      (@messages ||= []) << message
      IDOK
    end

    def inputbox(_labels, defaults, _choices, _title)
      input_defaults << defaults
      input_responses.shift
    end
  end
end

def file_loaded?(_path)
  true
end

require_relative '../studiox4_face_tiles/main'

module StudioX4
  def self.modeling_tool_active(_tool, _active); end
end

class FaceTilesIterationTest < Minitest::Test
  Tiles = StudioX4::FaceTiles
  OPTIONS = { mod_u: 600, mod_v: 450, grout: 3, tile_t: 10, base_t: 20,
              mode: :joint, bond: :stack, corner: :butt, horizontal: :floor }.freeze

  ToolView = Struct.new(:points, :tooltip) do
    def invalidate; end
  end

  ToolModel = Struct.new(:active_view) do
    def add_observer(_observer); end
  end

  Vertex = Struct.new(:position)
  Edge = Struct.new(:start, :end)
  Boundary = Struct.new(:edges)
  BoundaryFace = Struct.new(:normal, :outer_loop)
  PlaneFace = Struct.new(:normal, :plane, :bounds) do
    def area
      0.0
    end

    def vertices
      []
    end
  end
  Bounds = Struct.new(:min, :max) do
    def center
      Geom::Point3d.new((min.x + max.x) / 2.0, (min.y + max.y) / 2.0, (min.z + max.z) / 2.0)
    end
  end
  ReportModel = Struct.new(:selection, :active_entities)
  EditableEntities = Struct.new(:parent)
  SelectedFace = Struct.new(:name, :parent, :valid?)
  CornerFace = Struct.new(:area, :vertices)
  PlanLoop = Struct.new(:vertices)
  PlanFace = Struct.new(:outer_loop, :loops, :mesh)
  Mesh = Struct.new(:points, :polygons) do
    def count_polygons
      polygons.length
    end
  end

  class Selection < Array
    def add(items)
      concat(Array(items))
    end
  end

  class PromptFace < Sketchup::Face
    attr_reader :parent

    def initialize(parent)
      @parent = parent
    end

    def valid?
      true
    end
  end

  PromptModel = Struct.new(:selection, :active_entities, :tools) do
    def active_path
      nil
    end

    def edit_transform
      [1]
    end

    def select_tool(tool)
      tools << tool
    end
  end

  class ToolMenu < Hash
    def add_item(label, &handler)
      self[label] = handler
    end
  end

  def test_common_metric_units_and_full_width_text_keep_the_exact_tile_dimensions
    numbers = Tiles.sanitize(OPTIONS)
    pasted = Tiles.sanitize(OPTIONS.merge(mod_u: '６０ cm', mod_v: '0.45 m', grout: '3 mm',
                                         tile_t: '１㎝', base_t: '0.02 M'))
    assert_equal numbers.values_at(:mod_u, :mod_v, :grout, :tile_t, :base_t),
                 pasted.values_at(:mod_u, :mod_v, :grout, :tile_t, :base_t)
    assert_in_delta 597, (pasted[:mod_u] - pasted[:grout]) / 1.mm, 1e-8
    assert_in_delta 447, (pasted[:mod_v] - pasted[:grout]) / 1.mm, 1e-8
    assert_empty pasted[:adjustments]
  end

  def test_unknown_units_and_nonfinite_values_remain_invalid
    ['75abc', '4 in', '1e309m', Float::NAN, Float::INFINITY].each do |invalid|
      error = assert_raises(Tiles::GenerationError) { Tiles.sanitize(OPTIONS.merge(mod_u: invalid)) }
      assert_match(/模數寬/, error.message)
    end
  end

  def test_wall_tile_long_side_depends_on_wall_choice_even_when_floor_axis_turns
    floor_u = Geom::Vector3d.new(0, 1, 0)
    floor_v = Geom::Vector3d.new(-1, 0, 0)
    datum = point_mm(155, 300, 0)
    wall = PlaneFace.new(floor_u, [0, 1, 0, 0], Bounds.new(point_mm(0, 0, 0), point_mm(3300, 0, 2800)))
    settings = { u: floor_u, v: floor_v, datum: datum, mod_u: 450.mm, mod_v: 600.mm,
                 off_u: 0.0, off_v: 0.0, role: :wall, ffl: 30.mm }
    horizontal = Tiles.frame_for(wall, settings.merge(wall_orientation: :horizontal))
    vertical = Tiles.frame_for(wall, settings.merge(wall_orientation: :vertical))
    assert_equal [600.mm, 450.mm], horizontal.values_at(:p1, :p2)
    assert_equal [450.mm, 600.mm], vertical.values_at(:p1, :p2)
    tilted = Tiles.frame_for(wall, settings.merge(u: Geom::Vector3d.new(0.6, 0.8, 0), v: Geom::Vector3d.new(-0.8, 0.6, 0),
                                                  wall_orientation: :vertical))
    assert tilted[:ok]
    assert_equal [450.mm, 600.mm], tilted.values_at(:p1, :p2)
  end

  def test_matching_pitches_align_every_floor_joint_and_rotated_tiles_keep_one_shared_joint
    x = Geom::Vector3d.new(1, 0, 0)
    y = Geom::Vector3d.new(0, 1, 0)
    start = point_mm(0, 0, 0)
    finish = point_mm(3200, 0, 0)
    floor = { o: point_mm(250, 0, 0), a1: x, a2: y, p1: 600.mm, p2: 450.mm, off1: 0.0, off2: 0.0 }
    wall = { o: point_mm(0, 0, 30), a1: x, n: y, p1: 600.mm }
    result = Tiles.wall_seam(wall, floor, start, finish, 33.mm, 0.0)
    assert result[:full]
    assert_in_delta 250.mm, result[:offset], 1e-8
    rotated = Tiles.wall_seam(wall.merge(p1: 450.mm), floor, start, finish, 33.mm, 0.0)
    refute rotated[:full]
    assert_in_delta 250.mm, rotated[:offset], 1e-8
  end

  def test_wall_seam_uses_the_last_staggered_floor_row
    x = Geom::Vector3d.new(1, 0, 0)
    y = Geom::Vector3d.new(0, 1, 0)
    start = point_mm(0, 0, 0)
    finish = point_mm(3200, 0, 0)
    floor = { o: point_mm(200, 60, 0), a1: x, a2: y, p1: 600.mm, p2: 450.mm, off1: 0.0, off2: 0.0 }
    wall = { o: point_mm(0, 0, 30), a1: x, n: y, p1: 600.mm }
    result = Tiles.wall_seam(wall, floor, start, finish, 33.mm, 0.5)
    assert result[:full]
    assert_in_delta 500.mm, result[:offset], 1e-8
  end

  def test_staggered_alignment_uses_the_first_remaining_row_after_a_transverse_grout_band
    x = Geom::Vector3d.new(1, 0, 0)
    y = Geom::Vector3d.new(0, 1, 0)
    start = point_mm(0, 0, 0)
    finish = point_mm(1600, 0, 0)
    floor = { o: point_mm(100, 34, 0), a1: x, a2: y, p1: 600.mm, p2: 450.mm, off1: 0.0, off2: 0.0 }
    wall = { o: point_mm(0, 0, 30), a1: x, n: y, p1: 600.mm }
    result = Tiles.wall_seam(wall, floor, start, finish, 33.mm, 0.5, grout: 3.mm)
    assert result[:full]
    assert_in_delta 100.mm, result[:offset], 1e-8
    stacked = Tiles.wall_seam(wall, floor, start, finish, 33.mm, 0.0, grout: 3.mm)
    assert stacked && stacked[:full], 'The perpendicular grout must still expose the next first aligned tile'
    assert_in_delta 100.mm, stacked[:offset], 1e-8

    inside_negative_y = Geom::Vector3d.new(0, -1, 0)
    mirrored_floor = floor.merge(o: point_mm(100, -34, 0))
    reversed = Tiles.wall_seam(wall.merge(n: inside_negative_y), mirrored_floor, finish, start, 33.mm, 0.5, grout: 3.mm)
    assert reversed[:full]
    assert_in_delta 400.mm, reversed[:offset], 1e-8
  end

  def test_partial_joint_is_chosen_after_corner_exclusion
    x = Geom::Vector3d.new(1, 0, 0)
    y = Geom::Vector3d.new(0, 1, 0)
    start = point_mm(0, 0, 0)
    finish = point_mm(1600, 0, 0)
    floor = { o: point_mm(10, 230, 0), a1: x, a2: y, p1: 600.mm, p2: 450.mm, off1: 0.0, off2: 0.0,
              boxes: [[[0.0, 1.0, 0.0, -10.mm], [0.0, -1.0, 0.0, -23.mm]]] }
    wall = { o: point_mm(10, 0, 30), a1: x, n: y, p1: 450.mm, boxes: [] }
    result = Tiles.wall_seam(wall, floor, start, finish, 33.mm, 0.0, grout: 3.mm)
    refute result[:full]
    assert_in_delta 150.mm, result[:offset], 1e-8
  end

  def test_wall_above_opening_keeps_the_adjacent_wall_grid_phase
    x = Geom::Vector3d.new(1, 0, 0)
    y = Geom::Vector3d.new(0, 1, 0)
    wall = { ok: true, kind: :wall, o: point_mm(0, 0, 30), a1: x, n: y, p1: 450.mm, off1: 250.mm, alignment: :shared }
    upper = wall.merge(o: point_mm(25, 0, 30), off1: 0, alignment: nil)
    other_level = wall.merge(o: point_mm(0, 0, 3200), off1: 0, alignment: nil)
    Tiles.inherit_wall_seams([[nil, wall], [nil, upper], [nil, other_level]], [{ 1 => true }, { 0 => true, 2 => true }, { 1 => true }],
                             [[0, 1, 250.mm]])
    assert_in_delta 225.mm, upper[:off1], 1e-8
    assert_equal 0, other_level[:off1]
  end

  def test_reselecting_the_datum_keeps_the_request_and_settings_without_restart
    view = ToolView.new({ [1, 1] => 'old corner', [2, 2] => 'new corner' })
    model = Sketchup.active_model = ToolModel.new(view)
    request = Struct.new(:model).new(model)
    tool = Tiles::DatumTool.new(request, OPTIONS)
    tool.activate
    tool.onLButtonDown(0, 1, 1, view)
    tool.onMouseMove(0, 2, 2, view)
    menu = ToolMenu.new
    tool.getMenu(menu)
    assert_includes menu.keys, '重選放樣基準點'
    menu.fetch('重選放樣基準點').call

    assert_match(/點一個放樣基準點/, Sketchup.status_text)
    assert_empty view.tooltip
    assert_nil tool.instance_variable_get(:@datum)
    refute tool.instance_variable_get(:@ip2).valid?
    tool.onLButtonDown(0, 2, 2, view)
    assert_equal 'new corner', tool.instance_variable_get(:@datum)
    assert_same request, tool.instance_variable_get(:@request)
    assert_same OPTIONS, tool.instance_variable_get(:@opts)
  ensure
    Sketchup.active_model = nil
  end

  def test_automatic_square_direction_is_the_same_for_every_loop_order
    corners = [[0, 0, 0], [2400, 0, 0], [2400, 2400, 0], [0, 2400, 0]]
    choices = [corners, corners.reverse].flat_map do |loop|
      4.times.map do |offset|
        direction = Tiles.auto_dir([boundary_face(loop.rotate(offset))])
        direction.to_a.map { |coord| (coord / direction.length).round(8) }
      end
    end
    assert_equal [[1.0, 0.0, 0.0]], choices.uniq
  end

  def test_true_long_edge_still_wins_even_if_it_follows_the_short_edge
    corners = [[0, 0, 0], [600, 0, 0], [600, 2400, 0], [0, 2400, 0]]
    direction = Tiles.auto_dir([boundary_face(corners.reverse)])
    assert_equal [0.0, 1.0, 0.0], direction.to_a.map { |coord| coord / direction.length }
  end

  def test_ceiling_only_finishes_downward_without_reporting_a_fake_floor_level
    height = 2800.mm
    point = Geom::Point3d.new(0, 0, height)
    face = PlaneFace.new(Geom::Vector3d.new(0, 0, 1), [0, 0, 1, -height], Bounds.new(point, point))
    options = Tiles.sanitize(OPTIONS.merge(horizontal: :ceiling))
    frames, floor_level, notes = Tiles.face_frames([face], point, Geom::Vector3d.new(1, 0, 0),
                                                   options, [{}], Tiles::Workload.new)
    frame = frames.first.last
    assert_equal [:ceiling, -1.0], [frame[:kind], frame[:n].z]
    assert_nil floor_level
    message = Tiles.completion_text({ faces: 1, tiles: 4, clipped: 0, tile_size: [597, 447], layout_m2: 1.067,
                                      ffl: floor_level, notes: notes, skipped: [], surface_counts: { ceiling: 1 } })
    assert_includes message, '天花 1 面'
    refute_includes message, '最低完成面基準'
  end

  def test_all_unusable_faces_are_highlighted_after_a_failed_plan
    parent = Object.new
    model = ReportModel.new(Selection.new, EditableEntities.new(parent))
    floor = SelectedFace.new('current level A', parent, true)
    wall = SelectedFace.new('current level B', parent, true)
    other_level = SelectedFace.new('other level', Object.new, true)
    deleted = SelectedFace.new('deleted', parent, false)
    model.selection.add(:previous_selection)
    UI.messages = []
    failure = { ok: false, msg: '沒有可生成的磁磚。', skipped: [floor, deleted, wall, other_level].each_with_index.map do |face, index|
      [index + 1, '無法對齊', face]
    end }
    Tiles.report_result(failure, model)

    assert_equal [floor, wall], model.selection
    assert_match(/已選取 2 個面/, UI.messages.last)
    assert_includes UI.messages.last, '沒有可生成的磁磚'
  end

  def test_convex_trim_is_split_at_an_opening_but_adjacent_edge_segments_are_joined
    z = Geom::Vector3d.new(0, 0, 1)
    x = Geom::Vector3d.new(1, 0, 0)
    y = Geom::Vector3d.new(0, 1, 0)
    origin = point_mm(0, 0, 0)
    a = CornerFace.new(20, [origin, point_mm(0, -300, 0), point_mm(0, -300, 2400), point_mm(0, 0, 2400)].map { |point| Vertex.new(point) })
    b = CornerFace.new(10, [origin, point_mm(-300, 0, 0), point_mm(-300, 0, 2400), point_mm(0, 0, 2400)].map { |point| Vertex.new(point) })
    shared = [[0, 450], [450, 900], [1500, 2400]].map do |lo, hi|
      Edge.new(Vertex.new(point_mm(0, 0, lo)), Vertex.new(point_mm(0, 0, hi)))
    end
    [shared, shared.reverse].each do |segments|
      frame_a = { ok: true, kind: :wall, n: x, o: origin, a1: y, a2: z }
      frame_b = { ok: true, kind: :wall, n: y, o: origin, a1: x, a2: z }
      Tiles.prepare_corners([[a, frame_a], [b, frame_b]], [{ 1 => segments }, { 0 => segments }],
                           Tiles.sanitize(OPTIONS), Tiles::Workload.new)
      spans = frame_a[:corns].map do |corner|
        corner.values_at(:elo, :ehi).map { |value| ((corner[:p0].z + corner[:ev].z * value) / 1.mm).round }.sort
      end
      assert_equal [[0, 900], [1500, 2400]], spans.sort
      assert_equal 2, frame_a[:adds].length
      assert frame_a[:corns].all? { |corner| corner[:main] }
      refute frame_b[:corns].any? { |corner| corner[:main] }
    end
  end

  def test_grid_rectangle_with_subdivided_edges_uses_one_outline
    outline = [[0, 0], [1200, 0], [2400, 0], [2400, 900], [2400, 1800], [1200, 1800], [0, 1800], [0, 900]]
    mesh = outline.each_index.map { |i| [[1200, 900], outline[i], outline[(i + 1) % outline.length]] }
    face = polygon_face(outline, mesh)
    work = Tiles::Workload.new
    cells = Tiles.tile_cells(face, grid_frame, Tiles.sanitize(OPTIONS.merge(mod_v: 600)), work)

    assert_equal 12, cells.size
    assert_in_delta 12 * 597**2, cells.sum { |cell| cell[:area] } * 25.4**2, 0.00001
    assert_equal [1, 12], work.counts.values_at(:polygons, :clips)
  end

  def test_grid_rectangle_with_an_opening_keeps_its_net_cut_area
    outer = rectangle(0, 0, 2400, 1800)
    hole = rectangle(701, 701, 901, 901)
    strips = [rectangle(0, 0, 2400, 701), rectangle(0, 901, 2400, 1800),
              rectangle(0, 701, 701, 901), rectangle(901, 701, 2400, 901)]
    face = polygon_face(outer, strips, holes: [hole])
    work = Tiles::Workload.new
    cells = Tiles.tile_cells(face, grid_frame, Tiles.sanitize(OPTIONS.merge(mod_v: 600)), work)

    assert_equal 12, cells.size
    assert_equal 1, cells.count { |cell| cell[:clipped] }
    assert_in_delta 12 * 597**2 - 200**2, cells.sum { |cell| cell[:area] } * 25.4**2, 0.00001
    assert_equal 4, work.counts[:polygons]
  end

  def test_tiny_clipped_cell_is_reported_without_counting_it_as_a_tile
    outline = [[0, 0], [600, 0], [600, 100], [601.6, 100], [601.6, 110], [600, 110], [600, 600], [0, 600]]
    face = polygon_face(outline, [rectangle(0, 0, 600, 600), rectangle(600, 100, 601.6, 110)])
    work = Tiles::Workload.new
    cells = Tiles.tile_cells(face, grid_frame, Tiles.sanitize(OPTIONS.merge(mod_v: 600)), work)

    assert_equal 1, cells.size
    assert_in_delta 597**2, cells.first[:area] * 25.4**2, 0.00001
    assert_equal 1, work.counts[:discarded_cells]
    message = Tiles.completion_text({ faces: 1, tiles: 1, clipped: 0, tile_size: [597, 597], layout_m2: 0.356409,
                                      notes: [], skipped: [], work: work.counts })
    assert_includes message, '小於 0.04 cm² 的裁切略過 1 格'
    assert_includes message, '整磚 1 片'
  end

  def test_confirmed_sizes_and_pattern_open_as_defaults_after_a_restart
    with_prompt_model do |model|
      chosen = ['72', '36cm', '2.5 mm', '1', '2', '對心（磚中心落在放樣點）',
                Tiles::BOND_MODES[2].last, Tiles::CORNER_MODES[1].last, Tiles::HORIZONTAL_MODES.last.last, Tiles::WALL_ORIENTATIONS.last.last]
      UI.input_responses = [chosen, false]
      Tiles.prompt
      clear_prompt_memory
      Tiles.prompt

      assert_equal 1, model.tools.size
      assert_equal %w[60 60 0.3], UI.input_defaults[0].first(3)
      assert_equal %w[72 36 0.25 1 2], UI.input_defaults[1].first(5)
      assert_equal chosen.last(4), UI.input_defaults[1].last(4)
    end
  end

  def test_old_saved_millimetres_open_as_centimetres_without_changing_size
    with_prompt_model do |_model|
      original = OPTIONS.merge(mod_u: 725.25, grout: 2.5)
      Sketchup.write_default(Tiles::SETTINGS_SECTION, Tiles::SETTINGS_KEY,
                             JSON.generate(original.slice(:mod_u, :mod_v, :grout, :tile_t, :base_t)))
      UI.input_responses = [false]
      Tiles.prompt
      assert_equal %w[72.525 45 0.25 1 2], UI.input_defaults.first.first(5)
      assert_equal Tiles::WALL_ORIENTATIONS.first.last, UI.input_defaults.first.last
    end
  end

  def test_damaged_saved_settings_do_not_block_starting_with_valid_defaults
    with_prompt_model do |_model|
      UI.input_responses = [[72, 36, 0.3, 1, 2, '對心（磚中心落在放樣點）', Tiles::BOND_MODES[2].last,
                             Tiles::CORNER_MODES[1].last, Tiles::HORIZONTAL_MODES.last.last, Tiles::WALL_ORIENTATIONS.last.last], false]
      Tiles.prompt
      Sketchup.preferences.transform_values! { |_value| '{"mod_u":null,"bond":"invalid"}' }
      clear_prompt_memory
      Tiles.prompt

      assert_equal %w[60 60 0.3], UI.input_defaults.last.first(3)
      assert_equal Tiles::BOND_MODES.first.last, UI.input_defaults.last[6]
    end
  end

  def test_declines_stale_edit_scope_after_the_dimension_adjustment_confirmation
    with_prompt_model do |model|
      other = PromptModel.new([], EditableEntities.new(Object.new), [])
      UI.input_responses = [[60, 60, 4.5, 1, 2, '對縫（縫交點落在放樣點）', Tiles::BOND_MODES.first.last,
                             Tiles::CORNER_MODES.first.last, Tiles::HORIZONTAL_MODES.first.last, Tiles::WALL_ORIENTATIONS.first.last]]
      change_model = lambda do |message, *_flags|
        UI.messages << message
        Sketchup.active_model = other if message.include?('採用以上尺寸')
        IDOK
      end
      UI.stub(:messagebox, change_model) { Tiles.prompt }

      assert_includes UI.messages.first, '調整為 3 cm'
      assert_equal 0, model.tools.length
      assert_empty other.tools
      assert_empty Sketchup.preferences
      assert_includes UI.messages.last, '模型或編輯群組已變更'
    end
  end

  private

  def with_prompt_model
    previous = Tiles.instance_variable_get(:@last)
    clear_prompt_memory
    parent = Object.new
    Sketchup.active_model = PromptModel.new([PromptFace.new(parent)], EditableEntities.new(parent), [])
    Sketchup.preferences = {}
    UI.input_defaults = []
    UI.messages = []
    yield Sketchup.active_model
  ensure
    Tiles.instance_variable_set(:@last, previous)
    Sketchup.active_model = nil
    Sketchup.preferences = nil
  end

  def clear_prompt_memory
    Tiles.instance_variable_set(:@last, nil)
  end

  def point_mm(x, y, z)
    Geom::Point3d.new(x.mm, y.mm, z.mm)
  end

  def rectangle(left, bottom, right, top)
    [[left, bottom], [right, bottom], [right, top], [left, top]]
  end

  def polygon_face(outline, polygons, holes: [])
    loops = [outline, *holes].map do |loop|
      PlanLoop.new(loop.map { |x, y| Vertex.new(point_mm(x, y, 0)) })
    end
    coordinates = polygons.flatten(1).uniq
    mesh = Mesh.new(coordinates.map { |x, y| point_mm(x, y, 0) },
                    polygons.map { |polygon| polygon.map { |xy| coordinates.index(xy) + 1 } })
    PlanFace.new(loops.first, loops, mesh)
  end

  def grid_frame
    { o: point_mm(0, 0, 0), a1: Geom::Vector3d.new(1, 0, 0), a2: Geom::Vector3d.new(0, 1, 0),
      p1: 600.mm, p2: 600.mm, off1: 0, off2: 0, adds: [], keeps: [], boxes: [] }
  end

  def boundary_face(coordinates)
    vertices = coordinates.map { |xyz| Vertex.new(Geom::Vector3d.new(*xyz.map(&:mm))) }
    edges = vertices.each_index.map { |i| Edge.new(vertices[i], vertices[(i + 1) % vertices.length]) }
    BoundaryFace.new(Geom::Vector3d.new(0, 0, 1), Boundary.new(edges))
  end
end
