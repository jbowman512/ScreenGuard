// Turns a browser window title into filter decision inputs.
//
// The daemon only sees window titles (no URL API on Wayland/X11), so this
// is a heuristic: it extracts a domain when the title carries one, a search
// query from search-engine title formats, and always returns the cleaned
// title text for category-word matching.

class ParsedTitle {
  const ParsedTitle({this.domain, this.query, required this.titleText});

  final String? domain;
  final String? query;
  final String titleText;
}

class TitleParser {
  const TitleParser();

  static final List<RegExp> _suffixes = [
    RegExp(r'\s+[—–-]+\s+Mozilla Firefox$'),
    RegExp(r'\s+-\s+Google Chrome$'),
    RegExp(r'\s+-\s+Chromium$'),
    RegExp(r'\s+-\s+Brave$'),
    RegExp(r'\s+-\s+Vivaldi$'),
    RegExp(r'\s+-\s+Opera$'),
    RegExp(r'\s+-\s+LibreWolf$'),
    RegExp(r'\s+-\s+Waterfox$'),
  ];

  static final RegExp _googleSearch = RegExp(r'^(.*)\s+-\s+Google Search$');
  static final RegExp _startpageSearch = RegExp(r'^(.*)\s+-\s+Startpage$');

  static final RegExp _domain = RegExp(
      r'\b([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
      r'(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*'
      r'\.[a-z]{2,})\b',
      caseSensitive: false);

  /// Domain candidates ending in these are file names, not sites.
  static const Set<String> _fileTlds = {
    'pdf', 'png', 'jpg', 'jpeg', 'gif', 'svg', 'webp',
    'html', 'htm', 'css', 'js', 'txt', 'md',
    'zip', 'tar', 'gz', 'mp4', 'mp3', 'ogg',
    'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx',
  };

  ParsedTitle parse(String title) {
    var text = title.trim();
    for (final s in _suffixes) {
      text = text.replaceFirst(s, '');
    }
    text = text.trim();

    String? query;
    final m =
        _googleSearch.firstMatch(text) ?? _startpageSearch.firstMatch(text);
    if (m != null) {
      final q = m.group(1)!.trim();
      if (q.isNotEmpty) query = q;
    }

    String? domain;
    final dm = _domain.firstMatch(text);
    if (dm != null) {
      final candidate = dm.group(1)!.toLowerCase();
      final tld = candidate.split('.').last;
      if (!_fileTlds.contains(tld)) domain = candidate;
    }

    return ParsedTitle(domain: domain, query: query, titleText: text);
  }
}
