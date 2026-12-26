(() => {
  'use strict';
  window.notchLibrary = ({t,icon,escape,notify,tool}) => {
    const presets = () => [
      {title:t('Review my changes','Проверь изменения'),body:t('Review the current diff. Find regressions, missing tests and risks. Show the most important issue first.','Проверь текущие изменения. Найди регрессии, пропущенные тесты и риски. Начни с самого важного.'), uses:12},
      {title:t('Reproduce the bug','Воспроизведи ошибку'),body:t('Reproduce the issue and add a failing test. Fix the cause and run the test again.','Воспроизведи ошибку, напиши падающий тест. Исправь причину и повтори проверку.'),uses:7},
      {title:t('Write release notes','Подготовь описание релиза'),body:t('Read the changes since the previous tag. Describe the user-visible improvements in plain language.','Посмотри изменения с прошлого тега. Простыми словами опиши, что изменилось для пользователя.'),uses:4}
    ];
    const skills = [
      {title:'review',body:'$review', client:'Codex',note:t('Check the current diff','Проверить изменения')},
      {title:'simplify',body:'/simplify',client:'Claude Code',note:t('Simplify the changed code','Упростить код')},
      {title:'release-notes',body:'/release-notes',client:'Claude Code',note:t('Prepare the changelog','Обновить список изменений')}
    ];
    let items = presets(), tab='prompts', query='', chosen=0, editing=null;
    const tabs = {prompts:t('Prompts','Промпты'), skills:t('Skills','Скиллы'),stats:t('Usage','Статистика')};
    function mount(root) {
      root.classList.add('nd-library');
      editing = null;
      function paint() {
        root.innerHTML=`<div class="lib-tabs">${Object.entries(tabs).map(([id,title])=>
          `<button data-lib="tab" data-key="${id}" aria-pressed="${tab===id}">${title}</button>`).join('')}</div>
          <div class="lib-content"></div>`;
        const body = root.querySelector('.lib-content');
        if (editing!==null) {
          const draft=items[editing]||{title:'',body:''};
          body.innerHTML=`<form><label>${t('Name','Название')}<input name="title" value="${escape(draft.title)}" maxlength="70" required></label>
            <label>${t('Prompt','Промпт')}<textarea name="body" rows="6" maxlength="3000" required>${escape(draft.body)}</textarea></label>
            <div class="lib-actions"><button type="button" data-lib="cancel">${t('Cancel','Отмена')}</button>
            <button type="submit" class="lib-primary">${t('Save','Сохранить')}</button></div></form>`;
          body.querySelector('form').onsubmit=event=>{
            event.preventDefault();
            const data=new FormData(event.currentTarget);
            const title=data.get('title').trim(), text=data.get('body').trim();
            if (!title || !text) return notify(t('Enter a name and a prompt','Укажите название и текст'));
            chosen=editing;
            items[chosen]={title,body:text,uses:items[chosen]?.uses||0};
            editing=null; query=''; paint();
            root.querySelector('.lib-row[aria-pressed=true]')?.focus();
          };
          body.querySelector('input').focus({preventScroll:true});
          return;
        }
        if (tab==='stats') {
          const max = Math.max(1,...items.map(i=>i.uses));
          body.innerHTML=`<p>${t('Example usage, including copies during this demo.','Пример статистики. Копирования в демо тоже учитываются.')}</p>`+
            [...items].sort((a,b)=>b.uses-a.uses).map(a=>`<div class="lib-stat"><b>${escape(a.title)}</b><strong>${a.uses}</strong><i style="width:${100*a.uses/max}%"></i></div>`).join('');
          return;
        }
        const skill=tab==='skills';
        body.innerHTML=`<div class="lib-top"><input type="search" value="${escape(query)}" aria-label="${t('Search','Поиск')}" placeholder="${t('Search…','Поиск…')}">
          ${skill?'':`<button data-lib="new">${icon('add')}${t('New','Создать')}</button>`}</div>
          <div class="lib-list"></div><small>${t('Sample library. Edits last until you reload this page.','Пример библиотеки. Изменения хранятся до перезагрузки страницы.')}</small>`;
        function list() {
          const matches = (skill?skills:items).map((a,i)=>({...a,i})).filter(a=>
            (a.title+' '+a.body+' '+(a.client||'')).toLowerCase().includes(query.toLowerCase().trim()));
          const selected = matches.find(a=>a.i===chosen) || matches[0];
          const target=body.querySelector('.lib-list');
          if (!selected) {
            target.innerHTML=`<p>${t('No matches','Ничего не найдено')}</p>`;
            return;
          }
          chosen=selected.i;
          target.innerHTML=matches.map(a=>`<button class="lib-row" data-lib="select" data-key="${a.i}" aria-pressed="${chosen===a.i}"><b>${escape(a.title)}</b><span>${skill?a.client:a.uses+'×'}</span></button>`).join('')+
            `<div class="lib-sample">${skill ? `<b>${selected.note}</b>` : ''}<p>${escape(selected.body)}</p>
            <div class="lib-actions">
              ${skill ? '' : `<button data-lib="edit">${icon('edit')}${t('Edit','Изменить')}</button><button data-lib="remove" aria-label="${t('Delete','Удалить')}">${icon('trash')}</button>`}
              <button data-lib="copy" class="lib-primary">${icon('copy')}${t('Copy','Копировать')}</button></div></div>`;
        }
        list();
        body.querySelector('input').oninput=e=>{query=e.target.value;list();};
      }
      root.onclick=async event=>{
        const el=event.target.closest('[data-lib]');
        if (!el) return;
        const {lib,key}=el.dataset;
        if (lib==='tab') { tab=key; query=''; editing=null; chosen=0; }
        if (lib==='edit') editing=chosen;
        if (lib==='cancel') editing=null;
        if (lib==='new') editing=items.length;
        if (lib==='select') chosen=Number(key);
        if (lib==='remove') {
          if (!el.dataset.confirm) {
            el.dataset.confirm='true';
            el.textContent=t('Delete?','Удалить?');
            return;
          }
          items.splice(chosen,1); chosen=0;
        }
        if (lib==='copy') {
          const current=(tab==='skills'?skills:items)[chosen];
          try {
            await navigator.clipboard.writeText(current.body);
            if (current.uses!==undefined) current.uses++;
            notify(t('Copied','Скопировано'));
          } catch { window.prompt(t('Copy this text','Скопируйте текст'),current.body); }
        }
        paint();
        if (editing===null && (event.detail===0 || lib==='cancel')) {
          const active=lib==='tab'?'.lib-tabs [aria-pressed=true]':
            lib==='copy'?'[data-lib=copy]':'.lib-row[aria-pressed=true]';
          (root.querySelector(active) || root.querySelector('.lib-top input'))?.focus({preventScroll:true});
        }
      };
      paint();
    }
    return {mount,reset:()=>{items=presets();query='';tab='prompts';chosen=0;editing=null;}};
  };
})();
