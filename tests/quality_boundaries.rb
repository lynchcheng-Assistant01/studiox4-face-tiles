# SketchUp native regression runner. Pass the exact path for a saved disposable copy.
# JSON.pretty_generate(X4FaceTilesBoundaries.run(Sketchup.active_model, scratch_path: '/path/to/test.skp'))
require 'json'

module X4FaceTilesBoundaries
  extend self

  OPTIONS = { mod_u: 600, mod_v: 450, grout: 3, tile_t: 10, base_t: 20,
              bond: :stack, mode: :joint, corner: :butt, horizontal: :floor }.freeze
  TILE_AREA_MM2 = 597 * 447
  TESTS = %i[single_cell_through_hole reentrant_entry_with_opening two_storeys].freeze

  def run(model = Sketchup.active_model, scratch_path: nil)
    disposable = model && (model.path.empty? || (scratch_path && model.path == File.expand_path(scratch_path)))
    unless disposable && model == Sketchup.active_model && Array(model.active_path).empty? && model.entities.length.zero?
      return { ok: false, error: '需要空白未儲存模型或路徑相符的空白測試副本' }
    end
    return { ok: false, error: '找不到面磁磚分割外掛' } unless defined?(StudioX4::FaceTiles)

    cases = TESTS.to_h { |name| [name, run_case(model, name)] }
    { ok: cases.values.all? { |result| result[:ok] }, version: StudioX4::FaceTiles::VERSION,
      sketchup: Sketchup.version, cases: cases }
  end

  private

  def run_case(model, name)
    send(name, model)
  rescue StandardError => error
    { ok: false, error: "#{error.class}: #{error.message}", location: error.backtrace.first(3) }
  ensure
    if model == Sketchup.active_model && model.entities.length.positive?
      model.entities.erase_entities(model.entities.to_a)
    end
  end

  def point(x, y, z)
    Geom::Point3d.new(x.mm, y.mm, z.mm)
  end

  def mm(inches)
    inches.to_f * 25.4
  end

  def rect(x0, y0, x1, y1)
    [[x0, y0], [x1, y0], [x1, y1], [x0, y1]]
  end

  def make_face(model, boundary, z, opening = nil)
    face = model.entities.add_face(boundary.map { |x, y| point(x, y, z) })
    raise '無法建立測試外輪廓' unless face && face.valid?

    if opening
      hole = model.entities.add_face(opening.map { |x, y| point(x, y, z) })
      raise '無法建立測試開口' unless hole && hole.valid? && hole != face

      hole.erase!
      raise '測試面缺少開口' unless face.valid? && face.loops.length == 2
    end
    face
  end

  def single_cell_through_hole(model)
    z = 500
    source = make_face(model, rect(0, 0, 600, 450), z, rect(120, 155, 216, 225))
    hole_area = 96 * 70
    expected = { z_mm: z, tiles: 1, clipped: 1, tile_area_mm2: TILE_AREA_MM2 - hole_area,
                 backing_area_mm2: 600 * 450 - hole_area }
    result = measure(model, [source], [expected])
    return result unless result[:generated]

    add_void_probes(model, result, z, [[145, 172], [168, 190], [192, 208]], [325, 250])
  end

  def reentrant_entry_with_opening(model)
    z = 700
    # A 4×4 grid minus the complete 600×450 mm cell at the recessed entrance.
    perimeter = [[0, 0], [600, 0], [600, 450], [1200, 450], [1200, 0], [2400, 0], [2400, 1800], [0, 1800]]
    source = make_face(model, perimeter, z, rect(1320, 615, 1680, 1005))
    # The 360×390 mm opening crosses one 3 mm horizontal joint, entirely within one tile column.
    expected = { z_mm: z, tiles: 15, clipped: 2, tile_area_mm2: 15 * TILE_AREA_MM2 - 360 * (390 - 3),
                 backing_area_mm2: 2400 * 1800 - 600 * 450 - 360 * 390 }
    result = measure(model, [source], [expected])
    return result unless result[:generated]

    add_void_probes(model, result, z, [[900, 225], [1440, 735], [1530, 970]], [300, 225])
  end

  def two_storeys(model)
    low = make_face(model, rect(0, 0, 1200, 900), 400)
    high = make_face(model, rect(600, 0, 2400, 900), 3400)
    # Projected extents overlap. Each elevation still gets its own backing and tile group.
    expected = [
      { z_mm: 400, tiles: 4, clipped: 0, tile_area_mm2: 4 * TILE_AREA_MM2,
        backing_area_mm2: 1200 * 900, tile_xy_mm: [1.5, 1198.5, 1.5, 898.5] },
      { z_mm: 3400, tiles: 6, clipped: 0, tile_area_mm2: 6 * TILE_AREA_MM2,
        backing_area_mm2: 1800 * 900, tile_xy_mm: [601.5, 2398.5, 1.5, 898.5] }
    ]
    measure(model, [high, low], expected)
  end

  def measure(model, sources, expected_floors)
    before = sources.map { |face| source_signature(face) }
    lowest = expected_floors.first.fetch(:z_mm)
    result = StudioX4::FaceTiles.generate_on(sources, point(0, 0, lowest), X_AXIS, OPTIONS, true)
    expected = { tiles: expected_floors.sum { |floor| floor[:tiles] },
                 clipped: expected_floors.sum { |floor| floor[:clipped] },
                 tile_area_mm2: expected_floors.sum { |floor| floor[:tile_area_mm2] }, floors: expected_floors }
    source_preserved = sources.map { |face| source_signature(face) } == before
    output_groups = model.entities.grep(Sketchup::Group).length
    unless result[:ok]
      return { ok: false, generated: false, error: result[:msg], expected: expected,
               source_preserved: source_preserved, output_groups: output_groups }
    end

    box = result.fetch(:group)
    children = box.entities.grep(Sketchup::Group)
    tiles = children.select { |group| group.name == '磁磚' }.sort_by { |group| group.bounds.min.z }
    backing = children.select { |group| group.name == '打底' }.sort_by { |group| group.bounds.min.z }
    measured_tiles = tiles.map { |group| measure_layer(group, box.transformation) }
    measured_backing = backing.map { |group| measure_layer(group, box.transformation) }
    measured_area = measured_tiles.sum { |layer| layer[:top_mm2] || 0.0 }
    reported_area = result.fetch(:layout_m2) * 1_000_000
    layer_counts_match = tiles.length == expected_floors.length && backing.length == expected_floors.length
    geometry_ok = layer_counts_match && expected_floors.each_with_index.all? do |floor, index|
      z = floor[:z_mm]
      measured_tile = measured_tiles[index]
      xy = !floor[:tile_xy_mm] || measured_tile[:x_mm] + measured_tile[:y_mm] == floor[:tile_xy_mm]
      xy && layer_ok?(measured_tile, floor[:tiles], floor[:tile_area_mm2], z + 20, z + 30) &&
        layer_ok?(measured_backing[index], 1, floor[:backing_area_mm2], z, z + 20)
    end
    passed = geometry_ok && source_preserved && output_groups == 1 &&
             result[:faces] == expected_floors.length && result[:skipped].empty? &&
             result[:tiles] == expected[:tiles] && result[:clipped] == expected[:clipped] &&
             near?(measured_area, expected[:tile_area_mm2]) && near?(reported_area, expected[:tile_area_mm2])
    { ok: passed, generated: true, expected: expected, reported_tiles: result[:tiles],
      reported_clipped: result[:clipped], reported_tile_area_mm2: reported_area,
      measured_tile_area_mm2: measured_area, tiles_by_floor: measured_tiles,
      backing_by_floor: measured_backing, source_preserved: source_preserved, output_groups: output_groups }
  end

  def source_signature(face)
    return unless face.valid?

    [face.persistent_id, face.normal.to_a, face.loops.map { |loop| loop.vertices.map { |vertex| vertex.position.to_a } }]
  end

  def measure_layer(group, parent_transform)
    entities = group.entities
    faces = entities.grep(Sketchup::Face)
    edges = entities.grep(Sketchup::Edge)
    return { edges: edges.length, faces: 0, shells: 0 } if faces.empty?

    transform = parent_transform * group.transformation
    vertices = faces.map { |face| face.vertices.map { |vertex| vertex.position.transform(transform) } }
    x, y, z = [:x, :y, :z].map do |axis|
      vertices.flatten.map { |p| mm(p.public_send(axis)) }.minmax.map { |value| value.round(6) }
    end
    caps = z.map do |height|
      faces.each_with_index.sum do |face, index|
        vertices[index].all? { |vertex| near?(mm(vertex.z), height) } ? face.area(transform) * 25.4**2 : 0.0
      end
    end
    # Surface integral over the actual emitted faces. These fixtures use rigid group transforms.
    origin = faces.first.vertices.first.position
    signed_volume = faces.sum do |face|
      distance = (face.vertices.first.position - origin) % face.normal
      face.area * distance / 3.0
    end
    incidence = edges.each_with_object(Hash.new(0)) { |edge, counts| counts[edge.faces.length] += 1 }
    { edges: edges.length, faces: faces.length, shells: shell_count(faces), edge_incidence: incidence,
      nonclosed_edges: edges.length - incidence[2], x_mm: x, y_mm: y, z_mm: z,
      bottom_mm2: caps[0], top_mm2: caps[1], signed_volume_mm3: signed_volume * 25.4**3 }
  end

  def shell_count(faces)
    pending = faces.to_h { |face| [face.persistent_id, face] }
    count = 0
    until pending.empty?
      count += 1
      component = [pending.shift.last]
      until component.empty?
        face = component.pop
        face.edges.each do |edge|
          edge.faces.each do |adjacent|
            found = pending.delete(adjacent.persistent_id)
            component << found if found
          end
        end
      end
    end
    count
  end

  def layer_ok?(actual, shells, area, bottom, top)
    actual[:shells] == shells && actual[:edges].positive? && actual[:nonclosed_edges].zero? &&
      actual[:z_mm] == [bottom, top] &&
      near?(actual[:bottom_mm2], area) && near?(actual[:top_mm2], area) &&
      near?(actual[:signed_volume_mm3], area * (top - bottom))
  end

  def add_void_probes(model, result, z, voids, control)
    pierced = voids.map do |x, y|
      hits = [ray_height(model, x, y, z + 80, Z_AXIS.reverse), ray_height(model, x, y, z - 40, Z_AXIS)]
      { xy_mm: [x, y], downward_hit_z_mm: hits[0], upward_hit_z_mm: hits[1], through: hits.all?(&:nil?) }
    end
    top_hit = ray_height(model, control[0], control[1], z + 80, Z_AXIS.reverse)
    control_valid = top_hit && near?(top_hit, z + 30)
    result.merge(ok: !!(result[:ok] && pierced.all? { |probe| probe[:through] } && control_valid),
                 void_probes: pierced, control: { xy_mm: control, top_hit_z_mm: top_hit, ok: !!control_valid })
  end

  def ray_height(model, x, y, z, direction)
    hit = model.raytest([point(x, y, z), direction], false)
    hit && mm(hit.first.z).round(6)
  end

  def near?(actual, expected)
    (actual - expected).abs < 0.05
  end
end
