(() => {
  'use strict';
  const $ = selector => document.querySelector(selector);
  const lang = document.documentElement.lang;
  const t = (en, ru) => lang === 'ru' ? ru : en;
  const base = document.body.dataset.base;
  const toast = $('#toast');
  let toastTimer;
  function notify(message) {
    clearTimeout(toastTimer);
    toast.textContent = message;
    toastTimer = setTimeout(() => { toast.textContent = ''; }, 3000);
  }
  async function copy(value, message) {
    try {
      await navigator.clipboard.writeText(value);
      notify(message);
    } catch {
      window.prompt(t('Copy this text', 'Скопируйте текст'), value);
    }
  }
  document.querySelectorAll('.brew').forEach(button => {
    button.addEventListener('click', () => copy(button.querySelector('code').textContent,
      t('Command copied. Paste it into Terminal.', 'Команда скопирована. Вставьте её в Терминал.')));
  });

  // Stable star positions, with clear space for the headline and controls.
  const sky = $('.sky');
  for (let i = 1; i < 80; i++) {
    const x = (30.82 * i) % 100;
    const y = ((i + 11) * (i + 9) * 1.53) % 100;
    if (x > 12 && x < 88 && (y < 50 || x > 21 && x < 79)) continue;
    const star = i % 8 ? document.createElement('i') : $('h1 svg').cloneNode(true);
    Object.assign(star.style, { left: x + '%', top: y + '%', opacity: .28 + (i % 7) * .09,
      color: ['#ffcc99', '#a8abff', '#fff'][i % 3] });
    sky.append(star);
  }

  // This state machine is local to the example. It has no command or agent interface.
  const screen = $('.screen');
  const notch = $('#notch');
  const panel = $('#panel');
  const peek = $('#peek');
  const stateNames = {
    ask: t('Permission', 'Разрешение'), run: t('Working', 'Работает'),
    done: t('Done', 'Готово'), deny: t('Denied', 'Отклонено')
  };
  const hints = {
    ask: t('Try Allow or Deny', 'Выберите ответ'),
    run: t('Running sample tests…', 'Тесты в демо…'),
    done: t('Tests passed', 'Тесты прошли'),
    deny: t('Command skipped', 'Команда пропущена')
  };
  let timer;
  function update(step) {
    clearTimeout(timer);
    screen.dataset.step = step;
    $('.agent em').textContent = stateNames[step];
    $('#peek em').textContent = stateNames[step];
    $('.choices').hidden = step !== 'ask';
    $('.result').hidden = step === 'ask';
    $('.result span').textContent = step === 'done' ? t('12 tests passed', '12 тестов прошли') : hints[step];
    if (!panel.hidden) $('.try span').textContent = hints[step];
    if (step === 'run') timer = setTimeout(() => update('done'), 1750);
  }
  function toggle(open) {
    panel.hidden = !open;
    peek.hidden = true;
    notch.setAttribute('aria-expanded', String(open));
    $('.try span').textContent = open ? hints[screen.dataset.step] : t('Click the notch', 'Нажмите на чёлку');
  }
  notch.addEventListener('click', () => toggle(panel.hidden));
  notch.addEventListener('pointerenter', event => {
    if (event.pointerType === 'mouse' && panel.hidden) peek.hidden = false;
  });
  notch.addEventListener('pointerleave', () => { peek.hidden = true; });
  screen.addEventListener('keydown', event => {
    if (event.key === 'Escape') { toggle(false); notch.focus({preventScroll: true}); }
  });
  function act(step) {
    update(step);
    (step === 'ask' ? $('#allow') : $('#again')).focus({preventScroll: true});
  }
  $('#allow').onclick = () => act('run');
  $('#deny').onclick = () => act('deny');
  $('#again').onclick = $('#reset').onclick = () => act('ask');
  update('ask');

  // The app exports 97 discrete frames. Play only on request, and stop offscreen.
  const strip = $('.strip');
  const time = $('#time');
  const play = $('#play');
  let replay;
  function showFrame() {
    strip.style.backgroundPositionY = (100 * time.valueAsNumber / Number(time.max)) + '%';
  }
  function stop() {
    clearInterval(replay);
    replay = null;
    play.setAttribute('aria-pressed', 'false');
    play.textContent = t('Play', 'Смотреть');
  }
  play.onclick = () => {
    if (replay) return stop();
    play.setAttribute('aria-pressed', 'true');
    play.textContent = t('Pause', 'Пауза');
    if (time.value === time.max) time.value = '0';
    showFrame();
    replay = setInterval(() => {
      time.stepUp();
      showFrame();
      if (time.value === time.max) stop();
    }, 125);
  };
  time.oninput = () => { stop(); showFrame(); };
  new IntersectionObserver(([entry]) => { if (!entry.isIntersecting) stop(); }).observe(strip);
  document.addEventListener('visibilitychange', () => { if (document.hidden) stop(); });
  showFrame();

  // Share an allow-listed theme ID only. Switching locale keeps the selected theme.
  const tabs = Array.from(document.querySelectorAll('[data-theme]'));
  const sample = $('#sample');
  const locale = new URL($('#language').href);
  const url = new URL(location.href);
  let current;
  function choose(index, rewrite = true) {
    current = (index + tabs.length) % tabs.length;
    const tab = tabs[current];
    const theme = tab.dataset.theme;
    const name = tab.textContent.trim();
    tabs.forEach(item => item.setAttribute('aria-pressed', String(tab === item)));
    $('.frame').style.setProperty('--glow', tab.style.getPropertyValue('--a'));
    $('#current').textContent = name;
    sample.alt = 'Agent Notch · ' + name;
    sample.src = base + 'media/themes/' + theme + '.webp';
    locale.searchParams.set('theme', theme);
    locale.hash = rewrite ? 'themes' : location.hash;
    $('#language').href = locale.href;
    if (rewrite) {
      const next = new URL(location.href);
      next.searchParams.set('theme', theme);
      next.hash = 'themes';
      history.replaceState(null, '', next);
    }
  }
  window.addEventListener('hashchange', () => {
    locale.hash = location.hash;
    $('#language').href = locale.href;
  });
  const picked = tabs.findIndex(tab => tab.dataset.theme === url.searchParams.get('theme'));
  choose(Math.max(0, picked), false);
  $('#prev').onclick = () => choose(current - 1);
  $('#next').onclick = () => choose(current + 1);
  tabs.forEach((tab, index) => {
    tab.onclick = event => {
      choose(index);
      if (event.detail > 0 && matchMedia('(max-width:855px)').matches) $('.frame').scrollIntoView({block:'start'});
    };
    tab.onkeydown = event => {
      if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return;
      event.preventDefault();
      choose(event.key === 'Home' ? 0 : event.key === 'End' ? tabs.length - 1 :
        index + (event.key === 'ArrowLeft' ? -1 : 1));
      tabs[current].focus();
    };
  });
  $('#share').onclick = () => {
    const link = new URL(location.href);
    link.search = '';
    link.searchParams.set('theme', tabs[current].dataset.theme);
    link.hash = 'themes';
    copy(link.href, t('Theme link copied', 'Ссылка на тему скопирована'));
  };
  $('#save').onclick = async function () {
    const theme = tabs[current].dataset.theme;
    this.disabled = true;
    try {
      const canvas = await window.drawNotchCard({name: $('#current').textContent, theme, lang, base});
      const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
      const link = document.createElement('a');
      link.download = 'Agent-Notch-' + theme + '.png';
      link.href = URL.createObjectURL(blob);
      document.body.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(link.href), 60000);
    } catch {
      notify(t('Couldn’t save the card. Try again or copy its link.', 'Не удалось сохранить открытку. Попробуйте ещё раз или скопируйте ссылку.'));
    } finally { this.disabled = false; }
  };
})();
