{{flutter_js}}
{{flutter_build_config}}

// Ouimoon starts loading the map script and the application at the same time,
// instead of waiting for the map before downloading anything else.
(function () {
  try {
    if (window.localStorage.getItem('waka_theme') === 'dark') {
      document.getElementById('demarrage').classList.add('sombre');
      document.body.style.background = '#000';
    }
  } catch (e) { /* storage blocked: the light splash stays */ }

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
    var splash = document.getElementById('demarrage');
    if (!splash) return;
    splash.classList.add('fini');
    setTimeout(function () { splash.remove(); }, 300);
  });

  _flutter.loader.load({
    onEntrypointLoaded: async function (engineInitializer) {
      var appRunner = await engineInitializer.initializeEngine();
      await maps;
      await appRunner.runApp();
    },
  });
})();
