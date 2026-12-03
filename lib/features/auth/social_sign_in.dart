import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:neoauth/neoauth.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../core/auth/auth_providers.dart';
import '../../core/config.dart';

/// A provider token from a native sheet, ready for the NeoAuth SDK.
class ProviderToken {
  const ProviderToken(this.idToken, {this.nonce, this.givenName, this.familyName});

  final String idToken;
  final String? nonce;
  final String? givenName;
  final String? familyName;
}

/// A native Google/Apple sheet failed in a way the user should hear about
/// (not a cancellation, which is [NeoAuthCancelled]).
class SocialSignInException implements Exception {
  const SocialSignInException(this.message);
  final String message;
  @override
  String toString() => 'SocialSignInException: $message';
}

/// Runs the native Google and Apple sheets. NeoAuth only takes the resulting
/// ID token; the app runs the flow itself.
abstract interface class SocialSignIn {
  /// Whether this build is set up for Google (a server client ID, plus the
  /// iOS client and its URL scheme on iOS).
  Future<bool> googleAvailable();

  /// Sign in with Apple: iOS only (Android would need a web flow).
  bool get appleAvailable;

  Future<ProviderToken> google();
  Future<ProviderToken> apple();
}

final socialSignInProvider = Provider<SocialSignIn>(
  (ref) => NativeSocialSignIn(ref.watch(appConfigProvider)),
);

/// Whether to show the Google button. False until known, and on failure.
final googleAvailableProvider = FutureProvider<bool>((ref) async {
  try {
    return await ref.watch(socialSignInProvider).googleAvailable();
  } catch (_) {
    return false;
  }
});

/// The iOS Google registration, read from Info.plist (set per flavor in
/// `ios/Flutter/GoogleSignIn-<flavor>.xcconfig`).
class IosGoogleRegistration {
  const IosGoogleRegistration({this.clientId = '', this.urlSchemes = const []});

  final String clientId;
  final List<String> urlSchemes;

  static const channel = MethodChannel('neoauth_console/native-config');

  static Future<IosGoogleRegistration> read() async {
    try {
      final data = await channel.invokeMapMethod<String, dynamic>('read') ?? const {};
      return IosGoogleRegistration(
        clientId: data['googleIosClientId'] as String? ?? '',
        urlSchemes: (data['urlSchemes'] as List? ?? const []).whereType<String>().toList(),
      );
    } on PlatformException {
      return const IosGoogleRegistration();
    } on MissingPluginException {
      return const IosGoogleRegistration();
    }
  }

  /// The iOS client ID, only when it is real and its reversed ID is a
  /// registered URL scheme. Without the scheme the Google SDK raises an
  /// Objective-C exception that kills the app, so the button stays hidden.
  String? get usableClientId {
    final id = AppConfig.validGoogleClientId(clientId);
    if (id == null) return null;
    return urlSchemes.contains(reversedClientId(id)) ? id : null;
  }

  /// `123-abc.apps.googleusercontent.com` → `com.googleusercontent.apps.123-abc`.
  static String reversedClientId(String clientId) => clientId.split('.').reversed.join('.');
}

class NativeSocialSignIn implements SocialSignIn {
  NativeSocialSignIn(this._config);

  final AppConfig _config;
  Future<String?>? _iosClientId;
  bool _googleInitialised = false;

  bool get _isIos => !kIsWeb && Platform.isIOS;
  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  Future<String?> _iosGoogleClientId() =>
      _iosClientId ??= IosGoogleRegistration.read().then((r) => r.usableClientId);

  @override
  Future<bool> googleAvailable() async {
    if (_config.googleServerClientIdOrNull == null) return false;
    if (_isAndroid) return true;
    if (_isIos) return await _iosGoogleClientId() != null;
    return false;
  }

  @override
  bool get appleAvailable => _isIos;

  @override
  Future<ProviderToken> google() async {
    final server = _config.googleServerClientIdOrNull;
    if (server == null || !await googleAvailable()) {
      throw const SocialSignInException('Google sign-in is not set up for this build.');
    }
    final signIn = GoogleSignIn.instance;
    if (!_googleInitialised) {
      await signIn.initialize(clientId: _isIos ? await _iosGoogleClientId() : null, serverClientId: server);
      _googleInitialised = true;
    }
    GoogleSignInAccount account;
    try {
      account = await signIn.authenticate();
    } on GoogleSignInException catch (e) {
      if (isGoogleClientUnregistered(e)) {
        debugPrint('neoauth_console: Google rejected this build: ${e.description}');
        throw const SocialSignInException(
          'Google sign-in is not set up for this build. Register its package name and signing SHA-1 '
          'as an Android OAuth client in Google Cloud.',
        );
      }
      if (e.code == GoogleSignInExceptionCode.canceled || e.code == GoogleSignInExceptionCode.interrupted) {
        throw const NeoAuthCancelled();
      }
      throw SocialSignInException('Google sign-in failed (${e.description ?? e.code.name}).');
    }
    final idToken = account.authentication.idToken;
    // Only the ID token is needed. Forget the Google session so the next
    // sign-in (or step-up) offers the account picker again.
    unawaited(signIn.signOut().catchError((Object _) {}));
    if (idToken == null) throw const SocialSignInException('Google did not return an ID token.');
    return ProviderToken(idToken);
  }

  @override
  Future<ProviderToken> apple() async {
    if (!appleAvailable) throw const SocialSignInException('Sign in with Apple is only available on iOS.');
    // Apple puts the value passed here in the token verbatim; NeoAuth checks
    // the token's nonce against the one sent with it.
    final nonce = sha256.convert(utf8.encode(randomNonce())).toString();
    AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName],
        nonce: nonce,
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) throw const NeoAuthCancelled();
      throw SocialSignInException('Sign in with Apple failed (${e.message}).');
    }
    final token = credential.identityToken;
    if (token == null) throw const SocialSignInException('Apple did not return an identity token.');
    return ProviderToken(token, nonce: nonce, givenName: credential.givenName, familyName: credential.familyName);
  }
}

/// Whether Google refused this build rather than the user backing out. With
/// no Android OAuth client for the package name and signing SHA-1, Credential
/// Manager reports "[16] Account reauth failed" inside a cancellation.
@visibleForTesting
bool isGoogleClientUnregistered(GoogleSignInException e) {
  final text = '${e.description ?? ''} ${e.details ?? ''}'.toLowerCase();
  return text.contains('account reauth failed') || text.contains('unregistered_on_api_console');
}

String randomNonce([int length = 32]) {
  const charset = '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
  final random = Random.secure();
  return List.generate(length, (_) => charset[random.nextInt(charset.length)]).join();
}

/// Signs in to NeoAuth with a provider token.
Future<NeoAuthUser> signInWithProvider(NeoAuthClient auth, SocialSignIn social, {required bool apple}) async {
  if (apple) {
    final t = await social.apple();
    return auth.signInWithApple(t.idToken, nonce: t.nonce, givenName: t.givenName, familyName: t.familyName);
  }
  final t = await social.google();
  return auth.signInWithGoogle(t.idToken, nonce: t.nonce);
}
