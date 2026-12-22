/// Typed parsing of scanned QR / barcode payloads (ScanView Pro 1.3.0).
///
/// The parser is deliberately conservative about what may be handed to the
/// operating system: only the schemes in [ContentParser.allowedSchemes] ever
/// produce a launchable [ScannedContent.uri]. Anything else (`javascript:`,
/// `data:`, `file:`, `intent:`, payment/deep-link schemes, URLs carrying
/// user-info such as `https://google.com@evil.example`, ...) is classified
/// as plain text (or as a non-launchable URL) so the UI can offer copy/share
/// only and show a "blocked" notice instead of an Open button.
///
/// Wi-Fi payloads are treated as sensitive: [ScannedContent.historyContent]
/// and [ScannedContent.shareText] never contain the network password, so
/// history, exports and generic sharing cannot leak it. The password stays
/// available in memory via [ScannedContent.wifiPassword] for the explicit
/// "copy password" action only.
library;

/// The kind of payload a scanned code carries.
enum ScannedContentType {
  url,
  phone,
  email,
  sms,
  wifi,
  contact,
  geo,
  text,
}

/// A parsed scanned payload. Create with [ContentParser.parse].
class ScannedContent {
  const ScannedContent({
    required this.type,
    required this.raw,
    required this.displayText,
    this.uri,
    this.blockedScheme,
    this.phoneNumber,
    this.emailAddress,
    this.emailSubject,
    this.emailBody,
    this.smsNumber,
    this.smsBody,
    this.wifiSsid,
    this.wifiPassword,
    this.wifiSecurity,
    this.wifiHidden = false,
    this.contactName,
    this.latitude,
    this.longitude,
  });

  final ScannedContentType type;

  /// The payload exactly as scanned (trimmed). May contain secrets
  /// (Wi-Fi password) — never persist or share this directly for Wi-Fi;
  /// use [historyContent] / [shareText] instead.
  final String raw;

  /// Short human-readable preview: host for URLs, SSID for Wi-Fi, contact
  /// name, phone number, e-mail address, coordinates, or the text itself.
  final String displayText;

  /// A URI that is safe to hand to the OS, or `null` when the payload must
  /// not be opened (blocked scheme, user-info URL, plain text, Wi-Fi,
  /// contact card). Its scheme is always in [ContentParser.allowedSchemes].
  final Uri? uri;

  /// The scheme that was refused, when the payload tried to use one that is
  /// not allowed (e.g. `javascript`). `null` otherwise.
  final String? blockedScheme;

  final String? phoneNumber;
  final String? emailAddress;
  final String? emailSubject;
  final String? emailBody;
  final String? smsNumber;
  final String? smsBody;
  final String? wifiSsid;
  final String? wifiPassword;

  /// Wi-Fi security type as encoded (`WPA`, `WEP`, `nopass`, ...), if any.
  final String? wifiSecurity;
  final bool wifiHidden;
  final String? contactName;
  final double? latitude;
  final double? longitude;

  bool get isWifi => type == ScannedContentType.wifi;
  bool get isContact => type == ScannedContentType.contact;

  /// True when the payload carries a secret that must not be persisted.
  bool get isSensitive =>
      isWifi && wifiPassword != null && wifiPassword!.isNotEmpty;

  /// What may be written to history. For Wi-Fi this is `Wi-Fi: <SSID>`
  /// (no password, and it does not start with `WIFI:` so the history
  /// manager keeps the entry); for everything else it is [raw].
  String get historyContent =>
      isWifi ? 'Wi-Fi: ${wifiSsid ?? ''}'.trim() : raw;

  /// What generic copy/share actions may use. Identical to [raw] except
  /// for Wi-Fi, where the password is stripped.
  String get shareText => isWifi ? historyContent : raw;

  /// [raw] with any Wi-Fi password removed, keeping the `WIFI:` structure.
  /// Used for inventory CSV export.
  String get redactedRaw =>
      isWifi ? ContentParser.redactWifiPassword(raw) : raw;
}

/// Stateless parser for scanned payloads.
class ContentParser {
  ContentParser._();

