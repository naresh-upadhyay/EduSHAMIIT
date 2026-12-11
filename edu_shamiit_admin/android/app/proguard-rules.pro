# Keep Flutter / AndroidX / Material / Plugin reflection classes intact during R8 minification
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.shamiit.edu_shamiit_admin.** { *; }

# Native JNI & LiveKit / WebRTC / Rust FFI bindings
-keep class org.webrtc.** { *; }
-keep class com.cloudwebrtc.webrtc.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-keep class org.jni_zero.** { *; }
-dontwarn org.webrtc.**
-dontwarn org.jni_zero.**
-dontwarn com.github.dart_lang.jni.**

# Image cropper / UCrop & biometric / geolocation / speech / tts / printing / notifications
-keep class com.yalantis.ucrop.** { *; }
-dontwarn com.yalantis.ucrop.**
-keep class androidx.biometric.** { *; }
-keep class com.baseflow.geolocator.** { *; }
-keep class com.csdcorp.speech_to_text.** { *; }
-keep class com.tundralabs.fluttertts.** { *; }
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class net.nfet.flutter.printing.** { *; }

# Flutter embedding optional Play Store deferred components
-dontwarn com.google.android.play.core.**

# Common annotations & transitive optional dependencies checked by R8
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.slf4j.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
-dontwarn okio.**
-dontwarn okhttp3.**
