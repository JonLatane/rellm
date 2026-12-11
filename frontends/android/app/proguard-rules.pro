# Generated protobuf-lite messages are looked up reflectively by the runtime.
-keep class * extends com.google.protobuf.GeneratedMessageLite { *; }
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageLite { <fields>; }
# kotlinx.serialization (the account book and branding cache are stored as JSON).
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.**
-keepclassmembers class org.rellm.core.** { *** Companion; }
-keepclasseswithmembers class org.rellm.core.** { kotlinx.serialization.KSerializer serializer(...); }
# OkHttp / Okio optional platform classes.
-dontwarn okhttp3.internal.platform.**
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
# Jsoup optional dependencies.
-dontwarn com.google.re2j.**
