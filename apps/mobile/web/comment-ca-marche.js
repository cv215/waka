// Une seule vidéo parle à la fois, et une vidéo refermée se tait. Sans ce fichier, la page marche quand même.
document.addEventListener('play', function (e) {
  document.querySelectorAll('video').forEach(function (v) { if (v !== e.target) v.pause(); });
}, true);
document.addEventListener('toggle', function (e) {
  if (e.target.open) return;
  e.target.querySelectorAll('video').forEach(function (v) { v.pause(); });
}, true);
