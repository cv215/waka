{{flutter_js}}
{{flutter_build_config}}

try {
  if (window.localStorage.getItem('ouimoon_admin_theme') === 'light') document.documentElement.classList.add('clair');
} catch (e) { /* storage blocked: the dark splash stays */ }

window.addEventListener('flutter-first-frame', function () {
  var splash = document.getElementById('demarrage');
  if (!splash) return;
  splash.classList.add('fini');
  setTimeout(function () { splash.remove(); }, 300);
});

_flutter.loader.load();
