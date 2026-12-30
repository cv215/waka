import 'package:web/web.dart' as web;

/// The account that trusted this browser, as this page wrote it: not a secret, never a token. A cookie planted from
/// another Ouimoon subdomain would reopen someone else's account; this page then refuses it, because only this origin
/// can write here.
const _key = 'ouimoon_admin_trusted_account';

/// The theme this browser chose: 'light' or 'dark' (dark when nothing was chosen). Not a secret.
const _themeKey = 'ouimoon_admin_theme';

String? readThemeChoice() {
  try {
    return web.window.localStorage.getItem(_themeKey);
  } on Object {
    return null;
  }
}

void writeThemeChoice(String choice) {
  try {
    web.window.localStorage.setItem(_themeKey, choice);
  } on Object {
    // Storage blocked: the choice lasts until the page is closed.
  }
}

String? readTrustedAccount() {
  try {
    return web.window.localStorage.getItem(_key);
  } on Object {
    return null;
  }
}

void writeTrustedAccount(String? accountId) {
  try {
    if (accountId == null) {
      web.window.localStorage.removeItem(_key);
    } else {
      web.window.localStorage.setItem(_key, accountId);
    }
  } on Object {
    // Storage blocked (private window): the next visit simply asks for a full sign-in.
  }
}
