(() => {
  'use strict';
  window.notchSettings = (root, api) => {
    const {t, icon, escape, prefs:p, change, themes} = api;
    const sections = [
      ['appearance','appearance', t('Appearance','Внешний вид'), t('Theme, notch, widget, icons, preview, harbor','Тема, цвет, чёлка, виджет, значки, сводка, гавань')],
      ['list','list', t('List','Список'),t('Order, projects, finished agents, vendors','Порядок, проекты, завершённые, субагенты')],
      ['sounds','sounds', t('Sounds','Звуки'),t('Volume, chimes, notification','Громкость, уведомления, сигналы')],
      ['requests','prompts', t('Requests','Запросы'),t('Permissions, alerts, shortcuts','Разрешения, сигналы, сочетания клавиш, хоткеи')],
      ['limits','limits', t('Limits','Лимиты'),t('Usage, warnings, week','Расход, остаток, предупреждения, неделя')],
      ['vault','edit', t('Prompts & skills','Промпты и скиллы'),t('Library, usage, commands','Библиотека, статистика, команды')],
      ['house','house', t('Desktop house','Дом на рабочем столе'),t('Animated wallpaper, rooms, frame rate','Обои, комнаты, анимация, частота кадров')],
      ['connection','connect', t('Connection','Подключение'),'Claude Code, Codex, ZCode, GLM, hooks, хуки'],
      ['general','gear', t('General','Общие'),t('Keep awake, reset, preferences','Без сна, сброс, настройки')]
    ];
    const groups = {0:t('Notch','Чёлка'),3:t('Workspace','Рабочее пространство'),7:t('System','Система')};
    const surfaces = {theme:t('App','Приложение'),notch:t('Notch','Чёлка'),widget:t('Widget','Виджет')};
    const sizes = {small:t('Small','Малый'),medium:t('Medium','Средний'),large:t('Large','Большой')};
    const tones = {off:t('Off','Выкл.'),glass:t('Glass','Стекло'),pulse:t('Pulse','Импульс'),drop:t('Drop','Капля')};
    const title = id => sections.find(([key])=>key===id)[2];
    let section='appearance', surface='theme', query='', confirmReset=false;
    const label = (name, hint='') => `<span class="pref-label">${name}${hint?`<small>${hint}</small>`:''}</span>`;
    const group = (...rows) => `<div class="pref-group">${rows.join('')}</div>`;
    const heading = name => `<h4>${name}</h4>`;
    const note = value => `<p class="pref-note">${value}</p>`;
    const toggle = (id,name,hint='') => `<label class="pref-row">${label(name,hint)}<input type="checkbox" class="pref-toggle" role="switch" data-pref="${id}" ${p[id]?'checked':''}></label>`;
    const choice = (id, name, items, extra='') => `<div class="pref-row"><label for="pref-${id}">${name}</label>
      <span class="pref-right"><select id="pref-${id}" data-pref="${id}">
        ${Object.entries(items).map(([v,text])=>`<option value="${v}" ${String(p[id])===v?'selected':''}>${text}</option>`).join('')}
      </select>${extra}</span></div>`;
    const range = (id,name,min,max,suffix='%') => `<label class="pref-row">${name}<span class="pref-right">
      <input type="range" min="${min}" max="${max}" data-pref="${id}" value="${p[id]}"><output data-unit="${suffix}">${p[id]}${suffix}</output></span></label>`;
    const action = (id, name, glyph) => `<button class="pref-btn" data-do="${id}">${glyph?icon(glyph):''}${name}</button>`;
    const segment = (id,items,selected) => `<div class="pref-segment">${Object.entries(items).map(([key,name])=>
      `<button data-segment="${id}" data-value="${key}" aria-pressed="${selected===key}">${name}</button>`).join('')}</div>`;
    const toneButton = key => `<button data-listen="${key}" aria-label="${t('Play sound','Послушать')}" ${p[key]==='off'?'disabled':''}>${icon('play')}</button>`;
    const norm = text => text.trim().toLowerCase().replaceAll('ё','е');
    const hits = (text) => norm(query).split(/\s+/).every(word => norm(text).includes(word));
    function swatches() {
      const match = query && themes.some(v=>hits(v.label+' '+v.id));
      const options = themes.filter(v=>!match || hits(v.label+' '+v.id));
      return options.map(({id,label,colors})=>`<button data-choice="${id}" title="${label}" aria-pressed="${p[surface]===id}">
        <span class="pref-swatch" style="${colors}">
          <i class="skin" data-skin="${id}" data-compact><i></i><i></i><i></i><i></i></i>
          ${p[surface]===id?icon('done'):''}
        </span><span>${label}</span></button>`).join('');
    }
    function appearance() {
      const target = p[surface]==='follow'?p.theme:p[surface];
      const selected = themes.find(v=>v.id===target);
      const name = selected?.label || t('Classic black','Классический чёрный');
      const outside = surface!=='theme';
      const preview = surface==='notch' ? action('peek',t('Preview','Посмотреть')) :
        surface==='widget' ? action('viewWidget',t('View widget','К виджету')) : action('view',t('View list','К списку'));
      return segment('surface',surfaces,surface)+`
        <div class="pref-target"><span>${name}</span>${preview}</div>
        ${outside ? `<div class="pref-follow">
          <button data-choice="follow" aria-pressed="${p[surface]==='follow'}">${t('Match the app','Как в приложении')}</button>
          ${surface==='notch'?`<button data-choice="black" aria-pressed="${p.notch==='black'}">${t('Classic black','Классический чёрный')}</button>`:''}</div>` : ''}
        ${surface==='widget'?group(toggle('widgetOn',t('Show widget','Показать виджет')),choice('widgetSize',t('Size','Размер'),sizes)):''}
        ${surface==='notch'?group(toggle('hover',t('Preview on hover','Сводка при наведении')),toggle('finish',t('Completion notices','Сообщения о завершении'))):''}
        <div class="pref-grid">${swatches()}</div>
        ${surface==='theme'?group(toggle('panorama',t('Project harbor','Гавань проектов')),
          choice('detail',t('Detail level','Подробность'),{brief:t('Brief','Кратко'),detailed:t('Detailed','Подробно'),everything:t('Everything','Всё')}),
          choice('marks',t('Agent icons','Значки агентов'),{logos:t('Logos','Логотипы'),dots:t('Dots','Точки'),letters:t('Letters','Буквы'),status:t('Status','По статусу')}),
          choice('markSize',t('Icon size','Размер значков'),sizes)):''}`;
    }
    const bodies = {
      appearance,
      list:()=> group(
        choice('order',t('Agent order','Порядок агентов'),{attention:t('Waiting first','Ждущие вверху'),recent:t('Newest first','Сначала новые'),name:t('By name','По имени')}),
        choice('title',t('Name','Название'),{session:t('Session','Сессия'),branch:t('Branch','Ветка'),vendor:t('Agent','Агент')}),
        toggle('group',t('Group by project','Группировать по проектам')),
        choice('tree',t('Subagents','Субагенты'),{expanded:t('All','Все'),collapsed:t('Collapsed','Свёрнуты'),hidden:t('Hidden','Скрыты')}),
        toggle('showDone',t('Show finished agents','Показывать завершённых'))) +
        heading(t('Whose sessions to show','Чьи сессии показывать'))+group(toggle('claude','Claude Code'),toggle('codex','Codex'),toggle('glm','GLM · ZCode'))+
        group(range('maxMarks',t('Icons before a counter','Значков до счётчика'),1,10,'')),
      sounds:()=>group(toggle('sounds',t('Event sounds','Звуки событий')),range('volume',t('Volume','Громкость'),0,100))+
        heading(t('By event','По событиям'))+group(
          choice('requestTone',t('Request','Запрос'),tones,toneButton('requestTone')),
          choice('doneTone',t('Completion','Готово'),tones,toneButton('doneTone')),
          choice('errorTone',t('Error','Ошибка'),tones,toneButton('errorTone')))+
        note(t('Try a sound with the play button. The demo uses browser tones and starts muted.','Нажмите ▶, чтобы послушать сигнал. Демо воспроизводит звуки браузера. По умолчанию они выключены.')),
      requests:()=>group(
        toggle('answer',t('Answer from the notch','Отвечать из чёлки')),
        toggle('autoOpen',t('Open the list for new requests','Открывать список при запросе')),
        toggle('alerts',t('Work alerts','Сигналы'),t('Flag repeated failures and overlapping edits.','Показывать повторы ошибок и правки одного файла.')))+
        action('request',t('Send a sample request','Тестовый запрос'),'waiting')+
        heading(t('Shortcuts inside the demo','Сочетания внутри демо'))+
        group(...[['A',t('Toggle the list','Открыть список')],['K',t('Search & recap','Поиск и сводка')],['P',t('Prompts','Промпты')],['Y / ⌃⌥N',t('Allow or deny','Разрешить или отклонить')]].map(([key,name])=>`<div class="pref-row">${name}<kbd>⌃⌥${key}</kbd></div>`))+
        note(t('Click in the demo before using Control + Option.','Сначала нажмите внутри демо. ⌃ — Control, ⌥ — Option.')),
      limits:()=>{
        const left=p.period==='short'?16:54;
        return heading(t('Sample Codex usage','Пример расхода Codex'))+group(
          `<div class="pref-usage"><strong>Codex</strong><span>${left}% ${t('left','осталось')}</span><i style="--used:${100-left}%;--bar:${p.threshold>=left?'#ffbf6e':'#87b6ff'}"></i></div>`,
          choice('period',t('Window','Период'),{short:t('5 hours','5 часов'),week:t('Week','Неделя')}))+
          heading(t('In the agent list','В списке агентов'))+group(choice('chips',t('Show remaining','Показывать остаток'),{always:t('Always','Всегда'),low:t('When low','Когда мало'),never:t('Never','Никогда')}),
          range('threshold',t('Warn below','Порог'),1,100))+note(t('Adjust the threshold to see the badge in the list.','Сдвиньте ползунок и посмотрите, когда в списке появится остаток.'))+
          action('view',t('View list','К списку'),'list');
      },
      vault:()=>'<div id="pref-vault"></div>',
      house:()=>group(toggle('house',t('Animate the desktop','Живые обои')),choice('layout',t('Layout','Раскладка'),{islands:t('Islands','Острова'),steps:t('Steps','Ступеньки'),towers:t('Towers','Башни')}),
        choice('fps',t('Frame rate','Частота кадров'),{15:'15 fps',30:'30 fps'}))+
        note(t('Explore Atlas and Tidepool. Select a room to zoom in, then return to the whole house. Claude Code and Codex live here.','Загляните в Atlas и Tidepool. Нажмите на комнату, чтобы рассмотреть её поближе. Здесь живут агенты Claude Code и Codex.'))+
        `<div class="pref-access">${action('house',t('Explore house','Открыть дом'),'house')}${action('atlas','Atlas') }${action('tide','Tidepool')}</div>`,
      connection:()=>note(t('Test how requests reach the notch. These switches only affect the sample agents.','Проверьте, как запросы попадают в чёлку. Переключатели влияют только на демо.'))+
        ['Claude','Codex','GLM'].map((key,i)=>{
          const field='hook'+key;
          return group(toggle(field,['Claude Code','Codex','ZCode · GLM'][i],
            p[field]?t('Connected','Подключено'):t('Monitoring only','Только наблюдение')),
            `<button class="pref-test" data-test="${key}">${icon('connect')}${t('Test connection','Проверить связь')}</button>`);
        }).join('')+action('request',t('Try a Claude Code request','Запрос Claude Code'),'waiting'),
      general:()=>group(
        toggle('awake',t('Keep awake','Без сна'),t('Simulates the switch in the demo. Your Mac’s sleep settings stay unchanged.','Меняет значок в демо. Настройки сна вашего Mac сохраняются.')),
        toggle('compact',t('Compact list','Компактный список'),t('Hide the harbor and secondary details.','Скрыть гавань и подробности.')))+
        heading('Agent Notch · '+t('Browser demo','Демо в браузере'))+
        note(t('Settings last for this browser tab. Reset also clears demo prompts and pins.','Настройки действуют в этой вкладке. Сброс также удалит добавленные в демо промпты и закрепления.'))+
        action('reset',confirmReset?t('Confirm reset','Подтвердить сброс'):t('Reset demo','Сбросить демо'),'reset')
    };
    root.innerHTML=`<div class="pref-bar">
      <div class="pref-brand"><img width="28" height="28" src="${document.body.dataset.base}media/icon.png" alt=""> Agent Notch</div>
      <label class="pref-search">${icon('search')}<input id="nd-find" type="search" aria-label="${t('Search settings','Поиск настроек')}" placeholder="${t('Search settings','Поиск настроек')}"></label>
      <button id="pref-close" data-do="close">${t('Done','Готово')}</button>
    </div><div class="pref-nav"></div>
    <label class="pref-quick">${icon('list')}${t('Section','Раздел')}
      <select id="pref-jump"></select>${icon('down')}
    </label>
    <div class="pref-scroll"><h3 id="pref-title" tabindex="-1"></h3><div id="pref-options"></div></div>`;
    const nav=root.querySelector('.pref-nav'), find=root.querySelector('#nd-find'), options=root.querySelector('#pref-options');
    const scroller=root.querySelector('.pref-scroll'), jump=root.querySelector('#pref-jump');
    jump.onchange=()=>open(jump.value,false);
    // Index the same labels rendered by the controls, including the other two appearance tabs.
    const index = new Map(), appearanceText = new Map();
    function keywords(id) {
      if (!index.has(id)) {
        const node=document.createElement('template');
        const selected=surface;
        for (const target of id==='appearance'?Object.keys(surfaces):[selected]) {
          surface=target;
          node.innerHTML=bodies[id]();
          node.content.querySelectorAll('.pref-grid,.pref-segment').forEach(el=>el.remove());
          const text=(surfaces[target]||'')+' '+node.content.textContent;
          if (id==='appearance') appearanceText.set(target,text);
          index.set(id,(index.get(id)||'')+' '+text);
        }
        surface=selected;
      }
      return index.get(id);
    }
    function navigation() {
      const themeHit = query && themes.some(v=>hits(v.label+' '+v.id));
      const matches=sections.filter(([id,,name,words])=>!query || hits(name+' '+words+' '+keywords(id)) || (id==='appearance' && themeHit));
      if (matches.length && !matches.some(item=>item[0]===section)) section=matches[0][0];
      if (themeHit) surface='theme';
      else if (query && section==='appearance') {
        const match=[...appearanceText].find(([,text])=>hits(text));
        if (match) surface=match[0];
      }
      jump.replaceChildren(...matches.map(([id,,name])=>new Option(name,id,false,id===section)));
      nav.innerHTML=matches.map(([id,glyph,text])=>{
        const i=sections.findIndex(a=>a[0]===id);
        return (groups[i]&&!query ? `<strong class="pref-cat">${groups[i]}</strong>` : '')+
          `<button data-section="${id}" aria-pressed="${id===section}">${icon(glyph)}${text}</button>`;
      }).join('');
      scroller.hidden=!matches.length;
      root.classList.toggle('pref-none',!matches.length);
      if (!matches.length) nav.innerHTML=note(t('No matching settings','Ничего не найдено'))+action('clear',t('Clear search','Очистить поиск'));
      if (matches.length) api.active(section);
    }
    function render(keep=false) {
      const top=keep?scroller.scrollTop:0;
      const scrollGrid = keep ? options.querySelector('.pref-grid')?.scrollTop : 0;
      root.querySelector('#pref-title').textContent=title(section);
      options.innerHTML=bodies[section]();
      if (section==='vault') api.library.mount(root.querySelector('#pref-vault'));
      if (scrollGrid) options.querySelector('.pref-grid').scrollTop=scrollGrid;
      scroller.scrollTop=top;
    }
    function open(id, focusing=true) {
      section=id; confirmReset=false; query=''; find.value='';
      navigation(); render();
      if (focusing) (jump.offsetWidth ? jump : root.querySelector('#pref-title')).focus({preventScroll:true});
      const selected=nav.querySelector('[aria-pressed=true]');
      if (selected && (selected.offsetTop<nav.scrollTop || selected.offsetTop+selected.offsetHeight>nav.scrollTop+nav.clientHeight))
        selected.scrollIntoView({block:'nearest',behavior:'instant'});
    }
    const actions={
      close:api.close, view:api.close, peek:api.previewNotch, request:api.trigger,
      clear:()=>{open(section);find.focus({preventScroll:true});},
      viewWidget:()=>{change('widgetOn',true);api.close();api.widgetView();},
      house:()=>api.houseView(), atlas:()=>api.houseView('Atlas'), tide:()=>api.houseView('Tidepool'),
      reset:()=>{ if (confirmReset) api.reset(); else { confirmReset=true; render(true); } }
    };
    root.addEventListener('click', event=>{
      const button=event.target.closest('button');
      if (!button || button.closest('.nd-library')) return;
      const d=button.dataset;
      if (d.section) { open(d.section);return; }
      if (d.segment) { surface=d.value; render(); }
      if (d.choice) {
        if (surface==='widget') change('widgetOn',true);
        change(surface,d.choice); render(true);
        if (surface==='notch') api.previewNotch();
      }
      if (d.do) actions[d.do]();
      if (d.listen) api.tone(d.listen,true);
      if (d.test) api.notify(p['hook'+d.test] ? t('Test passed. Demo agent connected.','Связь с демонстрационным агентом есть.') : t('Enable the connection to receive requests.','Включите подключение для получения запросов.'));
      if (event.detail===0 && !root.hidden && !button.isConnected && d.do==='reset') {
        root.querySelector('[data-do=reset]')?.focus({preventScroll:true});
      }
      if (event.detail===0 && (d.segment || d.choice)) {
        const selector=d.segment?`[data-value="${d.value}"]`:`[data-choice="${d.choice}"]`;
        options.querySelector(selector)?.focus({preventScroll:true});
      }
    });
    find.addEventListener('input',()=>{
      query=find.value;
      navigation();render();
    });
    root.addEventListener('input',event=>{
      const field=event.target, key=field.dataset.pref;
      if (!key) return;
      const val=field.type==='checkbox'?field.checked:typeof p[key]==='number'?Number(field.value):field.value;
      change(key,val);
      if (field.type==='range') {
        const out=field.nextElementSibling;
        out.value=val+out.dataset.unit;
        const bar=options.querySelector('.pref-usage i');
        if (bar) bar.style.setProperty('--bar',p.threshold>=(p.period==='short'?16:54)?'#ffbf6e':'#87b6ff');
      } else if (['period','hookClaude','hookCodex','hookGLM','requestTone','errorTone','doneTone'].includes(key)) {
        render(true);
        options.querySelector(`[data-pref="${key}"]`)?.focus({preventScroll:true});
      }
    });
    return {open,refresh:()=>render(true)};
  };
})();
