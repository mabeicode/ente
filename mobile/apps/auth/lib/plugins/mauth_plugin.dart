import 'package:dio/dio.dart';
import 'package:ente_auth/core/configuration.dart';
import 'package:ente_events/event_bus.dart';
import 'package:ente_events/models/endpoint_updated_event.dart';
import 'package:ente_network/network.dart';
import 'package:logging/logging.dart';

/// MAuth is a local-only build of Ente Auth.
///
/// Nothing except the user's own WebDAV server is allowed to receive a
/// request from this app: no crash reporting, no update check, no remote
/// icons, no account traffic.
const bool kMauthLocalOnly = true;

final Logger _mauthLogger = Logger('MAuth');

/// Runs right after `Network.init` and before `LocalBackupService.init`.
///
/// Ordering matters twice:
///  * after `Configuration.init`, so prefs / secure storage are ready;
///  * after `Network.init`, so the egress guard has dio instances to attach
///    to, and before `LocalBackupService.init`, which wipes the backup
///    password when the app has neither an account nor offline mode.
Future<void> mauthBootstrap() async {
  final Configuration config = Configuration.instance;
  try {
    if (!config.hasConfiguredAccount() && !config.hasOptedForOfflineMode()) {
      await config.optForOfflineMode();
      _mauthLogger.info('offline mode enabled');
    }
  } catch (e, s) {
    // Never block startup: the router falls back to the onboarding page,
    // which still offers the "use without an account" path.
    _mauthLogger.severe('failed to enable offline mode', e, s);
  }

  if (kMauthLocalOnly) {
    installEgressGuard();
    // `Network` rebuilds its interceptor chain whenever the endpoint changes,
    // which drops our guard. Re-attach after that happens.
    Bus.instance.on<EndpointUpdatedEvent>().listen(
      (_) => installEgressGuard(),
    );
  }
}

void installEgressGuard() {
  _attachGuard(Network.instance.getDio());
  _attachGuard(Network.instance.enteDio);
}

void _attachGuard(Dio dio) {
  final bool present = dio.interceptors.any((i) => i is MauthEgressGuard);
  if (present) {
    return;
  }
  dio.interceptors.add(MauthEgressGuard());
}

/// Rejects every request that reaches the shared dio instances.
///
/// The WebDAV client uses its own `Dio`, so backups keep working; anything
/// else that tries to leave the device is blocked and logged, which makes
/// "did this build phone home?" answerable instead of a matter of trust.
class MauthEgressGuard extends Interceptor {
  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) {
    _mauthLogger.warning(
      'blocked egress ${options.method} ${options.uri.host}${options.uri.path}',
    );
    handler.reject(
      DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        error: 'local-only build',
      ),
      true,
    );
  }
}
