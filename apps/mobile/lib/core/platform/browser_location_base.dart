/// What the browser answered: the point, a refusal, or no fix in time (the permission is there).
enum BrowserFix { found, refused, notFound }

/// Where the page runs: the way to allow the position differs in each.
enum BrowserDevice { iphoneApp, iphoneBrowser, androidApp, androidBrowser, computer }
