# ScanView Pro ProGuard/R8 rules.
# google_mobile_ads ships its own consumer rules; these keeps are a
# safety net so minification never strips the ads/UMP entry points.
-keep class com.google.android.gms.ads.** { *; }
-keep class com.google.ads.** { *; }
-keep class com.google.android.ump.** { *; }
-dontwarn com.google.android.gms.ads.**
-dontwarn com.google.android.ump.**
