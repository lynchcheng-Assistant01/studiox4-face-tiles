# Run inside SketchUp on an empty disposable model. The caller owns the model.
module X4FaceTilesRelease
  extend self
  FT = StudioX4::FaceTiles

  def options
    { mod_u: 600, mod_v: 600, grout: 3, tile_t: 10, base_t: 20,
      bond: :stack, mode: :joint, corner: :butt, horizontal: :floor }
  end

  # For fixture automation, supply the exact path of a disposable copy.
  # Discard the test model afterwards. This suite leaves its sample tiles visible.
  def run(model, scratch_path: nil)
    disposable = model.path.empty? || (scratch_path && model.path == File.expand_path(scratch_path))
    raise '需要空白測試模型' unless disposable && model == Sketchup.active_model && !model.active_path && model.entities.length.zero?
    checks = {}
    check = lambda do |name, &block|
      begin
        checks[name] = block.call == true
      rescue StandardError => e
        checks[name] = "#{e.class}: #{e.message}"
      end
    end
    p0 = Geom::Point3d.new(0, 0, 0)
    face = model.entities.add_face([[0,0,0], [2400.mm,0,0], [2400.mm,1800.mm,0], [0,1800.mm,0]])
    req = FT::TileRequest.new(model, [face])
    check.call(:invalid_text) do
      begin
        FT.sanitize(options.merge(mod_u: '75abc'))
        false
      rescue FT::GenerationError => e
        e.message.include?('寬')
      end
    end
    check.call(:clamp_feedback) do
      plan = FT.prepare_plan(req, p0, X_AXIS, options.merge(grout: 31))
      plan[:ok] && (plan[:options][:grout].to_f - 30.mm.to_f).abs < 1e-8 &&
        plan[:notes].include?('勾縫寬由 3.1 調整為 3 cm。')
    end
    check.call(:inference) do
      ip = Struct.new(:tooltip) { def valid?; true; end; def pick(*); end }.new('測試端點')
      view = Struct.new(:tooltip) { def invalidate; end }.new
      tool = FT::DatumTool.new(req, options)
      tool.instance_variable_set(:@ip, ip)
      tool.instance_variable_set(:@phase, :picking)
      tool.onMouseMove(0, 0, 0, view)
      view.tooltip == '測試端點'
    end
    check.call(:direction_retry) do
      tool = FT::DatumTool.new(req, options)
      tool.activate
      begin
        tool.run(Z_AXIS, model.active_view)
        tool.instance_variable_get(:@phase) == :picking
      ensure
        tool.deactivate(model.active_view)
      end
    end
    check.call(:outer_boundary_direction) do
      # Several collinear outer edges shorter than the opening's diagonal.
      group = model.entities.add_group
      outer = (0..8).map { |i| [i * 200.mm, 0, 0] } + [[1600.mm, 900.mm, 0]] +
              (0..7).to_a.reverse.map { |i| [i * 200.mm, 900.mm, 0] }
      f = group.entities.add_face(outer)
      hole = group.entities.add_face([[30.mm,30.mm,0], [1560.mm,800.mm,0], [1560.mm,860.mm,0]])
      hole.erase!
      result = FT.auto_dir([f])
      result.x.abs < 1.0e-8 || result.y.abs < 1.0e-8
    ensure
      group.erase! if group && group.valid?
    end
    plan = FT.prepare_plan(req, p0, X_AXIS, options)
    check.call(:rectangular_fast_path) { plan[:tiles] == 12 && plan[:work][:polygons] == 1 }
    check.call(:clip_empty_polygon) { FT.clip_halfplane([], 0, 1, 0, 5).empty? }
    check.call(:limit_detail) do
      work = FT::Workload.new
      begin
        work.record(:tiles, FT::Workload::LIMITS.fetch(:tiles) + 1)
        false
      rescue FT::GenerationError => e
        e.message.include?('30000') && e.message.include?('片')
      end
    end
    result = FT.generate_on([face], p0, X_AXIS, options, true)
    check.call(:coverage) do
      result[:ok] && (result.fetch(:layout_m2) - 12 * 0.597**2).abs < 1.0e-7 &&
        result[:group].get_attribute('StudioX4','tile_count') == 12 &&
        (result[:group].get_attribute('StudioX4','layout_m2') - 12 * 0.597**2).abs < 1.0e-7
    end
    check.call(:finish_text) do
      message = FT.completion_text(result)
      message.include?('整磚 12 片') && message.include?('裁切 0 片') && !message.include?('**')
    end
    checks
  end
end
