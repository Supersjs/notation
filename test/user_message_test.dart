import 'dart:async';
import 'dart:io' show Directory, File;

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:notes/cloudsync/cloud_folder.dart';
import 'package:notes/util/user_message.dart';

class _OwnError implements Exception {
  @override
  String toString() => 'The note could not be saved because it is locked.';
}

class SocketException implements Exception {
  @override
  String toString() => 'SocketException: Failed host lookup: example.org';
}

void main() {
  test('an error the app worded itself is shown without its class prefix', () {
    expect(explainError(StateError('The folder is full')), 'The folder is full');
    expect(explainError(Exception('Wrong key')), 'Wrong key');
    expect(explainError(_OwnError()), 'The note could not be saved because it is locked.');
  });

  test('network, timeout and HTTP causes get plain sentences', () {
    expect(explainError(TimeoutException('x')), contains('too long'));
    expect(explainError(SocketException()), contains('could not be reached'));
    expect(explainError(Exception('HTTP 401 Unauthorized')), contains('sign-in'));
    expect(explainError(Exception('Request failed with status 404')), contains('nothing at that address'));
    expect(explainError(Exception('HTTP 429')), contains('busy'));
    expect(explainError(Exception('HTTP 503')), contains('problem right now'));
  });

  test('files, disk and formats', () {
    expect(explainError(const FormatException('Unexpected character')), contains('not in the form'));
    expect(explainError(Exception('No space left on device')), contains('disk is full'));
    expect(explainError(Exception('Permission denied')), contains('not allowed'));
    expect(explainError(Exception('The model is not downloaded yet')), contains('Download it'));
  });

  test('out of memory has a next step', () {
    expect(explainError(Exception('Failed to allocate 400000000 bytes')), contains('ran out of memory'));
    expect(explainError(Exception('std::bad_alloc')), contains('Close other apps'));
  });

  test('a limit of the AI service is not taken for a full cloud storage, and says when to try again', () {
    const gemini = 'The service answered 429 (too many requests, or no credit left): You exceeded your current quota. "quotaId": "GenerateRequestsPerDayPerProjectPerModel-FreeTier"';
    expect(explainError(AiServiceError(gemini, status: 429, retryAfter: const Duration(seconds: 37656))), 'The daily limit of the AI service is used up. Try again in about 11 hours.');
    const groq = 'The service answered 429: Rate limit reached on requests per day (RPD): Limit 100, Used 100.';
    expect(explainError(AiServiceError(groq, status: 429, retryAfter: const Duration(seconds: 864))), 'The daily limit of the AI service is used up. Try again in about 15 minutes.');
    expect(explainError(AiServiceError('quota', status: 429)), 'The limit of the AI service is reached, or there is no credit left. Try again in a minute.');
    expect(explainError(AiServiceError('high demand', status: 503)), 'The AI service is overloaded right now. Try again in a moment.');
    const large = 'The service answered 413: Request too large for model `x` in organization `org_01abc` service tier `on_demand` on tokens per minute (TPM): Limit 2000, Requested 3568';
    expect(explainError(AiServiceError(large, status: 413)), startsWith('The AI service takes less text a minute'));
    expect(explainError(AiServiceError('The service answered 400: Not allowed for model `x` in organization `org_01abc` today', status: 400)), 'The service answered 400: Not allowed for model `x` today');
    // (anything else is what the service said, however long)
    expect(explainError(AiServiceError('The service answered 401: bad key', status: 401)), 'The service answered 401: bad key');
    expect(explainError(AiServiceError('The service answered 400: ${'long ' * 100}', status: 400)), allOf(startsWith('The service answered 400: long'), endsWith('…')));
  });

  test('technical errors never leak', () {
    expect(explainError(TypeError()), 'Something went wrong.');
    expect(explainError(Exception("type 'Null' is not a subtype of type 'int'")), 'Something went wrong.');
    expect(explainError(Exception('')), 'Something went wrong.');
    expect(explainError(Exception('x' * 400)), 'Something went wrong.');
  });

  test('sync problems are told in plain words with a next step', () {
    expect(explainError(const CloudFolderException('x', 401)), contains('Sign in again'));
    expect(explainError(const CloudFolderException('x', 403)), contains('Sign in again'));
    expect(explainError(const CloudFolderException('x', 404)), contains('moved or deleted'));
    expect(explainError(const CloudFolderException('x', 507)), contains('storage is full'));
    expect(explainError(Exception('storageQuotaExceeded')), contains('storage is full'));
    expect(explainError(const CloudWriteConflict()), contains('tries again by itself'));
    expect(explainError(const CloudFolderException('x', 423)), contains('locked'));
    expect(explainError(Exception('HandshakeException: CERTIFICATE_VERIFY_FAILED')), contains('certificate'));
    expect(explainError(Exception('WebDAV PROPFIND returned invalid XML')), contains('WebDAV'));
    final dio = DioException(requestOptions: RequestOptions(), type: DioExceptionType.badCertificate);
    expect(explainError(dio), contains('certificate'));
    expect(explainError(DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError)), contains('could not be reached'));
  });

  test('what a provider or a file says is kept, also behind the name of the file', () {
    expect(explainError(StateError('Mistral: this key is not valid for the project')), 'Mistral: this key is not valid for the project');
    expect(explainError(StateError('slides.pdf: ${explainError(StateError('The PDF has a password'))}')), 'slides.pdf: The PDF has a password');
  });

  test('no screen shows a raw error: it goes through userMessage or explainError', () {
    // the error of a FutureBuilder as it is, or an error put as it is into a message that is shown
    final raw = RegExp(r"'[^']*\$\{(?:snap|snapshot|shot)\.error[^']*'|(?:StateError|Exception)\(.*\$(?:e|error)\b");
    final found = [
      for (final f in Directory('lib/screens').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart'))
          for (final (i, l) in f.readAsLinesSync().indexed)
            if (raw.hasMatch(l) && !l.contains('debugPrint')) '${f.path}:${i + 1}: ${l.trim()}',
    ];
    expect(found, isEmpty);
  });
}
