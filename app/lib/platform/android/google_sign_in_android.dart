import 'package:google_sign_in/google_sign_in.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/services/auth_service.dart';

/// Sign in with Google on Android (blueprint F304): returns the ID token the Worker verifies. Registered only in
/// the Android set. Needs the web OAuth client ID (`GOOGLE_SERVER_CLIENT_ID`), which exists once the Google Cloud
/// project does; until then the feature flag keeps the button hidden and this refuses with a clear error.
class GoogleSignInAndroid implements GoogleIdTokenSource {
  GoogleSignInAndroid({String? serverClientId}) : _clientId = serverClientId ?? AppConstants.googleServerClientId;

  final String _clientId;
  bool _ready = false;

  @override
  Future<String?> idToken() async {
    if (_clientId.isEmpty) throw const AppError.invalidOutput(retriable: false, detail: 'google_client_id_missing');
    try {
      if (!_ready) {
        await GoogleSignIn.instance.initialize(serverClientId: _clientId);
        _ready = true;
      }
      final account = await GoogleSignIn.instance.authenticate();
      final token = account.authentication.idToken;
      if (token == null || token.isEmpty) throw const AppError.invalidOutput(detail: 'google_no_token');
      return token;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null; // the person closed the sheet
      throw AppError.invalidOutput(detail: 'google_${e.code.name}');
    }
  }
}
