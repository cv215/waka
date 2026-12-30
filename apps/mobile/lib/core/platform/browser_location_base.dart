/// What the browser answered: the point, a refusal, or no fix in time (the permission is there).
enum BrowserFix { found, refused, notFound }

/// Where the page runs: the way to allow the position differs in each.
enum BrowserDevice { iphoneApp, iphoneBrowser, androidApp, androidBrowser, computer }

/// Founder, 18 December 2026 (« je veux aussi que le guide pour le partage de position s'adapte »): the browser the page
/// runs in, since each one hides the position in its own menu. [inApp]: the browser of another app (Facebook,
/// Instagram, an Android web view), which follows that app's permission, not a browser's.
enum WebBrowser { safari, chrome, firefox, edge, samsung, opera, inApp, other }

/// Read from the user agent; the order matters, since Edge, Opera and Samsung Internet also call themselves Chrome.
WebBrowser webBrowserFrom(String agent) {
  if (RegExp(r'FBAN|FBAV|FB_IAB|Instagram|; wv\)').hasMatch(agent)) return WebBrowser.inApp;
  if (agent.contains('SamsungBrowser')) return WebBrowser.samsung;
  if (RegExp('EdgiOS|EdgA/|Edg/').hasMatch(agent)) return WebBrowser.edge;
  if (RegExp('OPR/|OPiOS|OPT/|Opera').hasMatch(agent)) return WebBrowser.opera;
  if (RegExp('FxiOS|Firefox/').hasMatch(agent)) return WebBrowser.firefox;
  if (RegExp('CriOS|Chrome/').hasMatch(agent)) return WebBrowser.chrome;
  // A site opened from the iPhone's home screen says AppleWebKit without Safari; an Android one never is Safari.
  if (agent.contains('AppleWebKit') && !agent.contains('Android')) return WebBrowser.safari;
  return WebBrowser.other;
}
