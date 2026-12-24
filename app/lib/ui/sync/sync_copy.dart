import '../../l10n/app_localizations.dart';
import '../../sync/connection.dart';
import '../../sync/core/server_address.dart';
import '../../sync/core/tokens.dart';

/// The app's one sentence for each reason a connection did not happen. The
/// server's own text, when it sent one, is shown under it, never instead.
String syncErrorSentence(
  AppLocalizations l,
  SyncConnectionError error, {
  ServerAddressError? address,
}) => switch (error) {
  SyncConnectionError.invalidAddress => switch (address) {
    ServerAddressError.empty || null => l.syncErrorEmpty,
    ServerAddressError.malformed => l.syncErrorMalformed,
    ServerAddressError.scheme => l.syncErrorScheme,
    ServerAddressError.userInfo => l.syncErrorUserInfo,
    ServerAddressError.queryOrFragment => l.syncErrorQuery,
    ServerAddressError.path => l.syncErrorPath,
  },
  SyncConnectionError.notAlkionServer => l.syncErrorNotAlkion,
  SyncConnectionError.unreachable => l.syncErrorUnreachable,
  SyncConnectionError.unavailable => l.syncErrorUnavailable,
  SyncConnectionError.newerAlkionNeeded => l.syncErrorNewerAlkion,
  SyncConnectionError.cannotSignInHere => l.syncErrorBrowserOnly,
  SyncConnectionError.refused => l.syncErrorRefused,
  SyncConnectionError.timedOut => l.syncErrorTimedOut,
  SyncConnectionError.sessionLost => l.syncErrorSessionLost,
  SyncConnectionError.forbidden => l.syncErrorForbidden,
  SyncConnectionError.accountUnavailable => l.syncErrorAccountUnavailable,
  SyncConnectionError.serverChanged => l.syncErrorServerChanged,
  SyncConnectionError.secureStorageUnavailable => l.syncErrorSecureStorage,
  SyncConnectionError.localStoreUnavailable => l.syncErrorLocalStore,
  SyncConnectionError.invalidResponse => l.syncErrorInvalidResponse,
};

String syncMethodLabel(AppLocalizations l, SyncSignInMethod method) =>
    switch (method) {
      SyncSignInMethod.none => l.syncMethodNone,
      SyncSignInMethod.steps => l.syncMethodSteps,
      SyncSignInMethod.oidc || SyncSignInMethod.oidc_code => l.syncMethodOidc,
    };

/// What the account line shows: the name, or the account ID of a server that
/// has no names (`none`).
String syncAccountLabel(String name, String id) => name.isEmpty ? id : name;
