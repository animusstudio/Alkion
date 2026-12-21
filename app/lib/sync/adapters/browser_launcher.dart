import 'package:url_launcher/url_launcher.dart';

/// Opens [url] in the system browser: the one place the sync connection
/// launches an external page (a browser step of the server). A false answer
/// means the platform could not open it.
Future<bool> launchSyncBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);
