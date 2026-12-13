// theme: cycle auto → light → dark, persisted (head inline script applies it pre-paint)
const root = document.documentElement;
const themeBtn = document.getElementById('theme-btn');
const MODES = ['auto', 'light', 'dark'];
let mode = localStorage.getItem('theme') || 'auto';
function applyTheme(m) {
  if (m === 'auto') delete root.dataset.theme;
  else root.dataset.theme = m;
  if (themeBtn) themeBtn.textContent = 'theme · ' + m;
}
applyTheme(mode);
themeBtn?.addEventListener('click', () => {
  mode = MODES[(MODES.indexOf(mode) + 1) % MODES.length];
  localStorage.setItem('theme', mode);
  applyTheme(mode);
});

// lightbox: click a screenshot → full-size dialog, click or Esc closes
const shotImgs = document.querySelectorAll('.shot img');
if (shotImgs.length) {
  const dlg = document.createElement('dialog');
  dlg.className = 'lightbox';
  const big = document.createElement('img');
  dlg.appendChild(big);
  document.body.appendChild(dlg);
  shotImgs.forEach(img => img.addEventListener('click', () => {
    big.src = img.src;
    big.alt = img.alt;
    dlg.showModal();
  }));
  dlg.addEventListener('click', () => dlg.close());
}
