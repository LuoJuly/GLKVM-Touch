// Only a rectangle crosses into Android. No page callback can initiate a capture.
(begin => {
  const host = document.getElementById('glkvm-touch-ui');
  const detail = {begin, bounds: null};
  host?.dispatchEvent(new CustomEvent('glkvm-touch-frame', {detail}));
  return detail.bounds;
})
