/// Base type for failures that are expected and shown to the user.
///
/// Anything that is not an [AppException] is treated as a bug: it is logged
/// with its stack trace and surfaced with a generic message.
sealed class AppException implements Exception {
  const AppException(this.message, {this.cause});

  /// A short, user-presentable explanation.
  final String message;
  final Object? cause;

  @override
  String toString() => '$runtimeType: $message${cause == null ? '' : ' ($cause)'}';
}

/// A file the user tried to import is not acceptable.
final class ImportValidationException extends AppException {
  const ImportValidationException(super.message, {super.cause});
}

/// Reading or writing document data failed.
final class StorageException extends AppException {
  const StorageException(super.message, {super.cause});
}

/// Export or backup could not be completed.
final class ExportException extends AppException {
  const ExportException(super.message, {super.cause});
}

/// A referenced entity does not exist (deleted elsewhere, stale route).
/// An operation is not allowed in the current state.
final class InvalidOperationException extends AppException {
  const InvalidOperationException(super.message, {super.cause});
}

final class NotFoundException extends AppException {
  const NotFoundException(super.message, {super.cause});
}

/// Returns a message suitable for a snackbar or dialog.
/// Recording or playing audio failed.
final class AudioException extends AppException {
  const AudioException(super.message, {this.denied = false, super.cause});

  /// The microphone is not allowed for Papyr.
  final bool denied;
}

String userMessageFor(Object error) =>
    error is AppException ? error.message : 'Something went wrong. Details were written to the log.';
