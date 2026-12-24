/// One file to upload: name, body and content type.
///
/// r5 no longer builds the payload itself: the backup button reuses the
/// upstream export flow, so this is only the carrier handed to the client.
class BackupPayload {
  const BackupPayload({
    required this.fileName,
    required this.content,
    required this.mimeType,
  });

  final String fileName;
  final String content;
  final String mimeType;

  /// Upstream saves through `MimeType.text`, so Android rewrites the suffix to
  /// `.txt` no matter what we ask for. The MIME type still matters to the
  /// server, so derive it from the intended extension.
  static String mimeForExtension(String extension) {
    switch (extension) {
      case 'json':
        return 'application/json';
      case 'html':
        return 'text/html';
      default:
        return 'text/plain';
    }
  }
}
