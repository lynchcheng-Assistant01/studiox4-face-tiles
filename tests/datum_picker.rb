# frozen_string_literal: true

# Ruby callback tests. Reuse the small host stand-ins from the offline suite.
require_relative 'iteration_regression'
GL_LINE_STRIP = 3 unless defined?(GL_LINE_STRIP)

class Sketchup::Face
  PointInside = 1
  PointOnVertex = 2
  PointOnEdge = 4
  PointOnFace = 8
  PointOutside = 16
  PointNotOnPlane = 32
end

class FaceTilesDatumPickerTest < Minitest::Test
  Tiles = StudioX4::FaceTiles
  Surface = Class.new(Sketchup::Face) do
    attr_reader :normal

    def initialize(normal, classification = Sketchup::Face::PointOnVertex)
      @normal = normal
      @classification = classification
    end

    def valid?
      true
    end

    def classify_point(_point)
      @classification
    end
  end
  Feature = Struct.new(:faces)
  Snap = Struct.new(:position, :instance_path, :face, :edge, :vertex) do
    def pick(*)
      true
    end

    def valid?
      !position.nil?
    end

    def tooltip; 'On Face'; end
    def draw(_view); end
    def display?; false; end
  end
  class AxisInference < Snap
    attr_reader :tooltip

    def initialize(native_position)
      super(native_position)
      @axis_position = native_position
    end

    def pick(*)
      self.position = @axis_position
      @tooltip = 'On Green Axis'
    end

    def copy!(other)
      self.position = other.position
      @tooltip = other.tooltip
    end
  end
  Pick = Struct.new(:picked_face, :paths) do
    def do_pick(*); end
    def count; paths.length; end
    def path_at(index); paths.fetch(index); end
  end
  View = Struct.new(:ray, :pick_helper, :tooltip) do
    attr_accessor :line_width, :drawing_color
    attr_reader :preview_line
    def pickray(_x, _y); ray; end
    def invalidate; end
    def draw_points(*); end
    def draw(_mode, points); @preview_line = points; end
  end
  Model = Struct.new(:active_view, :active_path, :hit) do
    def add_observer(_observer); end
    def raytest(_ray, _visible = true); hit; end
  end
  Request = Struct.new(:model, :faces) do
    def current?; true; end
  end

  def setup
    @origin = Geom::Point3d.new(4, 10, 8)
    @eye = Geom::Point3d.new(50, -40, -90)
    @view = View.new([@eye, Geom::Vector3d.new(-0.3, 0.4, 0.8)], Pick.new(nil, []))
    @model = Sketchup.active_model = Model.new(@view, nil, nil)
    @wall = Surface.new(Geom::Vector3d.new(0, 1, 0))
    @soffit = Surface.new(Geom::Vector3d.new(0, 0, 1))
    @queue = []
  end

  def teardown
    Sketchup.active_model = nil
  end

  def start(faces)
    @tool = Tiles::DatumTool.new(Request.new(@model, faces), FaceTilesIterationTest::OPTIONS)
    queue = @queue
    @tool.define_singleton_method(:after_callback) { |&step| queue << step }
    @tool.activate
  end

  def pick(snap_path, hit_path, reported: nil, vertex: nil, point: @origin, hit_point: point)
    @model.hit = hit_path && [hit_point, hit_path]
    @tool.instance_variable_set(:@ip, Snap.new(point, snap_path, reported, nil, vertex))
    @tool.onLButtonDown(0, 40, 40, @view)
  end

  # Observe what actually crosses the asynchronous tool/planning boundary.
  def planned
    result = nil
    planner = lambda do |_request, datum, direction, _opts, anchor = nil, &progress|
      result = [datum, direction, anchor]
      progress.call(0)
    end
    @tool.define_singleton_method(:advance) { @plan_steps.next }
    Tiles.stub(:prepare_plan, planner) { @queue.shift.call unless @queue.empty? }
    result
  end

  def test_wall_vertex_accepts_a_vertical_second_point_and_preserves_clicked_side
    start([@wall])
    vertex = Feature.new([@wall])
    pick([vertex], [@wall], reported: @wall, vertex: vertex)
    @tool.instance_variable_set(:@ip2, Snap.new(Geom::Point3d.new(4, 10, 38)))
    @tool.onLButtonDown(0, 40, 10, @view)
    plan = planned
    refute_nil plan, 'A vertical segment on the wall should start planning'
    assert_equal [@origin, [0, 0, 30]], [plan[0], plan[1].to_a]
    assert_equal @wall, plan[2][:face]
    assert_equal [0, -1, 0], plan[2][:normal].to_a
    assert_equal @eye, plan[2][:eye]
  end

  def test_oblique_beam_side_previews_and_commits_the_visible_point_when_axis_inference_leaves_the_wall
    target = Geom::Point3d.new(4, 10, 38)
    # From below, SketchUp's green and blue axes can share a screen direction.
    # Also cover an off-wall inference that has a small usable tangent of its own.
    [Geom::Point3d.new(4, -18, 8), Geom::Point3d.new(5, -18, 8)].each do |wrong_axis|
      start([@soffit, @wall])
      pick([@wall], [@wall], reported: @wall)
      @model.hit = [target, [@wall]]
      @tool.instance_variable_set(:@ip2, AxisInference.new(wrong_axis))
      raw = Snap.new(target, [@wall], @wall)
      Sketchup::InputPoint.stub(:new, raw) do
        @tool.onMouseMove(0, 40, 10, @view)
        @tool.draw(@view)
        assert_equal [@origin, target], @view.preview_line
        assert_equal 'On Face', @view.tooltip
        @tool.onLButtonDown(0, 40, 10, @view)
      end
      assert_equal [0, 0, 30], planned[1].to_a
    end
  end

  def test_a_usable_in_plane_axis_remains_snapped_to_the_origin
    start([@wall])
    pick([@wall], [@wall], reported: @wall)
    native = Geom::Point3d.new(4, 10, 38)
    cursor = Geom::Point3d.new(4.1, 10, 38.2)
    @model.hit = [cursor, [@wall]]
    @tool.instance_variable_set(:@ip2, AxisInference.new(native))
    Sketchup::InputPoint.stub(:new, Snap.new(cursor, [@wall], @wall)) do
      @tool.onMouseMove(0, 40, 10, @view)
      @tool.draw(@view)
      assert_equal [@origin, native], @view.preview_line
      assert_equal 'On Green Axis', @view.tooltip
      @tool.onLButtonDown(0, 40, 10, @view)
    end
    assert_equal [0, 0, 30], planned[1].to_a
  end

  def test_normal_axis_retries_at_the_same_point_or_behind_foreign_or_missing_geometry
    target = Geom::Point3d.new(4, 10, 38)
    sibling = Object.new
    [[[@wall], [@wall], @origin], [[@soffit], [@wall], target],
     [[sibling, @wall], [@wall], target], [[@wall], [sibling, @wall], target],
     [nil, [@wall], target]].each do |ray_path, input_path, raw_point|
      start([@wall, @soffit])
      pick([@wall], [@wall], reported: @wall)
      @model.hit = ray_path && [raw_point, ray_path]
      @tool.instance_variable_set(:@ip2, AxisInference.new(Geom::Point3d.new(4, -18, 8)))
      Sketchup::InputPoint.stub(:new, Snap.new(raw_point, input_path, @wall)) do
        @tool.onLButtonDown(0, 40, 10, @view)
      end
      assert_nil planned
    end
  end

  def test_cursor_face_wins_over_inference_at_a_shared_corner_inside_an_edit_path
    start([@wall, @soffit])
    outer, inner = Object.new, Object.new
    @model.active_path = [outer, inner]
    vertex = Feature.new([@wall, @soffit])
    pick([outer, inner, vertex], [outer, inner, @soffit], reported: @wall, vertex: vertex)
    @tool.onReturn(@view)
    plan = planned
    assert_equal :auto, plan[1]
    refute_nil plan[2], 'A beam underside should carry its own anchor'
    assert_equal @soffit, plan[2][:face]
    assert_equal [0, 0, -1], plan[2][:normal].to_a
  end

  def test_when_the_ray_hits_the_shared_edge_the_current_pick_resolves_which_face
    start([@wall, @soffit])
    edge = Feature.new([@wall, @soffit])
    @view.pick_helper = Pick.new(@soffit, [[@soffit], [edge]])
    pick([edge], [edge], reported: @wall)
    @tool.onReturn(@view)
    anchor = planned.last
    refute_nil anchor
    assert_equal @soffit, anchor[:face]
  end

  def test_snapped_exposed_vertex_still_finds_its_only_selected_face_outside_the_silhouette
    start([@wall])
    vertex = Feature.new([@wall, @soffit])
    pick([vertex], nil, vertex: vertex)
    @tool.onReturn(@view)
    anchor = planned.last
    refute_nil anchor
    assert_equal @wall, anchor[:face]
  end

  def test_reaching_a_background_surface_past_the_snapped_vertex_keeps_its_wall
    start([@wall])
    vertex = Feature.new([@wall])
    behind = Geom::Point3d.new(1, 14, 16)
    pick([vertex], [@soffit], vertex: vertex, reported: @soffit, hit_point: behind)
    @tool.onReturn(@view)
    anchor = planned.last
    refute_nil anchor
    assert_equal @wall, anchor[:face]
  end

  def test_a_face_in_front_of_the_snapped_vertex_blocks_an_anchor
    start([@wall])
    vertex = Feature.new([@wall])
    nearer = Geom::Point3d.new(7, 6, 0)
    pick([vertex], [@soffit], vertex: vertex, reported: @soffit, hit_point: nearer)
    @tool.onReturn(@view)
    assert_nil planned.last
  end

  def test_an_ambiguous_edge_does_not_use_a_picked_face_from_a_different_occurrence
    start([@wall, @soffit])
    edge = Feature.new([@wall, @soffit])
    @view.pick_helper = Pick.new(@soffit, [[Object.new, @soffit]])
    pick([edge], [edge], reported: @soffit)
    @tool.onReturn(@view)
    assert_nil planned, 'The user should be able to move into the intended face and retry'
    pick([@wall], [@wall], reported: @wall)
    @tool.onReturn(@view)
    assert_equal @wall, planned.last[:face]
  end

  def test_same_face_in_a_different_component_occurrence_never_becomes_an_anchor
    instance, sibling = Object.new, Object.new
    @model.active_path = [instance]
    [[[sibling, @wall], [sibling, @wall]],
     [[sibling, @wall], [instance, @wall]],
     [[instance, @wall], [sibling, @wall]]].each do |snap, hit|
      start([@wall])
      pick(snap, hit, reported: @wall)
      @tool.onReturn(@view)
      assert_nil planned.last
    end
  end

  def test_floor_can_still_use_a_free_datum_and_retry_a_vertical_direction
    start([@soffit])
    pick(nil, nil)
    @tool.instance_variable_set(:@ip2, Snap.new(Geom::Point3d.new(4, 10, 38)))
    @tool.onLButtonDown(0, 40, 10, @view)
    assert_nil planned
    @tool.instance_variable_set(:@ip2, Snap.new(Geom::Point3d.new(15, 10, 8)))
    @tool.onLButtonDown(0, 60, 40, @view)
    plan = planned
    assert_equal [@origin, [11, 0, 0], nil], [plan[0], plan[1].to_a, plan[2]]
  end

  def test_an_unsupported_inference_above_a_face_or_in_its_opening_is_a_free_datum
    [Sketchup::Face::PointNotOnPlane, Sketchup::Face::PointOutside].each do |kind|
      face = Surface.new(@wall.normal, kind)
      start([face])
      pick([face], [face], reported: face)
      @tool.onReturn(@view)
      assert_nil planned.last
    end
  end

  def test_reset_clears_which_face_was_picked_and_keeps_the_same_request
    start([@wall])
    pick([@wall], [@wall], reported: @wall)
    menu = FaceTilesIterationTest::ToolMenu.new
    @tool.getMenu(menu)
    assert_includes menu.keys, '採用最長邊'
    menu.fetch('重選放樣基準點').call
    pick(nil, nil)
    @tool.onReturn(@view)
    assert_nil planned.last
  end
end
