{{flutter_js}}
{{flutter_build_config}}

window.addEventListener('flutter-first-frame', function () {
  var splash = document.getElementById('demarrage');
  if (!splash) return;
  splash.classList.add('fini');
  setTimeout(function () { splash.remove(); }, 300);
});

_flutter.loader.load();
