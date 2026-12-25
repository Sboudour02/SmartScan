import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../providers/locale_provider.dart';
import '../utils/export_helper.dart';
import '../utils/history_manager.dart';
import '../utils/localization.dart';
import '../utils/security_helper.dart';
import '../widgets/default_code_preview.dart';

/// QR Studio (1.3.0): sticky preview + fixed export bar, per-template inputs
/// that survive template switches, validated & escaped payloads, a removable
/// safely-sized logo, and a contrast/scannability check before export.
class QrGeneratorScreen extends StatefulWidget {
  const QrGeneratorScreen({super.key});

  @override
  State<QrGeneratorScreen> createState() => _QrGeneratorScreenState();
}

class _Payload {
  const _Payload({
    required this.data,
    required this.fileHint,
    required this.label,
    required this.safeContent,
    this.errorKey,
  });

  final String data;
  final String fileHint;
  final String label;

  /// Human-readable content safe to print on a PDF label (never a password).
  final String safeContent;
  final String? errorKey;

  bool get isValid => errorKey == null && data.trim().isNotEmpty;
}

class _QrGeneratorScreenState extends State<QrGeneratorScreen> {
  final GlobalKey _globalKey = GlobalKey();

  String _selectedTemplate = 'URL';
  String _selectedFormat = 'PNG';
  Color _qrColor = Colors.black;
  Color _bgColor = Colors.white;
  bool _isRoundEye = false;
  String? _logoPath;
  double _logoFraction = 0.18; // of QR width; hard-capped at 0.22 (safe)
  bool _exporting = false;

  String _wifiSecurity = 'WPA'; // WPA | WEP | nopass
  bool _wifiHidden = false;
  bool _wifiShowPassword = false;
  String _cryptoCoin = 'bitcoin';
  DateTime? _eventStart;
  DateTime? _eventEnd;

  static const List<String> _formats = ['PNG', 'JPEG', 'PDF', 'SVG'];
  static const List<String> _templates = [
    'URL',
    'Text',
    'WiFi',
    'Contact',
    'Email',
    'Location',
    'SMS',
    'Event',
    'Crypto',
  ];

  // One controller per field: switching templates never clears or mixes
  // inputs (previously Email/SMS shared controllers and everything was
  // wiped on every template change).
  // No prefilled example: the preview opens on the app's own QR.
  final _urlController = TextEditingController();
  final _textController = TextEditingController();
  final _wifiSsidController = TextEditingController();
  final _wifiPassController = TextEditingController();
  final _contactNameController = TextEditingController();
  final _contactPhoneController = TextEditingController();
  final _contactEmailController = TextEditingController();
  final _contactOrgController = TextEditingController();
  final _emailToController = TextEditingController();
  final _emailSubjectController = TextEditingController();
  final _emailBodyController = TextEditingController();
  final _locLatController = TextEditingController();
  final _locLngController = TextEditingController();
  final _locLabelController = TextEditingController();
  final _smsPhoneController = TextEditingController();
  final _smsBodyController = TextEditingController();
  final _eventTitleController = TextEditingController();
  final _eventLocationController = TextEditingController();
  final _eventDescController = TextEditingController();
  final _cryptoAddressController = TextEditingController();
  final _cryptoAmountController = TextEditingController();

  List<TextEditingController> get _allControllers => [
        _urlController,
        _textController,
        _wifiSsidController,
        _wifiPassController,
        _contactNameController,
        _contactPhoneController,
        _contactEmailController,
        _contactOrgController,
        _emailToController,
        _emailSubjectController,
        _emailBodyController,
        _locLatController,
        _locLngController,
        _locLabelController,
        _smsPhoneController,
        _smsBodyController,
        _eventTitleController,
        _eventLocationController,
        _eventDescController,
        _cryptoAddressController,
        _cryptoAmountController,
      ];

  final List<Color> _availableColors = [
    Colors.black,
    Colors.blue.shade800,
    Colors.indigo.shade800,
    Colors.red.shade800,
    Colors.purple.shade800,
    Colors.teal.shade800,
    Colors.green.shade800,
    Colors.orange.shade800,
    Colors.brown.shade800,
    Colors.pink.shade800,
  ];

  final List<Color> _backgroundColors = [
    Colors.white,
    const Color(0xFFFFF8E1), // warm cream
    const Color(0xFFF1F5F9), // light slate
    const Color(0xFFE8F5E9), // light green
  ];

  @override
  void initState() {
    super.initState();
    for (final controller in _allControllers) {
      controller.addListener(_onInputChanged);
    }
  }

