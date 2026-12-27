/// Parses Hugging Face repo URLs, repo IDs and direct file URLs.
library;

enum HfInputKind { repo, repoFile, repoTree, directFile }

class HfInput {
  final HfInputKind kind;
  final String? repoId;
  final String? filePath;
  final String? revision;
  final String? directUrl;

  const HfInput({
    required this.kind,
    this.repoId,
    this.filePath,
    this.revision,
    this.directUrl,
  });

  bool get needsRepoLookup => repoId != null;

  @override
  String toString() =>
      'HfInput($kind, repo=$repoId, file=$filePath, rev=$revision, url=$directUrl)';
}

class HfUrlParser {
  HfUrlParser._();

  static final RegExp _repoIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$');


  static String _stripWrapping(String input) {
    const chars = ' \t\r\n"\'<>()[]';
    var start = 0;
    var end = input.length;
    while (start < end && chars.contains(input[start])) {
      start++;
    }
    while (end > start && chars.contains(input[end - 1])) {
      end--;
    }
    return input.substring(start, end);
  }

  static bool _isHfHost(String host, String endpointHost) {
    final h = host.toLowerCase();
    return h == 'huggingface.co' ||
        h == 'www.huggingface.co' ||
        h == 'hf.co' ||
        h == 'www.hf.co' ||
        (endpointHost.isNotEmpty && h == endpointHost);
  }

  /// Accepts:
  ///  - `owner/repo`
  ///  - `https://huggingface.co/owner/repo`
  ///  - `https://huggingface.co/owner/repo/tree/main/subdir`
  ///  - `https://huggingface.co/owner/repo/blob/main/file.gguf`
  ///  - `https://huggingface.co/owner/repo/resolve/main/file.gguf`
  ///  - `https://other.host/path/file.gguf` (direct file URL)
  static HfInput? parse(String raw, {String endpoint = 'https://huggingface.co'}) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    // strip wrapping quotes / brackets
    text = _stripWrapping(text);
    if (text.isEmpty) return null;
    // A repo id / URL never contains whitespace.
    if (RegExp(r'\s').hasMatch(text)) return null;

    String endpointHost = '';
    try {
      endpointHost = Uri.parse(endpoint).host.toLowerCase();
    } catch (_) {}

    if (text.startsWith('hf://')) {
      text = 'https://huggingface.co/${text.substring(5)}';
    }
    if (!text.contains('://') && text.toLowerCase().startsWith('huggingface.co/')) {
      text = 'https://$text';
    }

    if (text.contains('://')) {
      final uri = Uri.tryParse(text);
      if (uri == null || uri.host.isEmpty) return null;
      if (!_isHfHost(uri.host, endpointHost)) {
        return HfInput(kind: HfInputKind.directFile, directUrl: text);
      }
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      var index = 0;
      if (segs.isNotEmpty && (segs[0] == 'models' || segs[0] == 'datasets' || segs[0] == 'spaces')) {
        if (segs[0] != 'models') return null; // datasets/spaces are not STT model repos
        index = 1;
      }
      if (segs.length < index + 2) return null;
      final repoId = '${segs[index]}/${segs[index + 1]}';
      final rest = segs.sublist(index + 2);
      if (rest.isEmpty) {
        return HfInput(kind: HfInputKind.repo, repoId: repoId);
      }
      final action = rest[0];
      if (action == 'tree' || action == 'blob' || action == 'resolve' || action == 'raw') {
        final revision = rest.length > 1 ? rest[1] : 'main';
        final pathParts = rest.length > 2 ? rest.sublist(2) : <String>[];
        final filePath = pathParts.isEmpty ? null : pathParts.join('/');
        if (action == 'resolve') {
          return HfInput(
            kind: HfInputKind.directFile,
            repoId: repoId,
            revision: revision,
            filePath: filePath,
            directUrl: text,
          );
        }
        if (action == 'tree') {
          return HfInput(
            kind: HfInputKind.repoTree,
            repoId: repoId,
            revision: revision,
            filePath: filePath,
          );
        }
        return HfInput(
          kind: HfInputKind.repoFile,
          repoId: repoId,
          revision: revision,
          filePath: filePath,
        );
      }
      // Unknown trailing action — still treat as repo.
      return HfInput(kind: HfInputKind.repo, repoId: repoId);
    }

    // Bare repo id (owner/repo) or owner/repo/path
    final parts = text.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.length == 2 && _repoIdPattern.hasMatch(text)) {
      return HfInput(kind: HfInputKind.repo, repoId: text);
    }
    if (parts.length > 2) {
      final repo = '${parts[0]}/${parts[1]}';
      if (_repoIdPattern.hasMatch(repo)) {
        return HfInput(
          kind: HfInputKind.repoFile,
          repoId: repo,
          revision: 'main',
          filePath: parts.sublist(2).join('/'),
        );
      }
    }
    return null;
  }
}
