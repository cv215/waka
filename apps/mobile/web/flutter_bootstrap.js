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

  // The files of the app (its fonts, its icons, its pictures) are asked again when a weak network loses one. Flutter asks
  // for each font once, at the start: a lost one meant crossed boxes instead of icons until the app was closed (the
  // tester's recording, 16 December 2026). Read to the end here, since a file can also stop half way. Only these files,
  // which never change anything on the server: every other request goes out once, as before.
  (function () {
    var plain = window.fetch, files = new URL('assets/', document.baseURI).href, waits = [500, 1500, 4000];
    function isFile(input, init) {
      try {
        return ((init && init.method) || input.method || 'GET') === 'GET' &&
            new URL(input.url || input, document.baseURI).href.indexOf(files) === 0;
      } catch (e) { return false; }
    }
    async function whole(input, init) {
      var answer = await plain.call(window, input, init);
      if (!answer.ok) return answer;
      return new Response(await answer.arrayBuffer(), { status: answer.status, statusText: answer.statusText, headers: answer.headers });
    }
    window.fetch = async function (input, init) {
      if (!isFile(input, init)) return plain.call(window, input, init);
      for (var i = 0; i < waits.length; i++) {
        try {
          var answer = await whole(input, init);
          if (answer.status < 500) return answer;
        } catch (e) { /* lost on the way: asked again below */ }
        await new Promise(function (resolve) { setTimeout(resolve, waits[i]); });
      }
      return whole(input, init);
    };
  })();

  // Founder, 15 December 2026 (navigation « comme sur google map »): Google only turns and tilts its vector map, and the
  // kind of map is chosen once, when it is created. The driver's map alone names a colour scheme (ride_map.dart): it is
  // made vector here; every other map stays as it was. The app then moves the camera in one go (lib/core/platform/
  // maps_script_web.dart); without this, or on a device without WebGL, the map follows flat, north at the top.
  function drivingMap() {
    var maps = window.google && google.maps;
    if (!maps || !maps.Map || window.ouimoonDrivingMaps) return;
    var kept = window.ouimoonDrivingMaps = {};
    var Plain = maps.Map;
    maps.Map = class extends Plain {
      constructor(div, options) {
        var driving = !!(options && options.colorScheme);
        if (driving) {
          options.renderingType = 'VECTOR';
          // The app alone tilts and turns it: the fingers move it and zoom.
          options.tiltInteractionEnabled = options.headingInteractionEnabled = false;
          // A vector map takes no JSON colours; the greys come from the line below (founder: « pas verte »).
        }
        super(div, options);
        if (!driving) return;
        if (div.id) kept[div.id] = this;
        // Only the ground is drawn in this full-size canvas: the routes, the cars and the marks keep their colours.
        this.addListener('idle', function () {
          div.querySelectorAll('canvas').forEach(function (canvas) {
            if (canvas.clientWidth >= div.clientWidth * 0.9 && canvas.clientHeight >= div.clientHeight * 0.9) canvas.style.filter = 'grayscale(1)';
          });
        });
      }
    };
  }

  // Founder, 20 December 2026: the screens show the map the administration chose (GET /api/v1/public/maps). Ours,
  // MapLibre GL JS 6, needs WebGL 2: without it the app keeps Google's map, with our lines (lib/core/platform/map_engine_web.dart).
  try { window.OUIMOON_WEBGL = !!document.createElement('canvas').getContext('webgl2'); } catch (e) { window.OUIMOON_WEBGL = false; }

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
          script.onload = function () { drivingMap(); resolve(); };
          script.onerror = resolve;
          document.head.appendChild(script);
        };
      })
    : Promise.resolve();
  // A page with a map asks for the script at once, without waiting for the end of the opening.
  window.ouimoonStartMaps = function () { if (startMaps) startMaps(); };

  window.addEventListener('flutter-first-frame', function () {
    // Google's script is only asked for by a screen that shows Google's map (lib/core/platform/maps_script_web.dart).
    // Flutter's first frame is the same still logo at the same place, and the opening only starts after it: the
    // splash goes at once, with no fade that would show the moving dot of the « i » twice.
    var splash = document.getElementById('demarrage');
    if (splash) splash.remove();
  });

  _flutter.loader.load({
    onEntrypointLoaded: async function (engineInitializer) {
      var appRunner = await engineInitializer.initializeEngine();
      await appRunner.runApp();
    },
  });
})();
