(() => {
  'use strict';

  window.notchHouse = function (root, { base, lang }) {
    let frame, port, state, pendingFocus;
    let visible = false;

    function sync() {
      if (!port) return;
      const active = visible && !document.hidden;
      port.postMessage({ active, ...state });
      if (pendingFocus && active) {
        port.postMessage({ focus: pendingFocus });
        pendingFocus = null;
      }
    }

    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      sync();
    });
    observer.observe(root);
    document.addEventListener('visibilitychange', sync);

    function mount() {
      frame = document.createElement('iframe');
      frame.title = lang === 'ru' ? 'Дом агентов' : 'Agent house';
      frame.setAttribute('sandbox', 'allow-scripts');
      frame.style.cssText = 'display:block;width:100%;height:100%;border:0';
      frame.addEventListener('load', function () {
        if (frame !== this) return;
        const channel = new MessageChannel();
        port?.close();
        port = channel.port1;
        // A sandbox without allow-same-origin has an opaque destination origin.
        // Transfer one private port to this frame. No window messages are read here.
        frame.contentWindow.postMessage('notch-house', '*', [channel.port2]);
        sync();
      });
      frame.src = base + 'house.html' + (lang === 'ru' ? '#ru' : '');
      root.append(frame);
    }

    function unmount() {
      port?.close();
      frame?.remove();
      port = frame = pendingFocus = state = null;
    }

    return {
      update({ enabled, layout, agents, fps }) {
        if (!enabled) return unmount();
        state = { layout, agents, fps };
        if (frame) sync();
        else mount();
      },
      focus(project) {
        if (project !== 'Atlas' && project !== 'Tidepool') return;
        pendingFocus = project;
        sync();
      },
      resetView() {
        pendingFocus = null;
        port?.postMessage({ reset: true });
      },
      destroy() {
        unmount();
        observer.disconnect();
        document.removeEventListener('visibilitychange', sync);
      }
    };
  };
})();