  /// The only schemes a scanned code may open. `sms` is included because
  /// composing a message still requires the user to press send in their
  /// messaging app; `tel` opens the dialer rather than calling directly.
  static const Set<String> allowedSchemes = {
    'https',
    'http',
    'tel',
    'mailto',
    'sms',
  };

  static final RegExp _hasSchemeRegex =
      RegExp(r'^([a-zA-Z][a-zA-Z0-9+\-.]*):');
  static final RegExp _bareDomainRegex = RegExp(
    r'^(www\.)?[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?'
    r'(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)*'
    r'\.[a-zA-Z]{2,}'
    r'(:\d{1,5})?([/?#]\S*)?$',
  );
  static final RegExp _ipv4Regex =
      RegExp(r'^(\d{1,3}\.){3}\d{1,3}(:\d{1,5})?([/?#]\S*)?$');
  static final RegExp _emailRegex =
      RegExp(r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$');
  static final RegExp _phoneCharsRegex = RegExp(r'^[+0-9][0-9\s().\-]*$');

  /// Checks if the content starts with any URI scheme
  /// (e.g. `https:`, `mailto:`, `tel:`). Kept for backward compatibility.
  static bool hasScheme(String? content) {
    if (content == null) return false;
    return _hasSchemeRegex.hasMatch(content.trim());
  }

  /// Checks if the content is a web URL or a recognized actionable URI.
  /// Kept for backward compatibility; prefer [parse] for new code.
  static bool isUrl(String? content) {
    if (content == null) return false;
    final type = parse(content).type;
    return type == ScannedContentType.url ||
        type == ScannedContentType.phone ||
        type == ScannedContentType.email ||
        type == ScannedContentType.sms ||
        type == ScannedContentType.geo;
  }

  /// Returns a launchable URI for [content], or `null` when opening it
  /// would violate the scheme allowlist.
  static Uri? safeLaunchUri(String? content) {
    if (content == null) return null;
    return parse(content).uri;
  }

  /// Removes the `P:` (password) field from a `WIFI:` payload, honouring
  /// backslash escaping. Returns the input unchanged for non-Wi-Fi content.
  static String redactWifiPassword(String content) {
    final trimmed = content.trim();
    if (!trimmed.toUpperCase().startsWith('WIFI:')) return content;
    final fields = _splitEscaped(trimmed.substring(5), ';');
    final kept = <String>[];
    for (final field in fields) {
      if (field.isEmpty) continue;
      final sep = _indexOfUnescaped(field, ':');
      final key = (sep == -1 ? field : field.substring(0, sep)).toUpperCase();
      if (key == 'P') continue;
      kept.add(field);
    }
    return 'WIFI:${kept.join(';')};;';
  }

  /// Parses [content] into a typed [ScannedContent]. Never throws.
  static ScannedContent parse(String content) {
    final raw = content.trim();
    if (raw.isEmpty) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    final upper = raw.toUpperCase();

    if (upper.startsWith('WIFI:')) return _parseWifi(raw);
    if (upper.startsWith('BEGIN:VCARD') || upper.startsWith('MECARD:')) {
      return _parseContact(raw);
    }
    if (upper.startsWith('MATMSG:')) return _parseMatmsg(raw);

    final schemeMatch = _hasSchemeRegex.firstMatch(raw);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      switch (scheme) {
        case 'http':
        case 'https':
          return _parseWebUrl(raw);
        case 'tel':
          return _parsePhone(raw);
        case 'mailto':
          return _parseMailto(raw);
        case 'sms':
        case 'smsto':
          return _parseSms(raw);
        case 'geo':
          return _parseGeo(raw);
        default:
          // Unknown / dangerous scheme: show as text, never open it.
          return ScannedContent(
            type: ScannedContentType.text,
            raw: raw,
            displayText: raw,
            blockedScheme: scheme,
          );
      }
    }

    if (_emailRegex.hasMatch(raw)) {
      return ScannedContent(
        type: ScannedContentType.email,
        raw: raw,
        displayText: raw,
        uri: Uri(scheme: 'mailto', path: raw),
        emailAddress: raw,
      );
    }

    if (!raw.contains(RegExp(r'\s')) &&
        (_bareDomainRegex.hasMatch(raw) || _ipv4Regex.hasMatch(raw))) {
      // Bare domains need a plausible TLD so plain text such as
      // `notes.txt` or `version.beta` stays text. An explicit
      // http(s):// scheme is trusted without this check.
      return _parseWebUrl(
        'https://$raw',
        originalRaw: raw,
        requireKnownTld: true,
      );
    }

    return ScannedContent(
      type: ScannedContentType.text,
      raw: raw,
      displayText: raw,
    );
  }

