# frozen_string_literal: true

require_relative 'iteration_regression'

class Sketchup::Entities; end unless defined?(Sketchup::Entities)
Sketchup::Face::PointInside = 1 unless defined?(Sketchup::Face::PointInside)

class Geom::Point3d
  def self.linear_combination(first, a, second, b)
    new(first * a.x + second * b.x, first * a.y + second * b.y, first * a.z + second * b.z)
  end
end

class FaceOriginGeometryTest < Minitest::Test
  Tiles = StudioX4::FaceTiles
  OPTIONS = FaceTilesIterationTest::OPTIONS.merge(horizontal: :auto).freeze
  Request = Struct.new(:faces, :problem)
  Boundary = Struct.new(:vertices, :edges)
  Vertex = FaceTilesIterationTest::Vertex

  class Edge
    attr_reader :start, :end, :faces

    def initialize(a, b)
      @start, @end = a, b
      @faces = []
    end

    def reversed_in?(face)
      index = face.edges.index(self)
      face.vertices[index] != start
    end
  end

  class Face
    attr_reader :normal, :plane, :vertices, :bounds, :outer_loop, :edges, :area

    def initialize(points, edge_pool)
      @vertices = points.map { |p| Vertex.new(p) }
      cross = (points[1] - points[0]) * (points.last - points[0])
      @normal = Tiles.unit(cross)
      @area = cross.length
      @plane = [normal.x, normal.y, normal.z, -(points.first.x * normal.x + points.first.y * normal.y + points.first.z * normal.z)]
      limits = points.map(&:to_a).transpose.map(&:minmax).transpose
      @bounds = FaceTilesIterationTest::Bounds.new(*limits.map { |xyz| Geom::Point3d.new(*xyz) })
      @edges = vertices.each_index.map do |i|
        a, b = vertices[i], vertices[(i + 1) % vertices.length]
        edge = (edge_pool[[a.position.to_a, b.position.to_a].sort] ||= Edge.new(a, b))
        edge.faces << self
        edge
      end
      @outer_loop = Boundary.new(vertices, edges)
    end

    def valid?
      true
    end

    def loops
      [outer_loop]
    end

    def mesh
      FaceTilesIterationTest::Mesh.new(vertices.map(&:position), [[1, 2, 3], [1, 3, 4]])
    end

    # The real floor classifier is exercised on level, rectangular test floors.
    def classify_point(p)
      Sketchup::Face::PointInside if p.x > bounds.min.x && p.x < bounds.max.x &&
                                     p.y > bounds.min.y && p.y < bounds.max.y
    end
  end

  def test_vertical_pick_on_a_wall_builds_joint_at_datum_and_tiles_the_entire_elevation
    wall = wall_face
    datum = point(905, 0, 1100)
    result = plan([wall], datum, vector(0, 0, 1), anchor(wall, 0, -1, 0))
    assert result[:ok], result[:msg]
    _, frame, cells = result[:jobs].first
    assert_equal(-1, frame[:n].y)
    assert_nil result[:ffl]
    heights = cells.flat_map { |cell| bounds_xz(frame, cell).last }
    assert_in_delta 0, heights.min, 1e-6
    assert_in_delta 2400, heights.max, 1e-6
    [1098.5, 1101.5].each { |z| assert heights.any? { |height| (height - z).abs < 1e-6 }, "missing edge at #{z} mm" }
  end

  def test_center_and_stagger_place_the_reference_wall_tile_around_the_pick_on_both_axes
    wall = wall_face(reverse: true)
    datum = point(905, 0, 1100)
    { horizontal: [[606.5, 1203.5], [876.5, 1323.5]], vertical: [[681.5, 1128.5], [801.5, 1398.5]] }.each do |mode, wanted|
      result = plan([wall], datum, vector(1, 0, 0), anchor(wall, 0, 1, 0),
                    mode: :center, bond: :half, wall_orientation: mode)
      assert result[:ok], result[:msg]
      _, frame, cells = result[:jobs].first
      assert_equal 1, frame[:n].y
      rectangles = cells.map { |cell| bounds_xz(frame, cell) }
      centered = rectangles.find { |(l, r), (b, t)| 905.between?(l, r) && 1100.between?(b, t) }
      assert centered, 'the picked wall point should lie inside one tile'
      wanted.flatten.zip(centered.flatten) { |want, got| assert_in_delta want, got, 1e-6 }
    end
  end

  def test_direction_precheck_rejects_face_normal_and_zero_but_accepts_vertical_wall_motion
    wall = wall_face
    side = anchor(wall, 0, -1, 0)
    assert_nil Tiles.layout_direction([wall], vector(0, 0, 0), side)
    assert_nil Tiles.layout_direction([wall], vector(0, -1, 0), side)
    assert_nil Tiles.layout_direction([wall], vector(0, -1, 0), anchor(wall, 0, -5, 0))
    assert_nil Tiles.layout_direction([wall], vector(0, 0, 1))
    assert_equal [1, 0, 0], Tiles.layout_direction([wall], vector(0, 0, 1), side).to_a
    assert_equal [-1, 0, 0], Tiles.layout_direction([wall], vector(-3, 4, 1), side).to_a
    other = floor_face(0)
    assert_nil Tiles.layout_direction([other], vector(0, 0, 1), side)
  end

  def test_auto_uses_clicked_face_even_when_a_larger_floor_has_another_direction
    wall = wall_face
    floor = surface([[0, 0, 0], [1000, 0, 0], [1000, 6000, 0], [0, 6000, 0]])
    picked = Tiles.layout_direction([floor, wall], :auto, anchor(wall, 0, -1, 0))
    assert_equal [1, 0, 0], picked.to_a
    assert_equal [0, 1, 0], Tiles.layout_direction([floor, wall], :auto).to_a
  end

  def test_enter_on_the_small_floor_uses_the_longest_horizontal_edge_of_the_room
    small = floor_face(0)
    large = surface([[0, 900, 0], [2400, 900, 0], [2400, 6900, 0], [0, 6900, 0]])
    [[small, large], [small, large, wall_face]].each do |faces|
      result = plan(faces, point(650, 450, 0), :auto, anchor(small, 0, 0, 1))
      assert result[:ok], result[:msg]
      assert_equal [[0, 1, 0], [0, 1, 0]], result[:jobs].first(2).map { |_, frame| frame[:a1].to_a }
    end
  end

  def test_enter_on_the_adjoining_wall_uses_the_room_floor_direction_but_a_manual_pick_is_respected
    wall = wall_face
    near = floor_face(0)
    large = surface([[0, 900, 0], [2400, 900, 0], [2400, 6900, 0], [0, 6900, 0]])
    side = anchor(wall, 0, 1, 0).merge(eye: point(650, 850, 1550))
    [[:auto, [0, 1, 0]], [vector(1, 0, 0), [1, 0, 0]]].each do |pick, expected|
      result = plan([near, large, wall], point(650, 0, 1050), pick, side)
      assert result[:ok], result[:msg]
      assert_equal [expected, expected], result[:jobs].first(2).map { |_, frame| frame[:a1].to_a }
      assert_in_delta 30, result[:ffl] / 1.mm, 1e-6
    end
  end

  def test_enter_on_a_beam_side_keeps_its_own_axis_when_the_attached_horizontal_is_a_soffit
    wall = wall_face(low: 2400, high: 3000)
    long_soffit = surface([[0, 0, 2400], [2400, 0, 2400], [2400, 6000, 2400], [0, 6000, 2400]])
    side = anchor(wall, 0, -1, 0).merge(eye: point(500, -800, 1500))
    result = plan([long_soffit, wall], point(650, 0, 2650), :auto, side)
    assert result[:ok], result[:msg]
    assert_equal :ceiling, result[:jobs].first[1][:kind]
    assert_equal [1, 0, 0], result[:jobs].first[1][:a1].to_a
  end

  def test_enter_on_an_upper_wall_piece_keeps_the_direction_of_its_connected_room
    lower = wall_face(high: 1200)
    upper = wall_face(low: 1200)
    floor = surface([[0, 0, 0], [2400, 0, 0], [2400, 6000, 0], [0, 6000, 0]])
    side = anchor(upper, 0, 1, 0).merge(eye: point(400, 1200, 1500))
    result = plan([floor, lower, upper], point(400, 0, 1600), :auto, side)
    assert result[:ok], result[:msg]
    assert_equal [0, 1, 0], result[:jobs].first[1][:a1].to_a
  end

  def test_sloped_floor_respects_an_in_plane_second_pick_and_rejects_its_normal
    floor = surface([[0, 0, 0], [2400, 0, 240], [2400, 900, 240], [0, 900, 0]])
    side = { face: floor, normal: floor.normal }
    assert_nil Tiles.layout_direction([floor], floor.normal, side)
    along = vector(10, 10, 1)
    result = plan([floor], point(0, 0, 0), along, side)
    assert result[:ok], result[:msg]
    assert_in_delta 1, result[:jobs][0][1][:a1] % Tiles.unit(along), 1e-10
  end

  def test_downward_pick_and_explicit_modes_handle_both_horizontal_windings
    [false, true].each do |reverse|
      soffit = floor_face(2800, reverse: reverse)
      datum = point(500, 300, 2800)
      [[:auto, -1, :ceiling], [:auto, 1, :floor], [:floor, -1, :floor], [:ceiling, 1, :ceiling]].each do |mode, side, role|
        result = plan([soffit], datum, vector(1, 0, 0), anchor(soffit, 0, 0, side), horizontal: mode)
        assert result[:ok], result[:msg]
        _, frame = result[:jobs].first
        assert_equal role, frame[:kind]
        assert_equal role == :ceiling ? -1 : 1, frame[:n].z
      end
    end
  end

  def test_first_pick_on_a_beam_side_sees_the_attached_soffit_from_below
    wall = wall_face(low: 2400, high: 3000)
    soffit = floor_face(2400)
    side = anchor(wall, 0, -1, 0).merge(eye: point(700, -900, 1500))
    result = plan([wall, soffit], point(700, 0, 2675), vector(0, 0, 1), side)
    assert result[:ok], result[:msg]
    _, wall_frame, cells = result[:jobs][0]
    _, underside = result[:jobs][1]
    assert_equal [:wall, -1], [wall_frame[:kind], wall_frame[:n].y]
    assert_equal [:ceiling, -1], [underside[:kind], underside[:n].z]
    assert_in_delta 2675, wall_frame[:o].z / 1.mm, 1e-6
    assert cells.any? { |cell| bounds_xz(wall_frame, cell).last.first < 2450 }
    assert_nil result[:ffl]
  end

  def test_first_pick_on_soffit_carries_the_exterior_side_around_a_reversed_beam_wall
    soffit = floor_face(2400, reverse: true)
    wall = wall_face(low: 2400, high: 3000, reverse: true)
    result = plan([soffit, wall], point(650, 250, 2400), vector(1, 0, 0), anchor(soffit, 0, 0, -1))
    assert result[:ok], result[:msg]
    _, underside = result[:jobs][0]
    _, wall_frame = result[:jobs][1]
    assert_equal [:ceiling, -1], [underside[:kind], underside[:n].z]
    assert_equal(-1, wall_frame[:n].y)
    assert wall_frame[:corns].any?, 'the visible exterior corner should be finished'
  end

  def test_a_split_soffit_keeps_the_same_exposed_side_without_changing_an_unrelated_horizontal_face
    a = floor_face(2400)
    b = surface([[2400, 0, 2400], [3000, 0, 2400], [3000, 900, 2400], [2400, 900, 2400]], reverse: true)
    remote = surface([[4200, 0, 2400], [5000, 0, 2400], [5000, 900, 2400], [4200, 900, 2400]])
    result = plan([a, b, remote], point(600, 400, 2400), vector(1, 0, 0), anchor(a, 0, 0, -1))
    assert result[:ok], result[:msg]
    assert_equal [:ceiling, :ceiling, :floor], result[:jobs].map { |_, frame| frame[:kind] }
  end

  def test_separate_coplanar_reversed_wall_pieces_face_the_same_side_of_the_elevation
    left = wall_face
    right = surface([[3200, 0, 0], [3200, 0, 2400], [5000, 0, 2400], [5000, 0, 0]], reverse: true)
    result = plan([left, right], point(900, 0, 800), vector(1, 0, 0), anchor(left, 0, 1, 0))
    assert result[:ok], result[:msg]
    assert_equal [1, 1], result[:jobs].map { |_, frame| frame[:n].y }
  end

  def test_grazing_eye_falls_back_to_the_shared_edge_and_explicit_floor_overrides_a_below_eye
    floor = floor_face(0)
    wall = wall_face
    side = anchor(wall, 0, 1, 0)
    [[0, :auto], [-1200, :floor]].each do |eye_height, mode|
      result = plan([wall, floor], point(500, 0, 900), vector(1, 0, 0),
                    side.merge(eye: point(700, 500, eye_height)), horizontal: mode)
      assert result[:ok], result[:msg]
      assert_equal :floor, result[:jobs][1][1][:kind]
      assert_in_delta 30, result[:ffl] / 1.mm, 1e-6
    end
  end

  def test_old_saved_automatic_and_ceiling_choices_retain_custom_dimensions_and_wall_direction
    choices = { horizontal: Tiles::HORIZONTAL_MODES.map(&:last), wall_orientation: Tiles::WALL_ORIENTATIONS.map(&:last) }
    defaults = OPTIONS.merge(choices.transform_values(&:first))
    [['自動（共邊牆頂判為天花）', choices[:horizontal].first], ['天花（水平面全部向下）', choices[:horizontal].last]].each do |old, current|
      Sketchup.write_default(Tiles::SETTINGS_SECTION, Tiles::SETTINGS_KEY,
                             JSON.generate(mod_u: 850, mod_v: 320, horizontal: old, wall_orientation: choices[:wall_orientation].last))
      restored = Tiles.saved_prompt_settings(defaults, choices)
      assert_equal [850, 320, current, choices[:wall_orientation].last], restored.values_at(:mod_u, :mod_v, :horizontal, :wall_orientation)
    end
  ensure
    Sketchup.preferences = nil
  end

  def test_a_room_wall_with_a_selected_floor_still_starts_above_the_finished_floor_and_matches_its_joints
    floor = floor_face(0, reverse: true)
    wall = wall_face
    side = anchor(wall, 0, 1, 0).merge(eye: point(700, 900, 1550))
    result = plan([floor, wall], point(810, 0, 1100), vector(1, 0, 0), side)
    assert result[:ok], result[:msg]
    _, floor_frame = result[:jobs][0]
    _, wall_frame, cells = result[:jobs][1]
    assert_equal [:floor, 1], [floor_frame[:kind], floor_frame[:n].z]
    assert_equal 1, wall_frame[:n].y
    assert_in_delta 30, result[:ffl] / 1.mm, 1e-6
    assert_equal :full, wall_frame[:alignment]
    assert_in_delta 31.5, cells.map { |cell| bounds_xz(wall_frame, cell).last.first }.min, 1e-6
  end

  def test_without_runtime_anchor_programmatic_wall_plans_keep_the_established_floor_level
    wall = wall_face
    request = Request.new([wall])
    datum = point(700, 0, 1350)
    result = Tiles.prepare_plan(request, datum, vector(1, 0, 0), OPTIONS)
    assert result[:ok], result[:msg]
    assert_in_delta 30, result[:ffl] / 1.mm, 1e-6
    refute Tiles.prepare_plan(request, datum, vector(0, 0, 1), OPTIONS)[:ok]
  end

  private

  def vector(x, y, z)
    Geom::Vector3d.new(x, y, z)
  end

  def point(x, y, z)
    Geom::Point3d.new(x.mm, y.mm, z.mm)
  end

  def surface(xyz, reverse: false)
    points = xyz.map { |coords| point(*coords) }
    Face.new(reverse ? points.reverse : points, @edges ||= {})
  end

  def wall_face(low: 0, high: 2400, reverse: false)
    surface([[0, 0, low], [0, 0, high], [2400, 0, high], [2400, 0, low]], reverse: reverse)
  end

  def floor_face(height, reverse: false)
    surface([[0, 0, height], [2400, 0, height], [2400, 900, height], [0, 900, height]], reverse: reverse)
  end

  def anchor(face, x, y, z)
    { face: face, normal: vector(x, y, z) }
  end

  def plan(faces, datum, direction, side, **options)
    Tiles.prepare_plan(Request.new(faces), datum, direction, OPTIONS.merge(options), side)
  end

  def bounds_xz(frame, cell)
    points = cell[:parts].flatten(1).map { |s, t| Tiles.world(frame[:o], frame[:a1], frame[:a2], s, t) }
    [points.map { |p| p.x / 1.mm }.minmax, points.map { |p| p.z / 1.mm }.minmax]
  end
end