  @override
  void dispose() {
    for (final controller in _allControllers) {
      controller.removeListener(_onInputChanged);
      controller.dispose();
    }
    super.dispose();
  }

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------
  // Local trilingual strings (not yet in localization.dart)
  // ---------------------------------------------------------------------------
  static const Map<String, Map<String, String>> _strings = {
    'en': {
      'tpl_URL': 'URL',
      'tpl_Text': 'Text',
      'tpl_WiFi': 'Wi-Fi',
      'tpl_Contact': 'Contact',
      'tpl_Email': 'Email',
      'tpl_Location': 'Location',
      'tpl_SMS': 'SMS',
      'tpl_Event': 'Event',
      'tpl_Crypto': 'Crypto',
      'url_label': 'URL Data',
      'text_label': 'Text',
      'wifi_ssid': 'Network name (SSID)',
      'wifi_password': 'Password',
      'wifi_security': 'Security',
      'wifi_open': 'Open (no password)',
      'wifi_hidden': 'Hidden network',
      'contact_name': 'Name',
      'contact_phone': 'Phone',
      'contact_email': 'Email',
      'contact_org': 'Organization (optional)',
      'email_to': 'Email address',
      'email_subject': 'Subject (optional)',
      'email_body': 'Message (optional)',
      'latitude': 'Latitude (-90 to 90)',
      'longitude': 'Longitude (-180 to 180)',
      'place_label': 'Place name (optional)',
      'sms_phone': 'Phone number',
      'sms_body': 'Message (optional)',
      'event_title': 'Event title',
      'event_location': 'Location (optional)',
      'event_desc': 'Description (optional)',
      'event_start': 'Start',
      'event_end': 'End',
      'event_pick': 'Pick date & time',
      'crypto_coin': 'Coin',
      'crypto_address': 'Wallet address',
      'crypto_amount': 'Amount (optional)',
      'background': 'Background',
      'logo_size': 'Logo size',
      'remove_logo': 'Remove logo',
      'change_logo': 'Change logo',
      'preview_hint': 'Fill in the fields below — the code updates live.',
      'guide_URL': 'Paste a full web link. Example: https://example.com',
      'guide_Text': 'Any text works: letters, numbers and symbols.',
      'guide_WiFi': 'Type the network name exactly as on the router, then its password.',
      'guide_Contact': 'A name or a phone number is enough to start.',
      'guide_Email': 'Type a valid email address. Example: name@example.com',
      'guide_SMS': 'Type a phone number with its country code. Example: +213555000000',
      'guide_Location': 'Numbers only: latitude and longitude. Example: 36.75 and 3.06',
      'guide_Event': 'Give the event a title, then pick its start and end.',
      'guide_Crypto': 'Paste the wallet address exactly, without spaces.',
      'err_empty': 'Enter some content first.',
      'err_url': 'Enter a valid URL, e.g. https://example.com',
      'err_ssid': 'Enter the network name (SSID).',
      'err_wifi_pass': 'WPA passwords need at least 8 characters.',
      'err_wep_pass': 'Enter the WEP password.',
      'err_contact': 'Enter at least a name or a phone number.',
      'err_email': 'Enter a valid email address.',
      'err_phone': 'Enter a valid phone number.',
      'err_lat': 'Latitude must be a number between -90 and 90.',
      'err_lng': 'Longitude must be a number between -180 and 180.',
      'err_event_title': 'Enter the event title.',
      'err_event_dates': 'The end must be after the start.',
      'err_crypto_address': 'Enter a wallet address without spaces.',
      'err_crypto_amount': 'Amount must be a positive number.',
      'warn_title': 'Check scannability',
      'warn_low_contrast':
          'Low contrast between the code and its background — many scanners may fail to read it. Use a darker color.',
      'warn_logo_too_large':
          'The logo covers a large part of the code and may block scanning.',
      'warn_dense_payload':
          'This content is very long, so the code is dense. Print it large.',
      'warn_export_anyway': 'Export anyway',
      'contrast_label': 'Contrast',
    },
    'ar': {
      'tpl_URL': 'رابط',
      'tpl_Text': 'نص',
      'tpl_WiFi': 'واي فاي',
      'tpl_Contact': 'جهة اتصال',
      'tpl_Email': 'بريد',
      'tpl_Location': 'موقع',
      'tpl_SMS': 'رسالة SMS',
      'tpl_Event': 'حدث',
      'tpl_Crypto': 'عملة رقمية',
      'url_label': 'رابط الموقع',
      'text_label': 'النص',
      'wifi_ssid': 'اسم الشبكة (SSID)',
      'wifi_password': 'كلمة المرور',
      'wifi_security': 'الحماية',
      'wifi_open': 'مفتوحة (بدون كلمة مرور)',
      'wifi_hidden': 'شبكة مخفية',
      'contact_name': 'الاسم',
      'contact_phone': 'الهاتف',
      'contact_email': 'البريد الإلكتروني',
      'contact_org': 'المؤسسة (اختياري)',
      'email_to': 'عنوان البريد',
      'email_subject': 'الموضوع (اختياري)',
      'email_body': 'الرسالة (اختياري)',
      'latitude': 'خط العرض (-90 إلى 90)',
      'longitude': 'خط الطول (-180 إلى 180)',
      'place_label': 'اسم المكان (اختياري)',
      'sms_phone': 'رقم الهاتف',
      'sms_body': 'الرسالة (اختياري)',
      'event_title': 'عنوان الحدث',
      'event_location': 'المكان (اختياري)',
      'event_desc': 'الوصف (اختياري)',
      'event_start': 'البداية',
      'event_end': 'النهاية',
      'event_pick': 'اختر التاريخ والوقت',
      'crypto_coin': 'العملة',
      'crypto_address': 'عنوان المحفظة',
      'crypto_amount': 'المبلغ (اختياري)',
      'background': 'الخلفية',
      'logo_size': 'حجم الشعار',
      'remove_logo': 'إزالة الشعار',
      'change_logo': 'تغيير الشعار',
      'preview_hint': 'املأ الحقول بالأسفل — يتحدث الرمز مباشرة.',
      'guide_URL': 'الصق رابط موقع كاملًا. مثال: https://example.com',
      'guide_Text': 'أي نص يعمل: حروف وأرقام ورموز.',
      'guide_WiFi': 'اكتب اسم الشبكة كما هو في الراوتر تمامًا، ثم كلمة سرها.',
      'guide_Contact': 'يكفي الاسم أو رقم الهاتف للبدء.',
      'guide_Email': 'اكتب بريدًا إلكترونيًا صحيحًا. مثال: name@example.com',
      'guide_SMS': 'اكتب رقم الهاتف مع رمز البلد. مثال: +213555000000',
      'guide_Location': 'أرقام فقط: خط العرض وخط الطول. مثال: 36.75 و3.06',
      'guide_Event': 'أعطِ الحدث عنوانًا، ثم اختر بدايته ونهايته.',
      'guide_Crypto': 'الصق عنوان المحفظة كما هو تمامًا، دون مسافات.',
      'err_empty': 'أدخل محتوى أولًا.',
      'err_url': 'أدخل رابطًا صحيحًا، مثال: https://example.com',
      'err_ssid': 'أدخل اسم الشبكة (SSID).',
      'err_wifi_pass': 'كلمة مرور WPA تحتاج 8 أحرف على الأقل.',
      'err_wep_pass': 'أدخل كلمة مرور WEP.',
      'err_contact': 'أدخل الاسم أو رقم الهاتف على الأقل.',
      'err_email': 'أدخل بريدًا إلكترونيًا صحيحًا.',
      'err_phone': 'أدخل رقم هاتف صحيحًا.',
      'err_lat': 'خط العرض يجب أن يكون رقمًا بين -90 و90.',
      'err_lng': 'خط الطول يجب أن يكون رقمًا بين -180 و180.',
      'err_event_title': 'أدخل عنوان الحدث.',
      'err_event_dates': 'يجب أن تكون النهاية بعد البداية.',
      'err_crypto_address': 'أدخل عنوان محفظة بدون مسافات.',
      'err_crypto_amount': 'المبلغ يجب أن يكون رقمًا موجبًا.',
      'warn_title': 'تحقق من قابلية المسح',
      'warn_low_contrast':
          'التباين بين الرمز وخلفية ضعيف — قد تفشل كثير من الماسحات في قراءته. استعمل لونًا أغمق.',
      'warn_logo_too_large': 'الشعار يغطي جزءًا كبيرًا من الرمز وقد يمنع المسح.',
      'warn_dense_payload':
          'هذا المحتوى طويل جدًا فالرمز كثيف. اطبعه بحجم كبير.',
      'warn_export_anyway': 'تصدير رغم ذلك',
      'contrast_label': 'التباين',
    },
    'fr': {
      'tpl_URL': 'URL',
      'tpl_Text': 'Texte',
      'tpl_WiFi': 'Wi-Fi',
      'tpl_Contact': 'Contact',
      'tpl_Email': 'E-mail',
      'tpl_Location': 'Lieu',
      'tpl_SMS': 'SMS',
      'tpl_Event': 'Événement',
      'tpl_Crypto': 'Crypto',
      'url_label': 'URL du site',
      'text_label': 'Texte',
      'wifi_ssid': 'Nom du réseau (SSID)',
      'wifi_password': 'Mot de passe',
      'wifi_security': 'Sécurité',
      'wifi_open': 'Ouvert (sans mot de passe)',
      'wifi_hidden': 'Réseau masqué',
      'contact_name': 'Nom',
      'contact_phone': 'Téléphone',
      'contact_email': 'E-mail',
      'contact_org': 'Organisation (optionnel)',
      'email_to': 'Adresse e-mail',
      'email_subject': 'Objet (optionnel)',
      'email_body': 'Message (optionnel)',
      'latitude': 'Latitude (-90 à 90)',
      'longitude': 'Longitude (-180 à 180)',
      'place_label': 'Nom du lieu (optionnel)',
      'sms_phone': 'Numéro de téléphone',
      'sms_body': 'Message (optionnel)',
      'event_title': "Titre de l'événement",
      'event_location': 'Lieu (optionnel)',
      'event_desc': 'Description (optionnel)',
      'event_start': 'Début',
      'event_end': 'Fin',
      'event_pick': 'Choisir date et heure',
      'crypto_coin': 'Monnaie',
      'crypto_address': 'Adresse du portefeuille',
      'crypto_amount': 'Montant (optionnel)',
      'background': 'Arrière-plan',
      'logo_size': 'Taille du logo',
      'remove_logo': 'Retirer le logo',
      'change_logo': 'Changer le logo',
      'preview_hint': 'Remplissez les champs — le code se met à jour en direct.',
      'guide_URL': 'Collez un lien web complet. Exemple : https://example.com',
      'guide_Text': 'Tout texte convient : lettres, chiffres et symboles.',
      'guide_WiFi': 'Tapez le nom du réseau exactement comme sur le routeur, puis son mot de passe.',
      'guide_Contact': 'Un nom ou un numéro de téléphone suffit pour commencer.',
      'guide_Email': 'Tapez une adresse e-mail valide. Exemple : nom@exemple.com',
      'guide_SMS': 'Tapez un numéro avec son indicatif pays. Exemple : +213555000000',
      'guide_Location': 'Chiffres uniquement : latitude et longitude. Exemple : 36.75 et 3.06',
      'guide_Event': "Donnez un titre à l'événement, puis choisissez début et fin.",
      'guide_Crypto': "Collez l'adresse du portefeuille exactement, sans espaces.",
      'err_empty': "Saisissez d'abord un contenu.",
      'err_url': 'Saisissez une URL valide, ex. https://example.com',
      'err_ssid': 'Saisissez le nom du réseau (SSID).',
      'err_wifi_pass': 'Un mot de passe WPA exige au moins 8 caractères.',
      'err_wep_pass': 'Saisissez le mot de passe WEP.',
      'err_contact': 'Saisissez au moins un nom ou un téléphone.',
      'err_email': 'Saisissez une adresse e-mail valide.',
      'err_phone': 'Saisissez un numéro de téléphone valide.',
      'err_lat': 'La latitude doit être entre -90 et 90.',
      'err_lng': 'La longitude doit être entre -180 et 180.',
      'err_event_title': "Saisissez le titre de l'événement.",
      'err_event_dates': 'La fin doit être après le début.',
      'err_crypto_address': 'Saisissez une adresse sans espaces.',
      'err_crypto_amount': 'Le montant doit être un nombre positif.',
      'warn_title': 'Vérifier la lisibilité',
      'warn_low_contrast':
          'Contraste faible entre le code et le fond — beaucoup de scanners risquent de le rater. Choisissez une couleur plus foncée.',
      'warn_logo_too_large':
          'Le logo couvre une grande partie du code et peut bloquer le scan.',
      'warn_dense_payload':
          'Contenu très long : le code est dense. Imprimez-le en grand.',
      'warn_export_anyway': 'Exporter quand même',
      'contrast_label': 'Contraste',
    },
  };

