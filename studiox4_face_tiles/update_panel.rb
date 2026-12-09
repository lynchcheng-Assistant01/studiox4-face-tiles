# © 2026 StudioX4 乘四建築師事務所
require 'json'

module StudioX4
  module ExtensionConsole
    module Panel
      HTML = <<~'HTML'.freeze unless const_defined?(:HTML, false)
        <!doctype html>
        <html lang="zh-Hant">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
          <title>StudioX4 主控台 Console</title>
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
            html { scroll-padding-top: 120px; }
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
            #batch-bar { position: sticky; top: 0; z-index: 1; background: var(--page); }
            #batch-actions { display: flex; flex-wrap: wrap; gap: 8px; padding: 4px 0 10px; }
            #batch-status { color: var(--muted); padding: 4px 0 6px; }
            #updates {
              overflow: hidden;
              border: 1px solid var(--line);
              border-radius: 9px;
              background: var(--surface);
            }
            .extension { padding: 13px 15px; }
            .extension + .extension { border-top: 1px solid var(--line); }
            .extension-head { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
            .identity { flex: 1; min-width: 0; }
            .select-product { flex: none; width: 17px; height: 17px; margin: 0; accent-color: var(--accent); }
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
            button:focus, input:focus, summary:focus, [tabindex="-1"]:focus { outline: 2px solid var(--focus); outline-offset: 2px; }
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
              <h1 id="console-title" tabindex="-1">StudioX4 主控台 Console</h1>
              <button type="button" id="check-updates" aria-disabled="true">檢查更新</button>
            </header>
            <p id="status" role="status" aria-atomic="true">正在載入外掛清單…</p>
            <p id="panel-error" class="error" role="alert" hidden></p>
            <div id="batch-bar">
              <p id="batch-status" role="status" aria-atomic="true" tabindex="-1" hidden></p>
              <div id="batch-actions" hidden>
                <button type="button" id="select-all" disabled>全選未安裝</button>
                <button type="button" id="install-selected" class="update" disabled>安裝所選 0 款</button>
                <button type="button" id="resume-install" class="update" hidden>繼續安裝</button>
                <button type="button" id="retry-failed" class="update" hidden>重試失敗項目</button>
              </div>
              <p id="restart-notice" class="notice" role="status" hidden>安裝成功的外掛已待重開。請先儲存模型，再重開一次 SketchUp。</p>
            </div>
            <section id="updates" aria-labelledby="console-title" hidden></section>
          </main>
          <script>
            (function () {
              'use strict';

              const phaseText = new Map([
                ['idle', '尚未檢查'], ['checking', '檢查中'], ['current', '已安裝'], ['queued', '排隊中'],
                ['installable', '可安裝'], ['available', '可更新'], ['downloading', '下載中'], ['installing', '安裝中'],
                ['installed', '已安裝，待重開'], ['error', '未完成'], ['incompatible', '不相容']
              ]);
              const presenceText = new Map([
                ['loaded', '已載入'], ['missing', '未安裝'], ['disabled', '已停用'],
                ['unloaded', '尚未載入'], ['unknown', '無法判讀']
              ]);
              const rows = new Map();
              const selected = new Set();
              const idleBatch = { phase: 'idle', pending: [], installed: [], failed: [] };
              const list = document.getElementById('updates');
              const checkButton = document.getElementById('check-updates');
              const status = document.getElementById('status');
              const error = document.getElementById('panel-error');
              const restart = document.getElementById('restart-notice');
              const batchActions = document.getElementById('batch-actions');
              const batchStatus = document.getElementById('batch-status');
              const toggle = document.getElementById('select-all');
              const submit = document.getElementById('install-selected');
              const resume = document.getElementById('resume-install');
              const retry = document.getElementById('retry-failed');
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

              function batchActive(batch) {
                return batch.phase === 'running' || batch.phase === 'paused';
              }

              function launchLocked() {
                return !snapshot || launching || Boolean(pending && pending !== 'console_check_updates') ||
                       Boolean(snapshot.installing) || snapshot.batch.phase === 'running';
              }

              function enabled(button, on) {
                button.setAttribute('aria-disabled', on ? 'false' : 'true');
              }

              function controls() {
                const busy = locked();
                const launchesBusy = launchLocked();
                const warehouse = !snapshot || Boolean(snapshot.warehouse);
                const batch = snapshot ? snapshot.batch : idleBatch;
                const activeBatch = batchActive(batch);
                const installBusy = busy || warehouse || activeBatch;
                checkButton.hidden = Boolean(snapshot && snapshot.warehouse);
                enabled(checkButton, !installBusy);
                list.setAttribute('aria-busy', launchesBusy ? 'true' : 'false');
                rows.forEach(function (row) {
                  row.checkbox.disabled = installBusy;
                  row.checkbox.checked = selected.has(row.checkbox.value);
                  enabled(row.update, !installBusy && Boolean(row.update.dataset.intent));
                  row.launchButtons.forEach(function (button) {
                    enabled(button, !launchesBusy && !button.hidden);
                  });
                });

                const choices = selectableIds();
                const hasChoices = choices.length > 0;
                batchActions.hidden = warehouse || batch.phase === 'running';
                toggle.hidden = activeBatch;
                submit.hidden = activeBatch;
                resume.hidden = batch.phase !== 'paused';
                retry.hidden = batch.phase !== 'finished' || !batch.failed.length;
                toggle.disabled = !hasChoices;
                submit.disabled = selected.size === 0;
                enabled(toggle, !installBusy && hasChoices);
                enabled(submit, !installBusy && selected.size > 0);
                enabled(resume, !busy && !warehouse);
                enabled(retry, !busy && !warehouse);
                text(toggle, allSelected(choices) ? '取消全選' : '全選未安裝');
                text(submit, '安裝所選 ' + selected.size + ' 款');
              }

              function selectableIds() {
                return Array.from(list.querySelectorAll('input.select-product:not([hidden])'), function (checkbox) {
                  return checkbox.value;
                });
              }

              function allSelected(ids) {
                return ids.length > 0 && ids.every(function (id) { return selected.has(id); });
              }

              function launch(id, action) {
                if (launchLocked()) return;
                launching = true;
                setError('');
                controls();
                text(status, '正在啟動外掛…');
                try {
                  window.sketchup.console_launch_plugin(id, action);
                } catch (_error) {
                  launching = false;
                  controls();
                  text(status, '外掛未能啟動。');
                  setError('無法連線至 SketchUp。請關閉此視窗後重開。');
                }
              }

              function request(action, message, ...args) {
                if (locked()) return;
                const focused = document.activeElement;
                pending = action;
                setError('');
                controls();
                text(status, message);
                try {
                  window.sketchup[action](...args);
                } catch (_error) {
                  pending = null;
                  controls();
                  text(status, '外掛操作未完成。');
                  setError('無法連線至 SketchUp。請關閉此視窗後重開。');
                }
                const focusedRow = focused && focused.closest('[data-product-row]');
                restoreFocus(focused, focusedRow && focusedRow.dataset.productRow);
              }

              function makeRow(id) {
                const article = element('article', 'extension');
                article.dataset.productRow = id;
                const head = element('div', 'extension-head');
                const checkbox = element('input', 'select-product');
                checkbox.type = 'checkbox';
                checkbox.value = id;
                checkbox.addEventListener('change', function () {
                  if (checkbox.checked) selected.add(id);
                  else selected.delete(id);
                  controls();
                });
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
                    const message = intent === 'install' ? '正在處理安裝…' : '正在處理更新…';
                    request('console_install_update', message, id, intent);
                  }
                });
                outcome.append(phase, update);
                head.append(checkbox, identity, outcome);

                const description = element('p', 'description');
                const message = element('p', 'row-message');
                const launches = element('div', 'launches');
                const launchStatus = element('p', 'launch-status', '此版本可從既有的選單或工具列啟動。');
                const launchButtons = new Map();
                const details = element('details');
                const notes = element('div', 'release-notes');
                details.append(element('summary', '', '發行說明'), notes);
                article.append(head, description, launches, launchStatus, message, details);
                return { article, checkbox, name, installed, latest, phase, update, description, message, details, notes,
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

              function updateRow(view, row, queued, warehouse) {
                const phase = phaseText.has(row.phase) ? row.phase : 'idle';
                const presence = presenceText.has(row.presence) ? row.presence : 'unknown';
                const name = String(row.name || row.id);
                const current = version(row.installed);
                const latest = version(row.version);
                const installed = phase === 'installed';
                const canAct = presence === 'loaded' || presence === 'missing';
                const inProgress = canAct && (phase === 'downloading' || phase === 'installing');
                const shownPhase = queued && !inProgress && !installed ? 'queued' : phase;
                let intent = '';
                if (!warehouse && !queued && row.compatible !== false) {
                  if (presence === 'missing' && phase === 'installable') intent = 'install';
                  if (presence === 'loaded' && phase === 'available') intent = 'update';
                }
                view.article.dataset.phase = shownPhase;
                view.article.dataset.presence = presence;
                text(view.name, name);
                view.checkbox.hidden = intent !== 'install';
                if (view.checkbox.hidden) selected.delete(row.id);
                view.checkbox.setAttribute('aria-label', '選取安裝 ' + name);
                const installedOnly = installed && presence !== 'loaded';
                const baseLabel = installedOnly ? '已安裝' : presenceText.get(presence);
                const baseVersion = installedOnly ? (latest || current) : current;
                text(view.installed, baseLabel + (baseVersion ? ' ' + baseVersion : ''));
                const nextLabel = installed ? '已安裝' : (presence === 'missing' ? '版本' : '新版');
                text(view.latest, latest ? nextLabel + ' ' + latest : '');
                view.latest.hidden = (!installed && warehouse) || !latest || installedOnly || (installed && current === latest) ||
                                     (!installed && (!canAct || phase === 'current' || phase === 'idle'));
                text(view.phase, phaseText.get(shownPhase));
                view.phase.hidden = !installed && ((warehouse && phase !== 'incompatible') ||
                                    (!['error', 'incompatible', 'queued'].includes(shownPhase) &&
                                     (!canAct || (phase === 'installable' || phase === 'available') && !intent)));
                view.update.hidden = !intent && (!inProgress || warehouse);
                if (intent) view.update.dataset.intent = intent;
                else delete view.update.dataset.intent;
                const label = inProgress ? phaseText.get(phase) + '…' : (intent === 'install' ? '安裝' : '立即更新');
                text(view.update, label);
                view.update.setAttribute('aria-label', label + ' ' + name);
                const purpose = String(row.purpose || '').trim();
                text(view.description, purpose);
                view.description.hidden = !purpose;
                updateActions(view, row.actions, presence === 'loaded' && !installed && !inProgress);
                const message = String(row.message || '').trim();
                text(view.message, message);
                const repeatsVersion = (phase === 'available' && message === '可更新至 ' + latest + '。') ||
                                       (phase === 'installable' && message === '可安裝 ' + latest + '。');
                view.message.hidden = !message || phase === 'current' || installed || repeatsVersion ||
                                      (warehouse && phase !== 'incompatible');
                const notes = String(row.notes || '').trim();
                text(view.notes, notes);
                view.details.hidden = !notes || (!installed && (warehouse || (!intent && !inProgress)));
                return intent;
              }

              function restoreFocus(focused, rowId) {
                if (!focused || focused === document.body) return;
                if (document.contains(focused) && !focused.closest('[hidden]') && !focused.disabled) {
                  if (document.activeElement !== focused) focused.focus({ preventScroll: true });
                  return;
                }
                const row = rows.get(rowId);
                const candidates = [row && row.name];
                if (focused.closest('#batch-bar')) candidates.push(resume, retry, batchStatus);
                candidates.push(checkButton, document.getElementById('console-title'));
                const target = candidates.find(function (node) { return node && !node.closest('[hidden]'); });
                target.focus({ preventScroll: true });
              }

              function render(data) {
                const focused = document.activeElement;
                const focusedRow = focused && focused.closest('[data-product-row]');
                const found = new Set();
                const batch = data.batch;
                const activeBatch = batchActive(batch);
                const queued = new Set(batch.pending);
                let installable = 0;
                let updatable = 0;
                let hasError = false;
                let installed = false;

                data.rows.forEach(function (row) {
                  if (!row || typeof row.id !== 'string' || found.has(row.id)) return;
                  const id = row.id;
                  const position = found.size;
                  found.add(id);
                  let view = rows.get(id);
                  if (!view) {
                    view = makeRow(id);
                    rows.set(id, view);
                  }
                  const atPosition = list.children[position];
                  if (atPosition !== view.article) list.insertBefore(view.article, atPosition || null);
                  const choice = updateRow(view, row, queued.has(id) && !data.warehouse, data.warehouse);
                  if (choice === 'install') installable += 1;
                  if (choice === 'update') updatable += 1;
                  hasError = hasError || row.phase === 'error';
                  installed = installed || row.phase === 'installed';
                });
                rows.forEach(function (view, id) {
                  if (found.has(id)) return;
                  view.article.remove();
                  rows.delete(id);
                  selected.delete(id);
                });
                if (activeBatch || data.warehouse) selected.clear();
                list.hidden = false;
                const restartRequired = installed || data.restart_required;
                const canRestart = restartRequired && (!activeBatch || data.warehouse);
                restart.hidden = !canRestart;
                batchStatus.hidden = Boolean(data.warehouse) || batch.phase === 'idle';
                const batchLabels = { running: '正在逐款安裝。', paused: '安裝已暫停。完成模型操作後可繼續安裝。',
                                      finished: '批次安裝已結束。' };
                const counts = ['已完成 ' + batch.installed.length + ' 款'];
                if (batch.pending.length) counts.push('剩餘 ' + batch.pending.length + ' 款');
                if (batch.failed.length) counts.push('未完成 ' + batch.failed.length + ' 款');
                text(batchStatus, batchStatus.hidden ? '' : batchLabels[batch.phase] + counts.join('，') + '。');
                setError(data.warehouse ? '' : String(data.panel_error || ''));
                controls();

                const actions = [];
                if (installable) actions.push(installable + ' 款可安裝');
                if (updatable) actions.push(updatable + ' 款可更新');
                let message = '按「檢查更新」查看可用版本。';
                if (data.warehouse) message = '請至 Extension Warehouse 安裝外掛，並使用 Extension Manager 管理更新。';
                else if (activeBatch) message = '';
                else if (data.checking) message = '正在檢查外掛版本…';
                else if (data.installing) message = '正在處理安裝…';
                else if (data.panel_error) message = '外掛操作未完成。';
                else if (actions.length || canRestart || hasError) {
                  const summary = [];
                  if (actions.length) summary.push(actions.join('，') + '。');
                  if (canRestart) summary.push('已安裝，待重開。');
                  if (hasError && !batch.failed.length) summary.push('部分操作未完成，可再檢查更新。');
                  message = summary.join('');
                } else if (rows.size && Array.from(rows.values()).every(function (row) {
                  return row.article.dataset.phase === 'current' && row.article.dataset.presence === 'loaded';
                })) message = '已載入的外掛皆為最新版。';
                text(status, message);
                restoreFocus(focused, focusedRow && focusedRow.dataset.productRow);
              }

              window.StudioX4ExtensionConsole = {
                receive: function (payload) {
                  pending = null;
                  launching = false;
                  try {
                    const data = JSON.parse(payload);
                    if (!data || !Array.isArray(data.rows)) throw new Error('invalid state');
                    data.batch = data.batch || idleBatch;
                    snapshot = data;
                    render(data);
                  } catch (_error) {
                    controls();
                    setError('無法讀取更新狀態。請關閉此視窗後重開。');
                  }
                }
              };

              checkButton.addEventListener('click', function () {
                if (checkButton.getAttribute('aria-disabled') !== 'true') {
                  request('console_check_updates', '正在檢查外掛版本…');
                }
              });
              toggle.addEventListener('click', function () {
                if (toggle.getAttribute('aria-disabled') === 'true') return;
                const choices = selectableIds();
                if (allSelected(choices)) selected.clear();
                else choices.forEach(function (id) { selected.add(id); });
                controls();
              });
              submit.addEventListener('click', function () {
                if (submit.getAttribute('aria-disabled') === 'true') return;
                const ids = selectableIds().filter(function (id) { return selected.has(id); });
                request('console_install_batch', '正在處理安裝…', JSON.stringify(ids));
              });
              resume.addEventListener('click', function () {
                if (resume.getAttribute('aria-disabled') !== 'true') request('console_resume_batch', '正在繼續安裝…');
              });
              retry.addEventListener('click', function () {
                if (retry.getAttribute('aria-disabled') !== 'true') request('console_retry_batch', '正在重試失敗項目…');
              });
              let attempts = 0;
              function ready() {
                if (window.sketchup && typeof window.sketchup.console_ready === 'function') {
                  window.sketchup.console_ready();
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

        def install_locked?(id)
          !!(@service && @service.install_locked?(id))
        end

        def refresh
          publish
        end

        def show
          legacy_dialog = take_over_legacy_dialog
          return legacy_dialog if legacy_dialog

          if @dialog && @dialog.visible?
            @dialog.bring_to_front
            return @dialog
          end

          dialog = UI::HtmlDialog.new(dialog_title: 'StudioX4 主控台 Console',
                                      preferences_key: 'StudioX4.ExtensionConsole.v1',
                                      style: UI::HtmlDialog::STYLE_DIALOG,
                                      width: 610, height: 520, min_width: 365, min_height: 310,
                                      resizable: true, scrollable: true)
          @dialog = dialog
          dialog.set_html(HTML)
          dialog.add_action_callback('console_ready') { |_context| ready(dialog) }
          dialog.add_action_callback('console_check_updates') do |_context|
            perform(dialog, '無法檢查更新') { service.check }
          end
          dialog.add_action_callback('console_install_update') do |_context, id, intent|
            next unless id.is_a?(String) && %w[install update].include?(intent)

            failure = intent == 'install' ? '無法安裝外掛' : '無法更新外掛'
            perform(dialog, failure) do
              if product_row(id) && !StudioX4.plugins_install_locked?(id)
                service.install(id, intent)
              end
            end
          end
          dialog.add_action_callback('console_install_batch') do |_context, selection|
            perform(dialog, '無法安裝所選外掛') do
              ids = JSON.parse(selection) if selection.is_a?(String)
              service.install_batch(ids) if ids.is_a?(Array) && !ids.empty? && ids.all? { |id| id.is_a?(String) }
            end
          end
          dialog.add_action_callback('console_resume_batch') do |_context|
            perform(dialog, '無法繼續安裝') { service.resume_batch }
          end
          dialog.add_action_callback('console_retry_batch') do |_context|
            perform(dialog, '無法重試安裝') { service.retry_batch }
          end
          dialog.add_action_callback('console_launch_plugin') do |_context, id, action_id|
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
          StudioX4.legacy_plugins_panels(include_v4: true).each do |panel|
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
          @service ||= Service.new(busy: -> { installation_blocked? },
                                   warehouse: -> { StudioX4.warehouse_plugins_catalog? },
                                   publish: ->(state = nil) { publish(state) })
        end

        def installation_blocked?
          StudioX4.catalog_busy? || StudioX4.legacy_plugins_panels(include_v4: true).any? { |panel| legacy_installing?(panel) }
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
          result = yield unless StudioX4.warehouse_plugins_catalog?
          publish(result)
        rescue StandardError => error
          @panel_error = "#{failure}。#{error.message}"
          publish
        end

        def launch_plugin(dialog, id, action_id)
          return unless @ready_dialog.equal?(dialog) && active?(dialog)
          return unless id.is_a?(String) && action_id.is_a?(String)

          state = service.state
          row = product_row(id, state)
          action = StudioX4.plugin_action(id, action_id)
          if !action || state[:installing] || StudioX4.plugins_install_locked?(id) || !launchable?(row)
            publish(state)
            return
          end

          dialog.close
          action.call
        rescue StandardError, LoadError => error
          UI.messagebox("無法啟動外掛。#{error.message}")
        end

        def product_row(id, state = service.state)
          state.fetch(:rows).find { |row| row[:id] == id }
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
          send_state(dialog, state.merge(rows: rows, panel_error: @panel_error, restart_required: !!@restart_required,
                                         warehouse: StudioX4.warehouse_plugins_catalog?))
        rescue StandardError => error
          send_state(dialog, rows: [], checking: false, installing: nil,
                             panel_error: "無法顯示更新狀態。#{error.message}")
        end

        def send_state(dialog, data)
          # Parse double-encoded JSON in JavaScript so release data never becomes source code.
          encoded = JSON.generate(JSON.generate(data, ascii_only: true), ascii_only: true)
          dialog.execute_script("window.StudioX4ExtensionConsole.receive(#{encoded});")
        rescue StandardError
          @ready_dialog = nil if @ready_dialog.equal?(dialog)
        end
      end
    end
  end
end