  // ── Individual payload kinds ─────────────────────────────────────────────

  /// Common TLDs accepted for scheme-less domains (any 2-letter country
  /// code is also accepted).
  static const Set<String> _knownTlds = {
    'com', 'net', 'org', 'io', 'co', 'me', 'app', 'dev', 'ai', 'xyz',
    'info', 'biz', 'tv', 'cc', 'online', 'site', 'store', 'tech', 'pro',
    'gov', 'edu', 'mil', 'int', 'name', 'mobi', 'travel', 'jobs', 'asia',
    'tel', 'post', 'geo', 'kid', 'kids', 'sucks', 'guru', 'today',
    'company', 'systems', 'network', 'solutions', 'services', 'group',
    'world', 'life', 'live', 'news', 'blog', 'shop', 'cloud', 'digital',
    'agency', 'studio', 'design', 'media', 'global', 'international',
  };

  static ScannedContent _parseWebUrl(
    String url, {
    String? originalRaw,
    bool requireKnownTld = false,
  }) {
    final raw = originalRaw ?? url;
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? '';
    final lastLabel = host.split('.').last;
    final looksValid = uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        host.contains('.') &&
        !host.startsWith('.') &&
        !host.endsWith('.') &&
        (RegExp(r'^[a-zA-Z]{2,}$').hasMatch(lastLabel) ||
            RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(host)) &&
        (!requireKnownTld ||
            lastLabel.length == 2 ||
            _knownTlds.contains(lastLabel.toLowerCase()) ||
            RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(host));
    if (!looksValid) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    // `https://trusted.example@evil.example` displays one host and opens
    // another. Refuse to open user-info URLs at all.
    final hasUserInfo = uri.userInfo.isNotEmpty;
    return ScannedContent(
      type: ScannedContentType.url,
      raw: raw,
      displayText: host.replaceFirst(RegExp(r'^www\.'), ''),
      uri: hasUserInfo ? null : uri,
      blockedScheme: hasUserInfo ? uri.scheme : null,
    );
  }

  static ScannedContent _parsePhone(String raw) {
    var number = raw.substring(raw.indexOf(':') + 1).trim();
    // Drop URI parameters such as `;ext=123` from the dial string but keep
    // the extension visible in the display text.
    final display = number;
    final paramIndex = number.indexOf(';');
    if (paramIndex != -1) number = number.substring(0, paramIndex);
    final dialable = number.replaceAll(RegExp(r'[\s().\-]'), '');
    final valid = _phoneCharsRegex.hasMatch(number) &&
        dialable.replaceAll('+', '').length >= 3;
    if (!valid) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    return ScannedContent(
      type: ScannedContentType.phone,
      raw: raw,
      displayText: display,
      uri: Uri(scheme: 'tel', path: dialable),
      phoneNumber: display,
    );
  }

  static ScannedContent _parseMailto(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    final address = Uri.decodeComponent(uri.path).trim();
    if (!_emailRegex.hasMatch(address)) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    // Rebuild the URI from validated parts so nothing unexpected rides
    // along into the mail app.
    final query = <String, String>{};
    final subject = uri.queryParameters['subject'];
    final body = uri.queryParameters['body'];
    if (subject != null && subject.isNotEmpty) query['subject'] = subject;
    if (body != null && body.isNotEmpty) query['body'] = body;
    return ScannedContent(
      type: ScannedContentType.email,
      raw: raw,
      displayText: address,
      uri: _uriWithQuery('mailto', address, query),
      emailAddress: address,
      emailSubject: subject,
      emailBody: body,
    );
  }

