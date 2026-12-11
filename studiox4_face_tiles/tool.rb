# © 2026 StudioX4 乘四建築師事務所

module StudioX4
module FaceTiles
  class TileRequest
    attr_reader :model, :faces

    def initialize(model, faces)
      @model = model
      @faces = faces.to_a.uniq.freeze
      return unless model

      @path = Array(model.active_path)
      @transform = model.edit_transform.to_a
      @parent = model.active_entities.parent
    end

    def active_model?
      model && Sketchup.active_model == model
    end

    def current?
      active_model? && Array(model.active_path) == @path && model.edit_transform.to_a == @transform
    end

    def problem
      return '模型或編輯群組已變更，請重新選面和放樣。' unless current?
      return '請先選取要貼磚的面。' if faces.empty?
      if faces.length > MAX_SELECTED_FACES
        return "選取面數超過 #{MAX_SELECTED_FACES}。請依房間或樓層分批。"
      end
      unless faces.all? { |face| face.is_a?(Sketchup::Face) && face.valid? && face.parent == @parent }
        return '選取的面已變更、刪除，或位於其他編輯群組。請重新選面。'
      end
      @path.each do |instance|
        next unless instance.respond_to?(:definition)
        definition = instance.definition
        count = definition.respond_to?(:count_used_instances) ? definition.count_used_instances : definition.instances.length
        if count > 1
          return "編輯路徑經過共用元件「#{definition.name}」，貼磚會改到其他位置。請將共用的上層設為唯一，再重新選面。"
        end
      end
      nil
    end
  end

  class TileModelChanges < Sketchup::ModelObserver
    def changed?
      @changed == true
    end

    def onTransactionCommit(_model)
      @changed = true
    end
    alias onTransactionUndo onTransactionCommit
    alias onTransactionRedo onTransactionCommit
    alias onTransactionAbort onTransactionCommit
    alias onActivePathChanged onTransactionCommit
  end

  class DatumTool
    TIMER_DELAY = 0.025
    TIME_SLICE = 0.035
    PICK_TOLERANCE = 0.001 # SketchUp inches
    PICK_DATUM = '點一個放樣基準點。要從牆面或樑底起鋪，請點選取面的表面、邊或角（Esc 取消）'.freeze

    def initialize(request, opts)
      @request = request
      @opts = opts
      @ip = Sketchup::InputPoint.new
      @ip2 = Sketchup::InputPoint.new
    end

    def activate
      @phase = :picking
      @datum = nil
      @anchor = nil
      @active = true
      @suspended = false
      @changes = TileModelChanges.new
      @request.model.add_observer(@changes)
      StudioX4.modeling_tool_active(self, true)
      Sketchup.status_text = PICK_DATUM
    end

    def deactivate(view)
      @active = false
      release_job
      Sketchup.status_text = '' if @phase != :done && @request.active_model?
      view.invalidate
    end

    def suspend(_view)
      @suspended = true
      cancel if [:queued, :planning, :confirming].include?(@phase)
    end

    def resume(_view)
      @suspended = false
      # A completed job may still have been the selected tool of an inactive model.
      if @phase == :done
        after_callback { @request.model.select_tool(nil) if @active && !@suspended && @request.active_model? }
      end
    end

    def onMouseMove(_flags, x, y, view)
      return unless @phase == :picking

      point = @datum ? @ip2 : @ip
      @datum ? pick_direction_point(view, x, y) : point.pick(view, x, y)
      view.tooltip = point.valid? ? point.tooltip : ''
      view.invalidate
    end

    def onLButtonDown(_flags, x, y, view)
      return unless @phase == :picking

      if @datum
        pick_direction_point(view, x, y)
        run(@ip2.position - @datum, view) if @ip2.valid?
      else
        @ip.pick(view, x, y)
        return unless @ip.valid?

        anchor = picked_anchor(view, x, y)
        if anchor == :ambiguous
          view.tooltip = Sketchup.status_text = '請從要貼磚的一側，往該面內稍移再點，可吸附原來的邊或角。'
          view.invalidate
          return
        end
        @anchor = anchor
        @datum = @ip.position
        prompt = @anchor ? '已指定起鋪面。點第二點決定面上的磚縫方向' : '已指定自由基準點。點第二點決定水平方向'
        view.tooltip = Sketchup.status_text = "#{prompt}，或按 Enter／右鍵採用最長邊"
        view.invalidate
      end
    end

    def onReturn(view)
      run(:auto, view) if @datum
    end

    def onKeyDown(key, _repeat, _flags, view)
      # SketchUp 2025 Windows can omit onReturn. VK_RETURN on Windows is 13.
      return false unless Sketchup.platform == :platform_win && key == 13 && @datum

      onReturn(view)
      true
    end

    def getMenu(menu, *_args)
      if @datum && @phase == :picking
        menu.add_item(@anchor ? '採用最長邊' : '採用地板最長邊') { onReturn(@request.model.active_view) }
        menu.add_item('重選放樣基準點') { reset_datum }
      end
      menu.add_item('取消面磁磚分割') { cancel }
    end

    def onCancel(_reason, _view)
      cancel
    end

    def draw(view)
      return unless @phase == :picking

      @ip.draw(view) if @ip.valid?
      return unless @datum

      view.draw_points([@datum], 10, 4, 'red')
      if @ip2.valid?
        @ip2.draw(view) if @ip2.display?
        view.line_width = 2
        view.drawing_color = 'red'
        view.draw(GL_LINE_STRIP, [@datum, @ip2.position])
      end
    end

    def run(direction, view)
      return unless @active && @phase == :picking

      if direction != :auto && @request.current? && !@changes.changed? &&
         !FaceTiles.layout_direction(@request.faces, direction, @anchor)
        prompt = @anchor ? '請沿起鋪面再點另一點' : '請再點一個水平方向不同的點'
        view.tooltip = Sketchup.status_text = "#{prompt}，或按 Enter 採用最長邊。"
        view.invalidate
        return
      end

      @phase = :queued
      Sketchup.status_text = '準備磁磚圖形…（Esc 取消）'
      # InputPoint and entities in the active edit path are in model coordinates.
      # Leave this Tool callback before entering the geometry or switching tools.
      after_callback do
        next unless @phase == :queued && ready_to_plan?

        @plan_steps = FaceTiles.to_enum(:prepare_plan, @request, @datum, direction, @opts, @anchor)
        @phase = :planning
        advance
      end
    end

    private

    def pick_direction_point(view, x, y)
      @ip2.pick(view, x, y, @ip)
      return unless @anchor && !@changes.changed?

      face = @anchor[:face]
      return unless face.valid?
      if @ip2.valid?
        delta = @ip2.position - @datum
        return if (delta % face.normal).abs <= PICK_TOLERANCE && FaceTiles.layout_direction([face], delta, @anchor)
      end

      # Seen obliquely, the wall normal and a vertical grid line can coincide
      # on screen. Keep an unconstrained snap only on the same visible surface.
      return unless @request.current?
      model = @request.model
      scope = Array(model.active_path)
      hit = model.raytest(view.pickray(x, y), true)
      return unless hit && hit.last[0...-1] == scope && selected_face_at(hit.last.last, view, x, y) == face

      @surface_ip ||= Sketchup::InputPoint.new
      @surface_ip.pick(view, x, y)
      return unless @surface_ip.valid?
      path = @surface_ip.instance_path.to_a
      return unless path.empty? || path[0...-1] == scope

      @ip2.copy!(@surface_ip) if point_on_face?(face, @surface_ip.position)
    end

    def picked_anchor(view, x, y)
      return unless @ip.respond_to?(:instance_path) && @request.current? && !@changes.changed?

      model = @request.model
      scope = Array(model.active_path)
      ray = view.pickray(x, y)
      inference = @ip.instance_path.to_a
      # A component definition's faces and vertices are shared by its instances.
      return if !inference.empty? && inference[0...-1] != scope

      hit = model.raytest(ray, true)
      if hit
        path = hit.last
        return unless path[0...-1] == scope

        anchor = anchor_for_entity(path.last, ray, view, x, y)
        return anchor if anchor

        # Just outside a silhouette, the cursor may hit a wall behind the snap.
        # A nearer or coincident surface blocks this fallback (SketchUp inches).
        return if ((hit.first - @ip.position) % ray.last) <= PICK_TOLERANCE
      end
      return if inference.empty?

      anchor_for_entity(@ip.vertex || @ip.edge || inference.last, ray, view, x, y)
    end

    def anchor_for_entity(entity, ray, view, x, y)
      face = selected_face_at(entity, view, x, y)
      return face if face.nil? || face == :ambiguous
      return unless face.valid? && point_on_face?(face, @ip.position)

      normal = face.normal
      incidence = normal % ray.last
      return :ambiguous if incidence.abs < 1e-9

      { face: face, normal: incidence < 0 ? normal : FaceTiles.vscale(normal, -1), eye: ray.first }
    end

    def point_on_face?(face, point)
      # InputPoint#face can describe a face behind an unrelated inference.
      case face.classify_point(point)
      when Sketchup::Face::PointInside, Sketchup::Face::PointOnFace,
           Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex
        true
      end
    end

    def selected_face_at(entity, view, x, y)
      return @request.faces.include?(entity) ? entity : nil if entity.is_a?(Sketchup::Face)
      return unless entity.respond_to?(:faces)

      faces = entity.faces & @request.faces
      return faces.first if faces.length <= 1

      helper = view.pick_helper
      helper.do_pick(x, y)
      face = helper.picked_face
      # PickHelper paths begin in active_entities. A nested hit has extra elements.
      return face if faces.include?(face) && helper.count.times.any? { |i| helper.path_at(i) == [face] }

      :ambiguous
    end

    def reset_datum
      return unless @active && !@suspended && @phase == :picking

      @datum = nil
      @anchor = nil
      @surface_ip = nil
      @ip = Sketchup::InputPoint.new
      @ip2 = Sketchup::InputPoint.new
      view = @request.model.active_view
      view.tooltip = ''
      Sketchup.status_text = PICK_DATUM
      view.invalidate
    end

    def after_callback(&block)
      fired = false
      UI.start_timer(TIMER_DELAY, false) do
        next if fired

        fired = true
        begin
          block.call
        rescue StandardError => error
          FaceTiles.dbg(error.full_message)
          complete({ ok: false, msg: error.message })
        end
      end
    end

    def ready_to_plan?
      return false unless @active && !@suspended
      return true if @request.current? && @changes && !@changes.changed?

      complete({ ok: false, msg: '模型或編輯群組已變更，請重新選面和放樣。' })
      false
    end

    def advance
      return unless @phase == :planning && ready_to_plan?

      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIME_SLICE
      while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
        @checked = @plan_steps.next
      end
      Sketchup.status_text = "準備磁磚圖形… 已檢查 #{@checked || 0} 個裁切格（Esc 取消）"
      after_callback { advance }
    rescue StopIteration => finished
      finish_plan(finished.result)
    end

    def finish_plan(plan)
      return complete(plan) unless plan[:ok]

      @phase = :confirming
      confirmed = FaceTiles.confirm_work(plan)
      return unless @phase == :confirming && ready_to_plan?
      return complete({ ok: false, cancelled: true }) unless confirmed

      @phase = :writing
      Sketchup.status_text = "寫入 #{plan[:tiles]} 片磁磚…"
      @plan_steps = nil
      complete(FaceTiles.apply_plan(@request, plan, @changes))
    end

    def cancel
      return unless @active && ![:done, :cancelled, :writing].include?(@phase)

      @phase = :cancelled
      after_callback { complete({ ok: false, cancelled: true }) }
    end

    def release_job
      StudioX4.modeling_tool_active(self, false)
      @plan_steps = nil
      observer = @changes
      @changes = nil
      @request.model.remove_observer(observer) if observer
    end

    def complete(result)
      return unless @active && @phase != :done

      @phase = :done
      release_job
      return unless !@suspended && @request.active_model?

      model = @request.model
      Sketchup.status_text = result[:cancelled] ? '已取消面磁磚分割' : ''
      model.select_tool(nil)
      FaceTiles.report_result(result, model)
    end
  end
end
end
