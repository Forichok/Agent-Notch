(() => {
  'use strict';
  const $ = sel => document.querySelector(sel);
  const lang = document.documentElement.lang;
  const t = (en, ru) => lang === 'ru' ? ru : en;
  const base = document.body.dataset.base;
  const screen = $('#demo .screen'), notch = $('#notch'), panel = $('#panel'), peek = $('#peek');
  const stage = $('#nd-stage'), full = $('#nd-full'), detail = $('#nd-detail');
  const editor = $('#nd-settings'), widget = $('#nd-widget'), scenario = $('#scenario');
  const compact = matchMedia('(max-width: 990px)');
  const icons = {
    search:'M18 10a8 8 0 1 1-16 0 8 8 0 1 1 16 0M16 16l6 6',
    reset:'M4 10a8.5 8.5 0 1 1 1 7M4 4v6h6',
    clock:'M3 9a9 9 0 1 1 .8 8M3 4v5h5m4-2v5l3 2',
    gear:'M10 2h4l.7 2.8 2.1.9 2.4-1.3 2.5 3.4-2 2.3.1 3.2 2 2.2-2.6 3.9-2.7-1.1-1.9.9-.6 2.8h-4l-.7-2.8-2.2-.9-2.4 1.1-2.6-3.8 2.1-2.3v-3L2 8l2.7-3.6 2.6 1.3 2-.9ZM16 12a4 4 0 1 1-8 0 4 4 0 1 1 8 0',
    prompts:'M4 4h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2h-8l-5 4v-4H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM7 9h10M7 13h6',
    coffee:'M3 8h14v6a6 6 0 0 1-6 6H9a6 6 0 0 1-6-6ZM17 9h2a3 3 0 0 1 0 6h-2M6 2l1 2m4-2 1 2M2 22h17',
    close:'M6 6l12 12M6 18 18 6', down:'m6 9 6 6 6-6', back:'m15 6-6 6 6 6',
    expand:'M9 3H3v6m12-6h6v6M3 15v6h6m12-6v6h-6', shrink:'M3 9h6V3m12 6h-6V3M9 21v-6H3m12 6v-6h6',
    scenes:'M3 5h18v15H3ZM4 10h16M8 5l3 5m3-5 3 5',
    done:'m4 12 5 5L20 6', working:'M3 10v4m4-8v12m5-15v18m5-14v10m4-8v6',
    waiting:'M4 17h16l-2-3V9a6 6 0 1 0-12 0v5ZM10 20q2 3 4 0M12 2v1',
    error:'M12 7v6m0 4h.1M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0',
    folder:'M2 18V5h7l3 3h10v11H2Zm1-7h18',
    appearance:'M22 12A10 10 0 1 1 2 12a10 10 0 1 1 20 0ZM12 2v20m3-18v16m3-13v10',
    list:'M3 6h1m4 0h13M3 12h1m4 0h13M3 18h1m4 0h13',
    sounds:'M3 9h4l5-4v14l-5-4H3Zm13 0q3 3 0 6m3-9q6 6 0 12',
    limits:'M3 18a10 10 0 1 1 18 0ZM12 14l5-5m-6 6h1',
    house:'M2 11 12 3l10 8M5 9v12h5v-7h4v7h5V9',
    connect:'M9 3v5m6-5v5M5 8h14v4a7 7 0 1 1-14 0ZM12 19v3',
    play:'M7 4v16l13-8Z', add:'M12 4v16M4 12h16',
    copy:'M8 8h13v13H8ZM4 16H3V3h13v1', trash:'M3 6h18M6 6l1 15h10l1-15M10 3h4m-4 7v7m4-7v7',
    edit:'M4 15 16 3l5 5L9 20l-6 1Zm10-9 4 4',
    day:'M12 1v3m0 16v3M1 12h3m16 0h3M4 4l2 2m12 12 2 2M4 20l2-2M18 6l2-2M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0'
  };
  const icon = key => `<svg aria-hidden="true" viewBox="0 0 24 24"><path d="${icons[key]}"/></svg>`;
  const escape = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;');
  const tool = (action, glyph, label, extras = '') => `<button class="nd-tool" data-act="${action}" title="${escape(label)}" aria-label="${escape(label)}" ${extras}>${icon(glyph)}</button>`;
  stage.querySelectorAll('[data-glyph]').forEach(node => { node.innerHTML = icon(node.dataset.glyph); });

  const themes = Array.from(document.querySelectorAll('#themes-list button'), b => ({
    id: b.dataset.theme, label: b.textContent.trim(), colors: b.getAttribute('style')
  }));
  const defaults = {
    theme:'pixel', notch:'follow', widget:'follow', widgetOn:false, widgetSize:'small',
    panorama:true, hover:true, finish:true, marks:'logos', markSize:'medium', detail:'detailed',
    group:true, tree:'expanded', order:'attention', showDone:true, title:'session', maxMarks:6,
    claude:true, codex:true, glm:true, answer:true, autoOpen:true, alerts:true, awake:false,
    sounds:false, volume:35, requestTone:'glass', doneTone:'drop', errorTone:'pulse',
    chips:'low', threshold:20, period:'short', house:false, layout:'islands', fps:30,
    hookClaude:true, hookCodex:true, hookGLM:true, compact:false
  };
  const storeKey = 'agent-notch.demo.v1';
  const prefs = {...defaults};
  // Keep the experiment in this tab. The only shareable setting is a public theme ID.
  try {
    const saved = JSON.parse(sessionStorage.getItem(storeKey) || '{}');
    for (const [k,v] of Object.entries(defaults)) {
      if (typeof saved[k] === typeof v && (typeof v !== 'string' || /^[a-z]+$/.test(saved[k]))) prefs[k] = saved[k];
    }
  } catch { /* Storage may be disabled. */ }
  const linkTheme = new URL(location.href).searchParams.get('theme');
  const validTheme = id => themes.some(s => s.id === id);
  if (validTheme(linkTheme)) prefs.theme = linkTheme;
  if (!validTheme(prefs.theme)) prefs.theme = defaults.theme;
  document.dispatchEvent(new CustomEvent('notch:theme',{detail:prefs.theme}));
  const skin = (element, surface = 'theme') => {
    const target = prefs[surface];
    element.dataset.skin = validTheme(target) ? target : prefs.theme;
    element.classList.toggle('nd-black', target === 'black');
  };
  const labels = {
    waiting:t('Needs you','Ждёт вас'), working:t('Working','В работе'), done:t('Done','Готово'),
    error:t('Error','Ошибка'), all:t('All','Все')
  };
  const mem = {};
  const view = {filter:'all', query:'', folded:new Set(), active:'list', project:'', tab:'search',
    searching:false, expanded:true, scenario:'request', step:'ask', result:'', agent:'', back:'list'};
  const examples = [
    ['claude','claude','Claude Code','Atlas',t('Trail tests','Тесты маршрутов'),'npm test -- trails','Opus',6,42,.61,'trail-tests'],
    ['codex','codex','Codex','Atlas',t('Offline maps','Офлайн-карты'),'Edit · TileCache.swift','Astra',12,66,.86,'offline-maps'],
    ['helper','codex','Codex','Atlas',t('Route search','Поиск маршрутов'),'swift test --filter SearchTests','Luna',2,27,.09,'offline-maps','codex'],
    ['glm','glm','GLM','Tidepool',t('Tide chart labels','Подписи на графике'),t('Fixed the time zone','Исправил часовой пояс'),'GLM-5',8,30,.13,'tide-chart'],
    ['lint','codex','Codex','Tidepool',t('Type check','Проверка типов'),'npm run check','Astra',14,86,.58,'tide-types'],
    ['route','claude','Claude Code','Atlas',t('Elevation profile','Профиль высот'),'Edit · Elevation.swift','Sonnet',11,76,.24,'elevation'],
    ['dock','codex','Codex','Tidepool',t('Weather station','Метеостанция'),'Edit · Weather.ts','Astra',4,25,.07,'station'],
    ['harbor','claude','Claude Code','Tidepool',t('Tide table','Таблица приливов'),'Edit · Pier.tsx','Opus',8,44,.21,'pier'],
    ['colors','glm','GLM','Tidepool',t('Night mode','Ночной режим'),'Edit · Theme.ts','GLM-5',5,33,.11,'dark']
  ];
  const allAgents = examples.map(([id,vendor,name,project,title,activity,model,minutes,context,cost,branch,parent]) =>
    ({id,vendor,name,project,title,activity,model,minutes,context,cost,branch,parent}));
  let timer, peekTimer, messageTimer, disposeDesk, audioContext;
  function notify(message) {
    clearTimeout(messageTimer);
    $('#nd-tip').textContent = message;
    messageTimer = setTimeout(() => { $('#nd-tip').textContent = ''; }, 2700);
  }
  function tone(key, preview = false) {
    const kind = prefs[key];
    if ((!prefs.sounds && !preview) || kind === 'off') return;
    try {
      audioContext ||= new AudioContext();
      const ctx = audioContext;
      if (ctx.state === 'suspended') ctx.resume().catch(() => {});
      const osc = ctx.createOscillator(), gain = ctx.createGain(), start = ctx.currentTime;
      const hz = {glass:980, drop:620, pulse:330}[kind];
      osc.frequency.setValueAtTime(hz,start);
      osc.frequency.exponentialRampToValueAtTime(kind === 'drop' ? hz * 1.4 : hz * .87, start + .16);
      gain.gain.setValueAtTime(0,start);
      gain.gain.linearRampToValueAtTime(prefs.volume * .0014, start + .008);
      gain.gain.exponentialRampToValueAtTime(.0001,start+.36);
      osc.connect(gain).connect(ctx.destination); osc.start(); osc.stop(start+.4);
    } catch { notify(t('Audio preview unavailable','Звук в этом браузере недоступен')); }
  }
  const hook = vendor => ({codex:prefs.hookCodex, claude:prefs.hookClaude, glm:prefs.hookGLM})[vendor];
  function agents(includeDone = false) {
    const {scenario:s,step} = view;
    const records = allAgents.slice(0, s === 'busy' ? 9 : s === 'issue' ? 5 : 4);
    const list = records.map(item => {
      const row = {...item, state:item.id === 'glm' ? 'done' : 'working'};
      if (item.id === 'claude') {
        if (s === 'question') Object.assign(row,{title:t('Download maps','Загрузка карт'),activity:t('Which area should I download?','Какую область скачать?')});
        if (s === 'plan') Object.assign(row,{title:t('Plan offline routing','План навигации'),activity:t('Review the plan','Проверьте план')});
        if (!['issue','auto'].includes(s)) {
          row.state = step === 'ask' ? 'waiting' : step === 'run' ? 'working' : 'done';
          if (step !== 'ask') row.activity = resultText();
        }
      }
      if (item.id === 'codex' && s === 'auto') {
        row.state = step === 'done' ? 'done' : 'working';
        row.activity = step === 'done' ? t('Tests passed','Тесты прошли') : t('Codex is reviewing the command','Codex проверяет команду');
      }
      if (item.id === 'lint' && s === 'issue') {
        row.state = step === 'run' ? 'working' : step === 'done' ? 'done' : 'error';
        if (step === 'done') row.activity = t('No type errors','Ошибок типов нет');
      }
      return row;
    });
    return list.filter(a => prefs[a.vendor] && (includeDone || a.state !== 'done' || prefs.showDone) && (!a.parent || prefs.tree !== 'hidden'));
  }
  function resultText() {
    if (view.step === 'deny') return t('Declined. Nothing ran.','Отклонено. Ничего не запущено.');
    if (view.step === 'run') return t('Working…','В работе…');
    if (view.result) return view.result;
    if (view.scenario === 'issue') return t('No type errors','Ошибок типов нет');
    if (view.scenario === 'plan') return t('Plan accepted','План принят');
    return t('12 tests passed','12 тестов прошли');
  }
  function glyph(vendor, state, small = false) {
    return `<i class="pixel ${vendor} nd-${state} ${small ? 'nd-mini' : ''}" aria-hidden="true"><b>${vendor === 'glm' ? 'Z' : vendor === 'claude' ? 'C' : 'X'}</b></i>`;
  }
  function taskName(a) {
    return prefs.title === 'branch' ? a.branch : prefs.title === 'vendor' ? a.name : a.title;
  }
  function summary(list) {
    return list.find(a=>a.state==='waiting') || list.find(a=>a.state==='error') || list.find(a=>a.state==='working') || list[0];
  }
  function paintWing(list) {
    const wing = $('.wing');
    // The wing ends before the Finder menu, even if a large count is selected.
    const menuEnd = screen.querySelector('.menu i').getBoundingClientRect().left;
    const available = notch.getBoundingClientRect().left - menuEnd;
    const markWidth = matchMedia('(max-width:700px)').matches ? 16 : 21;
    wing.innerHTML = list.length > prefs.maxMarks || list.length*markWidth+18 > available
      ? ['working','waiting','error','done'].map(key=>{
          const count = list.filter(a=>a.state===key).length;
          return count ? `<b class="nd-${key}">${count}</b>` : '';
        }).join('')
      : list.map(a=>glyph(a.vendor,a.state,!!a.parent)).join('');
    wing.hidden = !list.length;
  }
  function paintPeek(list, force = false, focusAgent) {
    const a = focusAgent || summary(list);
    skin(peek,'notch');
    peek.innerHTML = a ? `${glyph(a.vendor,a.state)}<span><b>${a.name} · ${a.project}</b><small>${a.title}</small></span><em class="nd-${a.state}">${labels[a.state]}</em>` : t('No sessions','Нет сессий');
    peek.hidden = !force && (view.expanded || !prefs.hover);
  }
  function paintWidget(list) {
    widget.hidden = !prefs.widgetOn;
    if (widget.hidden) return widget.replaceChildren();
    skin(widget,'widget');
    widget.dataset.size = prefs.widgetSize;
    widget.innerHTML = `<button data-act="toggle" class="nd-widget-head">Agent Notch <b>${list.length}</b></button>` +
      (prefs.widgetSize === 'large' ? panorama() : '') +
      list.slice(0, prefs.widgetSize==='small' ? 2 : 5).map(a=>`<button data-act="agent" data-id="${a.id}">${glyph(a.vendor,a.state)}<span>${a.title}</span>${icon(a.state)}</button>`).join('');
  }
  function panorama() {
    return `<div class="nd-piers">${['Atlas','Tidepool'].map(name=>`<button data-act="project" data-id="${name}" title="${name}" aria-label="${name}" aria-pressed="${view.project===name}"><span>${name}</span></button>`).join('')}</div>`;
  }
  function ticket(a) {
    const s = view.scenario;
    const final = view.step !== 'ask';
    const question = s === 'question';
    const plan = s === 'plan';
    let body;
    if (final) {
      body = `<div class="nd-result" role="status">${view.step==='run' ? icon('working') : icon(view.step==='deny' ? 'close' : 'done')}<span>${resultText()}</span>
        <button id="again" data-act="again">${t('Replay','Повторить')}</button></div>`;
    } else if (s === 'issue') {
      body = `<code>TS2322 · TideTable.tsx:42</code><div class="nd-answers"><button data-act="retry" class="nd-main">${t('Retry check','Повторить проверку')}</button>
        <button data-act="log" data-id="lint">${t('View log','Открыть лог')}</button></div>`;
    } else {
      const bypass = !prefs.answer || !hook(a.vendor);
      const message = bypass ? `<div class="nd-handback">${t('Answer in Claude Code.','Ответьте в Claude Code.')} <button data-act="reconnect">${t('Enable in demo','Включить в демо')}</button></div>` : '';
      const what = question ? `<p>${a.activity}</p>` : plan ? `<ol><li>${t('Cache trail maps locally','Сохранить карты локально')}</li><li>${t('Test offline routing','Проверить маршруты без сети')}</li></ol>` : `<code>npm test -- trails</code>`;
      const answers = question ? `<button class="nd-main" data-act="route">${t('This route','Только маршрут')}</button>
        <button data-act="region">${t('Entire region','Весь регион')}</button>` :
        `<button id="allow" class="nd-main" data-act="allow">${plan ? t('Accept plan','Принять план') : t('Allow','Разрешить')}</button>
        <button id="deny" data-act="deny">${plan ? t('Send back','Вернуть') : t('Deny','Отклонить')}</button>
        <button class="nd-hand" data-act="hand">${t('In agent window','В окне агента')}</button>`;
      body = what + (message || `<div class="nd-answers">${answers}</div>`);
    }
    const label = final ? (view.step === 'deny' ? t('Declined','Отклонено') : labels[a.state]) :
      question ? t('Question','Вопрос') : plan ? t('Plan','План') : s === 'issue' ? labels.error : t('Permission','Разрешение');
    return `<div class="nd-ticket nd-${a.state}">
      <button class="nd-line" data-act="agent" data-id="${a.id}">${glyph(a.vendor,a.state)}<b>${a.name}</b>
      <span>${a.project}</span><em>${icon(a.state)}${label}</em></button>${body}</div>`;
  }
  function agentRow(a) {
    const helper = a.parent && view.filter === 'all' && !view.query;
    const brief = prefs.detail === 'brief', all = prefs.detail === 'everything';
    return `<button class="nd-row nd-${a.state} ${helper?'nd-child':''}" data-act="agent" data-id="${a.id}">
        ${glyph(a.vendor,a.state,helper)}
        <span class="nd-row-title"><span><b>${taskName(a)}</b> <small>${a.name}</small></span>
          ${brief ? '' : `<small>${a.activity}</small>`}
          ${all ? `<small>${a.model} · ${a.branch} · $${a.cost.toFixed(2)}</small>` : ''}
        </span>
        <span class="nd-status">${icon(a.state)}${labels[a.state]}</span>
        <small class="nd-time">${a.minutes}${t('m','м')}</small>
        ${brief?'':`<span class="nd-ring" title="${t('Context','Контекст')} ${a.context}%" style="--pct:${a.context}%"></span>`}
      </button>`;
  }
  function paintRows(list) {
    const scope = list.filter(a => !view.project || view.project === a.project);
    const counts = {all:scope.length, waiting:0,working:0,done:0};
    for (const a of scope) counts[a.state==='error'?'waiting':a.state]++;
    $('#nd-filters').innerHTML = Object.entries(counts).filter(([id,count])=>count || id==='all' || id===view.filter)
      .map(([id,count])=>`<button data-act="filter" data-id="${id}" aria-pressed="${view.filter===id}" class="nd-${id}">${id==='all' ? '' : icon(id)}${labels[id]} <b>${count}</b></button>`).join('');
    const match = a => view.filter==='all' || view.filter===a.state || (view.filter==='waiting' && a.state==='error');
    const words = view.query.toLowerCase().trim().split(/\s+/);
    const rows = scope.filter(a => match(a) && words.every(word => [a.title,a.name,a.project,a.model,a.branch,a.activity,a.state,labels[a.state]]
      .some(value=>value.toLowerCase().includes(word))));
    const key = view.scenario==='issue' ? 'lint' : 'claude';
    const request = rows.find(a=>a.id===key);
    const featured = view.scenario !== 'auto' && request;
    const byId = new Map(rows.map(a=>[a.id,a]));
    const parentOf = a => byId.get(a.parent) || a;
    const sorted = rows.filter(a=>a!==featured).sort((a,b) => {
      const left = parentOf(a), right = parentOf(b);
      if (left===right) return Number(!!a.parent)-Number(!!b.parent);
      if (prefs.order==='name') return taskName(left).localeCompare(taskName(right));
      if (prefs.order==='recent') return left.minutes - right.minutes;
      return Number(left.state==='done')-Number(right.state==='done');
    });
    let content = featured ? ticket(featured) : '';
    if (view.project) content += `<button class="nd-clear" data-act="project" data-id="${view.project}">${icon('close')}${view.project} · ${t('Show all','Показать все')}</button>`;
    if (view.scenario==='auto' && rows.some(a=>a.id==='codex')) {
      const message = view.step==='done' ? t('Codex finished the review. Tests passed.','Codex завершил проверку. Тесты прошли.') :
        t('Codex reviews this command. No answer needed.','Команду проверяет Codex. Отвечать не нужно.');
      content += `<div class="nd-auto">${icon(view.step==='done'?'done':'working')}${message}</div>`;
    }
    const projects = prefs.group ? [...new Set(sorted.map(a=>a.project))] : [''];
    for (const project of projects) {
      const group = sorted.filter(a=>!project || a.project===project);
      const folded = project && view.folded.has(project) && !view.query;
      if (project) content += `<button class="nd-group" data-act="fold" data-id="${project}" aria-expanded="${!folded}">
        ${icon('folder')}${project} <span>${group.length}</span>${icon('down')}</button>`;
      if (!folded) for (const a of group) {
        if (prefs.tree==='collapsed' && a.parent && !view.query && !view.openTree && group.some(b=>b.id===a.parent)) {
          content += `<button class="nd-more" data-act="tree">↳ ${t('Show helper','Показать субагента')}</button>`;
        } else content += agentRow(a);
      }
    }
    if (!sorted.length && !featured) {
      content += `<div class="nd-empty">${t('No matching sessions','Подходящих сессий нет')}
        <button data-act="${list.length?'clear':'show-all'}">${t('Show all agents','Показать всех агентов')}</button></div>`;
    }
    $('#nd-rows').innerHTML = content;
  }
  function paintPanel(list) {
    skin(panel);
    const ctl = t('Settings','Настройки');
    const count = prefs.period === 'short' ? 16 : 54;
    const showLimit = prefs.chips==='always' || (prefs.chips === 'low' && count<=prefs.threshold);
    const vendorTotals = [...new Set(list.map(a=>a.vendor))].map(id=>{
      const group = list.filter(a=>a.vendor === id);
      return `<span>${glyph(id,group[0].state,true)}${group.length} ${id==='claude' ? 'Claude' : group[0].name}</span>`;
    }).join('');
    const oldScroll = $('#nd-rows')?.scrollTop || 0;
    const search = document.activeElement?.id==='nd-query' ? document.activeElement : null;
    panel.innerHTML = `<div class="nd-panel-bar">
      <button class="nd-product" data-act="commands" title="${t('Search & daily report','Поиск и итоги дня')}"><img src="${base}media/icon.png" width="23" height="23" alt="">Agent Notch</button>
      ${tool('awake','coffee',t('Keep awake in demo','Без сна в демо'),`aria-pressed="${prefs.awake}" id="nd-awake"`)}
      ${tool('history','clock',t('Catch up','Сводка'))}
      ${tool('search','search',t('Find a session','Найти сессию'),`aria-expanded="${view.searching}"`)}
      ${tool('prompts','prompts',t('Prompts and skills','Промпты и скиллы'))}
      ${tool('settings','gear',ctl,'id="nd-gear"')}
    </div>
    ${prefs.panorama && !prefs.compact && !view.searching ? panorama() : ''}
    ${view.searching ? `<div class="nd-search">${icon('search')}<input id="nd-query" type="search" aria-label="${t('Search agents','Поиск агентов')}" placeholder="${t('Name, project, branch…','Имя, проект, ветка…')}" value="${escape(view.query)}">${tool('search','close',t('Close search','Закрыть поиск'))}</div>` : ''}
    <div id="nd-filters"></div><div id="nd-rows"></div>
    <div class="nd-foot">${vendorTotals}
      ${showLimit && list.some(a=>a.vendor==='codex') ? `<button data-act="limits" class="nd-budget">Codex ${count}%</button>` : ''}
      ${tool('day','day',t('My day','Мой день'))}</div>`;
    paintRows(list);
    $('#nd-rows').scrollTop = oldScroll;
    if (search && view.searching && !panel.hidden) {
      $('#nd-query').focus({preventScroll:true});
      $('#nd-query').setSelectionRange(search.selectionStart,search.selectionEnd);
    }
  }
  const house = window.notchHouse($('#nd-house'),{base,lang});
  function paint() {
    const list = agents();
    screen.dataset.marks = prefs.marks;
    screen.dataset.size = prefs.markSize;
    screen.dataset.step = view.step;
    screen.dataset.view = view.active;
    screen.classList.toggle('nd-compact',prefs.compact);
    const prefsOpen = view.active === 'settings';
    const side = view.active !== 'list' && !prefsOpen;
    panel.hidden = !view.expanded || ((side || prefsOpen) && compact.matches);
    panel.inert = panel.hidden;
    detail.hidden = !side;
    editor.hidden = !prefsOpen;
    $('#settings').setAttribute('aria-expanded',String(prefsOpen));
    notch.setAttribute('aria-expanded',String(!panel.hidden));
    paintWing(list);
    paintPanel(list);
    paintWidget(list);
    peek.hidden = true;
    $('#nd-house').hidden = !prefs.house;
    $('#nd-launch-house').setAttribute('aria-pressed',String(prefs.house && !view.expanded));
    screen.querySelector('.menu strong:last-child').textContent = prefs.house ? '19:15' : '9:41';
    $('#nd-house-tools').hidden = !prefs.house || prefsOpen || side || view.expanded;
    if (prefs.house) {
      $('#nd-house-tools').innerHTML = `<button data-act="home">${icon('house')}${t('All rooms','Весь дом')}</button>
        <button data-act="toggle">${t('Agents','Агенты')}</button>${tool('settings','gear',t('Settings','Настройки'))}`;
    }
    house.update({enabled:prefs.house,layout:prefs.layout,fps:prefs.fps,agents:list.filter(a=>a.vendor!=='glm')});
  }
  const library = window.notchLibrary({t,icon,escape,notify,tool});
  let page = 'appearance', prefsWindow;
  function showSettings(section = page) {
    page = section;
    navigate('settings');
    prefsWindow.open(section);
  }
  function navigate(mode, focus = true) {
    clearTimeout(peekTimer);
    disposeDesk?.();
    disposeDesk = null;
    if (mode!=='list' && focus && !full.open && stage.contains(document.activeElement)) {
      const area=stage.getBoundingClientRect();
      if (area.top<0 || area.bottom>innerHeight) $('#demo').scrollIntoView({block:'start',behavior:'instant'});
    }
    view.active = mode;
    view.expanded = true;
    paint();
    if (mode === 'settings' || mode === 'list') return;
    skin(detail);
    const title = mode==='agent' ? t('Agent card','Карточка агента') :
      mode==='library' ? t('Prompts & skills','Промпты и скиллы') : 'Agent Notch';
    const back = mode==='agent' && view.back==='commands';
    detail.innerHTML = `<div class="nd-titlebar">${back ? tool('commands','back',t('Back','Назад')) : ''}<b>${title}</b>
      ${tool('close','close',t('Back to list','К списку'))}</div><div class="nd-body"></div>`;
    const root = detail.querySelector('.nd-body');
    if (mode === 'library') library.mount(root);
    else {
      disposeDesk = window.notchDesk(root, {mode, id:view.agent, tab:mode==='agent'?view.agentTab:view.tab,
        agents:agents(mode==='agent'), focus, t, base, notify, scenario:view.scenario, step:view.step,
        answer:()=>{ clearQuery(); navigate('list'); $('#nd-rows').scrollTop=0; },
        memory:mem, alerts:prefs.alerts, openAgent, onTab:tab=>{ if (mode==='agent') view.agentTab=tab; else view.tab=tab; },
        enableAlerts:()=>{change('alerts',true); navigate('commands');},
        settings:()=>showSettings(), prompts:()=>navigate('library')});
    }
    if (focus && !detail.contains(document.activeElement)) detail.querySelector('[data-act=close]').focus({preventScroll:true});
  }
  function openAgent(id, tab='overview') {
    view.agentTab = tab;
    view.back = view.active === 'commands' ? 'commands' : 'list';
    view.agent = id;
    navigate('agent');
  }
  function change(key, value) {
    prefs[key] = value;
    if (key === 'tree') view.openTree = false;
    if (['claude','codex','glm','showDone','tree'].includes(key)) clearQuery();
    if (key === 'theme') {
      document.dispatchEvent(new CustomEvent('notch:theme',{detail:value}));
      const url = new URL(location.href);
      if (url.searchParams.has('theme')) { url.searchParams.set('theme',value); history.replaceState(null,'',url); }
    }
    try { sessionStorage.setItem(storeKey,JSON.stringify(prefs)); } catch {}
    paint();
    if (!detail.hidden) skin(detail);
  }
  function clearQuery() {
    Object.assign(view,{query:'', project:'', filter:'all', searching:false, openTree:false});
    view.folded.clear();
  }
  function toggle(open) {
    if (view.active!=='list') navigate('list');
    view.expanded = open;
    paint();
    if (!open) notch.focus({preventScroll:true});
  }
  function start(value = scenario.value, opening = true) {
    clearTimeout(timer);
    clearTimeout(peekTimer);
    $('#nd-tip').textContent = '';
    clearQuery();
    scenario.value = value;
    Object.assign(view,{scenario:value,step:'ask',result:''});
    navigate('list');
    $('#nd-rows').scrollTop=0;
    const source = ['auto','issue'].includes(value) ? 'codex' : 'claude';
    if (opening && !prefs[source]) {
      notify(t('This agent is hidden. Enable it in Settings → List.', 'Агент скрыт. Включите его в разделе «Настройки → Список».'));
    } else if (!prefs.autoOpen && opening && source==='claude') {
      toggle(false);
      paintPeek(agents(),true);
    }
    if (value === 'auto') finishAfterDelay();
    else if (opening && prefs[source]) tone(value === 'issue' ? 'errorTone' : 'requestTone');
  }
  function finishAfterDelay() {
    view.step = 'run';
    paint();
    timer = setTimeout(()=>{
      view.step = 'done';
      const previous = document.activeElement?.id;
      paint();
      if (view.active==='agent' || view.active==='commands') navigate(view.active,false);
      if (previous==='again') $('#again')?.focus({preventScroll:true});
      if (prefs.finish && view.active === 'list') {
        const id = {auto:'codex',issue:'lint'}[view.scenario] || 'claude';
        const done = agents().find(a=>a.id===id);
        if (done) {
          paintPeek(agents(), true, done);
          peekTimer = setTimeout(()=> { peek.hidden = true; }, 2450);
        }
      }
      tone('doneTone');
    },1650);
  }
  function decide(action) {
    if (view.active !== 'list') navigate('list');
    clearTimeout(timer);
    if (action==='hand') {
      view.step='handoff';
      view.result=t('Sent back to Claude Code','Вернули в Claude Code');
      paint();
    } else if (action==='deny') {
      view.step='deny';
      paint();
    } else {
      if (action==='route') view.result=t('Route downloaded','Маршрут загружен');
      if (action==='region') view.result=t('Region downloaded','Регион загружен');
      finishAfterDelay();
    }
    $('#again')?.focus({preventScroll:true});
  }
  function closePanel() {
    navigate('list');
    $('#nd-gear').focus({preventScroll:true});
  }
  function commands(tab) {
    view.tab = tab;
    navigate('commands');
  }
  function resetPrefs() {
    Object.assign(prefs,defaults);
    library.reset();
    for (const key of Object.keys(mem)) delete mem[key];
    change('theme',defaults.theme);
    start('request',false);
    notify(t('Demo reset','Демо сброшено'));
  }
  function houseView(project) {
    if (!prefs.house) change('house',true);
    toggle(false);
    if (project) house.focus(project);
    else house.resetView();
  }
  let inlineScroll;
  function expand() {
    if (full.open) return full.close();
    // Reserve the desktop's place so scroll anchoring cannot follow the next section.
    inlineScroll = scrollY;
    $('#demo').style.minHeight = $('#demo').offsetHeight+'px';
    full.append(stage);
    full.showModal();
    $('#expand').innerHTML = icon('shrink');
    $('#expand').setAttribute('aria-label',t('Exit full screen','Выйти из полноэкранного режима'));
    $('#expand').focus({preventScroll:true});
    paint();
  }
  full.addEventListener('close',()=>{
    full.before(stage);
    $('#demo').style.minHeight = '';
    window.scrollTo({top:inlineScroll,behavior:'instant'});
    $('#expand').innerHTML = icon('expand');
    $('#expand').setAttribute('aria-label',t('Full screen','Во весь экран'));
    $('#expand').focus({preventScroll:true});
    paint();
  });
  const commandsByAction = {
    settings:()=>view.active==='settings' ? closePanel() : showSettings(),
    close:closePanel, limits:()=>showSettings('limits'), toggle:()=>toggle(!view.expanded),
    search:()=>{
      view.searching = !view.searching; view.query = '';
      paint();
      (view.searching ? $('#nd-query') : panel.querySelector('[data-act=search]')).focus({preventScroll:true});
    },
    commands:()=>commands(view.active==='agent' ? view.tab : 'search'), history:()=>commands('recap'),
    prompts:()=>navigate('library'), day:()=>commands('day'), agent:openAgent, log:id=>openAgent(id,'log'), again:()=>start(),
    filter:id=>{ view.filter = view.filter===id ? 'all' : id; paintRows(agents()); $('#nd-rows').scrollTop=0; },
    fold:id=>{ if (view.folded.has(id)) view.folded.delete(id); else view.folded.add(id); paintRows(agents()); },
    tree:()=>{ view.openTree = true; paintRows(agents()); },
    project:id=>{
      view.project = view.project===id ? '' : id;
      view.filter='all';
      view.folded.delete(id);
      navigate('list');
      $('#nd-rows').scrollTop=0;
    },
    awake:()=>{
      change('awake',!prefs.awake);
      if (view.active==='settings') prefsWindow.refresh();
      notify(prefs.awake ? t('Keep awake is on in the demo only','«Без сна» включено только в демо') : t('Keep awake is off','«Без сна» выключено'));
    },
    reconnect:()=>{ change('hookClaude',true); change('answer',true); if(view.active==='settings') prefsWindow.refresh(); },
    clear:()=>{ clearQuery(); paint(); },
    'show-all':()=>{
      Object.assign(prefs,{claude:true,codex:true,glm:true,showDone:true});
      change('tree','expanded');
      if(view.active==='settings') prefsWindow.refresh();
    },
    home:()=>house.resetView(),
    house:()=>{
      if (prefs.house && !view.expanded) toggle(true);
      else houseView();
      $('#demo').scrollIntoView({block:'start',behavior:'instant'});
    }
  };
  stage.addEventListener('click', event => {
    const target = event.target.closest('[data-act]');
    if (!target || target.closest('#nd-settings,.nd-desk,.nd-library')) return;
    const {act,id} = target.dataset;
    if (['allow','deny','hand','retry','route','region'].includes(act)) decide(act);
    else commandsByAction[act]?.(id);
    if (event.detail===0 && !target.isConnected && document.activeElement===document.body) {
      stage.querySelector(`[data-act="${act}"]${id?`[data-id="${id}"]`:''}`)?.focus({preventScroll:true});
    }
  });
  panel.addEventListener('input',event=>{
    if (event.target.id!=='nd-query') return;
    view.query=event.target.value; paintRows(agents());
  });
  notch.onclick=()=>toggle(panel.hidden);
  notch.onpointerenter = event=>{
    if (event.pointerType==='mouse' && prefs.hover && !view.expanded) paintPeek(agents());
  };
  notch.onpointerleave = ()=>{ if (!view.expanded) peek.hidden=true; };
  peek.onclick = ()=>toggle(true);
  notch.oncontextmenu = event=>{ event.preventDefault(); showSettings(); };
  scenario.onchange = ()=>start();
  $('#settings').onclick = () => commandsByAction.settings();
  $('#expand').onclick = expand;
  $('#reset').onclick = ()=>start();
  stage.addEventListener('keydown', event=>{
    if (event.defaultPrevented) return;
    const key = event.code;
    const typing = event.target.matches('input,textarea,select');
    if (event.key === 'Escape') {
      if (view.active!=='list') closePanel();
      else if (view.searching) commandsByAction.search();
      else if (full.open) full.close();
      else toggle(false);
      event.preventDefault();
      return;
    }
    if ((event.metaKey || event.ctrlKey) && key==='KeyF' && view.active==='settings') {
      event.preventDefault();
      $('#nd-find').focus();
      return;
    }
    if (event.target.id==='nd-query' && !event.isComposing && event.key==='Enter') {
      panel.querySelector('.nd-row,.nd-line')?.click(); return;
    }
    if (typing || !event.ctrlKey || !event.altKey) return;
    if (key==='KeyA') toggle(panel.hidden);
    else if (key==='KeyK') commands('search');
    else if (key==='KeyP') navigate('library');
    else if (view.active==='list' && !panel.hidden && ['KeyY','KeyN'].includes(key) && view.scenario==='request') {
      $(key==='KeyY'?'#allow':'#deny')?.click();
    } else return;
    event.preventDefault();
  });
  compact.addEventListener('change',()=>paint());
  new ResizeObserver(()=>paintWing(agents())).observe(screen);
  prefsWindow = window.notchSettings(editor,{t,icon,escape,tool,prefs,change,notify,themes,tone,library,
    close:closePanel, widgetView:()=>toggle(false), houseView, reset:resetPrefs, commands, active:section=>{ page=section; },
    openPrompts:()=>navigate('library'),
    previewNotch:()=>{
      paintPeek(agents(),true);
      clearTimeout(peekTimer);
      peekTimer = setTimeout(()=> { peek.hidden=true; },2600);
    },
    trigger:()=>start('request')
  });
  document.addEventListener('notch:gallery',event=>{
    if (!validTheme(event.detail)) return;
    change('theme',event.detail);
    if (!editor.hidden) prefsWindow.refresh();
  });
  $('#apply-theme').onclick=()=>{
    change('theme',$('#themes-list [aria-pressed=true]').dataset.theme);
    navigate('list');
    location.hash='demo';
    $('#demo').scrollIntoView({block:'start'});
    notch.focus({preventScroll:true});
  };
  $('#peek').setAttribute('data-compact','');
  widget.setAttribute('data-compact','');
  scenario.value='request';
  start('request',false);
  const target = new URL(location.href).searchParams.get('demo');
  if (target==='settings') showSettings('appearance');
  else if (target==='house') houseView();
  else if (target==='day') commands('day');
  else if (target==='prompts') navigate('library');
})();