  static ScannedContent _parseMatmsg(String raw) {
    // MATMSG:TO:addr;SUB:subject;BODY:text;;
    final fields = _fieldMap(raw.substring('MATMSG:'.length));
    final address = (fields['TO'] ?? '').trim();
    if (!_emailRegex.hasMatch(address)) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    final subject = fields['SUB'];
    final body = fields['BODY'];
    final query = <String, String>{};
    if (subject != null && subject.isNotEmpty) query['subject'] = subject;
    if (body != null && body.isNotEmpty) query['body'] = body;
    return ScannedContent(
      type: ScannedContentType.email,
      raw: raw,
      displayText: address,
      uri: _uriWithQuery('mailto', address, query),
      emailAddress: address,
      emailSubject: subject,
      emailBody: body,
    );
  }

  static ScannedContent _parseSms(String raw) {
    // Forms: sms:number, sms:number?body=text, SMSTO:number:text
    final rest = raw.substring(raw.indexOf(':') + 1);
    String numberPart;
    String? body;
    final queryIndex = rest.indexOf('?');
    if (queryIndex != -1) {
      numberPart = rest.substring(0, queryIndex);
      body = Uri.tryParse(raw)?.queryParameters['body'];
    } else {
      final colonIndex = rest.indexOf(':');
      if (colonIndex != -1) {
        numberPart = rest.substring(0, colonIndex);
        body = rest.substring(colonIndex + 1);
      } else {
        numberPart = rest;
      }
    }
    final number = Uri.decodeComponent(numberPart).trim();
    final dialable = number.replaceAll(RegExp(r'[\s().\-]'), '');
    final valid = _phoneCharsRegex.hasMatch(number) &&
        dialable.replaceAll('+', '').length >= 3;
    if (!valid) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    return ScannedContent(
      type: ScannedContentType.sms,
      raw: raw,
      displayText: number,
      uri: _uriWithQuery(
        'sms',
        dialable,
        (body != null && body.isNotEmpty) ? {'body': body} : const {},
      ),
      smsNumber: number,
      smsBody: body,
    );
  }

