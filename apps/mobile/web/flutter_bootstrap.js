{{flutter_js}}
{{flutter_build_config}}

// Ouimoon downloads the application first, and the map script only after the opening animation (or as soon as a page
// with a map asks for it): the two no longer share a slow network while the app opens, and the script never runs in
// the middle of the opening. The map waits for `ouimoonMapsReady` (lib/core/platform/maps_script_web.dart).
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
  var startMaps;
  window.ouimoonMapsReady = /^AIza[0-9A-Za-z_-]{35}$/.test(key)
    ? new Promise(function (resolve) {
        startMaps = function () {
          startMaps = null;
          var script = document.createElement('script');
          script.src = 'https://maps.googleapis.com/maps/api/js?key=' + encodeURIComponent(key) + '&language=fr&region=CM';
          script.async = true;
          // No time limit any more (the app no longer waits for it to start): the map waits for the script's own
          // answer, loaded, or failed as before.
          script.onload = script.onerror = resolve;
          document.head.appendChild(script);
        };
      })
    : Promise.resolve();
  // A page with a map asks for the script at once, without waiting for the end of the opening.
  window.ouimoonStartMaps = function () { if (startMaps) startMaps(); };

  window.addEventListener('flutter-first-frame', function () {
    // The end of the opening starts the map script (lib/core/presentation/ouimoon_launch.dart); this timer is only a
    // fallback, well after the opening even on a slow phone.
    setTimeout(window.ouimoonStartMaps, 9000);
    // Flutter's first frame is the same still logo at the same place, and the opening only starts after it: the
    // splash goes at once, with no fade that would show the moving dot of the « i » twice.
    var splash = document.getElementById('demarrage');
    if (splash) splash.remove();
  });

  _flutter.loader.load({
    onEntrypointLoaded: async function (engineInitializer) {
      var appRunner = await engineInitializer.initializeEngine();
      await appRunner.runApp();
      // Should the first-frame signal never come, the map script still starts a little later.
      setTimeout(window.ouimoonStartMaps, 12000);
    },
  });
})();