  String _t(String key) {
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    return _strings[lang]?[key] ?? _strings['en']?[key] ?? key;
  }

  // ---------------------------------------------------------------------------
  // Payload building: validation + escaping per standard
  // ---------------------------------------------------------------------------

  /// Wi-Fi QR escaping (ZXing): \ ; , : " must be backslash-escaped.
  static String _escapeWifi(String value) =>
      value.replaceAllMapped(RegExp(r'([\\;,:"])'), (m) => '\\${m[1]}');

  /// MECARD escaping: \ ; : , and newlines.
  static String _escapeMecard(String value) => value
      .replaceAll('\\', '\\\\')
      .replaceAll(';', '\\;')
      .replaceAll(':', '\\:')
      .replaceAll(',', '\\,')
      .replaceAll('\n', '\\n');

  /// iCalendar text escaping: \ ; , and newlines.
  static String _escapeIcal(String value) => value
      .replaceAll('\\', '\\\\')
      .replaceAll(';', '\\;')
      .replaceAll(',', '\\,')
      .replaceAll('\r\n', '\\n')
      .replaceAll('\n', '\\n');

  static bool _isValidEmail(String value) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim());

  static bool _isValidPhone(String value) {
    final cleaned = value.replaceAll(RegExp(r'[\s\-().]'), '');
    return RegExp(r'^\+?\d{3,15}$').hasMatch(cleaned);
  }

  static double? _parseCoordinate(String value) =>
      double.tryParse(value.trim().replaceAll(',', '.'));

  static String _icalDateTime(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}${two(dt.month)}${two(dt.day)}'
        'T${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
  }

  _Payload _buildPayload() {
    switch (_selectedTemplate) {
      case 'URL':
        final raw = _urlController.text.trim();
        if (raw.isEmpty) {
          return const _Payload(
            data: '',
            fileHint: 'url',
            label: 'URL',
            safeContent: '',
            errorKey: 'err_empty',
          );
        }
        final withScheme =
            RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(raw)
                ? raw
                : 'https://$raw';
        final uri = Uri.tryParse(withScheme);
        final host = uri?.host ?? '';
        if (uri == null || host.isEmpty || !host.contains('.')) {
          return _Payload(
            data: withScheme,
            fileHint: 'url',
            label: 'URL',
            safeContent: withScheme,
            errorKey: 'err_url',
          );
        }
        return _Payload(
          data: withScheme,
          fileHint: host,
          label: host,
          safeContent: withScheme,
        );

      case 'Text':
        final text = _textController.text;
        return _Payload(
          data: text,
          fileHint: text.trim().split('\n').first,
          label: 'Text',
          safeContent: text.trim(),
          errorKey: text.trim().isEmpty ? 'err_empty' : null,
        );

      case 'WiFi':
        final ssid = _wifiSsidController.text;
        final password = _wifiPassController.text;
        String? error;
        if (ssid.trim().isEmpty) {
          error = 'err_ssid';
        } else if (_wifiSecurity == 'WPA' && password.length < 8) {
          error = 'err_wifi_pass';
        } else if (_wifiSecurity == 'WEP' && password.isEmpty) {
          error = 'err_wep_pass';
        }
        final buffer = StringBuffer('WIFI:T:$_wifiSecurity;')
          ..write('S:${_escapeWifi(ssid)};');
        if (_wifiSecurity != 'nopass') {
          buffer.write('P:${_escapeWifi(password)};');
        }
        if (_wifiHidden) buffer.write('H:true;');
        buffer.write(';');
        return _Payload(
          data: buffer.toString(),
          fileHint: ssid.trim(),
          label: 'Wi-Fi: ${ssid.trim()}',
          // Never print the password on a label.
          safeContent: 'Wi-Fi: ${ssid.trim()}',
          errorKey: error,
        );

      case 'Contact':
        final name = _contactNameController.text.trim();
        final phone = _contactPhoneController.text.trim();
        final email = _contactEmailController.text.trim();
        final org = _contactOrgController.text.trim();
        String? error;
        if (name.isEmpty && phone.isEmpty) {
          error = 'err_contact';
        } else if (phone.isNotEmpty && !_isValidPhone(phone)) {
          error = 'err_phone';
        } else if (email.isNotEmpty && !_isValidEmail(email)) {
          error = 'err_email';
        }
        final buffer = StringBuffer('MECARD:');
        if (name.isNotEmpty) buffer.write('N:${_escapeMecard(name)};');
        if (org.isNotEmpty) buffer.write('ORG:${_escapeMecard(org)};');
        if (phone.isNotEmpty) buffer.write('TEL:${_escapeMecard(phone)};');
        if (email.isNotEmpty) buffer.write('EMAIL:${_escapeMecard(email)};');
        buffer.write(';');
        return _Payload(
          data: buffer.toString(),
          fileHint: name.isNotEmpty ? name : phone,
          label: name.isNotEmpty ? name : 'Contact',
          safeContent: [name, phone, email]
              .where((part) => part.isNotEmpty)
              .join('\n'),
          errorKey: error,
        );

      case 'Email':
        final to = _emailToController.text.trim();
        final subject = _emailSubjectController.text.trim();
        final body = _emailBodyController.text;
        final query = <String>[
          if (subject.isNotEmpty)
            'subject=${Uri.encodeComponent(subject)}',
          if (body.trim().isNotEmpty) 'body=${Uri.encodeComponent(body)}',
        ].join('&');
        final data = 'mailto:$to${query.isEmpty ? '' : '?$query'}';
        return _Payload(
          data: data,
          fileHint: to.split('@').first,
          label: to.isEmpty ? 'Email' : to,
          safeContent: to,
          errorKey: _isValidEmail(to) ? null : 'err_email',
        );

      case 'Location':
        final lat = _parseCoordinate(_locLatController.text);
        final lng = _parseCoordinate(_locLngController.text);
        final place = _locLabelController.text.trim();
        String? error;
        if (lat == null || lat < -90 || lat > 90) {
          error = 'err_lat';
        } else if (lng == null || lng < -180 || lng > 180) {
          error = 'err_lng';
        }
        var data = 'geo:${lat ?? 0},${lng ?? 0}';
        if (place.isNotEmpty && lat != null && lng != null) {
          data += '?q=$lat,$lng(${Uri.encodeComponent(place)})';
        }
        return _Payload(
          data: data,
          fileHint: place.isNotEmpty ? place : 'location',
          label: place.isNotEmpty ? place : 'Location',
          safeContent: place.isNotEmpty
              ? '$place\n$lat, $lng'
              : '${lat ?? ''}, ${lng ?? ''}',
          errorKey: error,
        );

      case 'SMS':
        final phone = _smsPhoneController.text.trim();
        final body = _smsBodyController.text;
        final data =
            body.trim().isEmpty ? 'SMSTO:$phone' : 'SMSTO:$phone:$body';
        return _Payload(
          data: data,
          fileHint: phone,
          label: phone.isEmpty ? 'SMS' : phone,
          safeContent: phone,
          errorKey: _isValidPhone(phone) ? null : 'err_phone',
        );

      case 'Event':
        final title = _eventTitleController.text.trim();
        final location = _eventLocationController.text.trim();
        final desc = _eventDescController.text.trim();
        String? error;
        if (title.isEmpty) {
          error = 'err_event_title';
        } else if (_eventStart != null &&
            _eventEnd != null &&
            !_eventEnd!.isAfter(_eventStart!)) {
          error = 'err_event_dates';
        }
        final lines = <String>[
          'BEGIN:VEVENT',
          'UID:${DateTime.now().millisecondsSinceEpoch}@scanview.pro',
          'DTSTAMP:${_icalDateTime(DateTime.now().toUtc())}Z',
          if (_eventStart != null) 'DTSTART:${_icalDateTime(_eventStart!)}',
          if (_eventEnd != null) 'DTEND:${_icalDateTime(_eventEnd!)}',
          'SUMMARY:${_escapeIcal(title)}',
          if (location.isNotEmpty) 'LOCATION:${_escapeIcal(location)}',
          if (desc.isNotEmpty) 'DESCRIPTION:${_escapeIcal(desc)}',
          'END:VEVENT',
        ];
        return _Payload(
          data: lines.join('\r\n'),
          fileHint: title,
          label: title.isEmpty ? 'Event' : title,
          safeContent: [title, location]
              .where((part) => part.isNotEmpty)
              .join('\n'),
          errorKey: error,
        );

      case 'Crypto':
        final address = _cryptoAddressController.text.trim();
        final amountRaw = _cryptoAmountController.text.trim();
        String? error;
        double? amount;
        if (address.isEmpty || address.contains(RegExp(r'\s'))) {
          error = 'err_crypto_address';
        } else if (amountRaw.isNotEmpty) {
          amount = double.tryParse(amountRaw.replaceAll(',', '.'));
          if (amount == null || amount <= 0) error = 'err_crypto_amount';
        }
        // Ethereum amounts are denominated in wei in ERC-681, so we never
        // append a human amount for it — address only.
        final includeAmount = amount != null && _cryptoCoin != 'ethereum';
        final data = includeAmount
            ? '$_cryptoCoin:$address?amount=$amountRaw'
            : '$_cryptoCoin:$address';
        final shortAddress =
            address.length > 10 ? address.substring(0, 10) : address;
        return _Payload(
          data: data,
          fileHint: '${_cryptoCoin}_$shortAddress',
          label: '${_cryptoCoin[0].toUpperCase()}${_cryptoCoin.substring(1)}',
          safeContent: address,
          errorKey: error,
        );

      default:
        return const _Payload(
          data: '',
          fileHint: 'qr',
          label: 'QR',
          safeContent: '',
          errorKey: 'err_empty',
        );
    }
  }

  ScannabilityReport _scannability(_Payload payload) {
    return ExportHelper.checkScannability(
      foreground: _qrColor,
      background: _bgColor,
      hasLogo: _logoPath != null,
      logoFraction: _logoFraction,
      payloadLength: payload.data.length,
    );
  }

  // ---------------------------------------------------------------------------
  // Logo
  // ---------------------------------------------------------------------------

  Future<void> _pickLogo() async {
    final picker = ImagePicker();
    final xFile = await picker.pickImage(source: ImageSource.gallery);
    if (xFile != null && mounted) {
      setState(() => _logoPath = xFile.path);
    }
  }

  void _removeLogo() => setState(() => _logoPath = null);

  Future<({Uint8List bytes, String mime})?> _readLogo() async {
    if (_logoPath == null) return null;
    try {
      final bytes = await File(_logoPath!).readAsBytes();
      final lower = _logoPath!.toLowerCase();
      final mime = (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
          ? 'image/jpeg'
          : 'image/png';
      return (bytes: bytes, mime: mime);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

  Future<bool> _confirmScannability(ScannabilityReport report) async {
    if (!report.hasWarnings) return true;
    String loc(String key) => AppLocalizations.of(context, key);
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange),
        title: Text(_t('warn_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final key in report.warningKeys)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('• ${_t('warn_$key')}'),
              ),
            Text(
              '${_t('contrast_label')}: '
              '${report.contrastRatio.toStringAsFixed(1)}:1',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(loc('cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_t('warn_export_anyway')),
          ),
        ],
      ),
    );
    return proceed ?? false;
  }

  Future<void> _handleExport() async {
    if (_exporting) return;
    final payload = _buildPayload();
    if (!payload.isValid) return;

    // Security check (unchanged behavior).
    final securityResult = SecurityHelper.analyzeContent(payload.data);
    final langCode = mounted
        ? Provider.of<LocaleProvider>(context, listen: false)
            .locale
            .languageCode
        : 'en';
    var data = payload.data;
    if (securityResult.level == SecurityLevel.blocked) {
      if (mounted) {
        await SecurityHelper.handleSecurityResult(
          context,
          securityResult,
          langCode: langCode,
        );
      }
      return;
    }
    if (securityResult.level == SecurityLevel.warning && mounted) {
      final proceed = await SecurityHelper.handleSecurityResult(
        context,
        securityResult,
        langCode: langCode,
      );
      if (!proceed) return;
    }
    if (securityResult.level == SecurityLevel.sanitized && mounted) {
      await SecurityHelper.handleSecurityResult(
        context,
        securityResult,
        langCode: langCode,
      );
      data = securityResult.sanitizedContent ?? data;
    }
    if (!mounted) return;

    // Contrast / scannability check with a clear warning.
    final report = _scannability(payload);
    if (!await _confirmScannability(report)) return;
    if (!mounted) return;

    final fileName = ExportHelper.meaningfulName(
      prefix: 'qr_${_selectedTemplate.toLowerCase()}',
      hint: payload.fileHint,
    );

    setState(() => _exporting = true);
    var success = false;
    try {
      switch (_selectedFormat) {
        case 'PDF':
          success = await ExportHelper.exportPDF(
            context: context,
            key: _globalKey,
            fileName: fileName,
            isShare: true,
            label: payload.label,
            contentText: payload.safeContent,
          );
          break;
        case 'SVG':
          final logo = await _readLogo();
          if (!mounted) return;
          success = await ExportHelper.exportSVG(
            context: context,
            qrData: data,
            fileName: fileName,
            color: _qrColor,
            background: _bgColor,
            roundModules: _isRoundEye,
            logoBytes: logo?.bytes,
            logoMimeType: logo?.mime ?? 'image/png',
            logoFraction: _logoFraction,
          );
          break;
        default: // PNG / JPEG (real JPEG via ExportHelper)
          success = await ExportHelper.exportBoundary(
            context: context,
            key: _globalKey,
            fileName: fileName,
            ext: _selectedFormat.toLowerCase(),
            isShare: true,
          );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }

    // History only after a successful export. The ads/review completion
    // hook already fired inside ExportHelper on success.
    if (success) {
      await HistoryManager.addHistory(
        HistoryItem(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          type: 'QR',
          // Never persist a Wi-Fi password in history.
          content: _selectedTemplate == 'WiFi' ? payload.safeContent : data,
          format: _selectedTemplate,
          label: payload.label,
          timestamp: DateTime.now(),
        ),
      );
    }
  }

  Future<void> _pickEventDateTime({required bool isStart}) async {
    final now = DateTime.now();
    final initial = (isStart ? _eventStart : _eventEnd) ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!mounted) return;
    final picked = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? initial.hour,
      time?.minute ?? initial.minute,
    );
    setState(() {
      if (isStart) {
        _eventStart = picked;
        // Keep a sane default duration.
        if (_eventEnd == null || !_eventEnd!.isAfter(picked)) {
          _eventEnd = picked.add(const Duration(hours: 1));
        }
      } else {
        _eventEnd = picked;
      }
    });
  }

  String _formatDateTime(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    String loc(String key) => AppLocalizations.of(context, key);
    final payload = _buildPayload();
    final report = _scannability(payload);
    // Reference style: large square QR filling the white card, with
    // the card's white margin as the safe quiet zone for scanning
    // (16 outer + 28 card padding on each side).
    final effectiveQrSize = MediaQuery.of(context).size.width - 88;

    return Scaffold(
      // Fixed export bar: always reachable, never scrolls away.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: ElevatedButton.icon(
            onPressed: (payload.isValid && !_exporting) ? _handleExport : null,
            icon: _exporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _selectedFormat == 'PDF'
                        ? Icons.picture_as_pdf
                        : _selectedFormat == 'SVG'
                            ? Icons.draw
                            : Icons.download_rounded,
                    size: 22,
                  ),
            label: Text(
              '${loc('export')} ($_selectedFormat)',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(double.infinity, 56),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sticky live preview (does not scroll).
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Hero(
              tag: 'qr_preview',
              child: Card(
                elevation: 2,
                shadowColor: Colors.black12,
                margin: EdgeInsets.zero,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                  side: BorderSide.none,
                ),
                child: Padding(
                  padding: EdgeInsets.zero,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RepaintBoundary(
                        key: _globalKey,
                        child: Container(
                          padding: const EdgeInsets.all(28),
                          decoration: BoxDecoration(
                            color: _bgColor,
                            borderRadius: BorderRadius.circular(28),
                          ),
                          child: payload.isValid
                              ? Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    QrImageView(
                                      data: payload.data,
                                      version: QrVersions.auto,
                                      size: effectiveQrSize,
                                      // Logo needs strong error correction.
                                      errorCorrectionLevel: _logoPath != null
                                          ? QrErrorCorrectLevel.H
                                          : QrErrorCorrectLevel.M,
                                      eyeStyle: QrEyeStyle(
                                        eyeShape: _isRoundEye
                                            ? QrEyeShape.circle
                                            : QrEyeShape.square,
                                        color: _qrColor,
                                      ),
                                      dataModuleStyle: QrDataModuleStyle(
                                        dataModuleShape: _isRoundEye
                                            ? QrDataModuleShape.circle
                                            : QrDataModuleShape.square,
                                        color: _qrColor,
                                      ),
                                      errorStateBuilder: (cxt, err) =>
                                          SizedBox(
                                        width: effectiveQrSize,
                                        height: effectiveQrSize,
                                        child: const Center(
                                          child: Icon(
                                            Icons.error_outline,
                                            color: Colors.redAccent,
                                            size: 40,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (_logoPath != null)
                                      Container(
                                        padding: EdgeInsets.all(
                                          effectiveQrSize *
                                              _logoFraction *
                                              0.09,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _bgColor,
                                          borderRadius: BorderRadius.circular(
                                            effectiveQrSize *
                                                _logoFraction *
                                                0.14,
                                          ),
                                        ),
                                        child: Image.file(
                                          File(_logoPath!),
                                          width:
                                              effectiveQrSize * _logoFraction,
                                          height:
                                              effectiveQrSize * _logoFraction,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, _, _) =>
                                              const SizedBox.shrink(),
                                        ),
                                      ),
                                  ],
                                )
                              // Never an empty box: a clean default QR,
                              // no logo and no app name, until the user
                              // types.
                              : DefaultCodePreview(
                                  size: effectiveQrSize,
                                  foreground: _qrColor,
                                  background: _bgColor,
                                ),
                        ),
                      ),
                      if (report.hasWarnings && payload.isValid) ...[
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              color: Colors.orange,
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _t('warn_${report.warningKeys.first}'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.orange,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Scrollable controls.
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(
                  loc('content_type'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                // Template buttons in a grid under the card, selected
                // one highlighted — same style as the current app.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final template in _templates)
                      SizedBox(
                        width: (MediaQuery.of(context).size.width - 48) / 3,
                        child: ChoiceChip(
                          label: SizedBox(
                            width: double.infinity,
                            child: Text(
                              _t('tpl_$template'),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          showCheckmark: false,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          selected: _selectedTemplate == template,
                          // Inputs are kept: only the template changes.
                          onSelected: (selected) {
                            if (selected) {
                              setState(() => _selectedTemplate = template);
                            }
                          },
                          selectedColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.15),
                          side: BorderSide(
                            color: _selectedTemplate == template
                                ? Theme.of(context).colorScheme.primary
                                : Colors.grey.shade400,
                            width: _selectedTemplate == template ? 1.6 : 1,
                          ),
                          shape: const StadiumBorder(),
                          labelStyle: TextStyle(
                            fontSize: 14.5,
                            color: _selectedTemplate == template
                                ? Theme.of(context).colorScheme.primary
                                : null,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _t('guide_$_selectedTemplate'),
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          fontSize: 13.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ..._buildTemplateFields(),
                const SizedBox(height: 24),
                _buildDesignSection(loc),
              ],
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _decoration(String label, IconData icon, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(28)),
    );
  }

  List<Widget> _buildTemplateFields() {
    const gap = SizedBox(height: 16);
    switch (_selectedTemplate) {
      case 'WiFi':
        return [
          TextFormField(
            controller: _wifiSsidController,
            decoration: _decoration(_t('wifi_ssid'), Icons.wifi),
            textInputAction: TextInputAction.next,
          ),
          gap,
          DropdownButtonFormField<String>(
            initialValue: _wifiSecurity,
            decoration: _decoration(_t('wifi_security'), Icons.shield_outlined),
            items: [
              const DropdownMenuItem(value: 'WPA', child: Text('WPA/WPA2')),
              const DropdownMenuItem(value: 'WEP', child: Text('WEP')),
              DropdownMenuItem(
                value: 'nopass',
                child: Text(_t('wifi_open')),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _wifiSecurity = value);
            },
          ),
          if (_wifiSecurity != 'nopass') ...[
            gap,
            TextFormField(
              controller: _wifiPassController,
              obscureText: !_wifiShowPassword,
              decoration: _decoration(_t('wifi_password'), Icons.lock)
                  .copyWith(
                suffixIcon: IconButton(
                  icon: Icon(
                    _wifiShowPassword
                        ? Icons.visibility_off
                        : Icons.visibility,
                  ),
                  onPressed: () =>
                      setState(() => _wifiShowPassword = !_wifiShowPassword),
                ),
              ),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_t('wifi_hidden')),
            value: _wifiHidden,
            onChanged: (value) => setState(() => _wifiHidden = value),
          ),
        ];
      case 'Contact':
        return [
          TextFormField(
            controller: _contactNameController,
            decoration: _decoration(_t('contact_name'), Icons.person),
            textCapitalization: TextCapitalization.words,
          ),
          gap,
          TextFormField(
            controller: _contactPhoneController,
            keyboardType: TextInputType.phone,
            decoration: _decoration(_t('contact_phone'), Icons.phone),
          ),
          gap,
          TextFormField(
            controller: _contactEmailController,
            keyboardType: TextInputType.emailAddress,
            decoration: _decoration(_t('contact_email'), Icons.email),
          ),
          gap,
          TextFormField(
            controller: _contactOrgController,
            decoration: _decoration(_t('contact_org'), Icons.business),
          ),
        ];
      case 'Email':
        return [
          TextFormField(
            controller: _emailToController,
            keyboardType: TextInputType.emailAddress,
            decoration: _decoration(_t('email_to'), Icons.email),
          ),
          gap,
          TextFormField(
            controller: _emailSubjectController,
            decoration: _decoration(_t('email_subject'), Icons.subject),
          ),
          gap,
          TextFormField(
            controller: _emailBodyController,
            maxLines: 3,
            decoration: _decoration(_t('email_body'), Icons.message),
          ),
        ];
      case 'Location':
        return [
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _locLatController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: _decoration(_t('latitude'), Icons.map),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _locLngController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration:
                      _decoration(_t('longitude'), Icons.location_on),
                ),
              ),
            ],
          ),
          gap,
          TextFormField(
            controller: _locLabelController,
            decoration: _decoration(_t('place_label'), Icons.place_outlined),
          ),
        ];
      case 'SMS':
        return [
          TextFormField(
            controller: _smsPhoneController,
            keyboardType: TextInputType.phone,
            decoration: _decoration(_t('sms_phone'), Icons.phone),
          ),
          gap,
          TextFormField(
            controller: _smsBodyController,
            maxLines: 3,
            decoration: _decoration(_t('sms_body'), Icons.message),
          ),
        ];
      case 'Event':
        return [
          TextFormField(
            controller: _eventTitleController,
            decoration: _decoration(_t('event_title'), Icons.event),
          ),
          gap,
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickEventDateTime(isStart: true),
                  icon: const Icon(Icons.schedule, size: 18),
                  label: Text(
                    _eventStart == null
                        ? '${_t('event_start')}: ${_t('event_pick')}'
                        : '${_t('event_start')}: ${_formatDateTime(_eventStart!)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickEventDateTime(isStart: false),
                  icon: const Icon(Icons.schedule_outlined, size: 18),
                  label: Text(
                    _eventEnd == null
                        ? '${_t('event_end')}: ${_t('event_pick')}'
                        : '${_t('event_end')}: ${_formatDateTime(_eventEnd!)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          gap,
          TextFormField(
            controller: _eventLocationController,
            decoration: _decoration(_t('event_location'), Icons.place),
          ),
          gap,
          TextFormField(
            controller: _eventDescController,
            maxLines: 2,
            decoration: _decoration(_t('event_desc'), Icons.notes),
          ),
        ];
      case 'Crypto':
        return [
          DropdownButtonFormField<String>(
            initialValue: _cryptoCoin,
            decoration:
                _decoration(_t('crypto_coin'), Icons.currency_bitcoin),
            items: const [
              DropdownMenuItem(value: 'bitcoin', child: Text('Bitcoin (BTC)')),
              DropdownMenuItem(
                value: 'ethereum',
                child: Text('Ethereum (ETH)'),
              ),
              DropdownMenuItem(
                value: 'litecoin',
                child: Text('Litecoin (LTC)'),
              ),
              DropdownMenuItem(
                value: 'dogecoin',
                child: Text('Dogecoin (DOGE)'),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _cryptoCoin = value);
            },
          ),
          gap,
          TextFormField(
            controller: _cryptoAddressController,
            decoration: _decoration(
              _t('crypto_address'),
              Icons.account_balance_wallet_outlined,
            ),
          ),
          if (_cryptoCoin != 'ethereum') ...[
            gap,
            TextFormField(
              controller: _cryptoAmountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: _decoration(_t('crypto_amount'), Icons.attach_money),
            ),
          ],
        ];
      case 'Text':
        return [
          TextFormField(
            controller: _textController,
            maxLines: 4,
            decoration: _decoration(_t('text_label'), Icons.notes),
          ),
        ];
      default: // URL
        return [
          TextFormField(
            controller: _urlController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: _decoration(
              _t('url_label'),
              Icons.link,
              hint: 'e.g., https://example.com',
            ).copyWith(
              suffixIcon: _urlController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 20),
                      onPressed: () => _urlController.clear(),
                    )
                  : null,
            ),
          ),
        ];
    }
  }

  Widget _buildDesignSection(String Function(String) loc) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context)
            .colorScheme
            .surfaceContainerHighest
            .withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            loc('colors'),
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _availableColors.length,
              itemBuilder: (context, index) {
                final color = _availableColors[index];
                final isSelected = _qrColor == color;
                return GestureDetector(
                  onTap: () => setState(() => _qrColor = color),
                  child: Container(
                    margin: const EdgeInsets.only(right: 12),
                    width: 48,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(color: Colors.black12, blurRadius: 4),
                      ],
                      border: isSelected
                          ? Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2,
                            )
                          : null,
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, color: Colors.white, size: 24)
                        : null,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _t('background'),
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            children: [
              for (final color in _backgroundColors)
                GestureDetector(
                  onTap: () => setState(() => _bgColor = color),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _bgColor == color
                            ? Theme.of(context).colorScheme.primary
                            : Colors.grey.shade400,
                        width: _bgColor == color ? 2.5 : 1,
                      ),
                    ),
                    child: _bgColor == color
                        ? Icon(
                            Icons.check,
                            color: Theme.of(context).colorScheme.primary,
                            size: 20,
                          )
                        : null,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            loc('eye_shape'),
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text(loc('square_eyes')),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                selected: !_isRoundEye,
                onSelected: (val) {
                  if (val) setState(() => _isRoundEye = false);
                },
                selectedColor: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.2),
              ),
              ChoiceChip(
                label: Text(loc('round_eyes')),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                selected: _isRoundEye,
                onSelected: (val) {
                  if (val) setState(() => _isRoundEye = true);
                },
                selectedColor: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.2),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            loc('download_format'),
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: _formats.map((format) {
              final isSelected = _selectedFormat == format;
              return ChoiceChip(
                avatar: Icon(
                  format == 'PDF'
                      ? Icons.picture_as_pdf
                      : format == 'SVG'
                          ? Icons.draw
                          : Icons.image,
                  size: 18,
                  color: isSelected
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                label: Text(format),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                selected: isSelected,
                onSelected: (val) {
                  if (val) setState(() => _selectedFormat = format);
                },
                selectedColor: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.2),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          if (_logoPath == null)
            OutlinedButton.icon(
              onPressed: _pickLogo,
              icon: const Icon(Icons.add_photo_alternate, size: 18),
              label: Text(loc('pick_logo')),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            )
          else ...[
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    File(_logoPath!),
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined, size: 36),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    loc('pick_logo'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: _pickLogo,
                  child: Text(_t('change_logo')),
                ),
                IconButton(
                  tooltip: _t('remove_logo'),
                  onPressed: _removeLogo,
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                ),
              ],
            ),
            Row(
              children: [
                Text(_t('logo_size')),
                Expanded(
                  child: Slider(
                    // Safe range only: above ~22% scanning gets unreliable
                    // even with error correction H.
                    value: _logoFraction,
                    min: 0.10,
                    max: 0.22,
                    divisions: 12,
                    label: '${(_logoFraction * 100).round()}%',
                    onChanged: (value) =>
                        setState(() => _logoFraction = value),
                  ),
                ),
                Text('${(_logoFraction * 100).round()}%'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