  static ScannedContent _parseGeo(String raw) {
    // geo:lat,lng[,alt][?q=label] — opened through an https maps URL so
    // the `geo` scheme itself never reaches the OS.
    final rest = raw.substring(raw.indexOf(':') + 1);
    final coords = rest.split('?').first.split(';').first.split(',');
    final lat = coords.isNotEmpty ? double.tryParse(coords[0].trim()) : null;
    final lng = coords.length > 1 ? double.tryParse(coords[1].trim()) : null;
    if (lat == null ||
        lng == null ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      return ScannedContent(
        type: ScannedContentType.text,
        raw: raw,
        displayText: raw,
      );
    }
    final label = Uri.tryParse(raw)?.queryParameters['q'];
    final query = (label != null && label.isNotEmpty)
        ? label
        : '$lat,$lng';
    return ScannedContent(
      type: ScannedContentType.geo,
      raw: raw,
      displayText: '$lat, $lng',
      uri: Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': query,
      }),
      latitude: lat,
      longitude: lng,
    );
  }

  static ScannedContent _parseWifi(String raw) {
    final fields = _fieldMap(raw.substring('WIFI:'.length));
    final ssid = fields['S'];
    final password = fields['P'];
    final security = fields['T'];
    return ScannedContent(
      type: ScannedContentType.wifi,
      raw: raw,
      displayText: (ssid != null && ssid.isNotEmpty) ? ssid : 'Wi-Fi',
      wifiSsid: ssid,
      wifiPassword: (password != null && password.isNotEmpty)
          ? password
          : null,
      wifiSecurity: security,
      wifiHidden: (fields['H'] ?? '').toLowerCase() == 'true',
    );
  }

  static ScannedContent _parseContact(String raw) {
    String? name;
    if (raw.toUpperCase().startsWith('MECARD:')) {
      name = _fieldMap(raw.substring('MECARD:'.length))['N'];
      // MECARD names are `Last,First`.
      if (name != null && name.contains(',')) {
        final parts = name.split(',').map((p) => p.trim()).toList();
        name = parts.reversed.where((p) => p.isNotEmpty).join(' ');
      }
    } else {
      for (final line in raw.split(RegExp(r'\r?\n'))) {
        final upperLine = line.toUpperCase();
        if (upperLine.startsWith('FN:') || upperLine.startsWith('FN;')) {
          name = line.substring(line.indexOf(':') + 1).trim();
          break;
        }
        if (name == null &&
            (upperLine.startsWith('N:') || upperLine.startsWith('N;'))) {
          // N:Last;First;Middle;Prefix;Suffix
          final parts = line
              .substring(line.indexOf(':') + 1)
              .split(';')
              .map((p) => p.trim())
              .where((p) => p.isNotEmpty)
              .toList();
          if (parts.isNotEmpty) name = parts.reversed.join(' ');
        }
      }
    }
    final cleanName =
        (name != null && name.trim().isNotEmpty) ? name.trim() : null;
    return ScannedContent(
      type: ScannedContentType.contact,
      raw: raw,
      displayText: cleanName ?? 'Contact',
      contactName: cleanName,
    );
  }

  /// Builds a `.vcf` (vCard 3.0) document from a scanned contact payload,
  /// converting MECARD when needed. Returns `null` for non-contact input.
  static String? toVCard(String content) {
    final raw = content.trim();
    final upper = raw.toUpperCase();
    if (upper.startsWith('BEGIN:VCARD')) {
      return upper.contains('END:VCARD') ? raw : '$raw\nEND:VCARD';
    }
    if (!upper.startsWith('MECARD:')) return null;
    final fields = _fieldMap(raw.substring('MECARD:'.length));
    final lines = <String>['BEGIN:VCARD', 'VERSION:3.0'];
    final name = fields['N'];
    if (name != null && name.isNotEmpty) {
      final parts = name.split(',').map((p) => p.trim()).toList();
      final display =
          parts.reversed.where((p) => p.isNotEmpty).join(' ');
      lines.add('FN:$display');
      lines.add('N:${parts.join(';')}');
    }
    void add(String vcardKey, String? value) {
      if (value != null && value.isNotEmpty) lines.add('$vcardKey:$value');
    }

    add('TEL', fields['TEL']);
    add('EMAIL', fields['EMAIL']);
    add('ADR', fields['ADR']);
    add('URL', fields['URL']);
    add('ORG', fields['ORG']);
    add('TITLE', fields['TITLE']);
    add('NOTE', fields['NOTE']);
    add('BDAY', fields['BDAY']);
    lines.add('END:VCARD');
    return lines.join('\n');
  }

  /// Builds `scheme:path?k=v` with [Uri.encodeComponent] so spaces become
  /// `%20` (a literal `+` in mail/SMS bodies is shown as-is by some apps).
  static Uri _uriWithQuery(
    String scheme,
    String path,
    Map<String, String> query,
  ) {
    if (query.isEmpty) return Uri(scheme: scheme, path: path);
    final encoded = query.entries
        .map((e) =>
            '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}')
        .join('&');
    return Uri(scheme: scheme, path: path, query: encoded);
  }

  // ── Escaped-field helpers (WIFI / MECARD / MATMSG) ───────────────────────

  /// Parses `KEY:value;KEY:value;;` bodies, honouring `\` escapes in both
  /// keys and values. Keys are upper-cased; values are unescaped.
  static Map<String, String> _fieldMap(String body) {
    final result = <String, String>{};
    for (final field in _splitEscaped(body, ';')) {
      if (field.isEmpty) continue;
      final sep = _indexOfUnescaped(field, ':');
      if (sep == -1) continue;
      final key = _unescape(field.substring(0, sep)).trim().toUpperCase();
      final value = _unescape(field.substring(sep + 1));
      if (key.isNotEmpty) result.putIfAbsent(key, () => value);
    }
    return result;
  }

  static List<String> _splitEscaped(String input, String delimiter) {
    final parts = <String>[];
    final buffer = StringBuffer();
    var escaped = false;
    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (escaped) {
        buffer.write(r'\');
        buffer.write(char);
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == delimiter) {
        parts.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    if (escaped) buffer.write(r'\');
    parts.add(buffer.toString());
    return parts;
  }

  static int _indexOfUnescaped(String input, String target) {
    var escaped = false;
    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (escaped) {
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == target) {
        return i;
      }
    }
    return -1;
  }

  static String _unescape(String input) {
    final buffer = StringBuffer();
    var escaped = false;
    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (escaped) {
        buffer.write(char);
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else {
        buffer.write(char);
      }
    }
    if (escaped) buffer.write(r'\');
    return buffer.toString();
  }
}
