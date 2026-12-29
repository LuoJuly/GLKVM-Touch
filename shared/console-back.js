// WebView asks the active console to dismiss one layer before navigating.
(() => {
  const host = document.getElementById('glkvm-touch-ui');
  return !!host && !host.dispatchEvent(new Event('glkvm-touch-back', {cancelable: true}));
})()
