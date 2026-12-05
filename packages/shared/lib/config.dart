/// Backend host for the Habito Living apps.
///
/// Swagger UI: https://habitolivingbackend-ayetfeh5gth9aaap.centralindia-01.azurewebsites.net/api-docs/
const String kBackendHost =
    'https://habitolivingbackend-ayetfeh5gth9aaap.centralindia-01.azurewebsites.net';

const String kApiBaseUrl = '$kBackendHost/api/v1';

const String kSocketUrl = kBackendHost;

String socketUrlFromApi(String apiBase) {
  final uri = Uri.tryParse(apiBase);

  if (uri == null) return kSocketUrl;

  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  ).toString();
}
