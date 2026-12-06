# R8 / resource-shrinking rules for the release build.
#
# The Flutter Gradle plugin already adds the Flutter engine's own rules, and
# Firebase / Play Services ship consumer rules with their AARs. Only what the
# app itself needs beyond that is listed here, each with the reason.

# flutter_local_notifications (medication reminders) serialises scheduled
# notifications with Gson, which reads generic types by reflection. Without
# these, a reminder scheduled in release builds can fail to load after a
# reboot while debug builds work perfectly.
-keep class com.dexterous.** { *; }
-keepattributes Signature
-keepattributes *Annotation*
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep public class * implements java.lang.reflect.Type

# androidx.security:security-crypto (EncryptedSharedPreferences, holds the JWT
# for the native FallGuard fallback) pulls in Tink, whose optional annotation
# and date classes are not on the classpath. They are never used at runtime.
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn org.joda.time.**

# Flutter references Play Core for deferred components, which this app does
# not use.
-dontwarn com.google.android.play.core.**
