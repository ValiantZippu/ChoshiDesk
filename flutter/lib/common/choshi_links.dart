/// Public ChoshiDesk destinations used by the desktop and mobile shells.
///
/// The suite has one canonical site and one repository; keeping the URLs in a
/// single file stops the upstream RustDesk links from leaking back into menus,
/// update cards or About panes.
class ChoshiLinks {
  ChoshiLinks._();

  static const website = 'https://valiantzippu.github.io/ChoshiDesk';
  static const repository = 'https://github.com/ValiantZippu/ChoshiDesk';
  static const releases = '$repository/releases';
  static const issues = '$repository/issues';
  static const discussions = '$repository/discussions';
  static const docs = '$website/docs';
  static const privacy = '$website/privacy';
  static const license = '$website/license';
  static const credits = '$website/credits';
}
