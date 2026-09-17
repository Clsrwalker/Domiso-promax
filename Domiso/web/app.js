/* Domiso desktop frontend. All music operations remain in the native engine. */
(() => {
  'use strict';
  const root = document.getElementById('domiso-desktop-redesign');
  const q = selector => root.querySelector(selector);
  const all = selector => [...root.querySelectorAll(selector)];
  const truth = value => value === true || value === 1 || value === '1';
  const number = (value, fallback = 0) => Number.isFinite(Number(value)) ? Number(value) : fallback;
  const names = { genshin: '原神', sky: '光遇', yihuan: '异环', all: '全部游戏', other: '其他乐器' };
  const pages = { play: '.dm-performance', library: '.dm-library-page', file: '.dm-file-page', midi: '.dm-midi-page', encryption: '.dm-encryption', settings: '.dm-settings' };
  const icons = {
    'audio-lines': '<path d="M3 10v4m4-7v10m5-14v18m5-14v10m4-7v4"/>',
    library: '<path d="M4 4h4v16H4zm7 0h4v16h-4zm7 0 3 15"/>',
    'music-2': '<path d="M9 18V5l12-3v13M9 8l12-3"/><ellipse cx="6" cy="18" rx="3" ry="3"/><ellipse cx="18" cy="15" rx="3" ry="3"/>',
    'folder-open': '<path d="M3 8V5a2 2 0 0 1 2-2h4l3 3h7a2 2 0 0 1 2 2v2M3 9h18l-3 11H3a1 1 0 0 1-1-1V10a1 1 0 0 1 1-1Z"/>',
    'file-music': '<path d="M14 2H5a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V9Zm0 0v7h7M12 17v-5l5-1"/><circle cx="10" cy="17" r="2"/>',
    'lock-keyhole': '<rect x="4" y="10" width="16" height="12" rx="2"/><path d="M8 10V6a4 4 0 0 1 8 0v4m-4 5v3"/>',
    'sliders-horizontal': '<path d="M3 6h5m4 0h9M3 12h11m4 0h3M3 18h3m4 0h11M8 3v6m6 0v6M6 15v6"/>',
    search: '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/>',
    'chevron-left': '<path d="m15 18-6-6 6-6"/>',
    'chevron-right': '<path d="m9 18 6-6-6-6"/>',
    'gamepad-2': '<path d="M6 8h12c2 0 3 2 4 9 0 3-2 4-4 2l-2-2H8l-2 2c-2 2-4 1-4-2 1-7 2-9 4-9Z M6 11v4m-2-2h4m8-1h.01m3 2h.01"/>',
    headphones: '<path d="M3 14v-3a9 9 0 0 1 18 0v3"/><rect x="3" y="12" width="4" height="9" rx="2"/><rect x="17" y="12" width="4" height="9" rx="2"/>',
    play: '<path d="m7 4 14 8-14 8Z"/>', pause: '<path d="M8 4v16M16 4v16"/>',
    square: '<rect x="5" y="5" width="14" height="14" rx="1"/>',
    monitor: '<rect x="2" y="3" width="20" height="14" rx="2"/><path d="M8 21h8m-4-4v4"/>',
    minus: '<path d="M5 12h14"/>', maximize: '<rect x="5" y="5" width="14" height="14" rx="1"/>',
    x: '<path d="m6 6 12 12M6 18 18 6"/>'
  };
  function icon(name, className = '') {
    const span = document.createElement('span');
    span.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" class="${className}">${icons[name] || icons['music-2']}</svg>`;
    return span.firstElementChild;
  }
  all('[data-lucide]').forEach(node => {
    const svg = icon(node.dataset.lucide, node.className);
    svg.toggleAttribute('hidden', node.hidden);
    node.replaceWith(svg);
  });

  let state = {
    page: 'play', game: 'genshin', busy: false, preparing: false, status: '正在连接 Domiso…',
    song: { path: '', title: '选择一首曲目', format: '', text: '', readOnly: false, duration: 0, elapsed: 0, status: '' },
    playback: { playing: false, paused: false, mode: 'game' },
    options: { mute: false, voiceEnabled: false, voiceTarget: 'melody', human: false, chord: false, hud: false, follow: false, speed: 100, instrument: 0, followInstrument: 1 },
    f4Calibration: { ownInstrument: 'HarmonicKey', jointEnabled: false, jointAvailable: false, status: '正在读取校准状态…', busy: true, progress: '', profileName: '', canVerify: false, reportPath: '' },
    f4Memory: { enabled: true, syncEnabled: true, status: '正在读取现场记忆状态…', phase: 'idle', storedPhrases: 0, learnedNotes: 0, matchedPhrase: '', leadMs: 0, uncertaintyMs: 0, canSync: false, blockedReason: '' },
    instruments: [], midi: { status: '', detail: '', recipe: '', recipes: [] },
    library: { rows: [], recent: [], page: 1, pages: 1, total: 0, query: '', gameFilter: 'all', sort: 'recent' },
    export: { file: '', target: 'genshin', recipe: '', recipes: [], outDir: '', running: false, status: '', results: [], log: '', selected: '' },
    encryption: { publicText: '', score: '' }, preferences: { startup: false, updates: true, global: false, nonadmin: false, log: '1' }
  };
  let connected = false, visiblePage = '', seekDragging = false, frameTime = performance.now(), engineElapsed = 0;
  let editorTimer, queryTimer, statusTimer, encryptionRequest = false, lastSongPath = '';
  const host = window.chrome && window.chrome.webview;
  const clientId = `${Date.now().toString(36)}${Math.random().toString(36).slice(2)}`;
  const pending = new Map();
  let sequence = 0, acknowledged = 0;
  const edits = {
    page: 'page', game: 'game', recipe: 'midi.recipe', editor: 'song.text',
    speed: 'options.speed', instrument: 'options.instrument', voiceTarget: 'options.voiceTarget',
    followInstrument: 'options.followInstrument', mute: 'options.mute', voice: 'options.voiceEnabled',
    human: 'options.human', chord: 'options.chord', hud: 'options.hud', follow: 'options.follow', mode: 'playback.mode',
    f4OwnInstrument: 'f4Calibration.ownInstrument', f4Joint: 'f4Calibration.jointEnabled',
    f4MemoryEnabled: 'f4Memory.enabled', f4MemorySync: 'f4Memory.syncEnabled',
    'library.query': 'library.query', 'library.game': 'library.gameFilter', 'library.sort': 'library.sort', 'library.page': 'library.page',
    'midi.target': 'export.target', 'midi.recipe': 'export.recipe', 'midi.outDir': 'export.outDir',
    'encryption.public': 'encryption.publicText', 'encryption.score': 'encryption.score'
  };
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const emptyArray = value => Array.isArray(value) ? value : [];
  function send(action, value = '', extra = '') {
    if (!host) { showMessage('请从 Domiso 打开此界面。'); return; }
    // The host and player run asynchronously. Keep each edited value until the
    // player acknowledges that command, including a rejected/normalized edit.
    const path = edits[action] || (/^preferences\.(startup|updates|global|nonadmin|log)$/.test(action) ? action : '');
    const serial = ++sequence;
    if (path) pending.set(path, { sequence: serial, value: String(value ?? '') });
    extra = `ui:${clientId}:${serial}`;
    host.postMessage({ action: String(action), value: String(value ?? ''), extra: String(extra ?? '') });
    if (path) render({});
  }
  function showMessage(message) {
    const node = document.querySelector('.dm-live-message');
    node.textContent = message;
    node.classList.add('is-visible');
    clearTimeout(statusTimer);
    statusTimer = setTimeout(() => node.classList.remove('is-visible'), 4200);
  }
  function text(selector, value) { const node = q(selector), next = String(value ?? ''); if (node && node.textContent !== next) node.textContent = next; }
  function field(selector, value, force = false) {
    const node = q(selector);
    if (node && (force || node !== document.activeElement) && node.value !== String(value ?? '')) node.value = value ?? '';
  }
  function checked(selector, value) { const node = q(selector); if (node && node.checked !== truth(value)) node.checked = truth(value); }
  function disabled(selector, value) { all(selector).forEach(node => { if (node.disabled !== !!value) node.disabled = !!value; }); }
  function time(ms) { const seconds = Math.max(0, Math.floor(number(ms) / 1000)); return `${String(Math.floor(seconds / 60)).padStart(2, '0')}:${String(seconds % 60).padStart(2, '0')}`; }
  function selectOptions(selector, values, selected, labeler = value => String(value)) {
    const node = q(selector), items = emptyArray(values), signature = JSON.stringify(items);
    if (node.dataset.items !== signature) {
      node.replaceChildren(...items.map((value, index) => {
        const option = document.createElement('option');
        option.value = typeof value === 'object' ? String(value.value ?? value.id ?? index) : String(value);
        option.textContent = labeler(value, index);
        return option;
      }));
      node.dataset.items = signature;
    }
    field(selector, selected);
  }
  function setPage(page, notify = false) {
    if (!pages[page]) page = 'play';
    if (visiblePage !== page) {
      for (const [name, selector] of Object.entries(pages)) q(selector).hidden = name !== page;
      const panel = q(pages[page]);
      panel.getAnimations().forEach(animation => animation.cancel());
      if (visiblePage && !reducedMotion.matches) panel.animate([{ transform: 'translateY(3px)' }, { transform: 'translateY(0)' }], { duration: 160, easing: 'cubic-bezier(.2,.7,.2,1)' });
      visiblePage = page;
      all('.dm-sidebar .dm-entry,.dm-settings-button').forEach(button => button.setAttribute('aria-pressed', 'false'));
      const selector = { play: '.dm-open-play', library: '.dm-open-library', file: '.dm-open-file', midi: '.dm-open-midi', encryption: '.dm-open-encryption', settings: '.dm-settings-button' }[page];
      q(selector)?.setAttribute('aria-pressed', 'true');
      all('.dm-menu').forEach(menu => { menu.open = false; });
    }
    if (notify) {
      flushEditor();
      encryptionRequest = page === 'encryption';
      send('page', page);
    }
  }
  function renderRecent() {
    const recent = emptyArray(state.library.recent), signature = JSON.stringify([recent, state.song.path, state.busy]);
    const list = q('.dm-recent-list');
    if (list.dataset.items === signature) return;
    list.dataset.items = signature;
    list.replaceChildren(...recent.slice(0, 4).map(row => {
      const button = document.createElement('button');
      button.className = 'dm-songbutton';
      button.dataset.path = row.path;
      button.title = row.path;
      button.setAttribute('aria-pressed', String(row.path === state.song.path));
      button.disabled = truth(state.busy);
      const label = document.createElement('span'); label.textContent = row.name || row.title || row.path;
      button.append(icon('music-2'), label);
      button.addEventListener('click', () => { flushEditor(); send('library.loadPath', row.path); });
      return button;
    }));
    if (!recent.length) { const caption = document.createElement('p'); caption.className = 'dm-recent-empty'; caption.textContent = '打开的曲目会出现在这里'; list.append(caption); }
  }
  function renderLibrary() {
    const lib = state.library, rows = emptyArray(lib.rows), signature = JSON.stringify([rows, state.song.path, state.busy]);
    const body = q('.dm-library-rows');
    if (body.dataset.items !== signature) {
      body.dataset.items = signature;
      body.replaceChildren(...rows.map(row => {
        const tr = document.createElement('tr'), titleCell = document.createElement('td');
        const button = document.createElement('button'), title = document.createElement('span'), file = document.createElement('small');
        title.textContent = String(row.name || row.path?.split(/[\\/]/).pop() || '未命名').replace(/\.(mid|midi|txt|dms)$/i, '');
        file.textContent = row.path?.split(/[\\/]/).pop() || '';
        button.append(title, file); button.title = row.path || ''; button.dataset.path = row.path;
        button.setAttribute('aria-pressed', String(row.path === state.song.path));
        button.disabled = !truth(row.exists) || truth(state.busy);
        button.addEventListener('click', () => { flushEditor(); send('library.loadPath', row.path); });
        titleCell.append(button); tr.append(titleCell);
        for (const label of [truth(row.midi) ? '自动适配' : names[row.game] || row.game, String(row.ext || '').replace(/^\./, '').toUpperCase(), truth(row.exists) ? '可用' : '文件缺失']) { const td = document.createElement('td'); td.textContent = label; tr.append(td); }
        return tr;
      }));
    }
    text('.dm-library-count', `${number(lib.total)} 首`);
    q('.dm-library-empty').hidden = rows.length > 0;
    text('.dm-library-range', `第 ${Math.max(1, number(lib.page, 1))} / ${Math.max(1, number(lib.pages, 1))} 页 · ${number(lib.total)} 首`);
    text('.dm-library-selection', state.song.path ? `当前选中：${state.song.title} · 按 F9 开始` : '选择一首曲目，按 F9 开始。');
    field('.dm-library-query', lib.query); field('.dm-library-game', lib.gameFilter || 'all'); field('.dm-library-sort', lib.sort || 'recent');
    disabled('.dm-library-prev', number(lib.page, 1) <= 1); disabled('.dm-library-next', number(lib.page, 1) >= number(lib.pages, 1));
    disabled('.dm-library-remove', !state.song.path || truth(state.busy)); disabled('.dm-library-clear', !number(lib.total) || truth(state.busy));
    disabled('.dm-library-addfiles,.dm-library-addfolder', truth(state.busy));
  }
  function render(incoming) {
    if (!incoming || typeof incoming !== 'object') return;
    if (incoming.uiClient === clientId) {
      const ack = number(incoming.uiSequence);
      if (ack < acknowledged) return;
      acknowledged = ack;
      for (const [path, edit] of pending) if (edit.sequence <= ack) pending.delete(path);
    }
    connected = true;
    for (const [key, value] of Object.entries(incoming)) state[key] = value && typeof value === 'object' && !Array.isArray(value) ? { ...(state[key] || {}), ...value } : value;
    for (const [path, edit] of pending) {
      const keys = path.split('.'), key = keys.pop();
      const target = keys.reduce((object, name) => object[name], state);
      target[key] = edit.value;
    }
    const s = state.song, o = state.options, p = state.playback, exp = state.export, f4 = state.f4Calibration;
    const calibrationBusy = truth(f4.busy), busy = truth(state.busy) || calibrationBusy, preparing = truth(state.preparing) || state.midi.status === 'preparing';
    const playing = truth(p.playing), paused = truth(p.paused), active = playing || paused;
    const midi = /^(midi|mid)$/i.test(s.format), cipher = /^(dms|cipher)$/i.test(s.format);
    setPage(state.page || visiblePage || 'play');
    root.classList.toggle('is-connected', connected);
    field('.dm-game-select', state.game); disabled('.dm-game-select', busy);
    text('.dm-songtitle', s.title || '选择一首曲目'); text('.dm-format', midi ? 'MIDI 演奏' : cipher ? 'DMS 加密乐谱' : s.format ? 'TXT 乐谱' : 'MIDI / TXT / DMS');
    text('.dm-duration', time(s.duration)); text('.dm-state', preparing ? '正在准备' : paused ? '已暂停' : playing ? (p.mode === 'listen' ? '正在试听' : '正在演奏') : s.path ? '准备就绪' : '等待选曲');
    q('.dm-state').classList.toggle('is-working', preparing);
    text('.dm-shortnote', state.status || s.status || '');
    q('.dm-score').hidden = midi;
    field('.dm-score-editor', s.text, s.path !== lastSongPath);
    lastSongPath = s.path;
    q('.dm-score-editor').readOnly = truth(s.readOnly) || cipher || busy;
    text('.dm-score-note', cipher ? '· 仅公开说明' : '· 可直接编辑');
    q('.dm-midi-direct').hidden = !midi;
    selectOptions('.dm-midi-direct-preset', state.midi.recipes, state.midi.recipe);
    text('.dm-midi-direct-status', state.midi.detail || (preparing ? '正在准备 MIDI…' : ''));
    q('.dm-midi-direct-retry').hidden = !['error', 'failed', 'cancelled'].includes(state.midi.status);
    disabled('.dm-midi-direct-preset,.dm-midi-set-default', busy || !emptyArray(state.midi.recipes).length);
    disabled('.dm-midi-direct-retry', busy);
    for (const [key, selector] of Object.entries({ mute: '.dm-mute', voiceEnabled: '.dm-voice-enabled', human: '.dm-human', chord: '.dm-chord', hud: '.dm-hud', follow: '.dm-follow' })) checked(selector, o[key]);
    field('.dm-voice', o.voiceTarget); field('.dm-speed', o.speed); field('.dm-follow-instrument', o.followInstrument);
    selectOptions('.dm-instrument', emptyArray(state.instruments).map((label, index) => ({ value: index, label })), o.instrument, item => item.label);
    disabled('.dm-speed', preparing); disabled('.dm-instrument', preparing || (active && p.mode === 'listen'));
    disabled('.dm-follow-instrument', active || truth(o.follow) || calibrationBusy);
    disabled('.dm-follow', calibrationBusy || active || preparing);
    const memory = state.f4Memory;
    checked('.dm-f4-memory-enabled', memory.enabled); checked('.dm-f4-memory-sync', memory.syncEnabled);
    disabled('.dm-f4-memory-enabled,.dm-f4-memory-sync', calibrationBusy || active || preparing);
    text('.dm-f4-memory-message', memory.status);
    text('.dm-f4-memory-count', number(memory.storedPhrases) > 0 ? `已记住 ${number(memory.storedPhrases)} 个片段` : '只记住听到的旋律，无需打开乐谱');
    q('.dm-f4-memory-status').title = memory.blockedReason || '';
    field('.dm-f4-own-instrument', f4.ownInstrument);
    checked('.dm-f4-joint', f4.jointEnabled);
    disabled('.dm-f4-own-instrument', calibrationBusy || active || preparing);
    disabled('.dm-f4-joint', calibrationBusy || active || preparing || !truth(f4.jointAvailable));
    disabled('.dm-f4-calibrate,.dm-f4-import', calibrationBusy || active || preparing);
    disabled('.dm-f4-verify', calibrationBusy || active || preparing || !truth(f4.canVerify));
    text('.dm-f4-status', f4.status || (f4.profileName ? '已载入自身声音校准。' : '先校准自己的乐器声音，再开启联合识别。'));
    text('.dm-f4-profile', f4.profileName || '尚无校准档');
    q('.dm-f4-profile').title = f4.profileName || '';
    text('.dm-f4-progress', f4.progress); q('.dm-f4-progress').hidden = !f4.progress;
    q('.dm-f4-calibration').setAttribute('aria-busy', String(calibrationBusy));
    q('.dm-f4-cancel').hidden = !calibrationBusy;
    const progressMatch = String(f4.progress || '').match(/(\d+)\s*\/\s*(\d+)/);
    const meter = q('.dm-f4-meter'); meter.hidden = !calibrationBusy || !progressMatch || number(progressMatch[2]) <= 0;
    if (!meter.hidden) { meter.max = number(progressMatch[2]); meter.value = Math.min(meter.max, number(progressMatch[1])); }
    q('.dm-f4-diagnostics').title = f4.reportPath ? '打开最近一次校准或检查的诊断文件夹' : '打开 F4 诊断文件夹';
    disabled('.dm-mode button', busy);
    all('[data-mode]').forEach(button => { const value = String(button.dataset.mode === p.mode); if (button.getAttribute('aria-pressed') !== value) button.setAttribute('aria-pressed', value); });
    text('.dm-play-text', paused ? '继续' : playing ? '暂停' : p.mode === 'listen' ? '本地试听' : '开始演奏');
    text('.dm-play-key', active ? 'F7' : p.mode === 'listen' ? '' : 'F9');
    q('.dm-play-icon').toggleAttribute('hidden', playing); q('.dm-pause-icon').toggleAttribute('hidden', !playing);
    disabled('.dm-play', calibrationBusy || preparing || truth(o.follow) || (!active && !s.path && !String(s.text || '').trim()) || (midi && state.midi.status !== 'ready'));
    disabled('.dm-stop:not(.dm-track-prev):not(.dm-track-next)', !active && !preparing && !truth(o.follow));
    disabled('.dm-track-prev,.dm-track-next', busy || !number(state.library.total));
    text('.dm-output-text', `${names[state.game] || state.game} · 游戏 UI ${truth(o.hud) ? '已开启' : '已关闭'}`);
    engineElapsed = number(s.elapsed); frameTime = performance.now();
    q('.dm-seek').max = Math.max(1, number(s.duration)); disabled('.dm-seek', !number(s.duration) || preparing);
    text('.dm-total', time(s.duration));
    renderRecent(); renderLibrary();
    field('.dm-score-file', s.path); text('.dm-score-file-status', s.path ? `已加入曲库并选中 · ${preparing ? '正在准备 MIDI' : '按 F9 开始'}` : '支持 MID、MIDI、TXT、DMS；选中文件会加入曲库并载入。');
    disabled('.dm-pick-score', busy); disabled('.dm-load-file', !s.path);
    field('.dm-midi-file', exp.file); field('.dm-midi-target', exp.target); field('.dm-midi-folder', exp.outDir);
    selectOptions('.dm-midi-preset', exp.recipes, exp.recipe);
    text('.dm-midi-status', exp.status || '选择 MIDI 文件和演奏方案，导出可编辑的 TXT。');
    text('.dm-log', exp.log || '暂无日志。');
    disabled('.dm-pick-midi,.dm-midi-target,.dm-midi-preset,.dm-midi-folder,.dm-midi-choose-folder', truth(exp.running));
    disabled('.dm-midi-generate', truth(exp.running) || !exp.file || !exp.recipe || !exp.outDir);
    disabled('.dm-midi-cancel', !truth(exp.running)); disabled('.dm-midi-open-folder', !exp.outDir);
    const results = emptyArray(exp.results); q('.dm-results').hidden = results.length === 0;
    selectOptions('.dm-midi-results', results, exp.selected || results[0]); disabled('.dm-midi-load', !results.length || busy || truth(exp.running));
    field('.dm-encryption-description', state.encryption.publicText);
    field('.dm-encryption-score', state.encryption.score);
    if (encryptionRequest && visiblePage === 'encryption' && state.encryption.score) { encryptionRequest = false; field('.dm-encryption-name', `${s.title || '乐谱'}.dms`); }
    disabled('.dm-encryption-export', busy || preparing || !String(state.encryption.score || q('.dm-encryption-score').value).trim());
    text('.dm-encryption-status', busy ? '请先停止演奏或试听。' : preparing ? '正在准备乐谱。' : '导出时可选择文件名与保存位置。');
    for (const node of all('[data-preference]')) { const value = state.preferences[node.dataset.preference]; if (node.type === 'checkbox') node.checked = truth(value); else if (node !== document.activeElement) node.value = String(value ?? ''); }
    all('.dm-source-only').forEach(node => { node.hidden = truth(state.compiled); });
    text('.dm-settings-foot>span', `Domiso ${state.version || ''}`);
    disabled('.dm-save-preferences', busy);
  }

  function bind(selector, callback, event = 'click') { all(selector).forEach(node => node.addEventListener(event, callback)); }
  for (const [selector, page] of Object.entries({ '.dm-open-play': 'play', '.dm-open-library': 'library', '.dm-open-file': 'file', '.dm-open-midi': 'midi', '.dm-open-encryption': 'encryption', '.dm-settings-button': 'settings' })) bind(selector, () => setPage(page, true));
  bind('.dm-back,.dm-return,.dm-file-back,.dm-file-cancel,.dm-midi-back,.dm-encryption-back,.dm-encryption-cancel,.dm-library-close,.dm-load-file', () => setPage('play', true));
  bind('[data-app-action]', event => setPage(event.currentTarget.dataset.appAction === 'main' ? 'play' : event.currentTarget.dataset.appAction, true));
  bind('[data-window]', event => send(`window.${event.currentTarget.dataset.window}`));
  bind('[data-utility]', event => send(`utility.${event.currentTarget.dataset.utility}`));
  bind('[data-action]', event => send(event.currentTarget.dataset.action));
  q('.dm-titlebar').addEventListener('pointerdown', event => { if (event.button === 0 && !event.target.closest('button,input,select,summary,details')) send('window.drag'); });
  q('.dm-titlebar').addEventListener('dblclick', event => { if (!event.target.closest('button,input,select,summary,details')) send('window.maximize'); });
  bind('.dm-pick-score', () => { flushEditor(); send('dialog.openFile'); });
  bind('.dm-library-addfiles', () => send('dialog.addFiles'));
  bind('.dm-library-addfolder', () => send('dialog.addFolder'));
  bind('.dm-library-remove', () => send('library.removePath', state.song.path));
  bind('.dm-library-clear', () => confirmAction('清空筛选结果？', '这些曲目会从曲库索引移除，原文件会保留。', '移除', () => send('library.clear')));
  bind('.dm-library-query', event => { clearTimeout(queryTimer); const value = event.target.value; queryTimer = setTimeout(() => send('library.query', value), 160); }, 'input');
  bind('.dm-library-game', event => send('library.game', event.target.value), 'change');
  bind('.dm-library-sort', event => send('library.sort', event.target.value), 'change');
  bind('.dm-library-prev', () => send('library.page', Math.max(1, number(state.library.page, 1) - 1)));
  bind('.dm-library-next', () => send('library.page', number(state.library.page, 1) + 1));
  for (const [selector, action] of Object.entries({ '.dm-game-select': 'game', '.dm-midi-direct-preset': 'recipe', '.dm-voice': 'voiceTarget', '.dm-speed': 'speed', '.dm-instrument': 'instrument', '.dm-follow-instrument': 'followInstrument' })) bind(selector, event => { flushEditor(); send(action, event.target.value); }, 'change');
  for (const [selector, action] of Object.entries({ '.dm-mute': 'mute', '.dm-voice-enabled': 'voice', '.dm-human': 'human', '.dm-chord': 'chord', '.dm-hud': 'hud', '.dm-follow': 'follow' })) bind(selector, event => send(action, event.target.checked ? '1' : '0'), 'change');
  bind('.dm-f4-own-instrument', event => send('f4OwnInstrument', event.target.value), 'change');
  bind('.dm-f4-joint', event => send('f4Joint', event.target.checked ? '1' : '0'), 'change');
  bind('.dm-f4-memory-enabled', event => send('f4MemoryEnabled', event.target.checked ? '1' : '0'), 'change');
  bind('.dm-f4-memory-sync', event => send('f4MemorySync', event.target.checked ? '1' : '0'), 'change');
  for (const [selector, action] of Object.entries({ '.dm-f4-calibrate': 'f4Calibrate', '.dm-f4-verify': 'f4Verify', '.dm-f4-import': 'f4CalibrationImport', '.dm-f4-diagnostics': 'f4Diagnostics', '.dm-f4-cancel': 'f4CalibrationCancel' })) bind(selector, () => { flushEditor(); send(action); });
  bind('.dm-midi-set-default', () => send('recipeDefault', q('.dm-midi-direct-preset').value)); bind('.dm-midi-direct-retry', () => send('retry'));
  bind('[data-mode]', event => send('mode', event.currentTarget.dataset.mode));
  bind('.dm-play', () => { flushEditor(); send('play'); });
  bind('.dm-stop:not(.dm-track-prev):not(.dm-track-next)', () => send('stop'));
  bind('.dm-track-prev', () => { flushEditor(); send('previous'); }); bind('.dm-track-next', () => { flushEditor(); send('next'); });
  bind('.dm-score-editor', () => { clearTimeout(editorTimer); editorTimer = setTimeout(flushEditor, 220); }, 'input');
  bind('.dm-score-editor', flushEditor, 'blur');
  window.addEventListener('blur', flushEditor);
  function flushEditor() { clearTimeout(editorTimer); const node = q('.dm-score-editor'); if (!node.readOnly && node.value !== String(state.song.text || '')) { state.song.text = node.value; send('editor', node.value); } }
  q('.dm-seek').addEventListener('pointerdown', () => { seekDragging = true; });
  q('.dm-seek').addEventListener('input', event => { seekDragging = true; drawProgress(number(event.target.value)); });
  q('.dm-seek').addEventListener('change', event => { const value = number(event.target.value); send('seek', Math.round(value)); engineElapsed = value; frameTime = performance.now(); seekDragging = false; });
  q('.dm-seek').addEventListener('pointercancel', () => { seekDragging = false; });
  bind('.dm-pick-midi', () => send('dialog.midiFile')); bind('.dm-midi-choose-folder', () => send('dialog.outDir'));
  bind('.dm-midi-target', event => send('midi.target', event.target.value), 'change'); bind('.dm-midi-preset', event => send('midi.recipe', event.target.value), 'change'); bind('.dm-midi-folder', event => send('midi.outDir', event.target.value), 'change');
  bind('.dm-midi-generate', () => { send('midi.outDir', q('.dm-midi-folder').value); send('midi.start'); }); bind('.dm-midi-cancel', () => send('midi.cancel')); bind('.dm-midi-open-folder', () => send('midi.openFolder'));
  bind('.dm-midi-load', () => send('midi.load', q('.dm-midi-results').value));
  bind('.dm-encryption-description', event => send('encryption.public', event.target.value), 'change'); bind('.dm-encryption-score', event => { send('encryption.score', event.target.value); disabled('.dm-encryption-export', !event.target.value.trim() || truth(state.busy)); }, 'input');
  bind('.dm-encryption-export', () => { send('encryption.public', q('.dm-encryption-description').value); send('encryption.score', q('.dm-encryption-score').value); send('dialog.encryption', q('.dm-encryption-name').value || `${state.song.title || '乐谱'}.dms`); });
  bind('[data-preference]', event => send(`preferences.${event.target.dataset.preference}`, event.target.type === 'checkbox' ? (event.target.checked ? '1' : '0') : event.target.value), 'change');
  bind('.dm-save-preferences', () => send('preferences.save')); bind('.dm-cancel-preferences', () => send('preferences.cancel'));
  all('details:not(.dm-menu)').forEach(details => details.addEventListener('toggle', () => { if (details.open && !reducedMotion.matches) [...details.children].slice(1).forEach(child => child.animate([{ opacity: 0, transform: 'translateY(-3px)' }, { opacity: 1, transform: 'none' }], { duration: 180, easing: 'ease-out' })); }));
  document.addEventListener('click', event => all('.dm-menu[open]').forEach(menu => { if (!menu.contains(event.target)) menu.open = false; }));
  document.addEventListener('keydown', event => { if (event.key === 'F5' || event.key === 'F6' || event.key === 'F7' || event.key === 'F9' || event.key === 'F10' || event.key === 'F11' || event.key === 'F12') event.preventDefault(); });

  function confirmAction(title, message, label, callback) {
    const backdrop = document.createElement('div'), dialog = document.createElement('div');
    backdrop.className = 'dm-modal-backdrop'; dialog.className = 'dm-modal'; dialog.setAttribute('role', 'dialog'); dialog.setAttribute('aria-modal', 'true'); dialog.setAttribute('aria-label', title);
    const heading = document.createElement('h3'), description = document.createElement('p'), actions = document.createElement('div'), cancel = document.createElement('button'), confirm = document.createElement('button');
    heading.textContent = title; description.textContent = message; cancel.textContent = '取消'; confirm.textContent = label; confirm.className = 'dm-primary';
    const previousFocus = document.activeElement; const close = () => { backdrop.remove(); previousFocus?.focus(); };
    cancel.addEventListener('click', close); confirm.addEventListener('click', () => { close(); callback(); });
    dialog.addEventListener('keydown', event => { if (event.key === 'Tab') { event.preventDefault(); (document.activeElement === cancel ? confirm : cancel).focus(); } });
    actions.append(cancel, confirm); dialog.append(heading, description, actions); backdrop.append(dialog); root.append(backdrop); cancel.focus();
  }
  function drawProgress(value) {
    const duration = Math.max(1, number(state.song.duration)), position = Math.min(duration, Math.max(0, value));
    const range = q('.dm-seek'); if (!seekDragging) range.value = position;
    const progress = `${position / duration * 100}%`;
    if (range.style.getPropertyValue('--dm-progress') !== progress) range.style.setProperty('--dm-progress', progress);
    text('.dm-elapsed', time(position));
  }
  function progressFrame(now) {
    if (!seekDragging) {
      const active = truth(state.playback.playing) && !truth(state.playback.paused);
      drawProgress(engineElapsed + (active && !reducedMotion.matches ? Math.max(0, now - frameTime) : 0));
    }
    requestAnimationFrame(progressFrame);
  }
  requestAnimationFrame(progressFrame);
  setPage('play');
  if (host) {
    host.addEventListener('message', event => {
      let data = event.data;
      if (typeof data === 'string') { if (data === 'ready') { send('requestState'); return; } try { data = JSON.parse(data); } catch { return; } }
      if (data?.type === 'ready' || data?.event === 'ready') { send('requestState'); return; }
      if (data?.type === 'error') { showMessage(data.message || '操作没有完成。'); return; }
      render(data?.type === 'state' && data.state ? data.state : data);
    });
    send('requestState');
  } else {
    text('.dm-shortnote', '等待连接 Domiso。');
  }
  // Read-only inspection for the desktop host's isolated UI verification.
  window.domisoUI = Object.freeze({ render, snapshot: () => ({ page: visiblePage, connected, state: JSON.parse(JSON.stringify(state)), reducedMotion: reducedMotion.matches }), time });
})();
