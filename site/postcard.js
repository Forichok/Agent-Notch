(() => {
  async function loadImage(path) {
    const image = new Image();
    image.src = path;
    await image.decode();
    return image;
  }

  window.drawNotchCard = async function ({ name, theme, lang, base, cover = false }) {
    const ru = lang === 'ru';
    const [harbor, panel, icon] = await Promise.all([
      loadImage(base + 'media/harbor.png'),
      loadImage(base + 'media/themes/' + theme + '.webp'),
      loadImage(base + 'media/icon.png'),
      document.fonts.load('800 90px Manrope', ru ? 'Agent Чёлка' : 'Agent'),
    ]);

    const canvas = document.createElement('canvas');
    canvas.width = 1200;
    canvas.height = 630;
    const ctx = canvas.getContext('2d');
    ctx.imageSmoothingEnabled = false;
    ctx.drawImage(harbor, -213, 0, 1613, 630);
    const shade = ctx.createLinearGradient(0, 0, 732, 0);
    shade.addColorStop(0, '#0b1027');
    shade.addColorStop(0.54, '#11152df9');
    shade.addColorStop(0.75, '#121536df');
    shade.addColorStop(1, '#16193a00');
    ctx.fillStyle = shade;
    ctx.fillRect(0, 0, 1200, 630);

    const peach = '#ffb68f';
    const cream = '#fff7ee';
    function star(x, y, size, color) {
      ctx.fillStyle = color;
      ctx.fillRect(x - 2 * size, y, 5 * size, size);
      ctx.fillRect(x, y - 2 * size, size, 5 * size);
    }
    star(473, 91, 4, peach);
    star(525, 140, 2, '#c6bdfb');
    star(388, 493, 2, '#adabfa');
    star(519, 532, 3, cream);
    for (const [x, y] of [[48, 177], [370, 68], [332, 139], [510, 45], [482, 186],
      [241, 487], [352, 585], [539, 450], [470, 560], [152, 45], [132, 510]]) {
      ctx.fillStyle = '#aaa0ec';
      ctx.fillRect(x, y, 3, 3);
    }

    ctx.imageSmoothingEnabled = true;
    ctx.imageSmoothingQuality = 'high';
    ctx.save();
    ctx.shadowColor = '#04051cca';
    ctx.shadowOffsetY = 18;
    ctx.shadowBlur = 35;
    ctx.drawImage(panel, 578, 43, 456, 542);
    ctx.restore();
    ctx.fillStyle = '#020306';
    ctx.beginPath();
    ctx.roundRect(701, -14, 210, 49, 14);
    ctx.fill();

    function text(str, x, y, size, weight, color, tracking) {
      function setSize(px) {
        ctx.font = `${weight} ${px}px Manrope, sans-serif`;
        ctx.letterSpacing = tracking * px + 'px';
      }
      setSize(size);
      const width = ctx.measureText(str).width;
      if (width > 484) setSize(Math.floor(size * 484 / width));
      ctx.fillStyle = color;
      ctx.fillText(str, x, y);
    }

    ctx.drawImage(icon, 53, 56, 90, 90);
    text(cover ? 'macOS 14+' : 'Agent Notch', 151, 113, cover ? 32 : 37, 800, cream, -0.025);
    text(cover ? 'CLAUDE CODE  ·  CODEX  ·  GLM' : ru ? 'МОЯ ТЕМА' : 'MY THEME', 64, 220, 21, 800, peach, 0.1);
    text(cover ? 'Agent Notch' : name, 59, 322, 106, 800, cream, -0.04);
    const tagline = cover
      ? (ru ? ['Подтверждайте команды', 'прямо в «чёлке» MacBook.'] : ['Approve commands from', 'your MacBook notch.'])
      : (ru ? ['Claude Code, Codex и GLM', 'в «чёлке» MacBook.'] : ['Claude Code, Codex and GLM', 'in your MacBook notch.']);
    tagline.forEach((line, i) => text(line, 64, 390 + 47 * i, 34, 600, '#dfdff8', -0.015));
    text('forichok.github.io/Agent-Notch/', 64, 565, 25, 700, peach, -0.015);
    return canvas;
  };
})();
