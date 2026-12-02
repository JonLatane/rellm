// import '../app_state.dart';
import 'package:grpc/grpc.dart';
import '../generated/authentication.pb.dart';
import '../generated/google/protobuf/empty.pb.dart';
// import '../generated/posts.pb.dart';
import '../generated/users.pb.dart';
import '../my_platform.dart';
import 'rellm_account.dart';
import 'rellm_clients.dart';
import 'server_errors.dart';

extension RellmAccountOperations on RellmAccount {
  Future<User?> getUser({Function(String)? showMessage}) async {
    if (!await ensureAccessToken()) return null;

    final User? user;
    try {
      user = await (await getClient(showMessage: showMessage))
          ?.getCurrentUser(Empty(), options: authenticatedCallOptions);
    } catch (e) {
      showMessage?.call(formatServerError(e));
      return null;
    }
    if (user == null) {
      // showMessage?.call('No user data received.');
    }
    return user;
  }

  Future<User?> updateUserData({Function(String)? showMessage}) async {
    final User? user = await getUser(showMessage: showMessage);
    if (user == null) return null;

    this.user = user;
    await save();
    return user;
  }

  /// Ends this account's session on its server (`DeleteRefreshToken`, no id: the current session) as it is
  /// being deleted from the app, so a copy of its tokens stops working instead of living on forever -- refresh
  /// tokens don't expire by default. Best effort: an unreachable server or an already-dead session simply
  /// has nothing to end, and the account is deleted locally regardless (callers bound how long they wait, see
  /// `deleteAccount`). An expired access token is replaced for this one call *without* being saved
  /// (`_updateAccessToken` would): a late answer must not write an account that was just deleted back to storage.
  Future<void> signOutOnServer() async {
    try {
      final client = await getClient();
      if (client == null) return;
      var token = accessToken;
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      if (accessTokenExpiresAt - now < 60) {
        final response = await client
            .accessToken(AccessTokenRequest()..refreshToken = authorizationToken);
        token = response.accessToken.token;
      }
      await client.deleteRefreshToken(DeleteRefreshTokenRequest(),
          options: CallOptions(metadata: {'authorization': token}));
    } catch (_) {}
  }

  Future<bool> ensureAccessToken({Function(String)? showMessage}) async {
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    if (accessTokenExpiresAt - now < 60) {
      return await _updateAccessToken(showMessage: showMessage);
    }
    return true;
  }

  Future<bool> _updateAccessToken({Function(String)? showMessage}) async {
    ExpirableToken? newAccessToken;
    ExpirableToken? newRefreshToken;
    try {
      final client = await getClient(showMessage: showMessage);
      // Says what device this is now, so the session's name follows it (a browser update, say) until the user renames it.
      final response = await client?.accessToken(AccessTokenRequest()
        ..refreshToken = authorizationToken
        ..deviceName = MyPlatform.deviceName);
      newAccessToken = response?.accessToken;
      if (response != null && response.hasRefreshToken()) {
        newRefreshToken = response.refreshToken;
      }
    } catch (e) {
      showMessage?.call(formatServerError(e));
      return false;
    }
    if (newAccessToken == null || newAccessToken.token.isEmpty) {
      showMessage?.call('No access token received.');
      return false;
    }
    accessToken = newAccessToken.token;
    accessTokenExpiresAt = newAccessToken.expiresAt.seconds.toInt();
    // "If a refresh token is returned, it should be stored" (`AccessTokenResponse`): the server
    // is replacing one that is nearing its expiry.
    if (newRefreshToken != null && newRefreshToken.token.isNotEmpty) {
      authorizationToken = newRefreshToken.token;
    }
    await save();
    return true;
  }

  Future<void> updateServiceVersion({Function(String)? showMessage}) async {
    String? serviceVersion;
    try {
      serviceVersion = (await (await getClient(showMessage: showMessage))
              ?.getServiceVersion(Empty()))
          ?.version;
    } catch (e) {
      showMessage?.call(formatServerError(e));
      return;
    }
    if (serviceVersion == null) {
      showMessage?.call('No service version received.');
      return;
    }
    this.serviceVersion = serviceVersion;
    await save();
  }
}
