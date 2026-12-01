# © 2026 StudioX4 乘四建築師事務所
require 'json'

module StudioX4
  module ModelingUpdatesV1
    module Panel
      HTML = <<~'HTML'.freeze
        <!doctype html>
        <html lang="zh-Hant">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
          <title>StudioX4 外掛更新</title>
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
            .versions, .phase, .release-notes { font-size: 13px; color: var(--muted); }
            .versions span { overflow-wrap: anywhere; }
            .outcome { display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 8px; }
            .phase { white-space: nowrap; }
            [data-phase="available"] .phase, [data-phase="installed"] .phase { color: var(--notice-text); }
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
            button[aria-disabled="true"] { opacity: 0.58; cursor: default; }
            button:focus, summary:focus, h2:focus { outline: 2px solid var(--focus); outline-offset: 2px; }
            .row-message { color: var(--muted); margin-top: 5px; white-space: pre-wrap; overflow-wrap: anywhere; }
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
              <h1>外掛更新</h1>
              <button type="button" id="check-updates" aria-disabled="true">檢查更新</button>
            </header>
            <p id="status" role="status" aria-atomic="true">正在載入外掛清單…</p>
            <p id="panel-error" class="error" role="alert" hidden></p>
            <p id="restart-notice" class="notice" role="status" hidden>更新已安裝。請先儲存模型，再重開 SketchUp 以載入新版。</p>
            <section id="updates" aria-label="已載入的 StudioX4 外掛" hidden></section>
          </main>
          <script>
            (function () {
              'use strict';

              const phaseText = new Map([
                ['idle', '尚未檢查'], ['checking', '檢查中'], ['current', '已是最新版'],
                ['available', '可更新'], ['downloading', '下載中'], ['installing', '安裝中'],
                ['installed', '已安裝，待重開'], ['error', '未完成']
              ]);
              const rows = new Map();
              const list = document.getElementById('updates');
              const checkButton = document.getElementById('check-updates');
              const status = document.getElementById('status');
              const error = document.getElementById('panel-error');
              const restart = document.getElementById('restart-notice');
              let snapshot = null;
              let pending = null;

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
                return !snapshot || Boolean(pending || snapshot.checking || snapshot.installing);
              }

              function enabled(button, on) {
                button.setAttribute('aria-disabled', on ? 'false' : 'true');
              }

              function controls() {
                const busy = locked();
                enabled(checkButton, !busy);
                list.setAttribute('aria-busy', busy ? 'true' : 'false');
                rows.forEach(function (row) {
                  enabled(row.update, !busy && row.article.dataset.phase === 'available');
                });
              }

              function request(action, product) {
                if (locked()) return;
                pending = action;
                setError('');
                controls();
                text(status, product ? '正在處理更新…' : '正在檢查更新…');
                try {
                  if (product) window.sketchup[action](product);
                  else window.sketchup[action]();
                } catch (_error) {
                  pending = null;
                  controls();
                  text(status, '更新操作未完成。');
                  setError('無法連線至 SketchUp。請關閉此視窗後重開。');
                }
              }

              function makeRow(id) {
                const article = element('article', 'extension');
                article.dataset.productRow = id;
                const head = element('div', 'extension-head');
                const identity = element('div', 'identity');
                const name = element('h2');
                name.tabIndex = -1;
                const versions = element('div', 'versions');
                const installed = element('span');
                const latest = element('span');
                versions.append(installed, latest);
                identity.append(name, versions);

                const outcome = element('div', 'outcome');
                const phase = element('span', 'phase');
                const update = element('button', 'update', '立即更新');
                update.type = 'button';
                update.dataset.product = id;
                update.addEventListener('click', function () {
                  if (update.getAttribute('aria-disabled') !== 'true' && !update.hidden) request('install_update', id);
                });
                outcome.append(phase, update);
                head.append(identity, outcome);

                const message = element('p', 'row-message');
                const details = element('details');
                const notes = element('div', 'release-notes');
                details.append(element('summary', '', '發行說明'), notes);
                article.append(head, message, details);
                return { article, name, installed, latest, phase, update, message, details, notes };
              }

              function version(value) {
                const present = String(value || '').trim();
                return present && (/^v/i.test(present) ? present : 'v' + present);
              }

              function updateRow(view, row) {
                const phase = phaseText.has(row.phase) ? row.phase : 'idle';
                const name = String(row.name || row.id);
                const latest = version(row.version);
                const inProgress = phase === 'downloading' || phase === 'installing';
                view.article.dataset.phase = phase;
                text(view.name, name);
                text(view.installed, '已載入 ' + version(row.installed));
                text(view.latest, latest ? '新版 ' + latest : '');
                view.latest.hidden = !latest || phase === 'current' || phase === 'idle';
                text(view.phase, phaseText.get(phase));
                view.update.hidden = phase !== 'available' && !inProgress;
                text(view.update, inProgress ? phaseText.get(phase) + '…' : '立即更新');
                view.update.setAttribute('aria-label', (inProgress ? phaseText.get(phase) : '立即更新') + ' ' + name);
                const message = String(row.message || '').trim();
                text(view.message, message);
                const repeatsVersion = phase === 'available' && message === '可更新至 ' + latest + '。';
                view.message.hidden = !message || phase === 'current' || phase === 'installed' || repeatsVersion;
                const notes = String(row.notes || '').trim();
                text(view.notes, notes);
                view.details.hidden = !notes || (phase !== 'available' && phase !== 'installed' && !inProgress);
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
                const seen = new Set();
                let index = 0;
                let available = 0;
                let hasError = false;
                let installed = false;

                data.rows.forEach(function (row) {
                  if (!row || row.id == null || row.installed == null || row.installed === '') return;
                  const id = String(row.id);
                  if (seen.has(id)) return;
                  seen.add(id);
                  if (!rows.has(id)) rows.set(id, makeRow(id));
                  const view = rows.get(id);
                  updateRow(view, row);
                  if (list.children[index] !== view.article) list.insertBefore(view.article, list.children[index] || null);
                  index += 1;
                  available += row.phase === 'available' ? 1 : 0;
                  hasError = hasError || row.phase === 'error';
                  installed = installed || row.phase === 'installed';
                });
                rows.forEach(function (view, id) {
                  if (seen.has(id)) return;
                  view.article.remove();
                  rows.delete(id);
                });
                list.hidden = seen.size === 0;
                restart.hidden = !(installed || data.restart_required);
                setError(String(data.panel_error || ''));
                controls();

                let message = '按「檢查更新」查看可用版本。';
                if (data.checking) message = '正在檢查更新…';
                else if (data.installing) message = '正在處理更新…';
                else if (data.panel_error) message = '更新操作未完成。';
                else if (!seen.size) message = '目前沒有已載入的 StudioX4 建模外掛。';
                else if (available) message = '有 ' + available + ' 款外掛可更新。';
                else if (hasError) message = '部分操作未完成，可再檢查更新。';
                else if (installed || data.restart_required) message = '已安裝更新。';
                else if (Array.from(rows.values()).every(function (row) { return row.article.dataset.phase === 'current'; }))
                  message = '已載入的外掛皆為最新版。';
                text(status, message);
                restoreFocus(focused, focusedRow && focusedRow.dataset.productRow);
              }

              window.X4ModelingUpdates = {
                receive: function (payload) {
                  pending = null;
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
              if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready, { once: true });
              else ready();
            })();
          </script>
        </body>
        </html>
      HTML

      class << self
        attr_reader :dialog

        def show
          if @dialog && @dialog.visible?
            @dialog.bring_to_front
            return @dialog
          end

          dialog = UI::HtmlDialog.new(dialog_title: 'StudioX4 外掛更新',
                                      preferences_key: 'StudioX4.ModelingUpdates.v1',
                                      style: UI::HtmlDialog::STYLE_DIALOG,
                                      width: 610, height: 480, min_width: 365, min_height: 310,
                                      resizable: true, scrollable: true)
          @dialog = dialog
          dialog.set_html(HTML)
          dialog.add_action_callback('update_panel_ready') { |_context| ready(dialog) }
          dialog.add_action_callback('check_updates') do |_context|
            perform(dialog, '無法檢查更新') { service.check }
          end
          dialog.add_action_callback('install_update') do |_context, id|
            perform(dialog, '無法安裝更新') { service.install(id) } if id.is_a?(String) && !id.empty?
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

        def service
          @service ||= Service.new(installed: -> { StudioX4.modeling_update_versions },
                                   busy: -> { StudioX4.modeling_update_busy? },
                                   publish: ->(state = nil) { publish(state) })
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

        def publish(state = nil)
          dialog = @ready_dialog
          return unless dialog && active?(dialog)

          state = service.state unless state.is_a?(Hash)
          @restart_required ||= Array(state[:rows] || state['rows']).any? do |row|
            (row[:phase] || row['phase']).to_s == 'installed'
          end
          send_state(dialog, state.merge(panel_error: @panel_error, restart_required: !!@restart_required))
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
