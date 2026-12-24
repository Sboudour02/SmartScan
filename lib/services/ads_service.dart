import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// AdMob integration for ScanView Pro.
///
/// Rules enforced here:
/// - UMP consent is requested before any ad is loaded (EEA/UK/CH).
/// - Test ad units in debug builds only; real units in release.
/// - Interstitials only after a natural completion moment (successful
///   export or finished CSV batch), at most once every 3 minutes.
/// - No App Open ads, and no banner over the scanner camera (the banner
///   is placed by HomeScreen and hidden on the scanner tab).
/// - The in-app review prompt is requested once, after a success moment.
class AdsService {
  AdsService._();

  static const String _bannerUnitId = kDebugMode
      ? 'ca-app-pub-3940256099942544/6300978111' // Google test banner
      : 'ca-app-pub-3177096858046804/1260861643'; // ScanView Banner
  static const String _interstitialUnitId = kDebugMode
      ? 'ca-app-pub-3940256099942544/1033173712' // Google test interstitial
      : 'ca-app-pub-3177096858046804/3789630092'; // ScanView Interstitial

  static const Duration _interstitialCooldown = Duration(minutes: 3);
  static const String _reviewRequestedKey = 'in_app_review_requested';

  static bool _canRequestAds = false;
  static final ValueNotifier<bool> adsReady = ValueNotifier<bool>(false);
  static InterstitialAd? _interstitial;
  static DateTime? _lastInterstitialShown;

  static bool get canRequestAds => _canRequestAds;

  /// Test-only: renders a clearly labelled test banner in the exact
  /// production slot so screenshots show where the real banner sits.
  /// Never set in release code paths.
  @visibleForTesting
  static bool showTestBanner = false;

  /// Test-only override for the UMP privacy-options entry point.
  @visibleForTesting
  static bool? privacyOptionsRequiredOverride;
  static String get bannerUnitId => _bannerUnitId;

  /// Requests UMP consent first; initializes Mobile Ads only when ads may
  /// be requested. Safe to call once at app start.
  static Future<void> initialize() async {
    final params = ConsentRequestParameters();
    ConsentInformation.instance.requestConsentInfoUpdate(
      params,
      () async {
        await ConsentForm.loadAndShowConsentFormIfRequired((formError) {
          if (formError != null) {
            debugPrint('UMP consent form error: ${formError.message}');
          }
        });
        _canRequestAds =
            await ConsentInformation.instance.canRequestAds();
        if (_canRequestAds) {
          await MobileAds.instance.initialize();
          adsReady.value = true;
          _loadInterstitial();
        }
      },
      (formError) {
        debugPrint('UMP consent info error: ${formError.message}');
      },
    );
  }

  /// True when UMP requires a privacy-options entry point for this user
  /// (EEA/UK/CH). Settings shows its tile only then.
  static Future<bool> privacyOptionsRequired() async {
    if (privacyOptionsRequiredOverride != null) {
      return privacyOptionsRequiredOverride!;
    }
    try {
      return await ConsentInformation.instance
              .getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
    } catch (e) {
      debugPrint('UMP privacy options status error: $e');
      return false;
    }
  }

  /// Reopens the UMP privacy options form so the user can change their
  /// consent choice at any time.
  static Future<void> showPrivacyOptions() async {
    try {
      await ConsentForm.showPrivacyOptionsForm((formError) {
        if (formError != null) {
          debugPrint('UMP privacy options form error: ${formError.message}');
        }
      });
      _canRequestAds = await ConsentInformation.instance.canRequestAds();
    } catch (e) {
      debugPrint('UMP privacy options unavailable: $e');
      return;
    }
    if (_canRequestAds && !adsReady.value) {
      await MobileAds.instance.initialize();
      adsReady.value = true;
      _loadInterstitial();
    }
  }

  static void _loadInterstitial() {
    if (!_canRequestAds || _interstitial != null) return;
    InterstitialAd.load(
      adUnitId: _interstitialUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) => _interstitial = ad,
        onAdFailedToLoad: (error) {
          debugPrint('Interstitial failed to load: $error');
          _interstitial = null;
        },
      ),
    );
  }

  /// Call after a natural completion moment only: a successful export or
  /// a finished CSV batch. Shows the one-time review prompt first; on
  /// later completions, shows an interstitial if the cooldown allows.
  static Future<void> onTaskCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(_reviewRequestedKey) ?? false)) {
      await prefs.setBool(_reviewRequestedKey, true);
      final review = InAppReview.instance;
      if (await review.isAvailable()) {
        await review.requestReview();
      }
      return; // Never stack an ad on the review prompt.
    }
    _maybeShowInterstitial();
  }

  static void _maybeShowInterstitial() {
    if (!_canRequestAds) return;
    final last = _lastInterstitialShown;
    if (last != null &&
        DateTime.now().difference(last) < _interstitialCooldown) {
      return;
    }
    final ad = _interstitial;
    if (ad == null) {
      _loadInterstitial();
      return;
    }
    _interstitial = null;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _loadInterstitial();
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        debugPrint('Interstitial failed to show: $error');
        ad.dispose();
        _loadInterstitial();
      },
    );
    _lastInterstitialShown = DateTime.now();
    ad.show();
  }
}

/// Reusable banner. Renders nothing until consent allows ads and the ad
/// has loaded, so it never leaves an empty gap or covers app buttons.
class AdsBanner extends StatefulWidget {
  const AdsBanner({super.key});

  @override
  State<AdsBanner> createState() => _AdsBannerState();
}

class _AdsBannerState extends State<AdsBanner> {
  BannerAd? _ad;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    AdsService.adsReady.addListener(_maybeLoad);
    _maybeLoad();
  }

  void _maybeLoad() {
    if (_ad == null && AdsService.canRequestAds) {
      _ad = BannerAd(
        adUnitId: AdsService.bannerUnitId,
        size: AdSize.banner,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (_) {
            if (mounted) setState(() => _loaded = true);
          },
          onAdFailedToLoad: (ad, error) {
            debugPrint('Banner failed to load: $error');
            ad.dispose();
          },
        ),
      )..load();
    }
  }

  @override
  void dispose() {
    AdsService.adsReady.removeListener(_maybeLoad);
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AdsService.showTestBanner) {
      return Container(
        key: const Key('test_ad_banner'),
        width: 320,
        height: 50,
        alignment: Alignment.center,
        color: const Color(0xFFFFF3CD),
        child: const Text(
          'Test Ad • إعلان اختباري',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, fontFamilyFallback: ['NotoSansArabic']),
        ),
      );
    }
    if (!_loaded || _ad == null) return const SizedBox.shrink();
    return SizedBox(
      width: _ad!.size.width.toDouble(),
      height: _ad!.size.height.toDouble(),
      child: AdWidget(ad: _ad!),
    );
  }
}
