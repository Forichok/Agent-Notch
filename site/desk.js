(() => {
  const paths = {
    star: 'M12 2l3 6.5 7 1-5 5 1 7-6-3.5-6 3.5 1-7-5-5 7-1z',
    next: 'm9 6 6 6-6 6',
    copy: 'M9 8h11v13H9zM5 16H3V3h11v2',
    search: 'M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0Zm-2 5 6 6',
    check: 'm4 12 5 5 11-11',
    error: 'm6 6 12 12M6 18 18 6',
    branch: 'M8 5a2 2 0 1 1-4 0 2 2 0 1 1 4 0Zm12 0a2 2 0 1 1-4 0 2 2 0 1 1 4 0ZM8 19a2 2 0 1 1-4 0 2 2 0 1 1 4 0ZM6 7v10M18 7c0 8-12 3-12 10',
    download: 'M12 3v12M6 9l6 6 6-6M3 16v5h18v-5',
    play: 'm6 4 13 8-13 8Z',
    pause: 'M7 5v14M17 5v14',
    pulse: 'M2 12h5l3-9 4 18 3-9h5',
  };

  function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const path = document.createElementNS(svg.namespaceURI, 'path');
    path.setAttribute('d', paths[name]);
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('aria-hidden', 'true');
    svg.append(path);
    return svg;
  }

  function el(tag, classes, ...contents) {
    const node = document.createElement(tag);
    node.className = classes;
    node.append(...contents);
    return node;
  }
  const span = (cls, ...contents) => el('span', cls, ...contents);
  const stack = (...contents) => el('div', 'ndd-stack', ...contents);
  const row = (...contents) => el('div', 'ndd-row', ...contents);
  const hint = text => span('ndd-muted', text);
  const label = text => span('ndd-label', text);

  function button(cls, action, ...contents) {
    const btn = el('button', cls, ...contents);
    btn.type = 'button';
    btn.onclick = action;
    return btn;
  }
  function tool(name, title, action) {
    const btn = button('ndd-tool', action, icon(name));
    btn.title = title;
    btn.setAttribute('aria-label', title);
    return btn;
  }

  function session(a, {t, scenario, step}) {
    const complete = a.state === 'done';
    const denied = step === 'deny' || step === 'handoff';
    if (a.id === 'claude' && (scenario === 'plan' || scenario === 'question')) {
      const plan = scenario === 'plan';
      return {
        prompts: [plan ? t('Plan how to build routes without a connection.', 'Составь план навигации без сети.')
          : t('Download the map for our hike.', 'Скачай карту для похода.')],
        plan: plan ? [t('Cache trail maps locally', 'Сохранить карты локально'), t('Test offline routing', 'Проверить маршруты без сети')]
          : [t('Find available maps', 'Найти доступные карты'), t('Download the chosen area', 'Скачать выбранную область')],
        count: plan ? 0 : complete && !denied ? 2 : 1,
        files: [], commands: [], last: a.activity,
      };
    }
    const tasks = {
      route: [t('Plot the elevation along the trail.', 'Построй профиль высот вдоль маршрута.'), 'Elevation.swift', 'swift build'],
      dock: [t('Show the latest weather station reading.', 'Покажи последние данные метеостанции.'), 'Weather.ts', 'npm test -- weather'],
      harbor: [t('Add low tide times to the pier table.', 'Добавь в таблицу время отлива у причала.'), 'Pier.tsx', 'npm test -- pier'],
    };
    if (tasks[a.id]) {
      const [task, file, command] = tasks[a.id];
      return {
        prompts: [task], plan: [t('Check the data source', 'Проверить источник данных'), task],
        count: 1, files: [[file, 18, 4]], commands: [[command, 'check']],
        last: t('The data is available offline.', 'Данные доступны без сети.'),
      };
    }
    switch (a.id) {
      case 'claude': {
        const tested = complete && !denied;
        return {
          prompts: [t('Add tests for trails that cross a map boundary.', 'Добавь тесты для троп, которые пересекают границу карты.'),
            t('Run the trail tests separately.', 'Запусти тесты троп отдельно.')],
          plan: [t('Check the trail fixtures', 'Проверить данные для тестов'), t('Cover boundary crossings', 'Добавить тесты перехода через границу'), t('Run the trail tests', 'Запустить тесты троп')],
          count: tested ? 3 : 2,
          files: [['tests/trails.test.ts', 23, 2]],
          commands: [...(denied || a.state === 'waiting' ? [] : [['npm test -- trails', tested ? 'check' : 'working']]), ['npm run build', 'check']],
          last: step === 'handoff' ? a.activity : denied ? t('Permission denied. The tests didn’t run.', 'Запуск отклонён. Тесты не выполнялись.') :
            tested ? a.activity : t('Added a case for a route that crosses two tiles.', 'Добавил маршрут, который проходит через два тайла.'),
        };
      }
      case 'helper':
        return {
          prompts: [t('Check that route search still works in airplane mode.', 'Проверь поиск маршрутов в авиарежиме.')],
          plan: [t('Build a local route index', 'Собрать локальный индекс маршрутов'), t('Run search tests offline', 'Запустить тесты поиска без сети')],
          count: 1,
          files: [['Tests/SearchTests.swift', 17, 0]],
          commands: [['swift test --filter SearchTests', 'working'], ['swift build', 'check']],
          last: t('The route index is ready.', 'Индекс маршрутов готов.'),
        };
      case 'lint':
        return {
          prompts: [t('Check the types in the tide table.', 'Проверь типы в таблице приливов.')],
          plan: [t('Update the table props', 'Обновить параметры таблицы'), t('Fix the missing station ID', 'Добавить отсутствующий ID станции')],
          count: complete ? 2 : 1,
          files: [['src/TideTable.tsx', 6, 3]],
          commands: [...(a.state === 'error' ? [] : [['npm run check', complete ? 'check' : 'working']]),
            ...Array(3).fill(['npm run check', 'error'])],
          last: complete ? a.activity : "TideTable.tsx(42,9) TS2322 · Type 'undefined' is not assignable to type 'string'.",
        };
      default:
        return {
          prompts: [t('Keep downloaded maps available when the phone loses signal.', 'Сохраняй скачанные карты, чтобы ими можно было пользоваться без сети.'),
            t('Check route search offline too.', 'Заодно проверь поиск маршрутов без сети.')],
          plan: [t('Index downloaded tiles', 'Проиндексировать скачанные тайлы'), t('Read missing tiles from the local cache', 'Загружать недостающие тайлы из кеша'), t('Test in airplane mode', 'Проверить в авиарежиме')],
          count: complete ? 3 : 1,
          files: [['Sources/TileCache.swift', 48, 9], ['Sources/MapStore.swift', 12, 4]],
          commands: [['swift test --filter TileCacheTests', 'check'], ['swift build', 'check']],
          last: complete ? a.activity : t('The cache survives a restart.', 'Кеш сохраняется после перезапуска.'),
        };
    }
  }

  window.notchDesk = function (root, api) {
    const {agents, t, memory, openAgent} = api;
    const card = api.mode === 'agent';
    const agent = agents.find(a => a.id === api.id);
    const pins = memory.pins ??= [];
    const tabs = card ? {
      overview: t('Overview', 'Обзор'), done: t('Done', 'Сделано'), remaining: t('Remaining', 'Осталось'),
      files: t('Files', 'Файлы'), log: t('Log', 'Лог'), prompts: t('Prompts', 'Запросы'),
    } : {
      search: t('Search', 'Поиск'), recap: t('Catch up', 'Сводка'),
      alerts: t('Alerts', 'Сигналы'), day: t('My day', 'Мой день'),
    };
    const states = {
      waiting: t('Waiting', 'Ждёт вас'), error: t('Error', 'Ошибка'), working: t('Working', 'В работе'), done: t('Done', 'Готово'),
    };
    const dot = state => span('ndd-dot ndd-' + state);
    const title = text => span('ndd-title', text);
    const pill = (text, action) => button('ndd-pill', action, text);
    const status = a => span('ndd-state ndd-' + a.state, dot(a.state), states[a.state]);
    const links = el('div', 'ndd-switch' + (card ? ' ndd-six' : ''));
    const body = stack();
    let leave;
    root.classList.add('nd-desk');
    if (card && !agent) {
      root.append(hint(t('This agent is hidden by the current filters.', 'Агент скрыт текущими фильтрами.')));
      return;
    }

    function go(tab) {
      leave?.();
      leave = null;
      body.replaceChildren();
      root.scrollTop = 0;
      for (const btn of links.children) btn.setAttribute('aria-pressed', btn.dataset.page === tab);
      api.onTab?.(tab);
      if (card) {
        details(agent, tab);
      } else {
        ({search, recap, alerts, day})[tab]();
      }
    }

    function sessionButton(a, subtitle = a.activity) {
      return button('ndd-entry', () => openAgent(a.id),
        span('ndd-grow', span('ndd-bold', a.title), hint(subtitle)), status(a), icon('next'));
    }

    function copy(text, desc) {
      return tool('copy', desc, async () => {
        try {
          await navigator.clipboard.writeText(text);
          api.notify(t('Copied', 'Скопировано'));
        } catch {
          api.notify(t('Select the text to copy it.', 'Выделите текст, чтобы скопировать его.'));
        }
      });
    }

    function details(a, tab) {
      const {prompts, plan, count, files, commands, last} = session(a, api);
      const current = plan[count];
      const totals = count + ' / ' + plan.length;
      const jump = (key, ...content) => button('ndd-jump', () => {
        go(key);
        links.querySelector('[data-page="' + key + '"]').focus({preventScroll:true});
      }, ...content);
      const delta = ([, plus, minus]) => span('ndd-delta', span('ndd-working', '+' + plus), span('ndd-error', '−' + minus));
      const message = (heading, text) => stack(row(label(heading), copy(text, t('Copy message', 'Скопировать сообщение'))), span('', text));
      if (tab === 'overview') {
        body.append(jump('prompts', row(label(t('Assignment', 'Задача')), icon('next')), span('ndd-bold', prompts[0])));
        const activity = jump('log', icon('pulse'), span('ndd-grow',
          label(a.state === 'waiting' ? t('Needs your input', 'Ждёт ответа') : t('Activity', 'Сейчас')),
          span('ndd-code', a.activity)), icon('next'));
        activity.classList.add('ndd-activity', 'ndd-' + a.state);
        if (a.state === 'waiting' && api.answer) activity.onclick = api.answer;
        const stage = !current ? t('Completed', 'Сделано') :
          a.state === 'working' ? t('In progress', 'В работе') : t('Up next', 'Дальше');
        body.append(activity, jump(current ? 'remaining' : 'done',
          row(label(stage), hint(totals)),
          meter(count * 100 / plan.length), span('', current || plan.at(-1))));
        const children = agents.filter(child => child.parent === a.id);
        if (children.length) body.append(label(t('Subagents', 'Субагенты')), ...children.map(child => sessionButton(child, child.name)));
        if (a.parent) {
          const parent = agents.find(other => other.id === a.parent);
          if (parent) body.append(label(t('Parent agent', 'Главный агент')), sessionButton(parent, parent.name));
        }
        if (files.length) body.append(jump('files', row(span('ndd-code', files[0][0].split('/').pop(), files.length > 1 ? ' +1' : ''), delta(files[0]), icon('next'))));
        if (a.state === 'error') body.append(span('ndd-code ndd-error', last));
        return;
      }
      if (tab === 'done' || tab === 'remaining') {
        const done = tab === 'done';
        body.append(row(label(t('Plan', 'План')), hint(totals)));
        const items = done ? plan.slice(0, count) : plan.slice(count);
        if (!items.length) body.append(hint(done ? t('No finished tasks yet', 'Пока нет завершённых задач') : t('No open tasks', 'Открытых задач нет')));
        items.forEach((text, i) => body.append(el('div', 'ndd-item', done ? span('ndd-working', icon('check')) :
          dot(i === 0 ? 'working' : 'done'), text)));
        if (!done) return;
        body.append(message(t('Last message', 'Последнее сообщение'), last));
      }
      if (tab === 'files') {
        if (!files.length) return body.append(hint(t('No changed files yet', 'Изменённых файлов пока нет')));
        body.append(row(label(t('Changed files', 'Изменённые файлы')), hint(files.length)));
        for (const file of files) body.append(el('div', 'ndd-item', span('ndd-code ndd-grow', file[0]), delta(file),
          copy(file[0], t('Copy path', 'Скопировать путь'))));
      }
      if (tab === 'prompts') {
        prompts.forEach((text, i) => {
          const block = message(i ? t('Follow-up', 'Следующий запрос') : a.parent ? t('Task from an agent', 'Задача от агента') : t('First prompt', 'Первый запрос'), text);
          block.classList.add('ndd-block');
          body.append(block);
        });
      }
      if (tab === 'log' && a.state === 'error') body.append(message(t('Errors and repeats', 'Ошибки и повторы'), last));
      if (tab === 'log' || tab === 'done') {
        if (!commands.length) {
          if (tab === 'log') body.append(hint(t('No commands or errors yet', 'Команд и ошибок пока нет')));
          return;
        }
        body.append(label(t('Recent commands', 'Последние команды')));
        for (const [command, result] of commands) {
          const mark = span('ndd-' + (result === 'error' ? 'error' : 'working'), icon(result === 'working' ? 'pulse' : result));
          mark.title = result === 'check' ? t('Succeeded', 'Успешно') : states[result];
          mark.setAttribute('role', 'img');
          mark.setAttribute('aria-label', mark.title);
          body.append(el('div', 'ndd-item', mark, span('ndd-code ndd-grow', command), copy(command, t('Copy command', 'Скопировать команду'))));
        }
      }
    }

    function meter(percent) {
      const fill = span('');
      fill.style.width = percent + '%';
      return span('ndd-meter', fill);
    }

    function search() {
      const input = el('input', '');
      input.type = 'search';
      input.placeholder = t('Project, agent or command', 'Проект, агент или команда');
      input.setAttribute('aria-label', input.placeholder);
      input.value = memory.query || '';
      const filters = row();
      const results = stack();
      results.classList.add('ndd-results');
      const phrases = [
        ['Waiting for me', 'Ждут меня', 'waiting'], ['Errors', 'Ошибки', 'error'], ['Done today', 'Готово сегодня', 'done'],
        ['Waiting', 'Ждут', 'waiting'], ['Working', 'В работе', 'working'], ['Done', 'Готово', 'done'],
      ];
      for (const [en,ru] of phrases.slice(0,3)) {
        const text = t(en,ru);
        filters.append(pill(text, () => {
          input.value = input.value === text ? '' : text;
          input.focus({preventScroll:true});
          update();
        }));
      }
      const entries = agents.map(a => ({
        id:a.id, name:a.title, note:a.name + ' · ' + a.project,
        tokens:[a.vendor, a.activity, a.model, a.branch], state:a.state, run:() => openAgent(a.id),
      }));
      for (const [id,name,tokens] of [
        ['recap',tabs.recap,'summary сводка'], ['alerts',tabs.alerts,'activity активность'],
        ['day',tabs.day,'gif replay таймлапс'], ['prompts',t('Prompts & skills', 'Промпты и скиллы'),''],
        ['settings',t('Settings', 'Настройки'),'theme тема'],
      ]) {
        const run = tabs[id] ? () => go(id) : api[id];
        if (run) entries.push({id,name,note:t('Command', 'Команда'),tokens:[tokens],run});
      }
      let cursor;
      function update(selected) {
        memory.query = input.value;
        let query = input.value.trim().toLowerCase().replace(/\s+/g,' ');
        for (const btn of filters.children) btn.setAttribute('aria-pressed', btn.textContent.toLowerCase() === query);
        let scope;
        for (const [en,ru,state] of phrases) {
          const prefix = [en,ru].map(s => s.toLowerCase()).find(s => query === s || query.startsWith(s + ' '));
          if (prefix) {
            scope = state;
            query = query.slice(prefix.length).trim();
            break;
          }
        }
        const items = entries.filter(item => {
          const fields = [item.name, item.note, ...item.tokens].join(' ').toLowerCase();
          return (!scope || item.state === scope) && query.split(' ').every(word => fields.includes(word));
        }).sort((a,b) => Number(pins.includes(b.id)) - Number(pins.includes(a.id)));
        cursor = Math.max(0, items.findIndex(item => item.id === selected));
        results.replaceChildren();
        items.forEach((item, index) => {
          const pinned = pins.includes(item.id);
          const pin = tool('star', (pinned ? t('Unpin', 'Открепить') : t('Pin', 'Закрепить')) + ' · ' + item.name, () => {
            if (pinned) pins.splice(pins.indexOf(item.id), 1);
            else pins.push(item.id);
            input.focus({preventScroll:true});
            update(item.id);
          });
          pin.setAttribute('aria-pressed', pinned);
          results.append(el('div', 'ndd-result' + (index === cursor ? ' ndd-selected' : ''),
            button('ndd-match', item.run, item.state ? dot(item.state) : icon('next'),
              span('ndd-bold', item.name), hint(item.note)), pin));
        });
        if (!items.length) results.append(hint(t('Nothing found. Try a project or a branch.', 'Ничего не найдено. Попробуйте название проекта или ветки.')));
      }
      input.oninput = () => update();
      input.onkeydown = event => {
        if (event.isComposing || !['ArrowUp','ArrowDown','Enter'].includes(event.key)) return;
        event.preventDefault();
        event.stopPropagation();
        const matches = results.querySelectorAll('.ndd-match');
        if (!matches.length) return;
        if (event.key === 'Enter') return matches[cursor].click();
        matches[cursor].parentElement.classList.remove('ndd-selected');
        cursor = (cursor + (event.key === 'ArrowUp' ? -1 : 1) + matches.length) % matches.length;
        matches[cursor].parentElement.classList.add('ndd-selected');
        matches[cursor].scrollIntoView({block:'nearest'});
      };
      body.append(el('div','ndd-field',icon('search'),input), filters, results, hint(t('↑↓ Choose   ↩ Open   ★ Favorites first', '↑↓ Выбрать   ↩ Открыть   ★ Избранное вверху')));
      update();
      if (api.focus && matchMedia('(pointer:fine)').matches) input.focus({preventScroll:true});
    }

    function recap() {
      const needsReply = a => a.state === 'waiting' || a.state === 'error';
      const pending = agents.filter(needsReply);
      const changes = agents.filter(a => !needsReply(a) && memory.reviewed?.[a.id] !== a.title + a.state);
      const heading = row(title(t('While you were away', 'Пока вас не было')));
      if (changes.length) heading.append(pill(t('Mark as read', 'Просмотрено'), () => {
        memory.reviewed = Object.fromEntries(agents.map(a => [a.id,a.title + a.state]));
        go('recap');
      }));
      body.append(heading);
      if (pending.length) body.append(label(t('Needs your attention', 'Требуют внимания')), ...pending.map(a => sessionButton(a)));
      if (changes.length) body.append(label(t('Status changes', 'Сменили статус')), ...changes.map(a => sessionButton(a)));
      if (!pending.length && !changes.length) body.append(hint(t('You’re caught up', 'Вы в курсе событий')));
      if (api.alerts) body.append(row(pill(t('Review alerts', 'Проверить сигналы'), () => go('alerts'))));
    }

    function alerts() {
      body.append(title(t('Worth a look', 'Стоит проверить')));
      if (!api.alerts) {
        body.append(hint(t('Alerts are off', 'Сигналы выключены')));
        if (api.enableAlerts) body.append(row(pill(t('Enable alerts', 'Включить сигналы'), api.enableAlerts)));
        return;
      }
      const signals = [];
      const files = new Map();
      for (const a of agents) {
        if (a.vendor === 'glm' || a.state === 'done') continue;
        if (a.state === 'error' && a.id === 'lint') signals.push([t('The same command failed 3 times', 'Команда трижды завершилась с ошибкой'), [a]]);
        if (a.context >= 85) signals.push([t('Context used · ', 'Контекст заполнен на ') + a.context + '%', [a]]);
        for (const [file] of session(a,api).files) {
          const path = a.project + '/' + file;
          if (!files.has(path)) files.set(path, []);
          files.get(path).push(a);
        }
      }
      for (const [file, editors] of files) {
        if (editors.length > 1) signals.push([t('Overlapping edits · ', 'Общие правки · ') + file, editors]);
      }
      if (!signals.length) body.append(span('ndd-bold', t('No alerts right now', 'Сейчас сигналов нет')),
        hint(t('Repeated failures, edits to the same file and low context will appear here.',
          'Здесь появятся повторы ошибок, правки одного файла и предупреждения о нехватке контекста.')));
      for (const [message, list] of signals) {
        body.append(span('ndd-waiting', message), ...list.map(a => sessionButton(a)));
      }
    }

    function day() {
      // Frame index, seconds since midnight and working agents at each change in day.gif.
      // HarborReel reserves one frame per change before distributing elapsed time.
      const stops = [[0,31270,7], [23,42800,6], [48,55090,2], [74,68150,3], [89,75190,2], [96,78470,2]];
      const last = stops.at(-1)[0];
      const loads = Array.from({length:last+1}, (_,i) => stops.findLast(([frame]) => frame <= i)[2]);
      function clockAt(index) {
        const [start, seconds] = stops.findLast(([frame]) => frame <= index);
        const [end, until] = stops.find(([frame]) => frame > index) || [last+1, seconds];
        const minutes = Math.floor((seconds + (until-seconds) * (index-start) / (end-start)) / 60);
        return [Math.floor(minutes / 60), minutes % 60].map(n => String(n).padStart(2,'0')).join(':');
      }
      const city = el('div', 'ndd-city');
      city.style.backgroundImage = 'url("' + api.base + 'media/day.webp")';
      city.setAttribute('role','img');
      city.setAttribute('aria-label', t('Sample day in the harbor', 'Пример дня в гавани'));
      const chart = el('div', 'ndd-chart');
      const slider = el('input', 'ndd-scrub');
      slider.type = 'range';
      slider.min = 0;
      slider.max = last;
      slider.value = memory.frame ?? 0;
      slider.setAttribute('aria-label', t('Time of day', 'Время дня'));
      const time = span('ndd-bold');
      const count = hint('');
      const bars = loads.map(load => {
        const bar = span('');
        bar.style.height = (load * 100 / 7) + '%';
        return bar;
      });
      chart.append(...bars, slider);
      const gif = el('a', 'ndd-pill', icon('download'), t('Save GIF', 'Сохранить GIF'));
      gif.href = api.base + 'media/day.gif';
      gif.download = 'Agent-Notch-Day.gif';
      let timer;
      const play = button('ndd-pill', () => {
        if (timer) return stop();
        if (slider.valueAsNumber === last) slider.value = 0;
        show();
        play.replaceChildren(icon('pause'), t('Pause', 'Пауза'));
        play.setAttribute('aria-pressed',true);
        timer = setInterval(() => {
          if (document.hidden || !city.isConnected) return stop();
          slider.stepUp();
          show();
          if (slider.valueAsNumber === last) stop();
        },125);
      });
      function show() {
        const i = memory.frame = slider.valueAsNumber;
        const clock = clockAt(i);
        time.textContent = clock;
        count.textContent = t('Working · ', 'В работе · ') + loads[i];
        slider.setAttribute('aria-valuetext', clock + ', ' + count.textContent);
        city.style.backgroundPositionY = (i * 100 / last) + '%';
        bars.forEach((bar, idx) => {
          bar.style.backgroundColor = idx === i ? 'var(--strong)' : idx < i ? 'var(--accent)' : 'var(--faint)';
        });
      }
      function stop() {
        clearInterval(timer);
        timer = null;
        play.replaceChildren(icon('play'),t('Play', 'Смотреть'));
        play.setAttribute('aria-pressed',false);
      }
      slider.oninput = () => { stop(); show(); };
      const observer = new IntersectionObserver(([entry]) => { if (!entry.isIntersecting) stop(); });
      observer.observe(city);
      leave = () => { observer.disconnect(); stop(); };
      stop();
      show();
      body.append(row(title(t('Sample day', 'Пример дня')), hint('08:41 — 21:47')),
        row(hint(t('Completed · 2', 'Завершено · 2')), hint(t('Projects · 3', 'Проекты · 3')), hint(t('Peak agents · 7', 'Одновременно · 7'))),
        city, row(time, count), chart, row(play, gif),
        hint(t('Drag across the chart to change the time. The GIF contains only the harbor and clock.',
          'Проведите по графику, чтобы выбрать время. В GIF видны только гавань и часы.')));
      const finished = agents.filter(a => a.state === 'done');
      if (finished.length) body.append(label(t('Latest results', 'Последние результаты')), ...finished.map(a => sessionButton(a)));
    }

    if (card) {
      root.append(row(label(agent.name), status(agent)), title(agent.title),
        span('ndd-location', icon('branch'), [agent.project, agent.branch].filter(Boolean).join(' · ')));
      if (agent.vendor === 'glm') {
        root.append(span('ndd-code', agent.activity), hint(t('Session details aren’t available for GLM.', 'Подробности сессии GLM недоступны.')));
        return;
      }
    }

    for (const [key, name] of Object.entries(tabs)) {
      const btn = button('', () => go(key), name);
      btn.dataset.page = key;
      links.append(btn);
    }
    root.append(links, body);
    if (card) {
      const cost = hint('≈ $' + agent.cost.toFixed(2));
      cost.title = t('Estimated cost at public model prices', 'Расчёт по открытым тарифам модели');
      const context = row(hint(t('Context', 'Контекст') + ' · ' + agent.context + '%'), meter(agent.context));
      root.append(el('div', 'ndd-metrics', row(span('ndd-grow', agent.model), hint(agent.minutes + t(' min', ' мин')), cost), context));
    }
    go(api.tab || (card ? 'overview' : 'search'));
    return () => leave?.();
  };
})();
