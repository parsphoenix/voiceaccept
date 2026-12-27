/// Application level failure with a user-presentable Persian message.
class AppException implements Exception {
  final String message;
  final String? detail;
  final Object? cause;

  AppException(this.message, {this.detail, this.cause});

  @override
  String toString() => detail == null ? message : '$message ($detail)';
}

class EngineUnavailableException extends AppException {
  final String runtime;
  EngineUnavailableException(this.runtime, String message, {String? detail})
      : super(message, detail: detail);
}
