# © 2026 StudioX4 乘四建築師事務所
require 'json'

module StudioX4
  module ExtensionCatalogV4
    module Panel
      product_labels = PRODUCTS.map do |id, product|
        [id, [product.fetch(:name), product.fetch(:purpose)]]
      end
      HTML = <<~'HTML'.sub('__CATALOG_PRODUCTS__') { JSON.generate(product_labels) }.freeze unless const_defined?(:HTML, false)
        <!doctype html>
        <html lang="zh-Hant">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
          <title>StudioX4 Plugins</title>
          <style>
            :root {
              color-scheme: light dark;
              --page: #f3f5f6;
              --surface: #ffffff;
              --text: #18262f;
              --muted: #475766;
              --line: #d5dce1;
              --accent: #0b6263;
              --accent-hover: #084d4e;
              --accent-text: #ffffff;
              --notice: #e4f3ee;
              --notice-text: #175548;
              --error: #96382d;
              --error-bg: #fbeeea;
              --focus: #176ac0;
            }
            @media (prefers-color-scheme: dark) {
              :root {
                --page: #1b232a;
                --surface: #242f38;
                --text: #edf2f5;
                --muted: #bdcad3;
                --line: #485660;
                --accent: #82d6ce;
                --accent-hover: #a5e9e2;
                --accent-text: #123330;
                --notice: #203f3b;
                --notice-text: #bbf0e5;
                --error: #ffb4a5;
                --error-bg: #482e2a;
                --focus: #a2cfff;
              }
            }
            *, *::before, *::after { box-sizing: border-box; }
            [hidden] { display: none !important; }
            body {
              margin: 0;
              color: var(--text);
              background: var(--page);
              font: 14px/1.5 system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang TC", "Microsoft JhengHei", sans-serif;
            }
            .page { max-width: 720px; padding: 20px 24px 24px; margin: 0 auto; }
            header { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
            h1 { margin: 0; font-size: 20px; font-weight: 680; }
            h2 { margin: 0; font-size: 15px; font-weight: 650; overflow-wrap: anywhere; }
            p { margin: 0; }
            #status { color: var(--muted); margin: 9px 0 14px; min-height: 21px; }
            #updates {
              overflow: hidden;
              border: 1px solid var(--line);
              border-radius: 9px;
              background: var(--surface);
            }
            .extension { padding: 13px 15px; }
            .extension + .extension { border-top: 1px solid var(--line); }
            .extension-head { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
            .identity { min-width: 0; }
            .versions { display: flex; flex-wrap: wrap; column-gap: 12px; margin-top: 2px; }
            .versions, .phase, .description, .release-notes { font-size: 13px; color: var(--muted); }
            .versions span { overflow-wrap: anywhere; }
            .outcome { display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 8px; }
            .phase { white-space: nowrap; }
            [data-phase="available"] .phase, [data-phase="installable"] .phase,
            [data-phase="installed"] .phase { color: var(--notice-text); }
            [data-phase="error"] .phase, [data-phase="error"] .row-message { color: var(--error); }
            button {
              flex: none;
              border: 1px solid var(--line);
              border-radius: 6px;
              min-height: 34px;
              padding: 5px 12px;
              color: var(--text);
              background: var(--surface);
              font: inherit;
              white-space: nowrap;
              cursor: pointer;
            }
            button:hover:not([aria-disabled="true"]) { border-color: var(--accent); }
            .update { color: var(--accent-text); background: var(--accent); border-color: var(--accent); }
            .update:hover:not([aria-disabled="true"]) { background: var(--accent-hover); }
            .launches { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 8px; }
            .launch { color: var(--accent); white-space: normal; max-width: 100%; overflow-wrap: anywhere; }
            button[aria-disabled="true"] { opacity: 0.58; cursor: default; }
            button:focus, summary:focus, h2:focus { outline: 2px solid var(--focus); outline-offset: 2px; }
            .description, .row-message, .launch-status { margin-top: 5px; overflow-wrap: anywhere; }
            .row-message { color: var(--muted); white-space: pre-wrap; }
            .launch-status { color: var(--muted); font-size: 13px; }
            details { margin-top: 7px; }
            summary { width: fit-content; color: var(--muted); cursor: pointer; font-size: 13px; border-radius: 2px; }
            .release-notes { margin-top: 5px; white-space: pre-wrap; overflow-wrap: anywhere; }
            .notice, .error { padding: 10px 12px; border-radius: 6px; margin: 10px 0; }
            .notice { background: var(--notice); color: var(--notice-text); }
            .error { background: var(--error-bg); color: var(--error); white-space: pre-wrap; overflow-wrap: anywhere; }
            @media (max-width: 445px) {
              .page { padding: 16px; }
              .extension { padding: 12px; }
              .extension-head { align-items: flex-start; }
              .outcome { flex-direction: column-reverse; align-items: flex-end; }
            }
          </style>
        </head>
        <body>
          <main class="page">
            <header>
              <h1>StudioX4 Plugins</h1>
              <button type="button" id="check-updates" aria-disabled="true">檢查更新</button>
            </header>
            <p id="status" role="status" aria-atomic="true">正在載入外掛清單…</p>
            <p id="panel-error" class="error" role="alert" hidden></p>
            <p id="restart-notice" class="notice" role="status" hidden>安裝已完成。請先儲存模型，再重開 SketchUp 以載入外掛。</p>
            <section id="updates" aria-label="StudioX4 Plugins" hidden></section>
          </main>
          <script>
            (function () {
              'use strict';

              const phaseText = new Map([
                ['idle', '尚未檢查'], ['checking', '檢查中'], ['current', '已是最新版'],
                ['installable', '可安裝'], ['available', '可更新'], ['downloading', '下載中'], ['installing', '安裝中'],
                ['installed', '已安裝，待重開'], ['error', '未完成']
              ]);
              const presenceText = new Map([
                ['loaded', '已載入'], ['missing', '未安裝'], ['disabled', '已停用'],
                ['unloaded', '尚未載入'], ['unknown', '無法判讀']
              ]);
              const products = new Map(__CATALOG_PRODUCTS__);
              const rows = new Map();
              const list = document.getElementById('updates');
              const checkButton = document.getElementById('check-updates');
              const status = document.getElementById('status');
              const error = document.getElementById('panel-error');
              const restart = document.getElementById('restart-notice');
              let snapshot = null;
              let pending = null;
              let launching = false;

              function element(tag, className, value) {
                const node = document.createElement(tag);
                if (className) node.className = className;
                if (value) node.textContent = value;
                return node;
              }

              function text(node, value) {
                if (node.textContent !== value) node.textContent = value;
              }

              function setError(message) {
                text(error, message);
                error.hidden = !message;
              }

              function locked() {
                return !snapshot || Boolean(pending || launching || snapshot.checking || snapshot.installing);
              }

              function launchLocked() {
                return !snapshot || launching || pending === 'install_update' || Boolean(snapshot.installing);
              }

              function enabled(button, on) {
                button.setAttribute('aria-disabled', on ? 'false' : 'true');
              }

              function controls() {
                const busy = locked();
                const launchesBusy = launchLocked();
                enabled(checkButton, !busy);
                list.setAttribute('aria-busy', launchesBusy ? 'true' : 'false');
                rows.forEach(function (row) {
                  enabled(row.update, !busy && Boolean(row.update.dataset.intent));
                  row.launchButtons.forEach(function (button) {
                    enabled(button, !launchesBusy && !button.hidden);
                  });
                });
              }

              function launch(id, action) {
                if (launchLocked()) return;
                launching = true;
                setError('');
                controls();
                text(status, '正在啟動外掛…');
                try {
                  window.sketchup.launch_plugin(id, action);
                } catch (_error) {
                  launching = false;
                  controls();
                  text(status, '外掛未能啟動。');
                  setError('無法連線至 SketchUp。請關閉此視窗後重開。');
                }
              }

              function request(action, product, intent) {
                if (locked()) return;
                pending = action;
                setError('');
                controls();
                if (product) text(status, intent === 'install' ? '正在處理安裝…' : '正在處理更新…');
                else text(status, '正在檢查外掛版本…');
                try {
                  if (product) window.sketchup[action](product, intent);
                  else window.sketchup[action]();
                } catch (_error) {
                  pending = null;
                  controls();
                  text(status, '外掛操作未完成。');
                  setError('無法連線至 SketchUp。請關閉此視窗後重開。');
                }
              }

              function makeRow(id) {
                const article = element('article', 'extension');
                article.dataset.productRow = id;
                const head = element('div', 'extension-head');
                const identity = element('div', 'identity');
                const name = element('h2');
                name.id = 'title-' + id;
                name.tabIndex = -1;
                article.setAttribute('aria-labelledby', name.id);
                const versions = element('div', 'versions');
                const installed = element('span');
                installed.id = 'presence-' + id;
                const latest = element('span');
                versions.append(installed, latest);
                identity.append(name, versions);

                const outcome = element('div', 'outcome');
                const phase = element('span', 'phase');
                const update = element('button', 'update');
                update.type = 'button';
                update.dataset.product = id;
                update.setAttribute('aria-describedby', installed.id);
                update.addEventListener('click', function () {
                  const intent = update.dataset.intent;
                  if (intent && update.getAttribute('aria-disabled') !== 'true' && !update.hidden) {
                    request('install_update', id, intent);
                  }
                });
                outcome.append(phase, update);
                head.append(identity, outcome);

                const description = element('p', 'description');
                const message = element('p', 'row-message');
                const launches = element('div', 'launches');
                const launchStatus = element('p', 'launch-status', '此版本可從既有的選單或工具列啟動。');
                const launchButtons = new Map();
                const details = element('details');
                const notes = element('div', 'release-notes');
                details.append(element('summary', '', '發行說明'), notes);
                article.append(head, description, launches, launchStatus, message, details);
                return { article, name, installed, latest, phase, update, description, message, details, notes,
                         launches, launchStatus, launchButtons };
              }

              function updateActions(view, actions, launchable) {
                const visible = new Set();
                if (launchable && Array.isArray(actions)) actions.forEach(function (choice) {
                  if (!Array.isArray(choice)) return;
                  const [id, label] = choice;
                  if (typeof id !== 'string' || typeof label !== 'string' || visible.has(id)) return;
                  let button = view.launchButtons.get(id);
                  if (!button) {
                    button = element('button', 'launch');
                    button.type = 'button';
                    button.setAttribute('aria-describedby', view.installed.id);
                    button.addEventListener('click', function () {
                      if (!button.hidden && button.getAttribute('aria-disabled') !== 'true') {
                        launch(view.article.dataset.productRow, id);
                      }
                    });
                    view.launchButtons.set(id, button);
                    view.launches.append(button);
                  }
                  text(button, label);
                  visible.add(id);
                });
                view.launchButtons.forEach(function (button, id) { button.hidden = !visible.has(id); });
                view.launches.hidden = visible.size === 0;
                view.launchStatus.hidden = !launchable || visible.size > 0;
              }

              function version(value) {
                const present = String(value || '').trim();
                return present && (/^v/i.test(present) ? present : 'v' + present);
              }

              function updateRow(view, row, product) {
                const phase = phaseText.has(row.phase) ? row.phase : 'idle';
                const presence = presenceText.has(row.presence) ? row.presence : 'unknown';
                const name = String(row.name || product[0]);
                const current = version(row.installed);
                const latest = version(row.version);
                const installed = phase === 'installed';
                const canAct = presence === 'loaded' || presence === 'missing';
                const inProgress = canAct && (phase === 'downloading' || phase === 'installing');
                let intent = '';
                if (presence === 'missing' && phase === 'installable') intent = 'install';
                if (presence === 'loaded' && phase === 'available') intent = 'update';
                view.article.dataset.phase = phase;
                view.article.dataset.presence = presence;
                text(view.name, name);
                const installedOnly = installed && presence !== 'loaded';
                const baseLabel = installedOnly ? '已安裝' : presenceText.get(presence);
                const baseVersion = installedOnly ? (latest || current) : current;
                text(view.installed, baseLabel + (baseVersion ? ' ' + baseVersion : ''));
                const nextLabel = installed ? '已安裝' : (presence === 'missing' ? '版本' : '新版');
                text(view.latest, latest ? nextLabel + ' ' + latest : '');
                view.latest.hidden = !latest || installedOnly || (installed && current === latest) ||
                                     (!installed && (!canAct || phase === 'current' || phase === 'idle'));
                text(view.phase, phaseText.get(phase));
                view.phase.hidden = !installed && phase !== 'error' &&
                                    (!canAct || (phase === 'installable' || phase === 'available') && !intent);
                view.update.hidden = !intent && !inProgress;
                if (intent) view.update.dataset.intent = intent;
                else delete view.update.dataset.intent;
                const label = inProgress ? phaseText.get(phase) + '…' : (intent === 'install' ? '安裝' : '立即更新');
                text(view.update, label);
                view.update.setAttribute('aria-label', label + ' ' + name);
                text(view.description, product[1]);
                updateActions(view, row.actions, presence === 'loaded' && !installed && !inProgress);
                const message = String(row.message || '').trim();
                text(view.message, message);
                const repeatsVersion = (phase === 'available' && message === '可更新至 ' + latest + '。') ||
                                       (phase === 'installable' && message === '可安裝 ' + latest + '。');
                view.message.hidden = !message || phase === 'current' || installed || repeatsVersion;
                const notes = String(row.notes || '').trim();
                text(view.notes, notes);
                view.details.hidden = !notes || (!intent && !installed && !inProgress);
                return intent;
              }

              function restoreFocus(focused, rowId) {
                if (!focused || focused === document.body) return;
                if (document.contains(focused) && !focused.closest('[hidden]')) {
                  if (document.activeElement !== focused) focused.focus({ preventScroll: true });
                  return;
                }
                const row = rows.get(rowId);
                (row ? row.name : checkButton).focus({ preventScroll: true });
              }

              function render(data) {
                const focused = document.activeElement;
                const focusedRow = focused && focused.closest('[data-product-row]');
                const found = new Map();
                let installable = 0;
                let updatable = 0;
                let hasError = false;
                let installed = false;

                data.rows.forEach(function (row) {
                  if (!row || row.id == null) return;
                  const id = String(row.id);
                  if (products.has(id) && !found.has(id)) found.set(id, row);
                });
                products.forEach(function (product, id) {
                  let view = rows.get(id);
                  if (!view) {
                    view = makeRow(id);
                    rows.set(id, view);
                    list.append(view.article);
                  }
                  const row = found.get(id) || {};
                  const choice = updateRow(view, row, product);
                  if (choice === 'install') installable += 1;
                  if (choice === 'update') updatable += 1;
                  hasError = hasError || row.phase === 'error';
                  installed = installed || row.phase === 'installed';
                });
                list.hidden = false;
                const restartRequired = installed || data.restart_required;
                restart.hidden = !restartRequired;
                setError(String(data.panel_error || ''));
                controls();

                const actions = [];
                if (installable) actions.push(installable + ' 款可安裝');
                if (updatable) actions.push(updatable + ' 款可更新');
                let message = '按「檢查更新」查看可用版本。';
                if (data.checking) message = '正在檢查外掛版本…';
                else if (data.installing) message = '正在處理安裝…';
                else if (data.panel_error) message = '外掛操作未完成。';
                else if (actions.length || restartRequired || hasError) {
                  const summary = [];
                  if (actions.length) summary.push(actions.join('，') + '。');
                  if (restartRequired) summary.push('已安裝，待重開。');
                  if (hasError) summary.push('部分操作未完成，可再檢查更新。');
                  message = summary.join('');
                } else if (Array.from(rows.values()).every(function (row) {
                  return row.article.dataset.phase === 'current' && row.article.dataset.presence === 'loaded';
                })) message = '已載入的外掛皆為最新版。';
                text(status, message);
                restoreFocus(focused, focusedRow && focusedRow.dataset.productRow);
              }

              window.X4ModelingUpdates = {
                receive: function (payload) {
                  pending = null;
                  launching = false;
                  try {
                    const data = JSON.parse(payload);
                    if (!data || !Array.isArray(data.rows)) throw new Error('invalid state');
                    snapshot = data;
                    render(data);
                  } catch (_error) {
                    controls();
                    setError('無法讀取更新狀態。請關閉此視窗後重開。');
                  }
                }
              };

              checkButton.addEventListener('click', function () {
                if (checkButton.getAttribute('aria-disabled') !== 'true') request('check_updates');
              });
              let attempts = 0;
              function ready() {
                if (window.sketchup && typeof window.sketchup.update_panel_ready === 'function') {
                  window.sketchup.update_panel_ready();
                } else if (++attempts < 20) {
                  window.setTimeout(ready, 100);
                } else {
                  text(status, '無法載入外掛清單。');
                  setError('無法連線至 SketchUp。請關閉此視窗後重開。');
                }
              }
              render({ rows: [] });
              text(status, '正在載入外掛清單…');
              if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready, { once: true });
              else ready();
            })();
          </script>
        </body>
        </html>
      HTML

      class << self
        attr_reader :dialog

        def install_locked?(id)
          !!(@service && @service.install_locked?(id))
        end

        def show
          legacy_dialog = take_over_legacy_dialog
          return legacy_dialog if legacy_dialog

          if @dialog && @dialog.visible?
            @dialog.bring_to_front
            return @dialog
          end

          dialog = UI::HtmlDialog.new(dialog_title: 'StudioX4 Plugins',
                                      preferences_key: 'StudioX4.ModelingUpdates.v1',
                                      style: UI::HtmlDialog::STYLE_DIALOG,
                                      width: 610, height: 520, min_width: 365, min_height: 310,
                                      resizable: true, scrollable: true)
          @dialog = dialog
          dialog.set_html(HTML)
          dialog.add_action_callback('update_panel_ready') { |_context| ready(dialog) }
          dialog.add_action_callback('check_updates') do |_context|
            perform(dialog, '無法檢查更新') { service.check }
          end
          dialog.add_action_callback('install_update') do |_context, id, intent|
            next unless id.is_a?(String) && PRODUCTS.key?(id) && %w[install update].include?(intent)

            failure = intent == 'install' ? '無法安裝外掛' : '無法更新外掛'
            perform(dialog, failure) { service.install(id, intent) unless StudioX4.plugins_install_locked?(id) }
          end
          dialog.add_action_callback('launch_plugin') do |_context, id, action_id|
            launch_plugin(dialog, id, action_id)
          end
          dialog.set_on_closed do
            if @dialog.equal?(dialog)
              @ready_dialog = nil
              @dialog = nil
            end
          end
          dialog.show
          dialog
        end

        private

        def take_over_legacy_dialog
          StudioX4.legacy_plugins_panels.each do |panel|
            dialog = panel.dialog
            next unless dialog&.visible?
            if legacy_installing?(panel)
              dialog.bring_to_front
              return dialog
            end
            dialog.close
          end
          nil
        end

        def legacy_installing?(panel)
          legacy_service = panel.instance_variable_get(:@service)
          legacy_service && legacy_service.state[:installing]
        end

        def service
          @service ||= Service.new(inventory: -> { Inventory.read },
                                   busy: -> { installation_blocked? },
                                   publish: ->(state = nil) { publish(state) })
        end

        def installation_blocked?
          StudioX4.catalog_busy? || StudioX4.legacy_plugins_panels.any? { |panel| legacy_installing?(panel) }
        end

        def active?(dialog)
          @dialog.equal?(dialog) && dialog.visible?
        end

        def ready(dialog)
          return unless active?(dialog)

          @ready_dialog = dialog
          publish
          return if @checked_on_open

          @checked_on_open = true
          perform(dialog, '無法檢查更新') { service.check }
        end

        def perform(dialog, failure)
          return unless @ready_dialog.equal?(dialog) && active?(dialog)

          @panel_error = nil
          publish(yield)
        rescue StandardError => error
          @panel_error = "#{failure}。#{error.message}"
          publish
        end

        def launch_plugin(dialog, id, action_id)
          return unless @ready_dialog.equal?(dialog) && active?(dialog)
          return unless id.is_a?(String) && PRODUCTS.key?(id) && action_id.is_a?(String)

          action = StudioX4.plugin_action(id, action_id)
          return unless action

          state = service.state
          row = state[:rows].find { |entry| entry[:id] == id }
          if state[:installing] || StudioX4.plugins_install_locked?(id) || !launchable?(row)
            publish(state)
            return
          end

          dialog.close
          action.call
        rescue StandardError, LoadError => error
          UI.messagebox("無法啟動外掛。#{error.message}")
        end

        def launchable?(row)
          row && row[:presence] == 'loaded' && !%w[downloading installing installed].include?(row[:phase])
        end

        def panel_row(row)
          id = row.fetch(:id)
          if !%w[installing installed].include?(row[:phase]) && StudioX4.plugins_install_locked?(id)
            row = row.merge(phase: 'installed')
          end
          row.merge(actions: launchable?(row) ? StudioX4.plugin_actions_for(id) : [])
        end

        def publish(state = nil)
          dialog = @ready_dialog
          return unless dialog && active?(dialog)

          state = service.state unless state.is_a?(Hash)
          rows = state.fetch(:rows).map { |row| panel_row(row) }
          @restart_required ||= rows.any? { |row| row[:phase] == 'installed' }
          send_state(dialog, state.merge(rows: rows, panel_error: @panel_error, restart_required: !!@restart_required))
        rescue StandardError => error
          send_state(dialog, rows: [], checking: false, installing: nil,
                             panel_error: "無法顯示更新狀態。#{error.message}")
        end

        def send_state(dialog, data)
          # Parse double-encoded JSON in JavaScript so release data never becomes source code.
          encoded = JSON.generate(JSON.generate(data, ascii_only: true), ascii_only: true)
          dialog.execute_script("window.X4ModelingUpdates.receive(#{encoded});")
        rescue StandardError
          @ready_dialog = nil if @ready_dialog.equal?(dialog)
        end
      end
    end
  end
end
