{{flutter_js}}
{{flutter_build_config}}

// Ouimoon starts loading the map script and the application at the same time,
// instead of waiting for the map before downloading anything else.
(function () {
  try {
    // Founder, 10 December 2026: dark by default; light only for whoever chose the light or Cameroon theme.
    var chosen = window.localStorage.getItem('waka_theme');
    if (chosen === 'light' || chosen === 'cameroon') {
      document.getElementById('demarrage').classList.remove('sombre');
      document.documentElement.style.background = '#fff';
      document.body.style.background = '#fff';
    }
  } catch (e) { /* storage blocked: the dark splash stays */ }

  var key = window.WAKA_MAPS_KEY || '';
  var maps = /^AIza[0-9A-Za-z_-]{35}$/.test(key)
    ? new Promise(function (resolve) {
        var script = document.createElement('script');
        script.src = 'https://maps.googleapis.com/maps/api/js?key=' + encodeURIComponent(key) + '&language=fr&region=CM';
        script.async = true;
        script.onload = script.onerror = resolve;
        document.head.appendChild(script);
        setTimeout(resolve, 8000);
      })
    : Promise.resolve();

  window.addEventListener('flutter-first-frame', function () {
    // Flutter's first frame is the same still logo at the same place, and the opening only starts after it: the
    // splash goes at once, with no fade that would show the moving dot of the « i » twice.
    var splash = document.getElementById('demarrage');
    if (splash) splash.remove();
  });

  _flutter.loader.load({
    onEntrypointLoaded: async function (engineInitializer) {
      var appRunner = await engineInitializer.initializeEngine();
      await maps;
      await appRunner.runApp();
    },
  });
})();
