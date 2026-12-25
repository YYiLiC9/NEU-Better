# Keep app entrypoints, broadcast receivers, widgets, and foreground services
-keep class com.neubetterpro.neu_better_pro.** { *; }

# Keep Flutter embedding & plugin registrants
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep flutter_secure_storage & Tink/Crypto classes referenced reflectively
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**

# Optional Play Core deferred-components classes referenced by Flutter embedding
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
