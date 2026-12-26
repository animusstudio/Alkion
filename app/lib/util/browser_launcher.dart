import 'package:url_launcher/url_launcher.dart';

/// Opens [url] in the system browser: the one place the app opens an external
/// page itself (a browser step of a server's sign-in, the privacy policy). The
/// app requests nothing. A false answer means the platform could not open it.
Future<bool> launchInBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);
