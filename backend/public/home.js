// Scales the admin preview (laid out at desktop width) to fit its frame.
const DESIGN_WIDTH = 1280;
const DESIGN_HEIGHT = 800;
for (const box of document.querySelectorAll('[data-scale-frame]')) {
  const frame = box.querySelector('iframe');
  frame.style.width = `${DESIGN_WIDTH}px`;
  frame.style.height = `${DESIGN_HEIGHT}px`;
  const fit = () => {
    const scale = box.clientWidth / DESIGN_WIDTH;
    frame.style.transform = `scale(${scale})`;
    box.style.height = `${DESIGN_HEIGHT * scale}px`;
  };
  new ResizeObserver(fit).observe(box);
  fit();
}
